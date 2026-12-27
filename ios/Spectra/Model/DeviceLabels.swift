import Foundation
import Observation

/// What the owner thinks of a host.
nonisolated enum DeviceTrust: String, Codable, CaseIterable, Sendable {
    /// Nothing decided yet.
    case unknown
    /// Mine, or a guest I know: no need to look at it again.
    case trusted
    /// Something to keep an eye on.
    case suspicious

    var label: String {
        switch self {
        case .unknown: String(localized: "Not decided")
        case .trusted: String(localized: "Trusted")
        case .suspicious: String(localized: "Suspicious")
        }
    }
}

/// A name, a verdict and a note the user attached to a host.
nonisolated struct DeviceLabel: Codable, Equatable, Sendable {
    var name: String?
    var trust: DeviceTrust = .unknown
    var note: String?
    /// The hardware address to wake the host by. iOS rarely shows one, so the user types it in.
    var wakeAddress: String?
    /// What the device was known by when it got the label. Two devices can share a name, so this tells whose label it is.
    /// Nil in those saved before.
    var prints: [String]?

    var isEmpty: Bool { name == nil && trust == .unknown && note == nil && wakeAddress == nil }

    /// Blank text counts as no text.
    func trimmed() -> DeviceLabel {
        func clean(_ text: String?) -> String? {
            let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : value
        }
        return DeviceLabel(name: clean(name), trust: trust, note: clean(note), wakeAddress: clean(wakeAddress))
    }
}

/// The user's labels for hosts, found again by the same fingerprints
/// `KnownHosts` uses: hardware address, announced names, and the address as
/// a last resort. Persisted across launches, on this device only.
@Observable
final class DeviceLabels {
    private(set) var labels: [String: DeviceLabel]
    private let defaults: UserDefaults
    private let storageKey = "deviceLabels"
    /// The devices of the last scan.
    @ObservationIgnored private var present: [LANDevice] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: DeviceLabel].self, from: data) {
            labels = decoded
        } else {
            labels = [:]
        }
    }

    /// The label for this host. A match on the address alone only counts
    /// when the address is all the host has: another device that took over
    /// the address must not inherit a "trusted". Nor must another device of
    /// the same name: while it cannot be told whose label it is, it is nobody's.
    func label(for device: LANDevice) -> DeviceLabel? {
        let devices = around(device)
        guard let index = devices.firstIndex(where: { $0 === device }), var label = labels(of: devices)[index] else { return nil }
        label.prints = nil
        return label
    }

    /// The devices it is told from: those of its scan. A saved host has none.
    private func around(_ device: LANDevice) -> [LANDevice] {
        present.contains { $0 === device } ? present : [device]
    }

    /// The label of each of the devices that are on the network together.
    private func labels(of devices: [LANDevice]) -> [DeviceLabel?] {
        guard !labels.isEmpty else { return devices.map { _ in nil } }
        let found = devices.map(\.fingerprints)
        /// One saved before labels said whose they are.
        func old(_ print: String?) -> DeviceLabel? {
            guard let label = print.flatMap({ labels[$0] }), label.prints == nil else { return nil }
            return label
        }
        var result = found.map { old($0.first(where: CheckupRules.isHardware)) }

        let owned = Dictionary(labels.values.compactMap { label in label.prints.map { ($0, label) } }, uniquingKeysWith: { first, _ in first })
        let owners = owned.keys.sorted { $0.lexicographicallyPrecedes($1) }
        let rest = found.indices.filter { result[$0] == nil }
        for (index, owner) in zip(rest, CheckupRules.match(rest.map { found[$0] }, to: owners, namesakes: .single)) {
            guard let owner = owner.map({ owners[$0] }) else { continue }
            guard owner.contains(where: CheckupRules.isStrong) || !found[index].contains(where: CheckupRules.isStrong) else { continue }
            result[index] = owned[owner]
        }

        let sure = result
        for index in found.indices where sure[index] == nil {
            let prints = found[index], address = old(prints.last)
            guard prints.contains(where: CheckupRules.isStrong) else {
                result[index] = address
                continue
            }
            for name in prints where !CheckupRules.isHardware(name) && CheckupRules.isStrong(name) {
                guard let label = old(name) else { continue }
                let isShared = found.indices.contains { other in
                    other != index && found[other].contains(name) && (sure[other] == nil || sure[other] == label)
                        && !found[other].contains { CheckupRules.isHardware($0) && prints.contains($0) }
                }
                guard label == address || !isShared else { continue }
                result[index] = label
                break
            }
        }
        return result
    }

    /// Stores the label under every fingerprint of the host, replacing what
    /// it had, and writes it onto the host.
    func set(_ label: DeviceLabel, for device: LANDevice) {
        keep(label, for: device)
        // Who the other labels belong to may be clear now.
        if around(device).count > 1 { apply(to: present) } else { apply(to: device) }
    }

    /// The address the user gave to wake this host by.
    func wakeAddress(for device: LANDevice) -> MACAddress? {
        label(for: device)?.wakeAddress.flatMap(WakeOnLAN.parse).map(MACAddress.init(bytes:))
    }

    /// Adds the address to wake the host by to its label. The host itself, which may be a saved one, stays as it is.
    func setWakeAddress(_ address: MACAddress, for device: LANDevice) {
        var label = label(for: device) ?? DeviceLabel()
        label.wakeAddress = address.description
        keep(label, for: device)
    }

    private func keep(_ label: DeviceLabel, for device: LANDevice) {
        let own = device.fingerprints, devices = around(device)
        var kept = labels
        // The others keep their labels. An old one is told whose it is now: the name they share is about to be taken.
        var others: Set<[String]> = []
        for (other, theirs) in zip(devices, labels(of: devices)) where other !== device {
            guard var theirs else { continue }
            let prints = theirs.prints ?? other.fingerprints
            if theirs.prints == nil {
                guard prints.contains(where: own.contains) else { continue }
                theirs.prints = prints
                for print in prints { kept[print] = theirs }
            }
            others.insert(prints)
        }
        func isTheirs(_ label: DeviceLabel?) -> Bool { label?.prints.map(others.contains) ?? false }
        // What this one had, also under an address it has left.
        kept = kept.filter { _, label in label.prints.map { others.contains($0) || !CheckupRules.isSameDevice(own, $0) } ?? true }

        var cleaned = label.trimmed()
        cleaned.prints = own
        for print in own {
            if !cleaned.isEmpty { kept[print] = cleaned } else if !isTheirs(kept[print]) { kept[print] = nil }
        }
        labels = kept
        persist()
    }

    /// Copies the stored labels onto the devices of one scan. They go
    /// together, so that of two with one name only the labelled one gets it.
    func apply(to devices: [LANDevice]) {
        present = devices
        for (device, label) in zip(devices, labels(of: devices)) { write(label, onto: device) }
    }

    /// Copies the stored label, if any, onto the host.
    func apply(to device: LANDevice) { write(label(for: device), onto: device) }

    private func write(_ label: DeviceLabel?, onto device: LANDevice) {
        device.customName = label?.name
        device.trust = label?.trust ?? .unknown
        device.note = label?.note
        if device.trust == .trusted { device.isNew = false }
    }

    /// Same host, rebuilt from History: give it the live labels too.
    func decorated(_ device: LANDevice) -> LANDevice {
        apply(to: device)
        return device
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(labels) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
