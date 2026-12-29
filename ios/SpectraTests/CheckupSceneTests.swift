import Foundation
import Testing
@testable import Spectra

struct CheckupSceneTests {
    private typealias Layout = CheckupSceneLayout

    /// Router, internet, devices, tags.
    private func lines(_ checkup: Checkup?, running: Bool = false) -> [Layout.Line] { Layout(checkup, running: running).lines }

    private func checkup(_ actions: [CheckupAction] = [], unchecked: [CheckupBlock] = []) -> Checkup {
        let states = CheckupBlock.allCases.map { ($0.rawValue, unchecked.contains($0) ? CheckupBlockState.unchecked(.timedOut) : .done) }
        return Checkup(id: "1", startedAt: 1, finishedAt: 2, rules: 1, place: "own", blocks: Dictionary(uniqueKeysWithValues: states), actions: actions)
    }

    private func action(_ rule: CheckupRule, _ weight: CheckupWeight, hidden: Bool = false) -> CheckupAction {
        CheckupAction(rule: rule.rawValue, weight: weight.rawValue, subjects: [], hidden: hidden ? true : nil)
    }

    @Test func thingsStandAsOnAndroid() {
        #expect(Layout.things.map(\.art) == [.router, .globe, .laptop, .tag])
        #expect(Layout.things.flatMap(\.blocks) + [.phone] == [.wifi, .forwarding, .connection, .dns, .devices, .trackers, .phone])
    }

    @Test func beforeTheFirstCheckup() {
        #expect(lines(nil) == [.unchecked, .unchecked, .unchecked, .unchecked])
        #expect(!Layout(nil, running: false).phoneNeedsAttention)
    }

    @Test func everythingClean() {
        #expect(lines(checkup()) == [.clean, .clean, .clean, .clean])
        #expect(lines(checkup([action(.routerUpnp, .tip), action(.trackerNearby, .tip)])) == [.clean, .clean, .clean, .clean])
    }

    @Test func worstOfItsBlocks() {
        #expect(lines(checkup([action(.portForwards, .soon), action(.wifiOpen, .now)])) == [.now, .clean, .clean, .clean])
        #expect(lines(checkup([action(.dnsLocal, .soon)])) == [.clean, .soon, .clean, .clean])
        #expect(lines(checkup([action(.telnet, .now), action(.trackerLost, .soon)])) == [.clean, .clean, .now, .soon])
        // A trusted device's danger is lowered in the record, and the line follows the record.
        #expect(lines(checkup([action(.telnet, .soon)])) == [.clean, .clean, .soon, .clean])
    }

    @Test func oneUncheckedBlockIsEnough() {
        #expect(lines(checkup(unchecked: [.forwarding])) == [.unchecked, .clean, .clean, .clean])
        #expect(lines(checkup(unchecked: [.dns, .trackers])) == [.clean, .unchecked, .clean, .unchecked])
        // What was found outweighs what was not looked at.
        #expect(lines(checkup([action(.httpsIntercepted, .now)], unchecked: [.dns])) == [.clean, .now, .clean, .clean])
    }

    @Test func hiddenLeavesNoTrace() {
        #expect(lines(checkup([action(.telnet, .now, hidden: true)])) == [.clean, .clean, .clean, .clean])
        #expect(!Layout(checkup([action(.screenLockOff, .now, hidden: true)]), running: false).phoneNeedsAttention)
    }

    @Test func phoneHasLightOnly() {
        let layout = Layout(checkup([action(.screenLockOff, .now)]), running: false)
        #expect(layout.phoneNeedsAttention)
        #expect(layout.lines == [.clean, .clean, .clean, .clean])
    }

    @Test func duringTheRun() {
        #expect(lines(nil, running: true) == [.running, .running, .running, .running])
        var part = checkup()
        part.blocks = [:]
        for block in [CheckupBlock.wifi, .phone, .connection, .dns] { part.blocks[block.rawValue] = .done }
        part.blocks[CheckupBlock.trackers.rawValue] = .unchecked(.bluetoothOff)
        #expect(lines(part, running: true) == [.running, .clean, .running, .unchecked])
        part.actions = [action(.dnsSubstituted, .now)]
        #expect(lines(part, running: true) == [.running, .now, .running, .unchecked])
    }
}

/// The tab the app opens on.
@MainActor
struct FirstTabTests {
    private let defaults: UserDefaults
    private let support = FileManager.default.temporaryDirectory.appending(path: "first-tab-\(UUID().uuidString)")

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "first-tab-\(UUID().uuidString)"))
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }

    private func open(showsWiFi: Bool = false) -> RootView.Tab {
        RootView.Tab.greetNewInstall(defaults: defaults, support: support)
        return RootView.Tab.last(showsWiFi: showsWiFi, defaults: defaults)
    }

    @Test func newInstallOpensOnTheCheckup() throws {
        #expect(open(showsWiFi: true) == .checkup)
        // The app leaves its files; the next start keeps the tab.
        try Data("{}".utf8).write(to: support.appending(path: Edition.storage.history))
        #expect(open(showsWiFi: true) == .checkup)
        RootView.Tab.bluetooth.remember(in: defaults)
        #expect(open() == .bluetooth)
    }

    @Test func updateWithoutASavedTabOpensAsBefore() throws {
        try Data("[]".utf8).write(to: support.appending(path: Edition.storage.history))
        #expect(open(showsWiFi: true) == .networks)
        #expect(open(showsWiFi: false) == .lan)
    }

    @Test func otherTracesOfAnEarlierVersion() throws {
        try FileManager.default.createDirectory(at: support.appending(path: Edition.storage.assistant), withIntermediateDirectories: true)
        #expect(open() == .lan)
        try FileManager.default.removeItem(at: support.appending(path: Edition.storage.assistant))
        defaults.set(Data("{}".utf8), forKey: KnownHosts.storageKey)
        #expect(open() == .lan)
    }

    /// Up to 2.3.0 the checkup's tab was the Assistant and stood last. Phones have it saved under that name.
    @Test func tabSavedAsTheAssistantOpensTheCheckup() {
        defaults.set("assistant", forKey: "lastTab")
        #expect(open(showsWiFi: true) == .checkup)
        #expect(open(showsWiFi: false) == .checkup)
        RootView.Tab.checkup.remember(in: defaults)
        #expect(defaults.string(forKey: "lastTab") == "assistant")
    }

    @Test func savedTabStays() {
        RootView.Tab.internet.remember(in: defaults)
        #expect(open(showsWiFi: true) == .internet)
    }
}
