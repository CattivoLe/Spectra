import Foundation
import Testing
@testable import Spectra

/// Who gets Spectra Pro. The rule matters more than the screens: a buyer of the paid app who lost Pro, or a free
/// install that got it, would both be bugs no review catches.
struct ProRuleTests {
    /// `originalAppVersion` is a build number on iOS. Builds 1 and 2 were sold (1.0, 1.1); build 3 is the first free.
    @Test(arguments: [("1", true), ("2", true), (" 2 ", true), ("3", false), ("4", false), ("120", false)])
    func earlierBuildsWereBought(build: String, bought: Bool) {
        #expect(ProAccess.isEarlierPurchase(originalAppVersion: build) == bought)
    }

    /// The sandbox and TestFlight always say "1.0"; nonsense never counts either.
    @Test(arguments: ["1.0", "1.1.0", "", "abc", "0", "-1"])
    func notABuildNumberIsNotAPurchase(value: String) {
        #expect(!ProAccess.isEarlierPurchase(originalAppVersion: value))
    }

    @Test func theCutoffIsTheFirstFreeBuild() {
        #expect(ProAccess.firstFreemiumBuild == 3)
        #expect(ProAccess.isEarlierPurchase(originalAppVersion: "9", firstFreemiumBuild: 10))
        #expect(!ProAccess.isEarlierPurchase(originalAppVersion: "10", firstFreemiumBuild: 10))
    }

    /// The build being made must be at or past the cutoff, or every fresh install of it would get Pro free.
    @Test func thisBuildIsFreemium() throws {
        let build = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        #expect(try #require(Int(build)) >= ProAccess.firstFreemiumBuild)
        #expect(!ProAccess.isEarlierPurchase(originalAppVersion: build))
    }

    @Test func statusFollowsTheEvidence() {
        #expect(ProAccess.status(purchased: false, originalAppVersion: nil) == .free)
        #expect(ProAccess.status(purchased: false, originalAppVersion: "1.0") == .free)
        #expect(ProAccess.status(purchased: false, originalAppVersion: "3") == .free)
        #expect(ProAccess.status(purchased: false, originalAppVersion: "2") == .earlierPurchase)
        #expect(ProAccess.status(purchased: true, originalAppVersion: "3") == .purchased(familyShared: false))
        #expect(ProAccess.status(purchased: true, familyShared: true, originalAppVersion: nil) == .purchased(familyShared: true))
        #expect(ProAccess.status(purchased: false, originalAppVersion: "5", forcedPro: true) == .testing)
        #expect(ProStatus.free.isPro == false)
        #expect(ProStatus.earlierPurchase.isPro)
    }

    @Test func testOverridesStandInForTheOriginalBuild() {
        #expect(ProTestOverride.earlierBuyer.originalBuild.map { ProAccess.isEarlierPurchase(originalAppVersion: $0) } == true)
        #expect(ProTestOverride.newUser.originalBuild.map { ProAccess.isEarlierPurchase(originalAppVersion: $0) } == false)
        #expect(ProTestOverride.none.originalBuild == nil)
        #expect(ProTestOverride.pro.originalBuild == nil)
    }

    @MainActor
    @Test func anOverrideIsKeptAndApplied() {
        let suite = "pro-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let pro = ProAccess(defaults: defaults)
        // Debug builds, where these tests run, offer the override.
        #expect(pro.canOverride)
        pro.setTestOverride(.earlierBuyer)
        #expect(pro.status == .earlierPurchase)
        pro.setTestOverride(.pro)
        #expect(pro.status == .testing)
        #expect(ProAccess(defaults: defaults).testOverride == .pro)
        pro.setTestOverride(.newUser)
        #expect(!pro.isPro)
        pro.setTestOverride(.none)
        #expect(defaults.string(forKey: ProAccess.overrideKey) == nil)
    }

    /// Without Pro, History shows today and the six days before it.
    @Test func historyShowsAWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Moscow"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 22, hour: 15)))
        let cutoff = ProAccess.historyCutoff(now: now, calendar: calendar)
        #expect(cutoff == calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)))
        #expect(ProAccess.freeHistoryDays == 7)
        #expect(ProAccess.freeSiteLimit == 3)
    }

    /// Without Pro the list of checkups goes back as far as History; nothing is deleted, and the comparison sees it all.
    @Test func pastCheckupsShowTheSameWeek() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "past-checkups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "spectra-checkups.json")
        let store = CheckupStore(file: file)
        let calendar = Calendar.current, cutoff = ProAccess.historyCutoff()
        let old = cutoff.addingTimeInterval(-60), edge = cutoff, today = Date.now
        var facts = CheckupSample.facts([CheckupSample.host(trust: .unknown, risks: [.telnet: [23]])])
        store.record(facts, startedAt: old.addingTimeInterval(-60), finishedAt: old)
        facts.hosts = [CheckupSample.host(trust: .unknown)]
        for finished in [edge, today] { store.record(facts, startedAt: finished.addingTimeInterval(-30), finishedAt: finished) }

        let free = CheckupHistory(store.checkups, cutoff: cutoff)
        #expect(free.days.map(\.id) == [calendar.startOfDay(for: today), cutoff])
        #expect(free.older == 1)
        #expect(store.comparison(of: store.checkups[1])?.fixed.map(\.rule) == [.telnet])
        #expect(CheckupHistory(store.checkups, cutoff: nil).older == 0)
        await store.flush()
        #expect(CheckupStore(file: file).checkups.count == 3)
    }

    /// Without Pro there is no report, whatever the button did: the question is asked once more when the file is made.
    @MainActor
    @Test func reportNeedsPro() async {
        let edition = Edition(wifi: CurrentWiFi()), pro = edition.pro.testOverride
        defer { edition.pro.setTestOverride(pro) }
        let file = CheckupReportFile(folder: FileManager.default.temporaryDirectory.appending(path: "no-pro-\(UUID().uuidString)"))
        defer { file.delete() }
        let request = CheckupReportRequest(checkup: CheckupSample.checkup(CheckupSample.facts()))
        func make() async -> URL? {
            try? await request.make(showsNames: false, file: file, isAllowed: edition.allows(.checkupReport))
        }
        edition.pro.setTestOverride(.newUser)
        #expect(await make() == nil)
        #expect(!FileManager.default.fileExists(atPath: file.folder.path))
        edition.pro.setTestOverride(.pro)
        #expect(await make() != nil)
    }

    @Test func reportAndRemindersComeFirst() {
        #expect(Feature.listed(first: nil) == Feature.allCases)
        #expect(Feature.listed(first: nil).prefix(2) == [.checkupReport, .checkupReminders])
        // What the person came for is above them, and is not named twice.
        #expect(Feature.listed(first: .appLock).prefix(3) == [.appLock, .checkupReport, .checkupReminders])
        for feature in Feature.allCases {
            #expect(Feature.listed(first: feature).first == feature)
            #expect(Set(Feature.listed(first: feature)) == Set(Feature.allCases))
            #expect(Feature.listed(first: feature).count == Feature.allCases.count)
        }
    }

    @Test func everyFeatureHasAPlaceOnThePaywall() {
        #expect(Feature.allCases.count == 9)
        #expect(!Feature.allCases.map(\.rawValue).contains("whoTalks"))
        #expect(Set(Feature.allCases.map(\.systemImage)).count == Feature.allCases.count)
    }
}

/// Reminders and Pro. `ProAccess` starts as `free`, which until the App Store has answered means nothing.
@MainActor
struct ProReminderTests {
    private let phone = ReminderPhone()
    private let pro: ProAccess

    init() {
        let suite = "pro-reminders-\(UUID().uuidString)"
        pro = ProAccess(defaults: UserDefaults(suiteName: suite)!)
        phone.access = { [pro] in pro.isPro ? .open : pro.isKnown ? .locked : .unknown }
    }

    /// Pro was there, and the reminders were turned on.
    private func turnedOn() async {
        await pro.settle(owned: true, originalAppVersion: nil)
        await phone.turnOn()
        #expect(phone.center.pending.count == 3)
    }

    /// The next launch: nothing has been answered yet.
    private func launchAgain() async -> ProAccess {
        let pro = ProAccess(defaults: UserDefaults(suiteName: "pro-reminders-\(UUID().uuidString)")!)
        phone.access = { pro.isPro ? .open : pro.isKnown ? .locked : .unknown }
        await phone.open()
        return pro
    }

    @Test func whatIsKnownAboutPro() async {
        #expect(!pro.isKnown)
        // No purchase, and `AppTransaction` did not answer: the app may have been bought while it was paid.
        await pro.settle(owned: false, originalAppVersion: nil)
        #expect(!pro.isPro && !pro.isKnown)
        // The purchase is there, but could not be confirmed.
        await pro.settle(owned: nil, originalAppVersion: "3")
        #expect(!pro.isPro && !pro.isKnown)
        await pro.settle(owned: false, originalAppVersion: "3")
        #expect(!pro.isPro && pro.isKnown)
        await pro.settle(owned: true, originalAppVersion: nil)
        #expect(pro.isPro && pro.isKnown)
        // Known once, the first installation does not change.
        await pro.settle(owned: false, originalAppVersion: nil)
        #expect(!pro.isPro && pro.isKnown)
    }

    @Test func theEditionPassesItOn() async {
        let edition = Edition(wifi: CurrentWiFi()), override = edition.pro.testOverride
        defer { edition.pro.setTestOverride(override) }
        edition.pro.setTestOverride(.newUser)
        #expect(CheckupReminders.Access(edition) == .unknown)
        await edition.pro.settle(owned: false, originalAppVersion: nil)
        #expect(CheckupReminders.Access(edition) == .locked)
        edition.pro.setTestOverride(.pro)
        #expect(CheckupReminders.Access(edition) == .open)
    }

    @Test func withoutProThereIsNothingToTurnOn() async {
        await pro.settle(owned: false, originalAppVersion: "3")
        await phone.open()
        #expect(!phone.reminders.isAvailable)
        await phone.turnOn()
        #expect(phone.center.questions == 0)
        #expect(phone.center.pending.isEmpty)
    }

    @Test func whileTheStoreIsSilentNothingIsTakenOff() async {
        await turnedOn()
        let silent = await launchAgain()
        #expect(phone.reminders.isOn)
        #expect(phone.center.pending.count == 3)
        // A checkup moves them as usual.
        phone.now = phone.date("2027-01-10 12:00")
        await phone.finishCheckup()
        #expect(phone.center.times.first == "2027-02-10 19:00")
        // No purchase, and `AppTransaction` did not answer: still not a no.
        await silent.settle(owned: false, originalAppVersion: nil)
        phone.reminders.refresh()
        await phone.reminders.settled()
        #expect(phone.center.pending.count == 3)
    }

    @Test func whenProIsGoneTheyAreTakenOffAndTheSettingStays() async {
        await turnedOn()
        phone.now = phone.date("2027-01-27 19:01")
        _ = phone.center.deliver()
        let gone = await launchAgain()
        await gone.settle(owned: false, originalAppVersion: "3")
        phone.reminders.refresh()
        await phone.reminders.settled()
        #expect(phone.center.pending.isEmpty)
        #expect(phone.center.shown.isEmpty)
        #expect(!phone.reminders.isOn)
        #expect(CheckupReminder(record: phone.record).on)
        // The next launch without the App Store does not bring them back.
        _ = await launchAgain()
        #expect(!phone.reminders.isAvailable)
        #expect(phone.center.pending.isEmpty)
    }

    /// The answer about the first installation may take long, and Pro may be bought meanwhile.
    @Test func aLateAnswerDoesNotTakeAwayWhatWasBoughtMeanwhile() async {
        await pro.settle(owned: false) {
            #expect(!pro.isKnown)
            await turnedOn()
            return "3"
        }
        #expect(pro.status == .purchased(familyShared: false))
        phone.reminders.refresh()
        await phone.reminders.settled()
        #expect(phone.reminders.isOn)
        #expect(phone.center.pending.count == 3)
        #expect(phone.defaults.bool(forKey: CheckupReminders.openKey))
        // The answer was not lost either.
        await pro.settle(owned: false, originalAppVersion: nil)
        #expect(!pro.isPro && pro.isKnown)
    }

    /// Meanwhile a purchase has appeared that this phone cannot confirm: the late answer does not make a no of it.
    @Test func aLateAnswerDoesNotDecideWhatBecameUnclearMeanwhile() async {
        await turnedOn()
        let pro = await launchAgain()
        await pro.settle(owned: false) {
            await pro.settle(owned: nil, originalAppVersion: nil)
            return "3"
        }
        #expect(!pro.isPro && !pro.isKnown)
        phone.reminders.refresh()
        await phone.reminders.settled()
        #expect(phone.reminders.isOn)
        #expect(phone.center.pending.count == 3)
    }

    @Test func whenProReturnsTheyDoTooAndTheCountBeginsAnew() async {
        await turnedOn()
        await pro.settle(owned: false, originalAppVersion: "3")
        await phone.open()
        #expect(phone.center.pending.isEmpty)
        phone.now = phone.date("2027-02-05 12:00")
        await pro.settle(owned: true, originalAppVersion: nil)
        phone.reminders.refresh()
        await phone.reminders.settled()
        #expect(phone.reminders.isOn)
        #expect(phone.center.times.first == "2027-03-05 19:00")
        // By the rule of turning on: from the last checkup, while its first date is ahead.
        await pro.settle(owned: false, originalAppVersion: "3")
        await phone.open()
        phone.last = phone.date("2027-02-01 10:00")
        phone.now = phone.date("2027-02-10 12:00")
        await pro.settle(owned: true, originalAppVersion: nil)
        await phone.open()
        #expect(phone.center.times.first == "2027-03-01 19:00")
    }
}

private extension ProAccess {
    func settle(owned: Bool?, originalAppVersion: String?) async { await settle(owned: owned) { originalAppVersion } }
}
