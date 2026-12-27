import Foundation
import Observation

/// The hosts each network has shown before, so a scan can point out the ones
/// that were never there. Kept per network key and persisted across launches,
/// apart from History: clearing saved scans does not make every device new again.
///
/// iOS hides most hardware addresses, so a host is matched by any of several
/// fingerprints: its MAC when known, the names it gives out, and its address.
/// A later scan that loses the MAC still finds the host by name or address.
/// Two hosts can share a name, so each is remembered apart from the others.
@Observable
final class KnownHosts {
    /// The hosts seen on one network.
    struct Network: Codable, Equatable {
        /// What was kept before hosts were told apart: fingerprints, each with the first time it was seen. A host met
        /// again takes its own out of here.
        var firstSeen: [String: Date] = [:]
        var baselineAt: Date
        /// Nil until the first scan that tells them apart.
        var devices: [Device]?
    }

    struct Device: Codable, Equatable {
        var prints: [String]
        var firstSeen: Date
    }

    /// What one scan found out about its devices.
    struct Verdict: Equatable {
        /// The first scan of this network only records what is there.
        var isBaseline: Bool
        var newIPs: [String]
    }

    private(set) var networks: [String: Network]
    private let defaults: UserDefaults
    static let storageKey = "knownHosts"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: Network].self, from: data) {
            networks = decoded
        } else {
            networks = [:]
        }
    }

    func knows(network: String) -> Bool { networks[network] != nil }

    /// Flags the devices this network has never shown and remembers all of
    /// them. The gateway and this iPhone are never new.
    @discardableResult
    func classify(_ devices: [LANDevice], network: String, now: Date = .now) -> Verdict {
        let isBaseline = networks[network] == nil
        var known = networks[network] ?? Network(baselineAt: now)
        var list = known.devices ?? []
        // Of two that cannot be told apart, the one with the lower address is the known one: the same on every scan.
        let devices = devices.sorted { (parseIP($0.ipAddress) ?? 0) < (parseIP($1.ipAddress) ?? 0) }
        let found = devices.map(\.fingerprints)
        let places = CheckupRules.match(found, to: list.map(\.prints))

        // What was kept before says whose nothing is, so the surest take theirs first.
        func sureness(_ index: Int) -> Int {
            if places[index] != nil { return 4 }
            let kept = found[index].filter { known.firstSeen[$0] != nil }
            if kept.contains(where: CheckupRules.isHardware) { return 3 }
            return (kept.contains(where: CheckupRules.isStrong) ? 1 : 0) * (kept.contains { !CheckupRules.isStrong($0) } ? 2 : 1)
        }
        var since: [Date?] = places.map { $0.map { list[$0].firstSeen } }
        for (index, _) in found.indices.map({ ($0, sureness($0)) }).sorted(by: { ($1.1, $0.0) < ($0.1, $1.0) }) {
            for print in found[index] {
                guard let date = known.firstSeen.removeValue(forKey: print) else { continue }
                since[index] = min(since[index] ?? date, date)
            }
        }

        var newIPs: [String] = []
        let taken = Set(places.compactMap(\.self)), before = list
        for (index, device) in devices.enumerated() {
            let prints = found[index]
            if let place = places[index] {
                list[place].prints = CheckupRules.prints(list[place].prints, adding: prints)
                list[place].firstSeen = since[index] ?? now
                continue
            }
            // It may only have changed its name: the address is enough, unless the host that had it is another for sure.
            let date = since[index] ?? before.indices.first { place in
                !taken.contains(place) && before[place].prints.last == prints.last
                    && !(prints.contains(where: CheckupRules.isHardware) && before[place].prints.contains(where: CheckupRules.isHardware))
            }.map { before[$0].firstSeen }
            if !isBaseline, date == nil, !device.isGateway, !device.isLocalDevice {
                device.isNew = true
                newIPs.append(device.ipAddress)
            }
            list.append(Device(prints: prints, firstSeen: date ?? now))
        }

        known.devices = list
        networks[network] = known
        persist()
        return Verdict(isBaseline: isBaseline, newIPs: newIPs)
    }

    /// When this network first showed the device.
    func firstSeen(_ device: LANDevice, network: String) -> Date? {
        guard let known = networks[network] else { return nil }
        let prints = device.fingerprints, list = known.devices ?? []
        if let index = CheckupRules.index(of: prints, in: list.map(\.prints)) { return list[index].firstSeen }
        return prints.compactMap { known.firstSeen[$0] }.min()
    }

    /// Drops everything learned about a network: its next scan is a baseline again.
    func forget(network: String) {
        networks[network] = nil
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(networks) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

extension LANDevice {
    /// Every way this host can be recognised again: hardware address, the
    /// names it announces, and its address. Weak names ("android") and bare
    /// identifiers are left out, since two devices can share them.
    var fingerprints: [String] {
        var prints: [String] = []
        if let mac = macAddress {
            prints.append("mac:\(mac.description)")
        }
        var names = hostnames
        if let name = profile.upnp?.friendlyName { names.append(name) }
        if let name = profile.windows?.computerName { names.append(name) }
        for raw in names {
            guard let name = Self.usefulHostname(raw, ip: ipAddress) else { continue }
            var folded = name.lowercased()
            if folded.hasSuffix(".local") { folded.removeLast(6) }
            guard !folded.isEmpty, !Self.isWeakHostname(folded) else { continue }
            let print = "name:\(folded)"
            if !prints.contains(print) { prints.append(print) }
        }
        prints.append("ip:\(ipAddress)")
        return prints
    }
}
