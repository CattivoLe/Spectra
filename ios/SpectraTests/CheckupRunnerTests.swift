import Foundation
import Testing
@testable import Spectra

/// Time that moves only when everybody waits for it.
@MainActor
final class FakeTime {
    private(set) var now: Duration = .zero
    private var sleepers: [(until: Duration, wake: CheckedContinuation<Void, Never>)] = []

    var clock: CheckupClock {
        CheckupClock(now: { self.now }, sleep: { await self.sleep($0) }, date: { Date(timeIntervalSince1970: 1_000 + self.now / .seconds(1)) })
    }

    func sleep(_ time: Duration) async {
        let until = now + time
        await withCheckedContinuation { sleepers.append((until, $0)) }
    }

    /// Lets the work go as far as it can, then moves on to the next moment somebody waits for.
    func settle() async { for _ in 0..<200 { await Task.yield() } }

    func pass(until done: () -> Bool) async {
        for _ in 0..<2_000 {
            await settle()
            guard !done(), let next = sleepers.map(\.until).min() else { return }
            now = max(now, next)
            let due = sleepers.filter { $0.until <= now }
            sleepers.removeAll { $0.until <= now }
            due.forEach { $0.wake.resume() }
        }
    }
}

/// The app and the phone, made up.
@MainActor
private final class FakePhone {
    let time = FakeTime()
    let store = CheckupStore(file: FileManager.default.temporaryDirectory.appending(path: "checkup-run-\(UUID().uuidString).json"))
    /// What was asked for and when, in seconds.
    private(set) var log: [String] = []

    var link = CheckupLink(kind: .wifi, ssid: "Example Home", subnet: "192.0.2.0/24", security: .personal)
    var vpn = false
    var hasLock = true
    var tags = [CheckupTag(kind: "tile", name: "Tile", level: .watch, separated: nil, minutes: 0)]
    var radioTrouble: CheckupReason?
    var internet = true
    var certificates = (received: 4, intercepted: false)
    var dns = CheckupDNS(compared: 4)
    /// What is known after the first second, while the rest is still being compared.
    var dnsAtOnce: CheckupDNS?
    var scan = CheckupScan(hosts: [CheckupSample.host()], gateway: "AA:BB:CC:00:00:01", forwardings: [], number: 7)
    /// What the first scans come to; `scan` is for those after them.
    var firstScans: [CheckupScan] = []
    /// How long the phone takes to say which network it is on, in seconds.
    var linkTakes: Int?
    /// How long each takes, in seconds.
    var takes: [String: Int] = ["internet": 1, "certificates": 2, "dns": 3, "scan": 60]
    var location = CheckupAccess.allowed, localNetwork = CheckupAccess.allowed, bluetooth = CheckupAccess.allowed
    var isAwake = false

    private func work(_ name: String) async {
        log.append(name)
        if let seconds = takes[name] { await time.sleep(.seconds(seconds)) }
    }

    lazy var runner = CheckupRunner(store: store, checks: CheckupChecks(
        link: {
            if let seconds = self.linkTakes { await self.time.sleep(.seconds(seconds)) }
            return self.link
        },
        isVPNOn: { self.vpn },
        hasScreenLock: { self.hasLock },
        listen: { await self.work("listen") },
        listeningTrouble: { self.radioTrouble },
        tags: { self.tags },
        endListening: { self.log.append("endListening") },
        internet: { _ in await self.work("internet"); return self.internet },
        certificates: { _ in await self.work("certificates"); return self.certificates },
        dns: { _, found in
            if let first = self.dnsAtOnce { found(first) }
            await self.work("dns")
            found(self.dns)
        },
        scan: { _ in
            await self.work("scan")
            return self.firstScans.isEmpty ? self.scan : self.firstScans.removeFirst()
        },
        cancelScan: { self.log.append("cancelScan") },
        scanProgress: { (0, false) },
        keepAwake: { self.isAwake = $0 },
        location: { self.location }, askLocation: { self.log.append("askLocation"); self.location = .allowed },
        localNetwork: { self.localNetwork }, askLocalNetwork: { self.log.append("askLocalNetwork"); self.localNetwork = .allowed },
        bluetooth: { self.bluetooth }, askBluetooth: { self.log.append("askBluetooth"); self.bluetooth = .denied }
    ), clock: time.clock)

    var own: Self { store.answer(own: true, for: CheckupNetwork(ssid: "Example Home")); return self }
    var foreign: Self { store.answer(own: false, for: CheckupNetwork(ssid: "Example Home")); return self }

    /// Runs a whole checkup and says how long it took.
    func checkup() async throws -> (checkup: Checkup, seconds: Double) {
        let start = time.now
        runner.start(answer: nil)
        await time.pass { !runner.isRunning }
        #expect(!runner.isRunning)
        return (try #require(store.latest), (time.now - start) / .seconds(1))
    }

    /// Runs until `done`, leaving the checkup in the middle.
    func run(until done: () -> Bool) async {
        runner.start(answer: nil)
        await time.pass(until: done)
        #expect(runner.isRunning)
    }
}

@MainActor
struct CheckupRunnerTests {
    private func reasons(_ checkup: Checkup) -> [CheckupBlock: CheckupReason] {
        Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.compactMap { block in checkup.state(block)?.why.map { (block, $0) } })
    }

    private func ofNetwork(_ reason: CheckupReason) -> [CheckupBlock: CheckupReason] {
        Dictionary(uniqueKeysWithValues: CheckupBlock.ofNetwork.map { ($0, reason) })
    }

    @Test func wholeRunInOrder() async throws {
        let phone = FakePhone().own
        let (checkup, seconds) = try await phone.checkup()
        #expect(phone.log == ["listen", "internet", "certificates", "dns", "scan", "endListening"])
        #expect(checkup.checkedCount == 7)
        #expect(checkup.knownPlace == .own)
        #expect(checkup.network == CheckupSample.home)
        // 1, then the longer of 2 and 3, then 60; the radio was on all along.
        #expect(seconds == 64)
        #expect(checkup.finishedAt - checkup.startedAt == 64_000)
        #expect(!phone.isAwake)
        #expect(checkup.actions.compactMap(\.knownRule) == [.routerUpnp, .trackerNearby, .reviewDevices])
    }

    @Test func screenStaysOnOnlyDuringTheRun() async {
        let phone = FakePhone().own
        await phone.run { phone.log.contains("scan") }
        #expect(phone.isAwake)
        #expect(phone.runner.step == .devices)
        phone.runner.stop()
        #expect(!phone.isAwake)
    }

    // MARK: Whose network

    @Test func someoneElsesNetworkIsNeverScanned() async throws {
        let phone = FakePhone().foreign
        let (checkup, seconds) = try await phone.checkup()
        #expect(!phone.log.contains("scan"))
        #expect(reasons(checkup) == [.devices: .foreignNetwork, .forwarding: .foreignNetwork])
        #expect(checkup.knownPlace == .foreign)
        // Bluetooth is heard out.
        #expect((30...31).contains(seconds))
        #expect(CheckupRules.verdict(checkup) == .incomplete)
    }

    /// Whatever the last look says, nobody was to look for devices there.
    @Test func someoneElsesNetworkStaysThatWhenItCannotBeRecognised() async throws {
        let kept: [CheckupBlock: CheckupReason] = [.devices: .foreignNetwork, .forwarding: .foreignNetwork]
        let unknown = kept.merging([.wifi: .noAnswer, .connection: .noAnswer, .dns: .noAnswer]) { $1 }
        let phone = FakePhone().foreign
        await phone.run { phone.log.contains("dns") }
        let link = phone.link
        phone.link = CheckupLink(kind: .wifi, subnet: "192.0.2.0/24", trouble: .nameHidden)
        await phone.time.pass { !phone.runner.isRunning }
        #expect(reasons(try #require(phone.store.latest)) == unknown)

        phone.link = link
        await phone.run { phone.log.count { $0 == "dns" } == 2 }
        phone.linkTakes = 20
        await phone.time.pass { phone.runner.step == .bluetooth }
        phone.linkTakes = nil
        await phone.time.pass { !phone.runner.isRunning }
        #expect(reasons(try #require(phone.store.latest)) == kept)

        await phone.run { phone.log.count { $0 == "dns" } == 3 }
        phone.link.ssid = "Example Cafe"
        await phone.time.pass { !phone.runner.isRunning }
        #expect(reasons(try #require(phone.store.latest)) == ofNetwork(.networkChanged))
    }

    @Test func nothingRunsBeforeTheAnswer() async {
        let phone = FakePhone()
        #expect(await !phone.runner.startIfReady())
        await phone.runner.prepare()
        #expect(phone.runner.preparation == .question(CheckupNetwork(ssid: "Example Home", subnet: "192.0.2.0/24")))
        await phone.time.settle()
        #expect(phone.log == [])
        #expect(!phone.runner.isRunning)

        phone.runner.answer(own: false)
        await phone.time.pass { !phone.runner.isRunning && phone.store.latest != nil }
        #expect(phone.store.latest?.knownPlace == .foreign)
        #expect(!phone.log.contains("scan"))
        // Remembered: the next one starts at once.
        #expect(await phone.runner.startIfReady())
        await phone.time.pass { !phone.runner.isRunning }
        #expect(phone.store.checkups.count == 2)
        #expect(!phone.log.contains("scan"))
    }

    @Test func networkWithoutANameIsAskedAboutEveryTime() async {
        let phone = FakePhone()
        phone.link = CheckupLink(kind: .wifi, subnet: "192.0.2.0/24", trouble: .noPermission)
        phone.location = .denied
        phone.scan.gateway = nil
        for _ in 0..<2 {
            #expect(await !phone.runner.startIfReady())
            await phone.runner.prepare()
            phone.runner.answer(own: true)
            await phone.time.pass { !phone.runner.isRunning && phone.runner.preparation == nil }
            #expect(phone.store.latest?.isDone(.devices) == true)
            #expect(phone.store.latest?.state(.wifi)?.why == .noPermission)
        }
        #expect(phone.store.networks == [])
    }

    /// Seen by the button, and silent by the time the run looks.
    @Test func ownNetworkWhoseNameWentSilentIsNotSomeoneElses() async throws {
        let phone = FakePhone().own
        #expect(await phone.runner.startIfReady())
        phone.link = CheckupLink(kind: .wifi, subnet: "192.0.2.0/24", trouble: .nameHidden)
        await phone.time.pass { !phone.runner.isRunning }
        let checkup = try #require(phone.store.latest)
        #expect(checkup.knownPlace == .own)
        #expect(!phone.log.contains("scan"))
        #expect(reasons(checkup) == ofNetwork(.noAnswer))
    }

    /// It is back before the scan, so the devices go to the network they are of.
    @Test func nameThatCameBackBeforeTheScanCounts() async throws {
        let phone = FakePhone().own
        #expect(await phone.runner.startIfReady())
        var home = phone.link
        home.security = .open
        phone.link = CheckupLink(kind: .wifi, subnet: "192.0.2.0/24", trouble: .nameHidden)
        await phone.time.pass { phone.log.contains("dns") }
        #expect(phone.runner.facts.blocks[.wifi]?.why == .nameHidden)
        phone.link = home
        await phone.time.pass { !phone.runner.isRunning }
        let checkup = try #require(phone.store.latest)
        // The protection is known by then too.
        #expect(checkup.checkedCount == 7)
        #expect(checkup.actions.contains { $0.knownRule == .wifiOpen })
        #expect(checkup.network == CheckupSample.home)
        #expect(phone.store.networks.count == 1)
        #expect(phone.store.networks.first?.devices.count == 1)
    }

    @Test func answerAboutAnotherNetworkDoesNotCount() async throws {
        let phone = FakePhone()
        let old = phone.link
        phone.link.ssid = "Example Cafe"
        phone.runner.start(answer: (true, old))
        await phone.time.pass { !phone.runner.isRunning }
        #expect(phone.store.latest?.knownPlace == .foreign)
        #expect(!phone.log.contains("scan"))
    }

    // MARK: Preparation

    @Test func accessIsAskedForInOrder() async {
        let phone = FakePhone()
        (phone.location, phone.localNetwork, phone.bluetooth) = (.notAsked, .notAsked, .notAsked)
        #expect(await !phone.runner.startIfReady())
        await phone.runner.prepare()
        #expect(phone.runner.preparation == .access)
        #expect(phone.log == [])
        phone.runner.proceed()
        await phone.time.settle()
        #expect(phone.log == ["askLocation"])
        phone.runner.answer(own: true)
        await phone.time.settle()
        #expect(phone.log.prefix(3) == ["askLocation", "askLocalNetwork", "askBluetooth"])
        #expect(phone.runner.isRunning)
        #expect(phone.runner.preparation == nil)
        phone.runner.stop()
    }

    /// Location is allowed, but the name is turned off in the app: "Continue" turns it on.
    @Test func nameTurnedOffIsShownBeforeTheCheckup() async {
        let phone = FakePhone().own
        phone.location = .nameOff
        #expect(await !phone.runner.startIfReady())
        await phone.runner.prepare()
        #expect(phone.runner.preparation == .access)
        #expect(phone.runner.access.location == .nameOff)
        phone.runner.proceed()
        await phone.time.settle()
        #expect(phone.log.first == "askLocation")
        phone.runner.stop()
    }

    @Test func localNetworkIsNotAskedForOnSomeoneElsesNetwork() async {
        let phone = FakePhone()
        (phone.location, phone.localNetwork) = (.notAsked, .notAsked)
        await phone.runner.prepare()
        phone.runner.proceed()
        await phone.time.settle()
        phone.runner.answer(own: false)
        await phone.time.pass { !phone.runner.isRunning && phone.store.latest != nil }
        #expect(!phone.log.contains("askLocalNetwork"))
        #expect(!phone.log.contains("scan"))
    }

    @Test func backLeavesWithoutACheckup() async {
        let phone = FakePhone()
        phone.location = .notAsked
        await phone.runner.prepare()
        phone.runner.proceed()
        phone.runner.leavePreparation()
        await phone.time.settle()
        #expect(!phone.runner.isRunning)
        #expect(phone.runner.preparation == nil)
        #expect(phone.store.latest == nil)
    }

    /// Opened from the scene with nothing left to ask: still, only the button begins.
    @Test func openingThePreparationStartsNothing() async {
        let phone = FakePhone().own
        await phone.runner.prepare()
        await phone.time.settle()
        #expect(phone.runner.preparation == .access)
        #expect(!phone.runner.isRunning)
        #expect(phone.log == [])
        phone.runner.proceed()
        await phone.time.settle()
        #expect(phone.runner.isRunning)
        phone.runner.stop()
    }

    @Test func screenClosedAtOnceLeavesNoQuestion() async {
        let phone = FakePhone()
        let opening = Task { await phone.runner.prepare() }
        opening.cancel()
        await opening.value
        #expect(phone.runner.preparation == nil)
        phone.link.ssid = "Example Cafe"
        await phone.runner.prepare()
        #expect(phone.runner.preparation == .question(CheckupNetwork(ssid: "Example Cafe", subnet: "192.0.2.0/24")))
    }

    @Test func leavingTheAppHoldsThePreparation() async {
        let phone = FakePhone().own
        phone.location = .notAsked
        await phone.runner.prepare()
        phone.runner.proceed()
        phone.runner.interrupt()
        await phone.time.settle()
        #expect(!phone.runner.isRunning)
        #expect(phone.runner.preparation == .access)
        #expect(phone.store.latest == nil)
        phone.runner.proceed()
        await phone.time.settle()
        #expect(phone.runner.isRunning)
        phone.runner.stop()
    }

    /// Allowed in Settings while the question is on the screen: the network gets its name, and one that is known needs no question.
    @Test func settingsMayNameTheNetworkInQuestion() async {
        let phone = FakePhone().own
        phone.link.ssid = nil
        phone.location = .denied
        phone.localNetwork = .denied
        await phone.runner.prepare()
        #expect(phone.runner.preparation == .question(CheckupNetwork(subnet: "192.0.2.0/24")))
        phone.location = .allowed
        phone.link.ssid = "Example Cafe"
        await phone.runner.recheckAccess()
        #expect(phone.runner.preparation == .question(CheckupNetwork(ssid: "Example Cafe", subnet: "192.0.2.0/24")))
        #expect(phone.runner.access.localNetwork == .allowed)
        phone.link.ssid = "Example Home"
        await phone.runner.recheckAccess()
        #expect(phone.runner.preparation == .access)
        #expect(!phone.runner.isRunning)
        // The system's own question is on the screen: nothing changes under it.
        phone.runner.proceed()
        await phone.runner.recheckAccess()
        #expect(phone.runner.preparation == .asking)
        phone.runner.leavePreparation()
        await phone.runner.recheckAccess()
        #expect(phone.runner.preparation == nil)
    }

    @Test func namelessNetworkSaysWhy() {
        let refused = CheckupTexts.nameless(.denied)
        #expect(refused.contains("precise location"))
        #expect(CheckupTexts.nameless(.notAsked) == refused)
        #expect(CheckupTexts.nameless(.nameOff).contains("turned off in the app"))
        #expect(CheckupTexts.nameless(.allowed) == "The system did not name this network, so Spectra will ask again next time.")
    }

    @Test func refusedAccessDoesNotEndTheRun() async throws {
        let phone = FakePhone().own
        phone.link.security = nil
        phone.link.trouble = .noPermission
        phone.radioTrouble = .noPermission
        phone.scan = CheckupScan(trouble: .noPermission)
        let (checkup, _) = try await phone.checkup()
        #expect(reasons(checkup) == [.wifi: .noPermission, .devices: .noPermission, .forwarding: .noPermission, .trackers: .noPermission])
    }

    // MARK: Limits

    @Test func slowChecksAreCutOff() async throws {
        let phone = FakePhone().own
        phone.takes = ["internet": 7, "certificates": 60, "dns": 60, "scan": 500]
        let (checkup, seconds) = try await phone.checkup()
        #expect(reasons(checkup) == [.connection: .timedOut, .dns: .timedOut, .devices: .timedOut, .forwarding: .timedOut])
        #expect(phone.log.contains("cancelScan"))
        // 7, 15 and 150.
        #expect(seconds == 172)
    }

    @Test func whatDNSHasComparedByTheLimitCounts() async throws {
        let phone = FakePhone().own
        phone.dnsAtOnce = CheckupDNS(compared: 1, substitutesOutside: true)
        phone.takes["dns"] = 60
        let (checkup, _) = try await phone.checkup()
        #expect(reasons(checkup) == [:])
        #expect(checkup.actions.contains { $0.knownRule == .dnsSubstituted })
    }

    @Test func wholeRunIsNeverLongerThanThreeMinutes() async throws {
        let phone = FakePhone().own
        phone.takes = ["internet": 7, "certificates": 60, "dns": 60, "scan": 500, "listen": 170]
        let (checkup, seconds) = try await phone.checkup()
        #expect(seconds <= 180.5)
        #expect(checkup.state(.trackers)?.why == .timedOut)
        // The last look at the network still had its time.
        #expect(checkup.isDone(.wifi))
    }

    @Test func noInternetLeavesTheRestToRun() async throws {
        for (answers, takes) in [(false, 1), (true, 20)] {
            let phone = FakePhone().own
            phone.internet = answers
            phone.vpn = true
            phone.takes["internet"] = takes
            let (checkup, _) = try await phone.checkup()
            #expect(reasons(checkup) == [.connection: .noInternet, .dns: .noInternet])
            #expect(!phone.log.contains("dns"))
            #expect(!phone.log.contains("certificates"))
        }
    }

    // MARK: Reasons

    @Test func whyABlockWasNotChecked() async throws {
        func run(_ change: (FakePhone) -> Void) async throws -> [CheckupBlock: CheckupReason] {
            let phone = FakePhone().own
            change(phone)
            return reasons(try await phone.checkup().checkup)
        }
        #expect(try await run { $0.vpn = true } == [.dns: .vpn])
        #expect(try await run { $0.certificates = (1, false) } == [.connection: .noAnswer])
        #expect(try await run { $0.dns = CheckupDNS(compared: 0, inventsNames: true) } == [.dns: .noAnswer])
        #expect(try await run { $0.scan.forwardings = nil } == [.forwarding: .routerSilent])
        #expect(try await run { $0.scan = CheckupScan(trouble: .ipv6Only) } == [.devices: .ipv6Only, .forwarding: .ipv6Only])
        #expect(try await run { $0.radioTrouble = .bluetoothOff } == [.trackers: .bluetoothOff])
        #expect(try await run { $0.link.security = .unknown } == [.wifi: .nameHidden])
    }

    @Test func withoutWiFiOnlyBluetoothAndThePhone() async throws {
        for (kind, reason) in [(CheckupLink.Kind.none, CheckupReason.noWifi), (.mobile, .mobileOnly)] {
            let phone = FakePhone()
            phone.link = CheckupLink(kind: kind)
            #expect(await phone.runner.startIfReady())
            await phone.time.pass { !phone.runner.isRunning }
            let checkup = try #require(phone.store.latest)
            #expect(reasons(checkup) == [.wifi: reason, .devices: reason, .forwarding: reason, .connection: reason, .dns: reason])
            #expect(checkup.knownPlace == CheckupPlace.none)
            #expect(checkup.network == nil)
            #expect(phone.log == ["listen", "endListening"])
        }
    }

    @Test func silenceAtTheStartIsNotMissingWiFi() async throws {
        let phone = FakePhone().own
        phone.linkTakes = 20
        phone.runner.start(answer: nil)
        await phone.time.pass { !phone.runner.isRunning }
        let checkup = try #require(phone.store.latest)
        #expect(reasons(checkup) == ofNetwork(.noAnswer))
        #expect(checkup.knownPlace == CheckupPlace.none)
        #expect(checkup.network == nil)
        #expect(phone.log == ["listen", "endListening"])
    }

    @Test func cableIsNotATrouble() async throws {
        let phone = FakePhone()
        phone.link = CheckupLink(kind: .wired, subnet: "192.0.2.0/24")
        phone.runner.start(answer: (true, phone.link))
        await phone.time.pass { !phone.runner.isRunning }
        let checkup = try #require(phone.store.latest)
        #expect(reasons(checkup) == [.wifi: .wired])
        #expect(CheckupRules.verdict(checkup) == .clear)
    }

    /// The scanner looks at Wi‑Fi alone and says there is none.
    @Test func cableTheScannerDoesNotSeeIsNotMissingWiFi() async throws {
        for subnet in ["192.0.2.0/24", nil] {
            let phone = FakePhone()
            phone.link = CheckupLink(kind: .wired, subnet: subnet)
            phone.scan = CheckupScan(trouble: .noWifi)
            phone.runner.start(answer: (true, phone.link))
            await phone.time.pass { !phone.runner.isRunning }
            #expect(reasons(try #require(phone.store.latest)) == [.wifi: .wired, .devices: .noAnswer, .forwarding: .noAnswer])
        }
    }

    // MARK: Stopping

    @Test func stopKeepsWhatIsReady() async throws {
        let phone = FakePhone().own
        await phone.run { phone.log.contains("scan") }
        phone.runner.stop()
        #expect(!phone.runner.isRunning)
        let checkup = try #require(phone.store.checkups.first)
        #expect(reasons(checkup) == [.devices: .stopped, .forwarding: .stopped, .trackers: .stopped])
        #expect(checkup.actions.isEmpty)
        #expect(phone.log.suffix(2) == ["cancelScan", "endListening"])
        // The scan ends later and changes nothing.
        await phone.time.pass { false }
        #expect(phone.store.checkups == [checkup])
        #expect(phone.store.networks.first?.devices == [])
    }

    @Test func leavingTheAppInterrupts() async throws {
        let phone = FakePhone().own
        await phone.run { phone.log.contains("certificates") }
        phone.runner.interrupt()
        let checkup = try #require(phone.store.latest)
        #expect(reasons(checkup) == [.devices: .interrupted, .forwarding: .interrupted, .connection: .interrupted, .dns: .interrupted, .trackers: .interrupted])
        #expect(checkup.isDone(.wifi))
        // Another one can start.
        #expect(await phone.runner.startIfReady())
        await phone.time.pass { !phone.runner.isRunning }
        #expect(phone.store.latest?.checkedCount == 7)
    }

    // MARK: Bluetooth

    private let following = CheckupTag(kind: "tile", name: "Tile", level: .alert, separated: nil, minutes: 14)

    @Test func tagHeardLongEnoughOutlivesTheStop() async throws {
        for leaves in [false, true] {
            let phone = FakePhone().own
            phone.tags = [following]
            await phone.run { phone.time.now >= .seconds(35) }
            #expect(phone.log.last == "scan")
            if leaves { phone.runner.interrupt() } else { phone.runner.stop() }
            let checkup = try #require(phone.store.latest)
            let reason = leaves ? CheckupReason.interrupted : .stopped
            #expect(reasons(checkup) == [.devices: reason, .forwarding: reason])
            #expect(checkup.actions.compactMap(\.knownRule) == [.trackerFollows])
        }
    }

    @Test func tagsStayWhenBluetoothIsTurnedOffAfterwards() async throws {
        let phone = FakePhone().own
        phone.tags = [following]
        await phone.run { phone.time.now >= .seconds(35) }
        phone.radioTrouble = .bluetoothOff
        // Nothing is nearby for a radio that is off.
        phone.tags = []
        await phone.time.pass { !phone.runner.isRunning }
        let checkup = try #require(phone.store.latest)
        #expect(checkup.checkedCount == 7)
        #expect(checkup.actions.contains { $0.knownRule == .trackerFollows })
    }

    @Test func bluetoothTurnedOnLaterIsHeardOut() async throws {
        let phone = FakePhone().own
        phone.radioTrouble = .bluetoothOff
        await phone.run { phone.time.now >= .seconds(10) }
        phone.radioTrouble = nil
        await phone.time.pass { !phone.runner.isRunning }
        #expect(phone.store.latest?.checkedCount == 7)
    }

    /// 20 s before the break and what is missing after it.
    @Test func onlyTimeReallyHeardCounts() async throws {
        let phone = FakePhone().foreign
        await phone.run { phone.time.now >= .seconds(20) }
        phone.radioTrouble = .bluetoothOff
        phone.runner.stop()
        #expect(phone.store.latest?.state(.trackers)?.why == .bluetoothOff)

        phone.radioTrouble = nil
        let home = FakePhone().own
        await home.run { home.time.now >= .seconds(20) }
        home.radioTrouble = .bluetoothOff
        await home.time.pass { home.time.now >= .seconds(40) }
        home.radioTrouble = nil
        await home.time.pass { home.time.now >= .seconds(48) }
        #expect(!home.runner.facts.isDone(.trackers))
        await home.time.pass { home.time.now >= .seconds(52) }
        #expect(home.runner.facts.isDone(.trackers))
        home.runner.stop()
    }

    @Test func stopSaysWhatKeptBluetoothFromHearing() async throws {
        let phone = FakePhone().own
        phone.radioTrouble = .bluetoothOff
        await phone.run { phone.time.now >= .seconds(5) }
        phone.runner.stop()
        #expect(phone.store.latest?.state(.trackers)?.why == .bluetoothOff)
        #expect(phone.store.latest?.state(.devices)?.why == .stopped)
    }

    @Test func scanThatWasStoppedGivesNoDevices() async throws {
        let phone = FakePhone().own
        // The LAN tab's own Stop: the old list is still there.
        phone.scan = CheckupScan(hosts: [CheckupSample.host()], trouble: .stopped)
        let (checkup, _) = try await phone.checkup()
        #expect(reasons(checkup) == [.devices: .stopped, .forwarding: .stopped])
        #expect(phone.runner.facts.hosts.isEmpty)
    }

    // MARK: Change of network

    @Test func anotherNetworkVoidsWhatWasFound() async throws {
        let all: [CheckupBlock: CheckupReason] = Dictionary(uniqueKeysWithValues: CheckupBlock.ofNetwork.map { ($0, .networkChanged) })
        for moment in ["dns", "scan"] {
            let phone = FakePhone().own
            await phone.run { phone.log.contains(moment) }
            phone.link = CheckupLink(kind: .wifi, ssid: "Example Cafe", subnet: "198.51.100.0/24", security: .open)
            await phone.time.pass { !phone.runner.isRunning }
            #expect(phone.log.contains("scan") == (moment == "scan"))
            let checkup = try #require(phone.store.latest)
            #expect(reasons(checkup) == all)
            #expect(checkup.isDone(.trackers))
            #expect(phone.store.networks.first?.devices == [])
        }
    }

    @Test func nameThatWentSilentIsNotAnotherNetwork() async throws {
        let phone = FakePhone().own
        await phone.run { phone.log.contains("scan") }
        phone.link = CheckupLink(kind: .wifi, subnet: "192.0.2.0/24", trouble: .nameHidden)
        await phone.time.pass { !phone.runner.isRunning }
        #expect(phone.store.latest?.checkedCount == 7)
    }

    // MARK: Only a network that is surely one's own is scanned

    @Test func silenceBeforeTheScanIsNoConfirmation() async throws {
        let phone = FakePhone().own
        await phone.run { phone.log.contains("dns") }
        phone.linkTakes = 20
        await phone.time.pass { phone.runner.step == .bluetooth }
        phone.linkTakes = nil
        await phone.time.pass { !phone.runner.isRunning }
        #expect(!phone.log.contains("scan"))
        #expect(reasons(try #require(phone.store.latest)) == [.devices: .noAnswer, .forwarding: .noAnswer])
    }

    /// Started at home, and the phone has moved on, but does not say so in time.
    @Test func anotherNetworkIsNotScannedWhileThePhoneIsSilent() async throws {
        let phone = FakePhone().own
        await phone.run { phone.log.contains("dns") }
        phone.link = CheckupLink(kind: .wifi, ssid: "Example Cafe", subnet: "198.51.100.0/24", security: .open)
        phone.linkTakes = 20
        await phone.time.pass { !phone.runner.isRunning }
        #expect(!phone.log.contains("scan"))
        let checkup = try #require(phone.store.latest)
        #expect(reasons(checkup) == Dictionary(uniqueKeysWithValues: CheckupBlock.ofNetwork.map { ($0, .noAnswer) }))
        #expect(phone.store.networks.first?.devices == [])
    }

    @Test func silenceAtTheEndVoidsWhatWasFound() async throws {
        let phone = FakePhone().own
        await phone.run { phone.log.contains("scan") }
        phone.linkTakes = 20
        await phone.time.pass { !phone.runner.isRunning }
        let checkup = try #require(phone.store.latest)
        #expect(reasons(checkup) == Dictionary(uniqueKeysWithValues: CheckupBlock.ofNetwork.map { ($0, .noAnswer) }))
        #expect(checkup.isDone(.trackers))
        #expect(phone.store.networks.first?.devices == [])
        #expect(phone.store.networks.first?.baselineAt == nil)
    }

    @Test func nameThatWentSilentBeforeTheScanLeavesTheNetworkUnscanned() async throws {
        let phone = FakePhone().own
        await phone.run { phone.log.contains("dns") }
        phone.link = CheckupLink(kind: .wifi, subnet: "192.0.2.0/24", trouble: .nameHidden)
        await phone.time.pass { !phone.runner.isRunning }
        #expect(!phone.log.contains("scan"))
        #expect(reasons(try #require(phone.store.latest)) == ofNetwork(.noAnswer))
        #expect(phone.store.latest?.knownPlace == .own)
    }

    /// "Mine" was said about a network without a name; the café has the same subnet, and its name comes later.
    @Test func answerAboutANamelessNetworkIsNotAboutTheCafe() async throws {
        let nameless = CheckupLink(kind: .wifi, subnet: "192.0.2.0/24", trouble: .nameHidden)
        let cafe = CheckupLink(kind: .wifi, ssid: "Example Cafe", subnet: "192.0.2.0/24", security: .open)
        let atOnce = FakePhone()
        atOnce.link = cafe
        atOnce.runner.start(answer: (true, nameless))
        await atOnce.time.pass { !atOnce.runner.isRunning }
        #expect(!atOnce.log.contains("scan"))
        #expect(atOnce.store.latest?.knownPlace == .own)
        #expect(reasons(try #require(atOnce.store.latest)) == ofNetwork(.noAnswer))

        let later = FakePhone()
        later.link = nameless
        later.runner.start(answer: (true, nameless))
        await later.time.pass { later.log.contains("dns") }
        later.link = cafe
        await later.time.pass { !later.runner.isRunning }
        #expect(!later.log.contains("scan"))
        #expect(later.store.latest?.state(.devices)?.why == .noAnswer)
    }

    // MARK: A scan that was running already

    @Test func scanOfTheNetworkBeforeIsDoneAnew() async throws {
        let phone = FakePhone().own
        phone.firstScans = [CheckupScan(hosts: [CheckupSample.host(99)], number: 6, subnet: "198.51.100.0/24")]
        phone.scan.subnet = "192.0.2.0/24"
        let (checkup, _) = try await phone.checkup()
        #expect(phone.log.count { $0 == "scan" } == 2)
        #expect(checkup.checkedCount == 7)
        #expect(phone.runner.facts.hosts.map(\.ip) == ["192.0.2.20"])
        #expect(phone.runner.keepsQuiet(aboutScan: 7))
        #expect(!phone.runner.keepsQuiet(aboutScan: 6))
    }

    /// The one it waited for ended in the café, so no other one may begin.
    @Test func scanIsNotDoneAnewOnAnotherNetwork() async throws {
        let phone = FakePhone().own
        phone.firstScans = [CheckupScan(hosts: [CheckupSample.host(99)], number: 6, ssid: "Example Office")]
        await phone.run { phone.log.contains("scan") }
        phone.link = CheckupLink(kind: .wifi, ssid: "Example Cafe", subnet: "198.51.100.0/24", security: .open)
        await phone.time.pass { !phone.runner.isRunning }
        #expect(phone.log.count { $0 == "scan" } == 1)
        #expect(phone.store.latest?.state(.devices)?.why == .networkChanged)
    }

    @Test func scanThatIsNeverOfThisNetworkGivesNoDevices() async throws {
        let phone = FakePhone().own
        phone.scan.subnet = "198.51.100.0/24"
        let (checkup, _) = try await phone.checkup()
        #expect(phone.log.count { $0 == "scan" } == 2)
        #expect(reasons(checkup) == [.devices: .noAnswer, .forwarding: .noAnswer])
    }

    /// Its own scan began in the café, though the phone is home again by the end.
    @Test func ownScanOfAnotherNetworkVoidsEverything() async throws {
        let ended = CheckupScan(trouble: .stopped, isOwn: true, networkAtStart: .other)
        let finished = CheckupScan(hosts: [CheckupSample.host(99)], number: 7, subnet: "198.51.100.0/24", isOwn: true)
        for scan in [ended, finished] {
            let phone = FakePhone().own
            phone.scan = scan
            let (checkup, _) = try await phone.checkup()
            #expect(phone.log.count { $0 == "scan" } == 1)
            #expect(reasons(checkup) == ofNetwork(.networkChanged))
            #expect(phone.store.networks.first?.devices == [])
        }
    }

    /// The name went silent while the person was answering about local network access.
    @Test func ownScanOfAnUnsureNetworkGivesNoDevices() async throws {
        let phone = FakePhone().own
        phone.scan = CheckupScan(trouble: .stopped, isOwn: true, networkAtStart: .unclear)
        let (checkup, _) = try await phone.checkup()
        #expect(phone.log.count { $0 == "scan" } == 1)
        #expect(reasons(checkup) == [.devices: .noAnswer, .forwarding: .noAnswer])
    }

    // MARK: Notifications

    // MARK: The result asked for from an old one

    @Test func aResultSeenToEndOpens() {
        let before: Set = ["2", "1"]
        #expect(AwaitedResult(after: before, isUnderway: true, isWatched: true, latest: "2") == .wait)
        #expect(AwaitedResult(after: before, isUnderway: false, isWatched: true, latest: "3") == .open)
        // One started from the card was not asked for from an old result.
        #expect(AwaitedResult(after: nil, isUnderway: false, isWatched: true, latest: "3") == .wait)
    }

    @Test func aResultThatCameWhileTheUserWasElsewhereDoesNotOpen() {
        #expect(AwaitedResult(after: ["2", "1"], isUnderway: false, isWatched: false, latest: "3") == .drop)
    }

    @Test func goingBackFromThePreparationEndsTheWait() {
        let before: Set = ["2", "1"]
        #expect(AwaitedResult(after: before, isUnderway: true, isWatched: false, latest: "2") == .wait)
        #expect(AwaitedResult(after: before, isUnderway: false, isWatched: true, latest: "2") == .drop)
        // The checkups were all deleted after that.
        #expect(AwaitedResult(after: before, isUnderway: false, isWatched: true, latest: nil) == .drop)
    }

    @Test func theNewResultOpensWhenTheNewestWasDeletedMeanwhile() {
        let before: Set = ["2", "1"]
        #expect(AwaitedResult(after: before, isUnderway: true, isWatched: true, latest: "1") == .wait)
        #expect(AwaitedResult(after: before, isUnderway: false, isWatched: true, latest: "3") == .open)
        // The one that is now on top is an old one, not what was asked for.
        #expect(AwaitedResult(after: before, isUnderway: false, isWatched: true, latest: "1") == .drop)
    }

    @Test func newDevicesOfItsOwnScanAreNotAnnounced() async throws {
        let phone = FakePhone().own
        #expect(!phone.runner.keepsQuiet(aboutScan: 7))
        await phone.run { phone.log.contains("scan") }
        #expect(phone.runner.keepsQuiet(aboutScan: 7))
        await phone.time.pass { !phone.runner.isRunning }
        #expect(phone.runner.keepsQuiet(aboutScan: 7))
        #expect(!phone.runner.keepsQuiet(aboutScan: 8))
    }

    @Test func scanOfThePersonIsAnnouncedDuringACheckupOfSomeoneElsesNetwork() async {
        let phone = FakePhone().foreign
        await phone.run { phone.log.contains("certificates") }
        #expect(!phone.runner.keepsQuiet(aboutScan: 7))
        phone.runner.stop()
    }
}
