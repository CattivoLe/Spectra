import Foundation

/// Who a guest is by what this phone knows already: the person's labels and the devices of earlier scans. Nothing is sent
/// anywhere. Mirrors TrapNames.kt.
nonisolated struct TrapNames {
    var labels: [String: DeviceLabel] = [:]
    /// Fingerprints of each device, see `KnownHosts`.
    var hosts: [[String]] = []

    private static let hardware = "mac:", title = "name:"

    /// The name the person gave it. `kept`: what the device was found to be called.
    func label(ip: String, mac: String?, kept: String?) -> String? {
        if let name = mac.flatMap({ labels[Self.hardware + $0] })?.name { return name }
        var titles = titles(ip: ip, mac: mac)
        if let kept { titles.insert(Self.title + Self.folded(kept), at: 0) }
        return titles.lazy.compactMap { labels[$0] }.first { Self.mayBe($0.prints ?? [], mac) && $0.name != nil }?.name
    }

    /// The name it had in an earlier scan.
    func host(ip: String, mac: String?) -> String? {
        titles(ip: ip, mac: mac).first.map { String($0.dropFirst(Self.title.count)) }
    }

    /// The names of the one device it can be; none while there are several.
    private func titles(ip: String, mac: String?) -> [String] {
        func named(_ found: [[String]]) -> [[String]] { found.map { $0.filter { $0.hasPrefix(Self.title) } }.filter { !$0.isEmpty } }
        if let mac, let same = named(hosts.filter { $0.contains(Self.hardware + mac) }).first { return same }
        // iOS rarely shows hardware addresses: the address on the network is what is left, unless it is another device for sure.
        let found = named(hosts.filter { $0.last == "ip:\(ip)" && Self.mayBe($0, mac) })
        return Set(found.map { $0[0] }).count == 1 ? found[0] : []
    }

    private static func mayBe(_ prints: [String], _ mac: String?) -> Bool {
        mac == nil || prints.contains(hardware + mac!) || !prints.contains { $0.hasPrefix(hardware) }
    }

    private static func folded(_ name: String) -> String {
        let name = name.lowercased()
        return name.hasSuffix(".local") ? String(name.dropLast(6)) : name
    }
}

extension TrapNames {
    @MainActor init(labels: DeviceLabels, hosts: KnownHosts) {
        self.init(labels: labels.labels, hosts: hosts.networks.values.flatMap { $0.devices ?? [] }.map(\.prints))
    }

    /// Asks who has this address: the router, which the guest does not notice, and the device itself only when `directly`.
    @concurrent nonisolated static func ask(_ ip: String, directly: Bool) async -> String? {
        // In another network the same address is another device.
        guard let info = SubnetInfo.current(), info.contains(ip), ip != info.localIP else { return nil }
        let answer = directly ? LANProbes.deviceName(ip, gateway: info.gateway) : LANProbes.routerName(ip, gateway: info.gateway)
        guard var name = answer.flatMap({ LANDevice.usefulHostname($0, ip: ip) }) else { return nil }
        if name.lowercased().hasSuffix(".local") { name.removeLast(6) }
        return name.isEmpty ? nil : String(name.prefix(60))
    }
}
