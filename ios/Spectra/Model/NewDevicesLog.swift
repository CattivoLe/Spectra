import Foundation
import WidgetKit

/// The devices the last scanned network has shown for the first time within a day. A device that has left since stays here:
/// it came while nobody was looking. Kept in the app; the widget gets only what it shows.
struct NewDevicesLog: Codable, Equatable {
    struct Entry: Codable, Equatable {
        /// What it is told from the others by, see `LANDevice.fingerprints`.
        var prints: [String]
        var name: String
        var symbol: String
        var since: Date
    }

    /// The key `KnownHosts` keeps the network under.
    var key: String
    var network: String?
    var checked: Date
    var remembered: Int
    var isFirst: Bool
    var entries: [Entry]

    /// Nil when nothing is known about the network: it was not scanned, or it was told to forget its devices.
    static func after(_ scanner: LANScanner, before: NewDevicesLog?) -> NewDevicesLog? {
        guard let key = scanner.networkKey, let checked = scanner.lastScanDate, let known = scanner.knownHosts.networks[key] else { return nil }
        return after(
            scanner.sortedDevices, key: key, network: scanner.networkLabel, checked: checked,
            isFirst: scanner.lastVerdict?.isBaseline == true, known: known, before: before
        )
    }

    static func after(
        _ here: [LANDevice], key: String, network: String?, checked: Date, isFirst: Bool, known: KnownHosts.Network, before: NewDevicesLog?
    ) -> NewDevicesLog {
        let all = known.devices ?? []
        func isNew(_ since: Date) -> Bool { since > known.baselineAt && checked.timeIntervalSince(since) < NewDevices.day }
        // By its place among the known ones, so that of two devices with one name each stays itself.
        let places = CheckupRules.match(here.map(\.fingerprints), to: all.map(\.prints))
        var entries = zip(here, places).compactMap { device, place -> Entry? in
            // One the person has called their own is news no more.
            guard !device.isGateway, !device.isLocalDevice, device.trust != .trusted, let place, isNew(all[place].firstSeen) else { return nil }
            return Entry(prints: device.fingerprints, name: device.displayName, symbol: device.deviceIcon, since: all[place].firstSeen)
        }
        if let before, before.key == key {
            let present = Set(places.compactMap(\.self))
            let kept = CheckupRules.match(before.entries.map(\.prints), to: all.map(\.prints))
            entries += zip(before.entries, kept).compactMap { entry, place in
                guard let place, !present.contains(place), isNew(entry.since) else { return nil }
                return entry
            }
        }
        return NewDevicesLog(
            key: key, network: network, checked: checked, remembered: all.count, isFirst: isFirst,
            // The scan's own order for those that came together.
            entries: entries.enumerated().sorted { ($1.element.since, $0.offset) < ($0.element.since, $1.offset) }.map(\.element)
        )
    }

    func shown(hidesNames: Bool) -> NewDevices {
        NewDevices(
            network: hidesNames ? nil : network, checked: checked, remembered: remembered, isFirst: isFirst,
            devices: entries.map { .init(name: hidesNames ? nil : $0.name, symbol: hidesNames ? nil : $0.symbol, since: $0.since) },
            hidesNames: hidesNames
        )
    }
}

/// Keeps the widget in step with the scans, the labels and the lock.
final class NewDevicesPublisher {
    static let storageKey = "newDevicesLog"
    private let defaults: UserDefaults
    private let folder: URL?
    private let reload: () -> Void
    private(set) var log: NewDevicesLog?

    init(defaults: UserDefaults = .standard, folder: URL? = NewDevices.folder(group: Edition.storage.appGroup),
         reload: @escaping () -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: NewDevices.kind) }) {
        self.defaults = defaults
        self.folder = folder
        self.reload = reload
        log = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(NewDevicesLog.self, from: $0) }
    }

    /// After a scan, and after the person has renamed or trusted a device. While a scan is running its list is half done.
    func scanned(_ scanner: LANScanner, hidesNames: Bool) {
        guard !scanner.isScanning, scanner.lastScanDate != nil else { return }
        let new = NewDevicesLog.after(scanner, before: log)
        if new != log {
            log = new
            if let new, let data = try? JSONEncoder().encode(new) {
                defaults.set(data, forKey: Self.storageKey)
            } else {
                defaults.removeObject(forKey: Self.storageKey)
            }
        }
        show(hidesNames: hidesNames)
    }

    /// Writes only what has changed, so that iOS is not asked to draw the same again.
    func show(hidesNames: Bool) {
        guard let folder else { return }
        let new = log?.shown(hidesNames: hidesNames)
        guard new != NewDevices.read(from: folder) else { return }
        NewDevices.write(new, to: folder)
        reload()
    }
}
