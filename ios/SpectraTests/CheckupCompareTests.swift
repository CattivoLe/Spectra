import Foundation
import Testing
@testable import Spectra

struct CheckupCompareTests {
    private typealias Sample = CheckupSample

    private func compare(_ now: CheckupFacts, _ before: CheckupFacts..., hiddenBefore: Set<CheckupRule> = [], hiddenNow: Set<CheckupRule> = [],
                         seen: Bool = true) -> CheckupComparison {
        // `before` goes from the latest back.
        let old = before.enumerated().map { Sample.checkup($1, id: "old\($0)", at: 9_000 - $0 * 1_000, hidden: hiddenBefore) }
        let current = Sample.checkup(now, id: "now", at: 10_000, hidden: hiddenNow)
        return CheckupRules.compare(current, with: [current] + old) { _ in seen }
    }

    private func telnet(_ last: Int = 20) -> CheckupHost { Sample.host(last, risks: [.telnet: [23]]) }

    private func reached(_ inside: Int) -> CheckupHost {
        var host = Sample.host()
        host.inbound = [Sample.forward(inside, to: inside)]
        return host
    }

    @Test func fixedAndNew() {
        let result = compare(Sample.facts([Sample.host(20), telnet(21)]), Sample.facts([telnet(20), Sample.host(21)]))
        #expect(result.fixed.map(\.rule) == [.telnet])
        #expect(result.fixed.map(\.subject?.ip) == ["192.0.2.20"])
        #expect(result.new.map(\.rule) == [.telnet])
        #expect(result.new.map(\.subject?.ip) == ["192.0.2.21"])
        #expect(result.since == 9_100)
    }

    @Test func nothingChanged() {
        #expect(compare(Sample.facts([telnet()]), Sample.facts([telnet()])) == CheckupComparison(since: 9_100))
    }

    @Test func firstCheckupOfTheNetwork() {
        var elsewhere = Sample.facts([telnet()])
        elsewhere.network = CheckupNetwork(ssid: "Example Office")
        let result = compare(Sample.facts(), elsewhere)
        #expect(result == CheckupComparison())
    }

    @Test func uncheckedBlockSaysNothing() {
        let unchecked = Sample.facts([telnet()], except: [.devices: .timedOut, .forwarding: .timedOut])
        #expect(compare(unchecked, Sample.facts([telnet()])).fixed == [])
        #expect(compare(Sample.facts([telnet()]), unchecked).new == [])
    }

    @Test func interruptedCheckupInBetweenIsPassedOver() {
        let interrupted = Sample.facts(except: [.devices: .interrupted, .forwarding: .interrupted])
        let result = compare(Sample.facts([Sample.host()]), interrupted, Sample.facts([telnet()]))
        #expect(result.fixed.map(\.rule) == [.telnet])
        // The other blocks are compared with the later one.
        #expect(result.since == 9_100)
    }

    @Test func deviceThatLeftIsNotFixed() {
        let result = compare(Sample.facts(), Sample.facts([telnet()]), seen: false)
        #expect(result.fixed == [])
        #expect(result.gone.map(\.subject?.ip) == ["192.0.2.20"])
    }

    @Test func dangerousPortGaveWayToAnOrdinaryOne() {
        let better = compare(Sample.facts([reached(51413)]), Sample.facts([reached(22)]))
        #expect(better.fixed.map(\.rule) == [.internetDanger])
        #expect(better.new == [])
        let worse = compare(Sample.facts([reached(22)]), Sample.facts([reached(51413)]))
        #expect(worse.fixed == [])
        #expect(worse.new.map(\.rule) == [.internetDanger])
    }

    /// Folders open to guests hide the question about their password: it was not answered, only not asked.
    @Test func foldersOpenedToGuests() {
        let asked = Sample.facts([Sample.host(risks: [.smb: [445]])]), open = Sample.facts([Sample.host(risks: [.guestShares: [445]])])
        let worse = compare(open, asked)
        #expect(worse.fixed == [])
        #expect(worse.new.map(\.rule) == [.guestShares])
        let better = compare(asked, open)
        #expect(better.fixed.map(\.rule) == [.guestShares])
        #expect(better.new == [])
        // Another service of the same device is its own matter.
        let mqtt = Sample.facts([Sample.host(risks: [.mqtt: [1883]])])
        #expect(compare(open, mqtt).fixed.map(\.rule) == [.dataServices])
        #expect(compare(mqtt, open).new.map(\.rule) == [.dataServices])
    }

    @Test func hiddenOnesTakeNoPart() {
        #expect(compare(Sample.facts([telnet()]), Sample.facts(), hiddenNow: [.telnet]).new == [])
        #expect(compare(Sample.facts([Sample.host()]), Sample.facts([telnet()]), hiddenBefore: [.telnet]).fixed == [])
        // Shown again is not news.
        #expect(compare(Sample.facts([telnet()]), Sample.facts([telnet()]), hiddenBefore: [.telnet]).new == [])
    }

    @Test func tagsAndTheFirstLookAreNotCompared() {
        var tagged = Sample.facts()
        tagged.tags = [CheckupTag(kind: "tile", name: "Tile", level: .watch, separated: nil, minutes: 1)]
        #expect(compare(tagged, Sample.facts()) == CheckupComparison(since: 9_100))
        let first = Sample.checkup(Sample.facts(), known: Sample.known(baseline: nil), id: "old", at: 9_000)
        #expect(first.actions.contains { $0.knownRule == .reviewDevices })
        #expect(CheckupRules.compare(Sample.checkup(Sample.facts()), with: [first]) { _ in true }.fixed == [])
    }

    @Test func phoneIsComparedOnAnyNetwork() {
        var before = Sample.facts(), now = Sample.facts()
        before.network = CheckupNetwork(ssid: "Example Cafe")
        before.hasScreenLock = false
        now.hasScreenLock = true
        let result = compare(now, before)
        #expect(result.fixed.map(\.rule) == [.screenLockOff])
        #expect(result.since == nil)
    }

    @Test func linesGoInTheOrderOfTheTable() {
        let good = Sample.facts([Sample.host()])
        var bad = Sample.facts([Sample.host(risks: [.ftp: [21], .telnet: [23], .guestShares: [445]])])
        bad.security = .open
        bad.intercepted = true
        bad.substitutesOutside = true
        bad.hasScreenLock = false
        let new = compare(bad, good).new.map(\.rule), fixed = compare(good, bad).fixed.map(\.rule)
        #expect(new.count == 7)
        #expect(new == new.sorted { $0.order < $1.order })
        #expect(fixed == new)
        let gone = compare(Sample.facts(), bad, seen: false).gone.map(\.rule)
        #expect(gone.count == 3)
        #expect(gone == new.filter(gone.contains))
    }

    @Test func ruleTheOldTableDidNotHaveIsNotNew() {
        var old = Sample.checkup(Sample.facts(), id: "old", at: 9_000)
        old.rules = 0
        let current = Sample.checkup(Sample.facts([telnet()]))
        #expect(CheckupRules.compare(current, with: [old]) { _ in true }.new == [])
    }

    @Test func firstCheckupOfANetworkHasNothingToShow() {
        let change = CheckupChange(rule: .ftp)
        #expect(!CheckupComparison().isWorthShowing)
        #expect(CheckupComparison(since: 9_100).isWorthShowing)
        // The phone is compared on any network.
        #expect(CheckupComparison(fixed: [change]).isWorthShowing)
        #expect(CheckupComparison(new: [change]).isWorthShowing)
        #expect(CheckupComparison(gone: [change]).isWorthShowing)
        #expect(CheckupComparison(since: 9_100).hasNoChanges)
        #expect(!CheckupComparison(since: 9_100, gone: [change]).hasNoChanges)
    }

    // MARK: Recognising

    @Test func networkByNameByRouterAndNeverBySubnet() {
        let home = Sample.home
        #expect(home.isSame(as: CheckupNetwork(ssid: "Example Home")))
        #expect(home.isSame(as: CheckupNetwork(gateway: "AA:BB:CC:00:00:01")))
        // Both names are known: the router does not matter.
        #expect(!home.isSame(as: CheckupNetwork(ssid: "Example Guest", gateway: "AA:BB:CC:00:00:01")))
        #expect(!home.isSame(as: CheckupNetwork(gateway: "AA:BB:CC:00:00:02")))
        #expect(!home.isSame(as: CheckupNetwork(subnet: "192.0.2.0/24")))
        #expect(!CheckupNetwork(subnet: "192.0.2.0/24").isSame(as: CheckupNetwork(subnet: "192.0.2.0/24")))
        #expect(!CheckupNetwork(subnet: "192.0.2.0/24").isRecognisable)
        #expect(CheckupNetwork(gateway: "AA:BB:CC:00:00:01").isRecognisable)
    }

    @Test func deviceByHardwareAddressOrNameAndByIPOnlyWithoutThem() {
        let camera = ["mac:AA:BB:CC:00:00:02", "name:camera", "ip:192.0.2.20"]
        #expect(CheckupRules.isSameDevice(camera, ["mac:AA:BB:CC:00:00:02", "ip:192.0.2.99"]))
        #expect(CheckupRules.isSameDevice(camera, ["name:camera", "ip:192.0.2.99"]))
        #expect(CheckupRules.isSameDevice(camera, ["ip:192.0.2.20"]))
        #expect(!CheckupRules.isSameDevice(camera, ["mac:AA:BB:CC:00:00:03", "ip:192.0.2.20"]))
        #expect(!CheckupRules.isSameDevice(camera, ["ip:192.0.2.21"]))
        // Someone else had this address: the better match wins.
        #expect(CheckupRules.index(of: camera, in: [["ip:192.0.2.20"], ["name:camera", "ip:192.0.2.7"]]) == 1)
    }
}
