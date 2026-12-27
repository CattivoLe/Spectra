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

    @Test func everyFeatureHasAPlaceOnThePaywall() {
        #expect(Feature.allCases.count == 8)
        #expect(!Feature.allCases.map(\.rawValue).contains("whoTalks"))
        #expect(Set(Feature.allCases.map(\.systemImage)).count == Feature.allCases.count)
    }
}
