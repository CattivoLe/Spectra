import Foundation

/// What the New devices widget shows: the outcome of the last scan. The app writes it after a scan and the widget reads
/// it, so it is built into both. The widget never looks at the network by itself: iOS gives no time for that when it is
/// needed, so what is shown always says when it was checked.
nonisolated struct NewDevices: Codable, Equatable, Sendable {
    struct Device: Codable, Equatable, Sendable {
        /// Nil while the app is locked with Face ID, and so is the sign: the Home Screen is not behind that lock.
        var name: String?
        var symbol: String?
        /// When the network first showed it.
        var since: Date
    }

    /// Nil when it has no readable name, or while the app is locked.
    var network: String?
    var checked: Date
    /// How many devices this network has shown so far.
    var remembered: Int
    /// The first scan of a network only records what is there.
    var isFirst: Bool
    /// The latest first.
    var devices: [Device]
    var hidesNames = false

    enum State: Equatable, Sendable {
        /// Nothing has been scanned yet.
        case never
        case first(Int)
        case none
        case some([Device])
        /// Too long ago to say that there is nothing new.
        case old
    }

    /// For how long a device is new, and for how long a scan speaks for the network.
    static let day: TimeInterval = 24 * 60 * 60

    static func state(of scan: NewDevices?, at date: Date) -> State {
        guard let scan else { return .never }
        guard date.timeIntervalSince(scan.checked) < day else { return .old }
        if scan.isFirst { return .first(scan.remembered) }
        let found = scan.devices.filter { date.timeIntervalSince($0.since) < day }
        return found.isEmpty ? .none : .some(found)
    }

    /// When the widget has to be drawn anew although nothing was scanned: a device stops being new, a day ends (the time of
    /// the scan is then written with its date), the scan becomes old.
    func moments(after now: Date, calendar: Calendar = .current) -> [Date] {
        let end = checked.addingTimeInterval(Self.day)
        var dates = devices.map { $0.since.addingTimeInterval(Self.day) } + [end]
        if let midnight = calendar.nextDate(after: checked, matching: DateComponents(hour: 0), matchingPolicy: .nextTime) { dates.append(midnight) }
        return Set(dates).filter { $0 > now && $0 <= end }.sorted()
    }

    // MARK: Between the app and the widget

    static let kind = "NewDevices"
    /// The sign of the LAN tab, see `HistoryArea`.
    static let symbol = "point.3.connected.trianglepath.dotted"
    static let fileName = "new-devices.json"
    /// What a tap on the widget opens. Only the app itself gets it, so no scheme is registered.
    static let link = URL(string: "spectra-widget://lan")!

    static func isLink(_ url: URL) -> Bool { url.scheme == link.scheme && url.host() == link.host() }

    /// Nil in a build signed without the group.
    static func folder(group: String) -> URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) }

    static func read(from folder: URL?) -> NewDevices? {
        guard let folder, let data = try? Data(contentsOf: folder.appending(path: fileName)) else { return nil }
        return try? JSONDecoder().decode(NewDevices.self, from: data)
    }

    /// Nil takes the file away.
    static func write(_ scan: NewDevices?, to folder: URL) {
        let file = folder.appending(path: fileName)
        guard let scan else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        guard let data = try? JSONEncoder().encode(scan) else { return }
        // Readable on the Lock Screen too, once the phone was unlocked after a restart.
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
