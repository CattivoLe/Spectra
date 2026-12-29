import Foundation
import Testing
@testable import Spectra

/// "Problems: 5 before, 2 left": what counts as put right and what does not. The same cases as CheckupProgressTest.kt.
struct CheckupProgressTests {
    private static let camera = ["mac:AA:BB:CC:00:00:02", "ip:192.0.2.20"]
    private static let nas = ["mac:AA:BB:CC:00:00:03", "ip:192.0.2.30"]
    private let camera = CheckupProgressTests.camera, nas = CheckupProgressTests.nas

    private func action(_ rule: CheckupRule, _ devices: [String]..., weight: CheckupWeight? = nil, hidden: Bool = false) -> CheckupAction {
        let weight = (weight ?? rule.weight).rawValue
        return CheckupAction(rule: rule.rawValue, weight: weight, subjects: devices.map { CheckupSubject(prints: $0, weight: weight) },
                             hidden: hidden ? true : nil)
    }

    private func checkup(_ at: Int, _ actions: CheckupAction..., missed: Set<CheckupBlock> = [], away: [[String]] = [],
                         network: CheckupNetwork? = CheckupSample.home, fixed: [CheckupFix]? = nil) -> Checkup {
        Checkup(id: "\(at)", startedAt: at, finishedAt: at + 1, rules: 1, place: "own", network: network,
                blocks: Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.map {
                    ($0.rawValue, missed.contains($0) ? CheckupBlockState.unchecked(.timedOut) : .done)
                }), actions: actions, unseen: away, fixed: fixed)
    }

    /// The last one is the current one. Fixed, left, unknown.
    private func progress(_ checkups: Checkup...) -> CheckupProgress {
        CheckupProgress(checkups.last!, among: checkups.reversed()) { checkup, prints in checkup.unseen?.contains(prints) != true }
    }

    private func counts(_ progress: CheckupProgress) -> [Int] { [progress.fixed, progress.left, progress.unknown] }

    @Test func fiveBeforeTwoLeft() {
        let result = progress(
            checkup(1, action(.telnet, camera), action(.guestShares, nas), action(.wifiOpen), action(.ftp, nas), action(.screenLockOff)),
            checkup(2, action(.telnet, camera), action(.ftp, nas), action(.screenLockOff)),
            checkup(3, action(.ftp, nas), action(.screenLockOff)))
        #expect(result.found == 5)
        #expect(counts(result) == [3, 2, 0])
        #expect(result.since == 2)
        #expect(result.isWorthShowing)
    }

    @Test func nothingFixedIsNoProgress() {
        #expect(!progress(checkup(1, action(.telnet, camera))).isWorthShowing)
        #expect(!progress(checkup(1, action(.telnet, camera)), checkup(2, action(.telnet, camera), action(.wifiOpen))).isWorthShowing)
        #expect(!progress(checkup(1), checkup(2)).isWorthShowing)
    }

    /// As many are left as the list on screen has.
    @Test func whatIsLeftIsTheList() {
        let now = checkup(2, action(.wifiOpen), action(.routerUpnp), action(.trackerFollows, ["kind:tile"]), action(.ftp, nas, hidden: true))
        let result = progress(checkup(1, action(.telnet, camera), action(.ftp, nas)), now)
        #expect(result.left == CheckupRules.fixes(now).count)
        #expect(counts(result) == [1, 2, 0])
    }

    @Test func awayIsNotFixed() {
        let first = checkup(1, action(.telnet, camera), action(.wifiOpen))
        #expect(counts(progress(first, checkup(2, away: [camera]))) == [1, 0, 1])
        // One of two is away: nobody knows about it.
        #expect(counts(progress(checkup(1, action(.telnet, camera, nas)), checkup(2, away: [camera]))) == [0, 0, 1])
        // It came back without the problem.
        #expect(counts(progress(first, checkup(2, away: [camera]), checkup(3))) == [2, 0, 0])
        // Once seen put right, it stays so however long it is away.
        #expect(counts(progress(first, checkup(2), checkup(3, away: [camera]))) == [2, 0, 0])
    }

    /// Two had it, one was turned off, the other was put right: the first may still have it.
    @Test func theOneThatIsAwayIsNotForgotten() {
        let both = checkup(1, action(.telnet, camera, nas)), one = checkup(2, action(.telnet, nas), away: [camera])
        #expect(counts(progress(both, one)) == [0, 1, 0])
        #expect(counts(progress(both, one, checkup(3, away: [camera]))) == [0, 0, 1])
        let fix = CheckupFix(rule: "telnet", weight: "now", subjects: [CheckupSubject(prints: nas, weight: "now")], at: 5)
        #expect(counts(progress(both, checkup(2, away: [camera], fixed: [fix]))) == [0, 0, 1])
        // Each was seen without it, on different days.
        #expect(counts(progress(both, checkup(2, away: [camera]), checkup(3, away: [nas]))) == [1, 0, 0])
    }

    @Test func uncheckedIsNotFixed() {
        let first = checkup(1, action(.telnet, camera), action(.wifiOpen))
        #expect(counts(progress(first, checkup(2, missed: [.devices]))) == [1, 0, 1])
        #expect(counts(progress(first, checkup(2, missed: [.devices]), checkup(3))) == [2, 0, 0])
    }

    @Test func hiddenAndMilderAreNotCounted() {
        let first = checkup(1, action(.telnet, camera), action(.ftp, nas), action(.wifiOpen))
        // The person hid one; the other became a tip since its device is trusted.
        let second = checkup(2, action(.telnet, camera, hidden: true), action(.ftp, nas, weight: .tip))
        #expect(counts(progress(first, second)) == [1, 0, 0])
        #expect(counts(progress(first, second, checkup(3))) == [1, 0, 0])
    }

    @Test func aTagThatIsNotHeardIsNotFixed() {
        #expect(counts(progress(checkup(1, action(.trackerFollows, ["kind:tile"])), checkup(2))) == [0, 0, 0])
    }

    @Test func worseIsNotFixed() {
        #expect(counts(progress(checkup(1, action(.internetOpen, camera)), checkup(2, action(.internetDanger, camera)))) == [0, 1, 0])
        #expect(counts(progress(checkup(1, action(.wifiWep)), checkup(2, action(.wifiOpen)))) == [0, 1, 0])
        #expect(counts(progress(checkup(1, action(.dataServices, nas)), checkup(2, action(.guestShares, nas)))) == [0, 1, 0])
        #expect(counts(progress(checkup(1, action(.portForwards)), checkup(2, action(.internetOpen, camera)))) == [0, 1, 0])
        // Milder: one is put right, another is left.
        #expect(counts(progress(checkup(1, action(.internetDanger, camera)), checkup(2, action(.internetOpen, camera)))) == [1, 1, 0])
    }

    @Test func whatCameBackIsLeftAndCountsOnce() {
        let result = progress(checkup(1, action(.telnet, camera), action(.wifiOpen)), checkup(2), checkup(3, action(.telnet, camera)))
        #expect(counts(result) == [1, 1, 0])
        #expect(result.since == 2)
    }

    @Test func putRightByAnotherLook() {
        let fix = CheckupFix(rule: "telnet", weight: "now", subjects: [CheckupSubject(prints: camera, weight: "now")], at: 5)
        let result = progress(checkup(1, action(.wifiOpen), fixed: [fix]))
        #expect(counts(result) == [1, 1, 0])
        // All of it is of this checkup: there is no day to count from.
        #expect(result.since == nil)
        // On one device of two: the rest is still there.
        #expect(counts(progress(checkup(1, action(.telnet, nas), fixed: [fix]))) == [0, 1, 0])
    }

    @Test func otherNetworksDoNotCount() {
        let office = CheckupNetwork(ssid: "Example Office")
        #expect(counts(progress(checkup(1, action(.telnet, camera), network: office), checkup(2))) == [0, 0, 0])
        #expect(counts(progress(checkup(1, action(.telnet, camera), network: nil), checkup(2, network: nil))) == [0, 0, 0])
    }

    @Test func words() {
        var progress = CheckupProgress()
        (progress.fixed, progress.left) = (3, 2)
        #expect(CheckupTexts.progress(progress) == "Problems: 5 before, 2 left")
        #expect(CheckupTexts.since(progress) == nil)
        progress.unknown = 1
        #expect(CheckupTexts.progress(progress) == "Problems: 6 before, 2 left, 1 not checked")
    }
}

@MainActor
struct CheckupStoreProgressTests {
    @Test func onlyOfTheLastCheckupOfAnOwnNetwork() {
        let store = CheckupStore(file: FileManager.default.temporaryDirectory.appending(path: "progress-\(UUID().uuidString).json"))
        func record(_ hosts: [CheckupHost], at time: Int, place: CheckupPlace = .own) -> Checkup {
            var facts = CheckupSample.facts(hosts)
            facts.place = place
            return store.record(facts, startedAt: Date(milliseconds: time), finishedAt: Date(milliseconds: time + 100))
        }
        let telnet = CheckupSample.host(30, risks: [.telnet: [23]])
        let first = record([telnet], at: 1_000)
        #expect(store.progress(of: first) == nil)
        // The device is off: nothing is put right yet.
        #expect(store.progress(of: record([], at: 2_000)) == nil)
        let last = record([CheckupSample.host(30)], at: 3_000)
        #expect(store.progress(of: last)?.fixed == 1)
        #expect(store.progress(of: first) == nil)
        #expect(store.progress(of: record([CheckupSample.host(30)], at: 4_000, place: .foreign)) == nil)
    }
}
