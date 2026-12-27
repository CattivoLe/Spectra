import Foundation
import LocalChatKit
import SwiftUI
import Testing
import UserNotifications
@testable import Spectra

/// The system's notifications, made up.
@MainActor
final class FakeReminderCenter: ReminderCenter {
    var allowed = ReminderPermission.notAsked
    var saysYes = true
    private(set) var questions = 0
    private(set) var pending: [String: CheckupReminderNotice] = [:]
    private var delivered: [(identifier: String, date: Date)] = []
    /// Those the system shows on its own stay until the app looks after them, as on a phone.
    var shown: [String] { delivered.map(\.identifier) }
    private(set) var schedulings = 0

    var times: [String] { pending.values.map(\.time.text).sorted() }
    var body: String? { pending.values.map(\.body).sorted().first }

    func permission() async -> ReminderPermission { allowed }

    func ask() async -> Bool {
        questions += 1
        allowed = saysYes ? .allowed : .denied
        return saysYes
    }

    func schedule(_ notices: [CheckupReminderNotice]) async {
        await Task.yield()
        schedulings += 1
        pending = Dictionary(uniqueKeysWithValues: notices.map { ($0.identifier, $0) })
        remove(CheckupReminderNotice.outdated(among: delivered))
    }

    func clearShown() { remove(CheckupReminderNotice.identifiers) }

    private func remove(_ identifiers: [String]) { delivered.removeAll { identifiers.contains($0.identifier) } }

    /// The next one is due.
    func deliver() -> String? {
        guard let next = pending.values.min(by: { $0.identifier < $1.identifier }) else { return nil }
        pending[next.identifier] = nil
        delivered.append((next.identifier, Date(timeIntervalSince1970: Double(delivered.count))))
        return next.time.text
    }
}

private extension DateComponents {
    /// "2027-01-27 19:00".
    var text: String { String(format: "%04d-%02d-%02d %02d:%02d", year ?? 0, month ?? 0, day ?? 0, hour ?? 0, minute ?? 0) }
}

/// The reminders of a phone whose clock the test sets.
@MainActor
final class ReminderPhone {
    let center = FakeReminderCenter()
    let defaults: UserDefaults
    private let suite = "reminders-\(UUID().uuidString)"
    var now: Date
    var zone = TimeZone(identifier: "Europe/Belgrade")!
    var last: Date?
    var access: () -> CheckupReminders.Access = { .open }
    private(set) lazy var reminders = make()

    init(now: String = "2026-12-27 15:00", last: String? = nil, permission: ReminderPermission = .allowed) {
        defaults = UserDefaults(suiteName: suite)!
        self.now = .distantPast
        self.now = date(now)
        self.last = last.map { date($0) }
        center.allowed = permission
    }

    deinit { UserDefaults().removePersistentDomain(forName: suite) }

    /// As after the app was closed and opened again.
    func make() -> CheckupReminders {
        CheckupReminders(defaults: defaults, center: center, now: { [unowned self] in now }, zone: { [unowned self] in zone },
                         access: { [unowned self] in access() }, lastCheckup: { [unowned self] in last })
    }

    func date(_ text: String) -> Date {
        let numbers = text.split { "- :".contains($0) }.compactMap { Int($0) }
        return CheckupReminder.calendar(in: zone).date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4]))!
    }

    func turnOn() async {
        await reminders.turnOn()
        await reminders.settled()
    }

    func open() async {
        reminders = make()
        await reminders.appeared()
        await reminders.settled()
    }

    func finishCheckup() async {
        last = now
        reminders.refresh()
        await reminders.settled()
    }

    var record: String? { defaults.string(forKey: CheckupReminders.storageKey) }
}

@MainActor
struct CheckupReminderTests {
    private let zone = TimeZone(identifier: "Europe/Belgrade")!

    private func reminder(_ anchor: String, _ period: CheckupReminder.Period = .month, hour: Int = 19, minute: Int = 0, in zone: TimeZone? = nil) -> CheckupReminder {
        CheckupReminder(on: true, period: period, hour: hour, minute: minute, anchor: date(anchor, in: zone).milliseconds)
    }

    private func date(_ text: String, in zone: TimeZone? = nil) -> Date {
        let phone = ReminderPhone()
        phone.zone = zone ?? self.zone
        return phone.date(text)
    }

    private func texts(_ dates: [Date], in zone: TimeZone? = nil) -> [String] {
        dates.map { CheckupReminder.calendar(in: zone ?? self.zone).dateComponents([.year, .month, .day, .hour, .minute], from: $0).text }
    }

    // MARK: Dates

    @Test(arguments: [
        ("2026-12-27 15:00", CheckupReminder.Period.month, ["2027-01-27", "2027-02-27", "2027-03-27"]),
        ("2027-01-31 12:00", .month, ["2027-02-28", "2027-03-31", "2027-04-30"]),
        ("2026-12-27 20:00", .week, ["2027-01-03", "2027-01-10", "2027-01-17"]),
        ("2026-11-30 12:00", .quarter, ["2027-02-28", "2027-05-30", "2027-08-30"]),
        ("2028-01-30 12:00", .month, ["2028-02-29", "2028-03-30", "2028-04-30"]),
    ])
    func sharedExamples(anchor: String, period: CheckupReminder.Period, days: [String]) {
        #expect(texts(reminder(anchor, period).dates(in: zone)) == days.map { "\($0) 19:00" })
    }

    @Test func anHourTheClocksSkipIsTheNextOneThereIs() {
        // On March 28, 2027 the clocks in Belgrade go from 02:00 to 03:00.
        #expect(texts(reminder("2027-02-28 12:00", hour: 2, minute: 30).dates(in: zone)) == ["2027-03-28 03:00", "2027-04-28 02:30", "2027-05-28 02:30"])
        // On October 31 they go back, and there are two 02:30: the first counts.
        let night = reminder("2027-10-24 12:00", .week, hour: 2, minute: 30).dates(in: zone)[0]
        #expect(night == date("2027-10-31 00:00").addingTimeInterval(2.5 * 3600))
        // The hour on the wall stays, though a day between is an hour shorter.
        #expect(texts(reminder("2027-03-27 12:00").dates(in: zone)).first == "2027-04-27 19:00")
        // In Beirut midnight itself is skipped that day.
        let beirut = TimeZone(identifier: "Asia/Beirut")!
        #expect(texts(reminder("2027-03-21 12:00", .week, hour: 0, in: beirut).dates(in: beirut), in: beirut).first == "2027-03-28 01:00")
    }

    @Test func datesFollowTheTimeZoneOfThePhone() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!, reminder = reminder("2026-12-27 15:00")
        #expect(texts(reminder.dates(in: tokyo), in: tokyo).first == "2027-01-27 19:00")
        #expect(reminder.dates(in: zone)[0].timeIntervalSince(reminder.dates(in: tokyo)[0]) == 8 * 3600)
    }

    @Test func passedDatesAreSkipped() {
        let reminder = reminder("2026-12-27 15:00")
        func left(at now: String) -> [String] {
            CheckupReminderNotice.upcoming(reminder, lastCheckup: nil, now: date(now), in: zone).map(\.identifier)
        }
        #expect(left(at: "2026-12-27 15:00") == ["checkup-reminder-1", "checkup-reminder-2", "checkup-reminder-3"])
        #expect(left(at: "2027-01-27 19:00") == ["checkup-reminder-2", "checkup-reminder-3"])
        #expect(left(at: "2027-03-01 10:00") == ["checkup-reminder-3"])
        #expect(left(at: "2027-03-27 19:00") == [])
    }

    // MARK: Setting

    @Test func theSettingIsWrittenAndRead() throws {
        let text = #"{"on":true,"period":"month","hour":19,"minute":0,"anchor":1798380000000}"#
        let reminder = CheckupReminder(on: true, period: .month, hour: 19, minute: 0, anchor: 1_798_380_000_000)
        #expect(CheckupReminder(record: text) == reminder)
        for one in [reminder, CheckupReminder(on: false, period: .quarter, hour: 0, minute: 59), CheckupReminder(on: true, period: .week, anchor: 5)] {
            #expect(CheckupReminder(record: one.record) == one)
        }
        let written = try #require(reminder.record)
        let object = try #require(JSONSerialization.jsonObject(with: Data(written.utf8)) as? NSDictionary)
        #expect(object == ["on": true, "period": "month", "hour": 19, "minute": 0, "anchor": 1_798_380_000_000])
    }

    @Test(arguments: [
        nil, "", "{", "[]", "true", "{}",
        #"{"on":true,"period":"year","hour":19,"minute":0,"anchor":1}"#,
        #"{"on":true,"period":"month","hour":24,"minute":0,"anchor":1}"#,
        #"{"on":true,"period":"month","hour":-1,"minute":0,"anchor":1}"#,
        #"{"on":true,"period":"month","hour":19,"minute":60,"anchor":1}"#,
        #"{"on":true,"period":"month","hour":"19","minute":0,"anchor":1}"#,
        #"{"on":"yes","period":"month","hour":19,"minute":0,"anchor":1}"#,
        #"{"on":true,"period":"month","hour":19,"minute":0}"#,
        #"{"on":true,"period":"month","hour":19,"minute":0,"anchor":-1}"#,
        #"{"on":true,"period":"month","hour":19,"minute":0,"anchor":9223372036854775807}"#,
    ])
    func aBrokenOrUnknownSettingIsOff(record: String?) async {
        #expect(CheckupReminder(record: record) == CheckupReminder())
        let phone = ReminderPhone()
        phone.defaults.set(record, forKey: CheckupReminders.storageKey)
        await phone.open()
        #expect(!phone.reminders.isOn)
        #expect(phone.center.pending.isEmpty)
    }

    @Test func itIsOffByDefaultOnceAMonthAtSeven() {
        #expect(CheckupReminder() == CheckupReminder(on: false, period: .month, hour: 19, minute: 0, anchor: 0))
    }

    // MARK: Permission

    @Test func nothingIsPlannedWhileItIsOff() async {
        let phone = ReminderPhone(last: "2026-12-20 12:00", permission: .notAsked)
        await phone.open()
        await phone.finishCheckup()
        phone.reminders.set(.week)
        phone.reminders.set(hour: 8, minute: 0)
        await phone.open()
        #expect(phone.center.pending.isEmpty)
        #expect(phone.reminders.next == nil)
        // Nobody is asked about something they did not turn on.
        #expect(phone.center.questions == 0)
    }

    @Test func permissionIsAskedForOnlyWhenItIsTurnedOn() async {
        let phone = ReminderPhone(permission: .notAsked)
        await phone.open()
        await phone.turnOn()
        #expect(phone.center.questions == 1)
        #expect(phone.reminders.isOn)
        #expect(phone.center.times == ["2027-01-27 19:00", "2027-02-27 19:00", "2027-03-27 19:00"])
        phone.reminders.turnOff()
        await phone.turnOn()
        await phone.open()
        #expect(phone.center.questions == 1)
    }

    @Test func aRefusalTurnsItBackOff() async {
        let phone = ReminderPhone(permission: .notAsked)
        phone.center.saysYes = false
        await phone.turnOn()
        #expect(!phone.reminders.isOn)
        #expect(!phone.reminders.isTurningOn)
        // The way to Settings is shown by this.
        #expect(phone.reminders.permission == .denied)
        #expect(phone.center.pending.isEmpty)
        #expect(CheckupReminder(record: phone.record).on == false)
        // Refused before: the system does not ask twice.
        await phone.turnOn()
        #expect(phone.center.questions == 1)
        #expect(!phone.reminders.isOn)
        phone.center.allowed = .allowed
        await phone.reminders.appeared()
        #expect(phone.reminders.permission == .allowed)
        #expect(!phone.reminders.isOn)
    }

    @Test func forbiddenLaterItStaysOn() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        phone.center.allowed = .denied
        await phone.open()
        #expect(phone.reminders.isOn)
        #expect(phone.reminders.permission == .denied)
        phone.center.allowed = .allowed
        await phone.reminders.appeared()
        #expect(phone.reminders.permission == .allowed)
        #expect(phone.center.pending.count == 3)
    }

    /// A new phone gets the setting from a backup, but not the permission.
    @Test func onANewPhoneItIsTurnedOnAgainByHand() async {
        let old = ReminderPhone()
        await old.turnOn()
        let phone = ReminderPhone(permission: .notAsked)
        phone.defaults.set(old.record, forKey: CheckupReminders.storageKey)
        await phone.open()
        #expect(phone.center.questions == 0)
        #expect(!phone.reminders.isOn)
        await phone.turnOn()
        #expect(phone.center.questions == 1)
        #expect(phone.reminders.isOn)
    }

    /// The system is asked for the sake of new devices: that does not turn on what came from another phone.
    @Test func aSettingFromAnotherPhoneIsNotTurnedOnByAPermissionForSomethingElse() async {
        let old = ReminderPhone()
        await old.turnOn()
        let phone = ReminderPhone(permission: .notAsked)
        phone.defaults.set(old.record, forKey: CheckupReminders.storageKey)
        await phone.open()
        #expect(!CheckupReminder(record: phone.record).on)
        #expect(phone.center.pending.isEmpty)
        phone.center.allowed = .allowed
        await phone.open()
        #expect(!phone.reminders.isOn)
        #expect(phone.center.pending.isEmpty)
        // How often and when is kept.
        #expect(phone.reminders.setting.period == old.reminders.setting.period)
    }

    /// The screen was reached before the settings could be read: the answer about the permission changes nothing.
    @Test func aSettingReadLateIsKept() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        let record = phone.record
        phone.defaults.removeObject(forKey: CheckupReminders.storageKey)
        await phone.open()
        #expect(phone.record == nil)
        #expect(phone.center.pending.count == 3)
        phone.defaults.set(record, forKey: CheckupReminders.storageKey)
        await phone.reminders.appeared()
        await phone.reminders.settled()
        #expect(phone.reminders.isOn)
        #expect(phone.center.pending.count == 3)
    }

    /// "Notifications are off in Settings".
    @Test func theWarningIsForWhoeverWantsReminders() async {
        let phone = ReminderPhone(permission: .denied)
        await phone.open()
        // The switch was not touched.
        #expect(!phone.reminders.warns(afterRefusal: false))
        await phone.turnOn()
        #expect(phone.reminders.warns(afterRefusal: true))
        phone.center.allowed = .allowed
        await phone.reminders.appeared()
        #expect(!phone.reminders.warns(afterRefusal: true))
        await phone.turnOn()
        #expect(!phone.reminders.warns(afterRefusal: false))
        // Forbidden later, while it is on.
        phone.center.allowed = .denied
        await phone.open()
        #expect(phone.reminders.warns(afterRefusal: false))
    }

    @Test func severalChangesAndThenOffLeaveNothing() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        phone.reminders.set(.week)
        phone.reminders.set(.quarter)
        phone.reminders.set(hour: 8, minute: 30)
        phone.reminders.set(.month)
        phone.reminders.turnOff()
        await phone.reminders.settled()
        #expect(phone.center.pending.isEmpty)
        #expect(!CheckupReminder(record: phone.record).on)
        #expect(phone.center.schedulings == 6)
    }

    /// What the system is told to take off the screen. The rest of the app's notifications are not the reminders' to touch.
    @Test func onlyTheNewestReminderStaysOnTheScreen() {
        let day = Date(timeIntervalSince1970: 0)
        func outdated(_ shown: [(identifier: String, date: Date)]) -> [String] { CheckupReminderNotice.outdated(among: shown).sorted() }
        #expect(outdated([]) == [])
        #expect(outdated([("checkup-reminder-3", day)]) == [])
        // By when they came: after a checkup the numbers begin anew.
        #expect(outdated([("checkup-reminder-3", day), ("new-devices-1", day + 9), ("checkup-reminder-1", day + 5), ("checkup-reminder-2", day + 2)])
            == ["checkup-reminder-2", "checkup-reminder-3"])
        // The one that is about to be shown is not among them yet.
        #expect(CheckupReminderNotice.identifiers(except: ["checkup-reminder-2"]) == ["checkup-reminder-1", "checkup-reminder-3"])
        #expect(CheckupReminderNotice.identifiers(except: []) == CheckupReminderNotice.identifiers)
    }

    @Test func thoseThatCameWhileTheAppWasClosedAreReducedToOne() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        for _ in 0..<3 { _ = phone.center.deliver() }
        #expect(phone.center.shown.count == 3)
        phone.now = phone.date("2027-03-27 19:01")
        await phone.open()
        #expect(phone.center.shown == ["checkup-reminder-3"])
    }

    @Test func allowedWithNowhereToShowIsForbidden() {
        #expect(ReminderPermission(.notDetermined, places: [.disabled]) == .notAsked)
        #expect(ReminderPermission(.denied, places: [.enabled]) == .denied)
        #expect(ReminderPermission(.authorized, places: [.disabled, .disabled, .disabled]) == .denied)
        #expect(ReminderPermission(.authorized, places: [.disabled, .enabled, .disabled]) == .allowed)
        #expect(ReminderPermission(.provisional, places: [.notSupported]) == .allowed)
    }

    // MARK: The count

    @Test func turnedOffNothingWaitsAndNothingIsShown() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        phone.now = phone.date("2027-01-27 19:01")
        #expect(phone.center.deliver() == "2027-01-27 19:00")
        phone.reminders.turnOff()
        await phone.reminders.settled()
        #expect(phone.center.pending.isEmpty)
        #expect(phone.center.shown.isEmpty)
        // What was chosen is kept for the next time.
        phone.reminders.set(.quarter)
        #expect(CheckupReminder(record: phone.record).period == .quarter)
        #expect(!phone.make().isOn)
    }

    @Test func turningOnCountsFromTheLastCheckupWhileItsDateIsAhead() {
        let now = date("2026-12-27 15:00")
        func anchor(_ last: String?, hour: Int = 19) -> Date {
            Date(milliseconds: CheckupReminder(on: true, hour: hour).startingAnchor(lastCheckup: last.map { date($0) }, now: now, in: zone))
        }
        #expect(anchor("2026-12-12 10:00") == date("2026-12-12 10:00"))
        // A month has passed since it: from now.
        #expect(anchor("2026-11-20 10:00") == now)
        // Its date is today and still ahead, and then it is not.
        #expect(anchor("2026-11-27 10:00") == date("2026-11-27 10:00"))
        #expect(anchor("2026-11-27 10:00", hour: 15) == now)
        #expect(anchor(nil) == now)
        // Made while the clock ran ahead.
        #expect(anchor("2026-12-28 10:00") == now)
    }

    @Test func aChangeOfPeriodOrTimeCountsAgainByTheSameRule() async {
        let phone = ReminderPhone(last: "2026-12-12 10:00")
        let last = phone.date("2026-12-12 10:00")
        await phone.turnOn()
        #expect(phone.reminders.setting.anchor == last.milliseconds)
        // A week since it has passed.
        phone.reminders.set(.week)
        #expect(phone.reminders.setting.anchor == phone.now.milliseconds)
        phone.reminders.set(.quarter)
        #expect(phone.reminders.setting.anchor == last.milliseconds)
        phone.reminders.set(hour: 9, minute: 30)
        await phone.reminders.settled()
        #expect(phone.center.times == ["2027-03-12 09:30", "2027-06-12 09:30", "2027-09-12 09:30"])
        // The same choice again is no change.
        let count = phone.center.schedulings
        phone.reminders.set(.quarter)
        phone.reminders.set(hour: 9, minute: 30)
        await phone.reminders.settled()
        #expect(phone.center.schedulings == count)
    }

    @Test func aCheckupMovesTheDatesAndClearsTheReminder() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        phone.now = phone.date("2027-01-27 19:05")
        _ = phone.center.deliver()
        await phone.open()
        // Opening the app is not an answer yet.
        #expect(phone.center.shown == ["checkup-reminder-1"])
        phone.now = phone.date("2027-01-28 12:00")
        await phone.finishCheckup()
        #expect(phone.center.shown.isEmpty)
        #expect(phone.center.times == ["2027-02-28 19:00", "2027-03-28 19:00", "2027-04-28 19:00"])
        // Kept: the next start of the app reads the same.
        #expect(phone.make().setting.anchor == phone.now.milliseconds)
    }

    @Test func threeInARowAndThenSilence() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        var shown: [String] = []
        while let next = phone.center.deliver() { shown.append(next) }
        #expect(shown == ["2027-01-27 19:00", "2027-02-27 19:00", "2027-03-27 19:00"])
    }

    @Test func openedAfterTheThirdDateTheCountBeginsAnew() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        phone.now = phone.date("2027-05-10 12:00")
        await phone.open()
        #expect(phone.reminders.setting.anchor == phone.now.milliseconds)
        #expect(phone.center.times.first == "2027-06-10 19:00")
        // Before the third it does not.
        phone.now = phone.date("2027-07-20 12:00")
        await phone.open()
        #expect(phone.reminders.setting.anchor == phone.date("2027-05-10 12:00").milliseconds)
        #expect(phone.center.times == ["2027-08-10 19:00"])
    }

    @Test func aClockSetBackBeginsTheCountAnew() async {
        let phone = ReminderPhone(last: "2026-12-20 10:00")
        await phone.turnOn()
        phone.now = phone.date("2026-06-01 12:00")
        await phone.open()
        #expect(phone.reminders.setting.anchor == phone.now.milliseconds)
        #expect(phone.center.times.first == "2026-07-01 19:00")
        // The checkup from "the future" is not counted from, and one made now is.
        phone.now = phone.date("2026-06-03 12:00")
        await phone.finishCheckup()
        #expect(phone.center.times.first == "2026-07-03 19:00")
    }

    @Test func planningAgainChangesNothing() async {
        let phone = ReminderPhone(last: "2026-12-20 10:00")
        await phone.turnOn()
        let setting = phone.reminders.setting, pending = phone.center.pending
        for _ in 0..<3 {
            phone.now += 3600
            await phone.reminders.appeared()
            phone.reminders.refresh()
        }
        await phone.open()
        #expect(phone.reminders.setting == setting)
        #expect(phone.center.pending == pending)
        #expect(pending.count == 3)
    }

    /// Started ahead of time after a restart of the phone: until the first unlock the settings read as empty.
    @Test func aSettingThatCannotBeReadYetTakesNothingOff() async {
        let phone = ReminderPhone()
        await phone.turnOn()
        let record = phone.record, isOpen = phone.defaults.bool(forKey: CheckupReminders.openKey)
        phone.defaults.removeObject(forKey: CheckupReminders.storageKey)
        phone.defaults.removeObject(forKey: CheckupReminders.openKey)
        let early = phone.make()
        #expect(!early.isOn)
        early.refresh()
        await early.settled()
        #expect(phone.center.pending.count == 3)
        phone.defaults.set(record, forKey: CheckupReminders.storageKey)
        phone.defaults.set(isOpen, forKey: CheckupReminders.openKey)
        early.refresh()
        await early.settled()
        #expect(early.isOn)
        #expect(early.setting == CheckupReminder(record: record))
        #expect(phone.center.pending.count == 3)
    }

    @Test func deletingTheLastCheckupChangesTheWords() async {
        let phone = ReminderPhone(last: "2026-12-20 10:00")
        await phone.turnOn()
        let times = phone.center.times
        func words(_ last: Date?) -> String { CheckupTexts.reminder(lastCheckup: last, shownOn: phone.date("2027-01-20 19:00")) }
        #expect(phone.center.pending["checkup-reminder-1"]?.body == words(phone.last))
        phone.last = phone.date("2026-12-12 10:00")
        phone.reminders.refresh()
        await phone.reminders.settled()
        #expect(phone.center.pending["checkup-reminder-1"]?.body == words(phone.last))
        phone.last = nil
        phone.reminders.refresh()
        await phone.reminders.settled()
        #expect(phone.center.body == words(nil))
        // Only the words: the count goes on.
        #expect(phone.center.times == times)
    }

    /// It names the day of the deleted one. An older checkup is not in it.
    @Test(arguments: [false, true])
    func deletingTheLastCheckupTakesTheReminderAway(allAtOnce: Bool) async {
        let store = CheckupStore(file: FileManager.default.temporaryDirectory.appending(path: "reminders-\(UUID().uuidString).json"))
        let phone = ReminderPhone()
        store.onChanged = {
            phone.last = store.checkups.first?.finished
            phone.reminders.refresh()
        }
        let ids = ["2026-12-01 10:00", "2026-12-10 10:00", "2026-12-20 10:00"].map {
            store.record(CheckupSample.facts(), startedAt: phone.date($0), finishedAt: phone.date($0)).id
        }
        await phone.turnOn()
        let first = phone.center.deliver()
        #expect(first == "2027-01-20 19:00")
        phone.now = phone.date("2027-01-20 19:01")
        await phone.open()
        store.delete(ids[0])
        await phone.reminders.settled()
        #expect(phone.center.shown == ["checkup-reminder-1"])
        if allAtOnce { store.deleteAll() } else { store.delete(ids[2]) }
        await phone.reminders.settled()
        #expect(phone.center.shown.isEmpty)
        #expect(phone.center.pending.count == 2)
        #expect(phone.reminders.isOn)
    }

    /// Straight from the store, without any screen.
    @Test func theStoreTellsOfEveryChange() async {
        let store = CheckupStore(file: FileManager.default.temporaryDirectory.appending(path: "reminders-\(UUID().uuidString).json"))
        let phone = ReminderPhone()
        await phone.turnOn()
        store.onChanged = {
            phone.last = store.checkups.first?.finished
            phone.reminders.refresh()
        }
        phone.now = phone.date("2027-01-10 12:00")
        let checkup = store.record(CheckupSample.facts(), startedAt: phone.now, finishedAt: phone.now)
        #expect(phone.reminders.setting.anchor == checkup.finishedAt)
        // Nothing but the phone itself was checked: not kept, not counted.
        phone.now = phone.date("2027-01-11 12:00")
        store.record(CheckupSample.facts(except: Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.filter { $0 != .phone }.map { ($0, .stopped) })),
                     startedAt: phone.now, finishedAt: phone.now)
        #expect(phone.reminders.setting.anchor == checkup.finishedAt)
        #expect(phone.last == checkup.finished)
        store.delete(checkup.id)
        #expect(phone.last == nil)
        store.record(CheckupSample.facts(), startedAt: phone.now, finishedAt: phone.now)
        store.deleteAll()
        await phone.reminders.settled()
        #expect(phone.last == nil)
        #expect(phone.center.body == CheckupTexts.reminder(lastCheckup: nil, shownOn: phone.now))
    }

    // MARK: Words

    @Test func theReminderTellsOnlyTheDay() {
        func text(_ last: String, _ shown: String, _ locale: String) -> String {
            CheckupTexts.reminder(lastCheckup: date(last), shownOn: date(shown), locale: Locale(identifier: locale))
        }
        #expect(text("2026-12-12 10:00", "2026-12-27 19:00", "en_US") == String(localized: "The last one was on \("December 12")"))
        #expect(text("2026-12-12 10:00", "2027-01-12 19:00", "en_US") == String(localized: "The last one was on \("December 12, 2026")"))
        #expect(text("2026-12-12 10:00", "2026-12-27 19:00", "ru_RU") == String(localized: "The last one was on \("12 декабря")"))
        #expect(text("2026-12-12 10:00", "2027-01-12 19:00", "ru_RU").replacingOccurrences(of: "\u{202F}", with: " ").hasSuffix("12 декабря 2026 г."))
        #expect(CheckupTexts.reminder(lastCheckup: nil, shownOn: .now) == String(localized: "Check your network and phone"))
    }

    /// It is read on a locked phone: a checkup full of names leaves no trace in it.
    @Test func thereAreNoNamesAndNoFindingsInIt() throws {
        let checkup = CheckupSample.checkup(CheckupSample.facts([CheckupSample.host(trust: .unknown, risks: [.telnet: [23]])]))
        let notices = CheckupReminderNotice.upcoming(reminder("2026-12-27 15:00"), lastCheckup: checkup.finished, now: date("2026-12-27 15:00"), in: zone)
        #expect(notices.count == 3)
        for notice in notices {
            let content = notice.request.content
            #expect(content.title == String(localized: "Time for a checkup"))
            #expect(content.body == CheckupTexts.reminder(lastCheckup: checkup.finished, shownOn: date("2027-01-27 19:00")))
            #expect(content.subtitle.isEmpty && content.userInfo.isEmpty && content.attachments.isEmpty && content.badge == nil)
            #expect(content.threadIdentifier == "checkup-reminder")
        }
    }

    @Test func theRowTellsHowOftenAndWhen() {
        let us = Locale(identifier: "en_US"), russia = Locale(identifier: "ru_RU")
        func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }
        #expect(plain(CheckupTexts.value(CheckupReminder(on: true), locale: us)) == "\(String(localized: "Once a month")), 7:00 PM")
        #expect(CheckupTexts.value(CheckupReminder(on: true), locale: russia) == "\(String(localized: "Once a month")), 19:00")
        #expect(CheckupTexts.value(CheckupReminder(on: true, period: .quarter, hour: 0, minute: 5), locale: russia) == "\(String(localized: "Once in three months")), 00:05")
        var day = DateComponents(year: 2027, month: 1, day: 27, hour: 19, minute: 0)
        day.calendar = .current
        #expect(CheckupTexts.next(day.date!, locale: russia) == String(localized: "Next: \("27 января, 19:00")"))
    }

    @Test func theWordsAreInBothLanguages() throws {
        let russian = try #require(Bundle.main.path(forResource: "ru", ofType: "lproj").flatMap(Bundle.init(path:)))
        let texts = [
            "Reminders": "Напоминания", "Remind me about a checkup": "Напоминать об осмотре", "How often": "Как часто",
            "Once a week": "Раз в неделю", "Once a month": "Раз в месяц", "Once in three months": "Раз в три месяца", "Next: %@": "Следующее: %@",
            "Notifications are off in Settings": "Уведомления выключены в настройках", "Time for a checkup": "Пора сделать осмотр",
            "The last one was on %@": "Последний был %@", "Check your network and phone": "Проверьте сеть и телефон",
            "A notification on this phone. It opens the app; a checkup does not start by itself. After a checkup the time is counted anew. After three reminders in a row without a checkup they stop until you open the app.":
                "Уведомление на этом телефоне. Оно открывает приложение, сам осмотр не начинается. После осмотра срок отсчитывается заново. После трёх напоминаний подряд без осмотра они прекратятся, пока вы не откроете приложение.",
        ]
        for (key, text) in texts { #expect(russian.localizedString(forKey: key, value: "", table: nil) == text) }
        #expect(russian.localizedString(forKey: "Off", value: "", table: nil) == "Выкл.")
    }

    // MARK: The system's trigger

    @Test func theTriggerBringsNoTimeZone() throws {
        let notice = try #require(CheckupReminderNotice.upcoming(reminder("2026-12-27 15:00"), lastCheckup: nil, now: date("2026-12-27 15:00"), in: zone).first)
        let request = notice.request
        #expect(request.identifier == "checkup-reminder-1")
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(!trigger.repeats)
        // Either of them would pin the place the reminder was scheduled in.
        #expect(trigger.dateComponents.timeZone == nil)
        #expect(trigger.dateComponents.calendar == nil)
        #expect(trigger.dateComponents == notice.time(in: .current))
    }

    /// The system reads the request by the phone's own calendar, and the year there may be another.
    @Test(arguments: [(Calendar.Identifier.gregorian, 1, 2027), (.buddhist, 0, 2570), (.japanese, 236, 9)])
    func theTriggerIsWrittenInThePhonesCalendar(_ identifier: Calendar.Identifier, era: Int, year: Int) throws {
        let notice = try #require(CheckupReminderNotice.upcoming(reminder("2026-12-27 15:00"), lastCheckup: nil, now: date("2026-12-27 15:00"), in: zone).first)
        var phone = Calendar(identifier: identifier)
        phone.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let time = notice.time(in: phone)
        #expect(time.era == era)
        #expect(time.year == year)
        #expect([time.month, time.day, time.hour, time.minute] == [1, 27, 19, 0])
        // Read on a phone in another place, it is the same 19:00.
        #expect(phone.date(from: time) == CheckupReminder.calendar(in: phone.timeZone).date(from: notice.time))
    }
}

/// From the notification to the screen.
@MainActor
struct CheckupReminderTapTests {
    private func land(isRunning: Bool = false, hasCheckup: Bool = true, isAtRoot: Bool = true, isAtResult: Bool = false, isResultOnTop: Bool = false, isCovered: Bool = false) -> ReminderLanding {
        ReminderLanding(isRunning: isRunning, hasCheckup: hasCheckup, isAtRoot: isAtRoot, isAtResult: isAtResult, isResultOnTop: isResultOnTop, isCovered: isCovered)
    }

    private func presenter(_ tabs: TabOpener, isRunning: Bool = false) -> NewDeviceNotifier.Presenter {
        let presenter = NewDeviceNotifier.Presenter()
        presenter.isCheckupRunning = { isRunning }
        presenter.onReminder = { tabs.isAskedForCheckup = true }
        return presenter
    }

    @Test func aTapOpensTheLastResult() {
        #expect(land() == .result)
        #expect(land(isAtRoot: false) == .result)
        #expect(land(isAtRoot: false, isAtResult: true) == .stay)
    }

    @Test func withoutACheckupOrDuringOneItIsTheTabItself() {
        for (isRunning, hasCheckup) in [(true, true), (true, false), (false, false)] {
            #expect(land(isRunning: isRunning, hasCheckup: hasCheckup) == .stay)
            #expect(land(isRunning: isRunning, hasCheckup: hasCheckup, isAtRoot: false, isAtResult: hasCheckup) == .tab)
        }
    }

    @Test func anOpenWindowIsNotClosed() {
        #expect(land(isCovered: true) == .result)
        #expect(land(isAtRoot: false, isCovered: true) == .resultOnTop)
        #expect(land(isAtRoot: false, isAtResult: true, isCovered: true) == .stay)
        #expect(land(isRunning: true, isAtRoot: false, isCovered: true) == .tabLater)
    }

    /// The window stays open, and the next reminder is tapped too.
    @Test func theResultIsPutOnTopOnce() {
        #expect(land(isAtRoot: false, isResultOnTop: true, isCovered: true) == .stay)
        #expect(land(isRunning: true, isAtRoot: false, isResultOnTop: true, isCovered: true) == .tabLater)
        // Without the window it is left alone on the tab, as by any other tap.
        #expect(land(isAtRoot: false, isResultOnTop: true) == .result)
        // The tab tells by the path as a whole.
        var path = NavigationPath([CheckupRoute.history])
        path.append(CheckupRoute.result)
        let pathWithResult = path
        #expect(path == pathWithResult)
        path.removeLast()
        #expect(path != pathWithResult)
        path.append(CheckupRoute.checkup("1"))
        #expect(path != pathWithResult)
    }

    @Test func whoeverHasOpenedSomethingElseStaysThere() {
        let opened = NavigationPath([CheckupRoute.history])
        var further = opened
        further.append(CheckupRoute.checkup("1"))
        #expect(ReminderLanding.isStillWanted(from: opened, now: NavigationPath([CheckupRoute.history]), on: .assistant))
        #expect(!ReminderLanding.isStillWanted(from: opened, now: further, on: .assistant))
        #expect(!ReminderLanding.isStillWanted(from: opened, now: NavigationPath(), on: .assistant))
        #expect(!ReminderLanding.isStillWanted(from: opened, now: opened, on: .lan))
        #expect(!ReminderLanding.isStillWanted(from: opened, now: opened, on: nil))
    }

    /// At a cold start the tap comes before there is a window.
    @Test func aTapWaitsForTheScreenAndTheLock() {
        let tabs = TabOpener(), presenter = presenter(tabs)
        presenter.opened("checkup-reminder-2", action: UNNotificationDefaultActionIdentifier)
        #expect(!tabs.mayShowCheckup(isOnScreen: false, isLocked: false))
        #expect(!tabs.mayShowCheckup(isOnScreen: true, isLocked: true))
        #expect(tabs.wanted == nil)
        #expect(!tabs.takeCheckup())
        #expect(tabs.mayShowCheckup(isOnScreen: true, isLocked: false))
    }

    @Test func aLockedAppIsUnlockedFirst() async {
        struct Owner: Authenticating {
            var isOwner: Bool
            func isAvailable() -> Bool { true }
            func authenticate(reason: String) async -> Bool { isOwner }
            func methodName() -> String { "passcode" }
        }
        let suite = "reminder-lock-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        await AppLock(authenticator: Owner(isOwner: true), defaults: defaults).enable()
        let tabs = TabOpener()
        presenter(tabs).opened("checkup-reminder-1", action: UNNotificationDefaultActionIdentifier)
        let refused = AppLock(authenticator: Owner(isOwner: false), defaults: defaults)
        await refused.unlock()
        #expect(!tabs.mayShowCheckup(isOnScreen: true, isLocked: refused.isLocked))
        let lock = AppLock(authenticator: Owner(isOwner: true), defaults: defaults)
        #expect(!tabs.mayShowCheckup(isOnScreen: true, isLocked: lock.isLocked))
        await lock.unlock()
        #expect(tabs.mayShowCheckup(isOnScreen: true, isLocked: lock.isLocked))
    }

    @Test func aTapWorksOnce() {
        let tabs = TabOpener()
        presenter(tabs).opened("checkup-reminder-1", action: UNNotificationDefaultActionIdentifier)
        tabs.showCheckup()
        #expect(tabs.wanted == .assistant)
        #expect(!tabs.mayShowCheckup(isOnScreen: true, isLocked: false))
        #expect(tabs.takeCheckup())
        #expect(!tabs.takeCheckup())
    }

    @Test func aNewDeviceIsAnnouncedAsBefore() {
        for isRunning in [false, true] {
            let tabs = TabOpener(), presenter = presenter(tabs, isRunning: isRunning)
            #expect(presenter.options(for: "new-devices-1798380000") == [.banner, .list])
            presenter.opened("new-devices-1798380000", action: UNNotificationDefaultActionIdentifier)
            #expect(!tabs.isAskedForCheckup)
        }
    }

    @Test func duringACheckupNothingIsShown() {
        #expect(presenter(TabOpener()).options(for: "checkup-reminder-1") == [.banner, .list])
        #expect(presenter(TabOpener(), isRunning: true).options(for: "checkup-reminder-1") == [])
    }

    @Test func dismissingIsNotATap() {
        let tabs = TabOpener()
        presenter(tabs).opened("checkup-reminder-1", action: UNNotificationDismissActionIdentifier)
        #expect(!tabs.isAskedForCheckup)
    }

    /// What the last result alone looks like to the tab.
    @Test func thePathOfTheResultIsRecognised() {
        #expect(NavigationPath([CheckupRoute.result]) == NavigationPath([CheckupRoute.result]))
        #expect(NavigationPath([CheckupRoute.history]) != NavigationPath([CheckupRoute.result]))
    }
}
