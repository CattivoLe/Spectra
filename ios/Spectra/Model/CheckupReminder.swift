import Foundation
import Observation
import UserNotifications

/// When to remind about a checkup: what the person chose and the dates that follow from it. No clock and no storage of
/// its own. In step with CheckupReminder.kt: the same record and the same dates.
nonisolated struct CheckupReminder: Codable, Equatable, Sendable {
    enum Period: String, Codable, CaseIterable, Sendable {
        case week, month, quarter
    }

    var on = false
    var period = Period.month
    var hour = 19
    var minute = 0
    /// Unix milliseconds the dates are counted from: the end of the last checkup or the moment this was turned on.
    var anchor = 0

    /// Reminders in a row without an answer; after them the app keeps silent.
    static let count = 3

    /// The end of the year 9999; an anchor past it is not a date but a broken record.
    private static let farthest = 253_402_300_799_999

    // MARK: Record

    init(on: Bool = false, period: Period = .month, hour: Int = 19, minute: Int = 0, anchor: Int = 0) {
        self.on = on
        self.period = period
        self.hour = hour
        self.minute = minute
        self.anchor = anchor
    }

    /// Whatever does not read is "off".
    init(record: String?) {
        guard let record, let read = try? JSONDecoder().decode(Self.self, from: Data(record.utf8)),
              (0..<24).contains(read.hour), (0..<60).contains(read.minute),
              (0...Self.farthest).contains(read.anchor) else {
            self.init()
            return
        }
        self = read
    }

    var record: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: Dates

    /// Each is counted from the anchor, not from the one before it: a month after January 31 is the end of February,
    /// and two months after it is March 31 again.
    func dates(in zone: TimeZone) -> [Date] {
        let calendar = Self.calendar(in: zone)
        let start = calendar.startOfDay(for: Date(milliseconds: anchor))
        return (1...Self.count).compactMap { number in
            let day = switch period {
            case .week: calendar.date(byAdding: .day, value: 7 * number, to: start)
            case .month: calendar.date(byAdding: .month, value: number, to: start)
            case .quarter: calendar.date(byAdding: .month, value: 3 * number, to: start)
            }
            guard let day else { return nil }
            // On the day the clocks go forward this time may not exist; then it is the next one that does.
            return calendar.nextDate(after: calendar.startOfDay(for: day).addingTimeInterval(-1),
                                     matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
        }
    }

    /// The clock was set back, or all the reminders have gone unanswered: the count starts anew.
    func isOver(at now: Date, in zone: TimeZone) -> Bool {
        let dates = dates(in: zone)
        guard dates.count == Self.count, let last = dates.last else { return true }
        return Date(milliseconds: anchor) > now || last <= now
    }

    /// The anchor at the moment this is turned on or changed: the last checkup, while its first date is still ahead.
    func startingAnchor(lastCheckup: Date?, now: Date, in zone: TimeZone) -> Int {
        if let lastCheckup, lastCheckup <= now {
            var since = self
            since.anchor = lastCheckup.milliseconds
            if let first = since.dates(in: zone).first, first > now { return since.anchor }
        }
        return now.milliseconds
    }

    static func calendar(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}

/// One reminder, as it is handed to the system. The text is seen on a locked phone, so there is nothing in it but the day
/// of the last checkup.
nonisolated struct CheckupReminderNotice: Equatable, Sendable {
    static let identifiers = (1...CheckupReminder.count).map { "checkup-reminder-\($0)" }

    static func identifiers(except kept: [String]) -> [String] { identifiers.filter { !kept.contains($0) } }

    /// The reminders among the notifications on the screen that a newer one has taken the place of.
    static func outdated(among shown: [(identifier: String, date: Date)]) -> [String] {
        let reminders = shown.filter { identifiers.contains($0.identifier) }
        guard let newest = reminders.max(by: { $0.date < $1.date }) else { return [] }
        return reminders.map(\.identifier).filter { $0 != newest.identifier }
    }

    var identifier: String
    /// Year, month, day, hour and minute on the clock of wherever the phone is by then.
    var time: DateComponents
    var title: String
    var body: String

    /// Those that are still ahead.
    @MainActor static func upcoming(_ reminder: CheckupReminder, lastCheckup: Date?, now: Date, in zone: TimeZone) -> [Self] {
        zip(identifiers, reminder.dates(in: zone)).filter { $1 > now }.map { identifier, date in
            Self(identifier: identifier,
                 time: CheckupReminder.calendar(in: zone).dateComponents([.year, .month, .day, .hour, .minute], from: date),
                 title: String(localized: "Time for a checkup"),
                 body: CheckupTexts.reminder(lastCheckup: lastCheckup, shownOn: date))
        }
    }

    /// The same moment as the phone's own calendar writes it: a request that names no calendar is read by that one, and its
    /// year may count from elsewhere. Naming the calendar would bring today's time zone along, even the one that is said to
    /// follow the phone, and 19:00 would stay 19:00 of the place it was scheduled in.
    func time(in calendar: Calendar) -> DateComponents {
        var calendar = calendar
        calendar.timeZone = .gmt
        guard let date = CheckupReminder.calendar(in: .gmt).date(from: time) else { return time }
        return calendar.dateComponents([.era, .year, .month, .day, .hour, .minute], from: date)
    }

    var request: UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // Those that were not looked at lie together.
        content.threadIdentifier = "checkup-reminder"
        let time = time(in: .current)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: false))
    }
}

// MARK: - The system

/// Whether the system lets this app show notifications.
nonisolated enum ReminderPermission: Equatable, Sendable {
    case notAsked, denied, allowed

    /// Allowed, but with every place to show them turned off, is the same as not allowed.
    init(_ status: UNAuthorizationStatus, places: [UNNotificationSetting]) {
        switch status {
        case .notDetermined: self = .notAsked
        case .denied: self = .denied
        default: self = places.contains { $0 != .disabled } ? .allowed : .denied
        }
    }
}

/// What the reminders need of the notification center; replaced in tests.
protocol ReminderCenter {
    func permission() async -> ReminderPermission
    /// Asks the person. False: they said no.
    func ask() async -> Bool
    /// These instead of whatever reminders were scheduled before. Other notifications are not touched.
    func schedule(_ notices: [CheckupReminderNotice]) async
    /// Takes back the ones already shown.
    func clearShown()
}

struct SystemReminderCenter: ReminderCenter {
    private var center: UNUserNotificationCenter { .current() }

    func permission() async -> ReminderPermission {
        let settings = await center.notificationSettings()
        return ReminderPermission(settings.authorizationStatus, places: [settings.alertSetting, settings.lockScreenSetting, settings.notificationCenterSetting])
    }

    func ask() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound])) == true }

    func schedule(_ notices: [CheckupReminderNotice]) async {
        // One with the same identifier takes the place of the old.
        center.removePendingNotificationRequests(withIdentifiers: CheckupReminderNotice.identifiers(except: notices.map(\.identifier)))
        for notice in notices { try? await center.add(notice.request) }
        await Self.keepNewestShown()
    }

    func clearShown() { center.removeDeliveredNotifications(withIdentifiers: CheckupReminderNotice.identifiers) }

    /// The one that is about to be shown takes the place of those before it. It is not among the shown ones yet.
    static func clearShown(before identifier: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: CheckupReminderNotice.identifiers(except: [identifier]))
    }

    /// Several may have come while the app was closed: the system shows them without asking it.
    static func keepNewestShown() async {
        let center = UNUserNotificationCenter.current()
        let shown = await center.deliveredNotifications().map { (identifier: $0.request.identifier, date: $0.date) }
        center.removeDeliveredNotifications(withIdentifiers: CheckupReminderNotice.outdated(among: shown))
    }
}

// MARK: - The reminders

extension CheckupReminders.Access {
    init(_ edition: Edition) {
        self = edition.allows(.checkupReminders) ? .open : edition.knowsAccess ? .locked : .unknown
    }
}

/// Keeps what is scheduled in step with the setting, the last checkup and the clock. The checkup itself never runs by a
/// reminder: it only calls into the app.
@Observable
final class CheckupReminders {
    /// Whether the edition lets this phone have reminders.
    enum Access: Equatable {
        case open, locked
        /// The App Store has not said yet.
        case unknown
    }

    static let storageKey = "checkupReminder"
    /// The last answer about access, for the time there is none. Without it a purchase that was taken back would return with
    /// every launch without the App Store.
    static let openKey = "checkupReminderOpen"

    private(set) var setting: CheckupReminder
    /// Nil until the system was asked.
    private(set) var permission: ReminderPermission?
    /// The system's question is on the screen, or its answer is on the way.
    private(set) var isTurningOn = false
    private var wasOpen: Bool
    /// As of the last look, to tell that it was deleted.
    @ObservationIgnored private var knownCheckup: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let center: any ReminderCenter
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let zone: () -> TimeZone
    @ObservationIgnored private let access: () -> Access
    @ObservationIgnored private let lastCheckup: () -> Date?
    /// What was handed to the system goes there in order: the last word is the latest state.
    @ObservationIgnored private var work: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, center: any ReminderCenter = SystemReminderCenter(), now: @escaping () -> Date = { .now },
         zone: @escaping () -> TimeZone = { .current }, access: @escaping () -> Access, lastCheckup: @escaping () -> Date?) {
        self.defaults = defaults
        self.center = center
        self.now = now
        self.zone = zone
        self.access = access
        self.lastCheckup = lastCheckup
        setting = CheckupReminder(record: defaults.string(forKey: Self.storageKey))
        wasOpen = defaults.bool(forKey: Self.openKey)
    }

    // MARK: What the screens show

    /// Until the App Store has answered, this is what it was.
    var isAvailable: Bool {
        switch access() {
        case .open: true
        case .locked: false
        case .unknown: wasOpen
        }
    }

    var isOn: Bool { setting.on && isAvailable }

    /// Whether to say that notifications are off in Settings. Not to someone who has not touched the switch.
    func warns(afterRefusal isRefused: Bool) -> Bool { permission == .denied && !isTurningOn && (isOn || isRefused) }

    var next: Date? { isOn ? setting.dates(in: zone()).first { $0 > now() } : nil }

    // MARK: Changes by the person

    /// The system asks for its permission here and nowhere else.
    func turnOn() async {
        guard !isTurningOn, isAvailable else { return }
        isTurningOn = true
        defer { isTurningOn = false }
        permission = await center.permission()
        if permission == .notAsked {
            let isAllowed = await center.ask()
            permission = isAllowed ? await center.permission() : .denied
        }
        guard permission == .allowed, isAvailable else { return }
        setting.on = true
        start()
    }

    func turnOff() {
        setting.on = false
        save()
        clear()
    }

    func set(_ period: CheckupReminder.Period) { change { $0.period = period } }

    func set(hour: Int, minute: Int) {
        change {
            $0.hour = hour
            $0.minute = minute
        }
    }

    private func change(_ change: (inout CheckupReminder) -> Void) {
        var changed = setting
        change(&changed)
        guard changed != setting else { return }
        setting = changed
        start()
    }

    /// Turned on or changed: the count starts from the last checkup, if it is not too old for that.
    private func start() {
        setting.anchor = setting.startingAnchor(lastCheckup: lastCheckup(), now: now(), in: zone())
        save()
        refresh()
    }

    // MARK: Keeping in step

    /// The app was opened, or came back to the screen: the permission may have changed in Settings meanwhile.
    func appeared() async {
        refresh()
        let found = await center.permission()
        // Whoever is turning it on asks for themselves.
        guard !isTurningOn else { return }
        permission = found
        // The setting came from another phone, where the system had said yes. Here it is off until it is turned on, even if
        // the system is asked for the sake of other notifications.
        if found == .notAsked, setting.on { turnOff() }
    }

    /// At launch, on coming back, after a checkup or its deletion, and when the edition's answer changes. Doing it once more
    /// changes nothing.
    func refresh() {
        // Nothing was ever chosen, so nothing is scheduled either. Or it cannot be read yet, and is not to be taken off.
        guard read() else { return }
        let last = lastCheckup()
        // The one before it is the last now, or there is none. What is shown names the day of the deleted one.
        let isDeleted = knownCheckup.map { known in last.map { $0 < known } ?? true } ?? false
        knownCheckup = last
        let access = access(), hasReturned = access == .open && !wasOpen
        if access != .unknown { remember(isOpen: access == .open) }
        guard setting.on else { return clear() }
        switch access {
        case .open:
            if hasReturned { setting.anchor = setting.startingAnchor(lastCheckup: last, now: now(), in: zone()) }
        case .locked: return clear()
        // What was scheduled goes on; what was taken off stays so.
        case .unknown: if !wasOpen { return }
        }
        let now = now()
        var isAnswered = false
        if let last, last <= now, last.milliseconds > setting.anchor {
            setting.anchor = last.milliseconds
            isAnswered = true
        }
        if setting.isOver(at: now, in: zone()) { setting.anchor = now.milliseconds }
        save()
        apply(.upcoming(setting, lastCheckup: last, now: now, in: zone()), clearsShown: isAnswered || isDeleted)
    }

    /// Once more: the system may start the app ahead of time, before the first unlock, when the settings read as empty.
    private func read() -> Bool {
        guard let record = defaults.string(forKey: Self.storageKey) else { return false }
        let kept = CheckupReminder(record: record), wasOpen = defaults.bool(forKey: Self.openKey)
        if kept != setting { setting = kept }
        if wasOpen != self.wasOpen { self.wasOpen = wasOpen }
        return true
    }

    private func clear() { apply([], clearsShown: true) }

    private func apply(_ notices: [CheckupReminderNotice], clearsShown: Bool) {
        let before = work
        work = Task { [center] in
            await before?.value
            if clearsShown { center.clearShown() }
            await center.schedule(notices)
        }
    }

    /// Returns once the system has everything decided so far.
    func settled() async { await work?.value }

    private func remember(isOpen: Bool) {
        guard isOpen != wasOpen else { return }
        wasOpen = isOpen
        defaults.set(isOpen, forKey: Self.openKey)
    }

    private func save() {
        guard let record = setting.record, record != defaults.string(forKey: Self.storageKey) else { return }
        defaults.set(record, forKey: Self.storageKey)
    }
}

private extension [CheckupReminderNotice] {
    static func upcoming(_ reminder: CheckupReminder, lastCheckup: Date?, now: Date, in zone: TimeZone) -> Self {
        CheckupReminderNotice.upcoming(reminder, lastCheckup: lastCheckup, now: now, in: zone)
    }
}
