import Foundation
import Testing
@testable import Spectra

/// Another look at one finding: what it settles and what it leaves alone. The same cases as CheckupRecheckTest.kt.
struct CheckupRecheckTests {
    private typealias Sample = CheckupSample

    private func host(_ last: Int, _ risks: [RiskCode: [Int]], trust: DeviceTrust = .unknown) -> CheckupHost {
        CheckupSample.host(last, trust: trust, risks: risks)
    }

    private func known(_ hosts: [CheckupHost]) -> CheckupKnownNetwork {
        CheckupSample.known(devices: hosts.map { CheckupKnownDevice(prints: $0.prints, firstSeen: 1, lastSeen: 1) })
    }

    private func look(at hosts: [CheckupHost]) -> CheckupRecheck.Look {
        CheckupRecheck.Look(facts: CheckupFacts(network: Sample.home, blocks: [.devices: .done], hosts: hosts),
                            rules: CheckupRecheck.rules(lookingAt: hosts), devices: Set(hosts.map(\.prints)))
    }

    private func forwarding(_ hosts: [CheckupHost], _ mappings: [PortMapping]) -> CheckupRecheck.Look {
        CheckupRecheck.Look(facts: CheckupFacts(network: Sample.home, blocks: [.forwarding: .done], hosts: hosts, forwardings: mappings),
                            rules: CheckupRecheck.rules(of: .forwarding))
    }

    private func rules(_ checkup: Checkup) -> [CheckupRule] { checkup.actions.compactMap(\.knownRule) }

    private func outcome(_ rule: CheckupRule, _ before: Checkup, _ after: Checkup, silent: Int = 0) -> CheckupRecheck.Outcome {
        CheckupRecheck.outcome(of: rule, before: before, after: after, silent: silent)
    }

    @Test func closedPortIsFixed() throws {
        let was = host(30, [.telnet: [23]])
        let before = Sample.checkup(Sample.facts([was], except: [.forwarding: .routerSilent]), known: known([was]))
        let after = CheckupRecheck.settle(look(at: [host(30, [:])]), in: before, known: known([was]), at: 77)
        #expect(rules(before) == [.telnet])
        #expect(rules(after).isEmpty)
        #expect(CheckupRules.verdict(before) == .act)
        #expect(CheckupRules.verdict(after) == .clear)
        let fix = try #require(after.fixed?.first)
        #expect(after.fixed?.count == 1)
        #expect(fix.action.knownRule == .telnet)
        #expect(fix.subjects.map(\.ip) == ["192.0.2.30"])
        #expect(fix.at == 77)
        #expect(outcome(.telnet, before, after) == .fixed)
    }

    @Test func openPortIsStillThere() {
        let was = host(30, [.telnet: [23]])
        let before = Sample.checkup(Sample.facts([was]), known: known([was]))
        let after = CheckupRecheck.settle(look(at: [was]), in: before, known: known([was]), at: 77)
        #expect(after == before)
        #expect(outcome(.telnet, before, after) == .still)
    }

    @Test func oneDeviceOfTwo() {
        let (one, two) = (host(30, [.telnet: [23]]), host(31, [.telnet: [23]]))
        let before = Sample.checkup(Sample.facts([one, two]), known: known([one, two]))
        // The second one did not answer: it is not looked at, so it stays.
        let after = CheckupRecheck.settle(look(at: [host(30, [:])]), in: before, known: known([one, two]), at: 77)
        #expect(CheckupRecheck.action(.telnet, in: after)?.subjects.map(\.ip) == ["192.0.2.31"])
        #expect(after.fixed?.flatMap(\.subjects).map(\.ip) == ["192.0.2.30"])
        #expect(outcome(.telnet, before, after, silent: 1) == .partly(fixed: 1, of: 2))
        // The other one, later: one entry for both.
        let last = CheckupRecheck.settle(look(at: [host(31, [:])]), in: after, known: known([one, two]), at: 99)
        #expect(last.fixed?.count == 1)
        #expect(last.fixed?.first?.subjects.map(\.ip) == ["192.0.2.30", "192.0.2.31"])
        #expect(last.fixed?.first?.at == 99)
    }

    @Test func aLookAtADeviceIsAboutAllOfIt() {
        let was = host(30, [.telnet: [23], .ftp: [21]])
        let other = host(31, [.ftp: [21]])
        let before = Sample.checkup(Sample.facts([was, other]), known: known([was, other]))
        let after = CheckupRecheck.settle(look(at: [host(30, [.adb: [5555]])]), in: before, known: known([was, other]), at: 77)
        #expect(CheckupRecheck.action(.telnet, in: after) == nil)
        #expect(CheckupRecheck.action(.adb, in: after)?.subjects.map(\.ip) == ["192.0.2.30"])
        #expect(CheckupRecheck.action(.ftp, in: after)?.subjects.map(\.ip) == ["192.0.2.31"])
        // The most urgent first, as in a checkup.
        #expect(rules(after).first == .adb)
        // Nothing of the other blocks has moved.
        #expect(rules(after).contains(.routerUpnp))
    }

    @Test func theRouterIsSettledOnlyByALookAtIt() {
        var router = host(1, [.tr069: [7547]], trust: .trusted)
        router.isRouter = true
        let device = host(30, [.telnet: [23]])
        let before = Sample.checkup(Sample.facts([router, device]), known: known([router, device]))
        #expect(rules(CheckupRecheck.settle(look(at: [host(30, [:])]), in: before, known: known([router, device]), at: 1)).contains(.tr069))
        router.risks = [:]
        #expect(!rules(CheckupRecheck.settle(look(at: [router]), in: before, known: known([router, device]), at: 1)).contains(.tr069))
    }

    @Test func whatIsHiddenStaysHidden() {
        let was = host(30, [.telnet: [23], .ftp: [21]])
        let before = Sample.checkup(Sample.facts([was]), known: known([was]), hidden: [.ftp])
        let same = CheckupRecheck.settle(look(at: [host(30, [.ftp: [21]])]), in: before, known: known([was]), at: 1)
        #expect(CheckupRecheck.action(.ftp, in: same)?.isHidden == true)
        // Nobody asked about it, so nobody is told.
        let gone = CheckupRecheck.settle(look(at: [host(30, [:])]), in: before, known: known([was]), at: 1)
        #expect(gone.fixed?.map(\.rule) == ["telnet"])
    }

    @Test func forwardingIsClosed() {
        var camera = host(20, [:])
        camera.kind = .camera
        camera.inbound = [Sample.forward(8080, to: 80)]
        let before = Sample.checkup(Sample.facts([camera]), known: known([camera]))
        #expect(rules(before) == [.internetDanger, .routerUpnp])
        camera.inbound = []
        let after = CheckupRecheck.settle(forwarding([camera], []), in: before, known: known([camera]), at: 1)
        #expect(rules(after) == [.routerUpnp])
        #expect(outcome(.internetDanger, before, after) == .fixed)
    }

    @Test func fromAQuestionToADangerIsNoFix() {
        var device = host(20, [:])
        device.inbound = [Sample.forward(32400, to: 32400)]
        let before = Sample.checkup(Sample.facts([device]), known: known([device]))
        #expect(rules(before).contains(.internetOpen))
        device.inbound.append(Sample.forward(23, to: 23))
        let after = CheckupRecheck.settle(forwarding([device], device.inbound), in: before, known: known([device]), at: 1)
        #expect(rules(after).contains(.internetDanger))
        #expect(after.fixed == nil)
    }

    /// Folders open to guests hide the milder finding about the same port.
    @Test func guestsAreWorseThanAQuestionAboutAPassword() {
        let was = host(30, [.smb: [445]])
        let before = Sample.checkup(Sample.facts([was]), known: known([was]))
        #expect(rules(before).contains(.dataServices))
        let after = CheckupRecheck.settle(look(at: [host(30, [.guestShares: [445]])]), in: before, known: known([was]), at: 1)
        #expect(rules(after).contains(.guestShares))
        #expect(after.fixed == nil)
    }

    /// Without the list of devices nothing but the forwardings is known: a danger stays one while anything leads there.
    @Test func forwardingsWithoutTheList() {
        var camera = host(20, [:])
        camera.hasRTSP = true
        camera.inbound = [Sample.forward(34567, to: 34567)]
        let before = Sample.checkup(Sample.facts([camera]), known: known([camera]))
        func after(_ mappings: [PortMapping]) -> Checkup {
            CheckupRecheck.settle(forwarding(CheckupRecheck.hosts(reachedBy: mappings, in: before), mappings), in: before, known: known([camera]), at: 1)
        }
        #expect(rules(after(camera.inbound)) == [.internetDanger, .routerUpnp])
        #expect(rules(after([])) == [.routerUpnp])
    }

    @Test func routerUpnpAlone() {
        var camera = host(20, [:])
        camera.kind = .camera
        camera.inbound = [Sample.forward(8080, to: 80)]
        let before = Sample.checkup(Sample.facts([camera]), known: known([camera]))
        let after = CheckupRecheck.settle(.init(facts: CheckupFacts(), rules: [.routerUpnp]), in: before, known: known([camera]), at: 1)
        #expect(rules(after) == [.internetDanger])
        #expect(outcome(.routerUpnp, before, after) == .fixed)
    }

    @Test func trustedDeviceIsNotNewAnyMore() {
        let was = host(30, [:])
        let newcomer = CheckupSample.known(devices: [CheckupKnownDevice(prints: was.prints, firstSeen: 5_000, lastSeen: 5_000)])
        let before = Sample.checkup(Sample.facts([was]), known: newcomer)
        #expect(rules(before).contains(.newDevice))
        let subject = CheckupRecheck.action(.newDevice, in: before)!.subjects[0]
        func after(_ trust: DeviceTrust) -> Checkup {
            let look = CheckupRecheck.Look(facts: CheckupFacts(blocks: [.devices: .done], hosts: [CheckupRecheck.host(subject, trust: trust)]),
                                           rules: CheckupRecheck.byMark, devices: [subject.prints])
            return CheckupRecheck.settle(look, in: before, known: newcomer, at: 1)
        }
        #expect(after(.unknown) == before)
        #expect(!rules(after(.trusted)).contains(.newDevice))
        #expect(rules(after(.suspicious)).contains(.suspiciousDevice))
    }

    @Test func whatCameBackIsNotFixed() {
        let was = host(30, [.telnet: [23], .ftp: [21]])
        let before = Sample.checkup(Sample.facts([was]), known: known([was]))
        let fixed = CheckupRecheck.settle(look(at: [host(30, [.ftp: [21]])]), in: before, known: known([was]), at: 1)
        #expect(fixed.fixed?.map(\.rule) == ["telnet"])
        let back = CheckupRecheck.settle(look(at: [was]), in: fixed, known: known([was]), at: 2)
        #expect(back.fixed == nil)
        #expect(rules(back) == rules(before))
    }

    @Test func silenceIsNoFix() {
        let was = host(30, [.telnet: [23]])
        let before = Sample.checkup(Sample.facts([was]), known: known([was]))
        #expect(outcome(.telnet, before, before, silent: 1) == .silent)
    }

    @Test func whichCanBeLookedAt() {
        let not = CheckupRule.allCases.filter { !CheckupRecheck.isPossible($0) }
        #expect(not == [.trackerFollows, .trackerLost, .wifiOpenForeign, .trackerNearby, .reviewDevices])
    }

    @Test func aDeviceKeepsItsPrintsAndName() {
        let subject = CheckupSubject(name: "Printer", ip: "192.0.2.30", prints: ["name:printer", "ip:192.0.2.30"], weight: "now")
        let hosts = CheckupRecheck.adopt([Sample.host(29), CheckupHost(ip: "192.0.2.30", prints: ["ip:192.0.2.30"])], as: [subject])
        #expect(hosts[0].prints == Sample.host(29).prints)
        #expect(hosts[1].prints == subject.prints)
        #expect(hosts[1].name == "Printer")
    }

    // MARK: What a device is remembered by

    @Test func closedPortsAreForgottenAndNamesAreNot() {
        let was = LANProfile(
            upnp: UPnPIdentity(friendlyName: "Door"), banners: [HTTPBanner(port: 80, secure: false)], rtsp: [RTSPService(port: 554)],
            windows: WindowsHost(computerName: "OFFICE", shares: ["Public"], guestSession: true))
        #expect(was.kept(open: [80, 445, 554]) == was)
        let kept = was.kept(open: [])
        #expect(kept.banners.isEmpty && kept.rtsp.isEmpty)
        #expect(kept.upnp?.friendlyName == "Door")
        #expect(kept.windows == WindowsHost(computerName: "OFFICE"))
    }

    @Test func onlyAFullAnswerClosesTheShares() {
        let was = WindowsHost(computerName: "OFFICE", shares: ["Public"], guestSession: true)
        // It said nothing of guests: the connection may have failed.
        #expect(WindowsHost(computerName: "OFFICE").filled(from: was).guestSession)
        let refused = WindowsHost(isCertain: true).filled(from: was)
        #expect(!refused.guestSession && refused.shares.isEmpty)
        #expect(refused.computerName == "OFFICE")
        // Guests may come in, but find nothing.
        #expect(WindowsHost(guestSession: true, isCertain: true).filled(from: was).shares.isEmpty)
    }
}

// MARK: - The look itself

@MainActor
private final class FakeLook {
    let time = FakeTime()
    let store = CheckupStore(file: FileManager.default.temporaryDirectory.appending(path: "recheck-\(UUID().uuidString).json"))
    private(set) var log: [String] = []
    var links = [CheckupLink(kind: .wifi, ssid: "Example Home", subnet: "192.0.2.0/24", security: .personal)]
    var hosts: [CheckupHost?] = []
    var router: CheckupHost?
    var forwardings: (mappings: [PortMapping], hosts: [CheckupHost]?)?
    var trust = DeviceTrust.unknown
    var takes = 1
    var vpn = false, internet = true, hasLock = true
    var localNetwork = CheckupAccess.allowed

    private func work(_ name: String) async {
        log.append(name)
        await time.sleep(.seconds(takes))
    }

    lazy var rechecker = CheckupRechecker(store: store, checks: CheckupChecks(
        link: { self.links.count > 1 ? self.links.removeFirst() : self.links[0] }, isVPNOn: { self.vpn }, hasScreenLock: { self.hasLock },
        listen: {}, listeningTrouble: { nil }, tags: { [] }, endListening: {},
        internet: { _ in self.internet }, certificates: { _ in await self.work("certificates"); return (4, false) },
        dns: { _, found in await self.work("dns"); found(CheckupDNS(compared: 4)) },
        scan: { _ in self.log.append("scan"); return CheckupScan() }, cancelScan: {}, scanProgress: { (0, false) }, keepAwake: { _ in },
        location: { .allowed }, askLocation: {}, localNetwork: { self.localNetwork }, askLocalNetwork: {}, bluetooth: { .allowed }, askBluetooth: {},
        look: { subjects, _ in await self.work("look"); return self.hosts.isEmpty ? subjects.map { _ in nil } : self.hosts },
        router: { _ in await self.work("router"); return self.router },
        forwardings: { _ in await self.work("forwardings"); return self.forwardings },
        trust: { _, _ in self.trust }
    ), clock: time.clock)

    @discardableResult
    func checkup(_ hosts: [CheckupHost], own: Bool = true, _ change: (inout CheckupFacts) -> Void = { _ in }) -> Checkup {
        store.answer(own: own, for: CheckupSample.home)
        var facts = CheckupSample.facts(hosts)
        change(&facts)
        return store.record(facts, startedAt: Date(milliseconds: 1_000), finishedAt: Date(milliseconds: 2_000))
    }

    func check(_ rule: CheckupRule) async -> CheckupRecheck.Outcome? {
        let id = store.latest!.id
        rechecker.check(rule, in: id)
        await time.pass { self.rechecker.running == nil }
        return rechecker.note(rule, in: id)?.outcome
    }
}

@MainActor
struct CheckupRecheckerTests {
    private let telnet = CheckupSample.host(30, trust: .unknown, risks: [.telnet: [23]])

    @Test func looksAtTheDeviceAndNothingElse() async throws {
        let phone = FakeLook()
        phone.checkup([telnet])
        phone.hosts = [CheckupSample.host(30, trust: .unknown)]
        #expect(await phone.check(.telnet) == .fixed)
        #expect(phone.log == ["look"])
        #expect(phone.rechecker.fixes == 1)
        #expect(phone.store.checkups.count == 1)
        #expect(phone.store.latest?.fixed?.map(\.rule) == ["telnet"])
        #expect(phone.store.latest?.finishedAt == 2_000)
    }

    @Test func aSilentDeviceStays() async {
        let phone = FakeLook()
        let before = phone.checkup([telnet])
        #expect(await phone.check(.telnet) == .silent)
        #expect(phone.store.latest == before)
    }

    @Test func anotherNetworkSaysNothing() async {
        let phone = FakeLook()
        let before = phone.checkup([telnet])
        phone.hosts = [CheckupSample.host(30)]
        let home = phone.links[0], cafe = CheckupLink(kind: .wifi, ssid: "Example Cafe", subnet: "192.0.2.0/24")
        phone.links = [cafe]
        #expect(await phone.check(.telnet) == .otherNetwork)
        #expect(phone.log.isEmpty)
        // Moved while the device was looked at.
        phone.links = [home, cafe]
        #expect(await phone.check(.telnet) == .otherNetwork)
        // The name is silent now, and the subnet alone does not stand in for it.
        phone.links = [CheckupLink(kind: .wifi, subnet: "192.0.2.0/24", trouble: .noPermission)]
        #expect(await phone.check(.telnet) == .unchecked(.noPermission))
        phone.links = [CheckupLink(kind: .mobile)]
        #expect(await phone.check(.telnet) == .unchecked(.mobileOnly))
        #expect(phone.store.latest == before)
    }

    /// The computer answered, but not about guests: that is no proof that the folders are closed.
    @Test func aTalkThatBrokeOffClosesNoFolders() async {
        let phone = FakeLook()
        let before = phone.checkup([CheckupSample.host(30, trust: .unknown, risks: [.guestShares: [445]])])
        var host = CheckupSample.host(30, trust: .unknown)
        host.guestsUnknown = true
        phone.hosts = [host]
        #expect(await phone.check(.guestShares) == .unchecked(.noAnswer))
        #expect(phone.store.latest == before)
        phone.hosts = [CheckupSample.host(30, trust: .unknown)]
        #expect(await phone.check(.guestShares) == .fixed)
    }

    @Test func someoneElsesDevicesAreLeftAlone() async {
        let phone = FakeLook()
        phone.checkup([telnet])
        phone.store.answer(own: false, for: CheckupSample.home)
        #expect(await phone.check(.telnet) == .unchecked(.foreignNetwork))
        #expect(phone.log.isEmpty)
    }

    @Test func withoutLocalNetworkSilenceIsNotTheDevices() async {
        let phone = FakeLook()
        phone.checkup([telnet])
        phone.localNetwork = .denied
        #expect(await phone.check(.telnet) == .unchecked(.noPermission))
    }

    @Test func endsInTime() async {
        let phone = FakeLook()
        phone.checkup([telnet])
        phone.takes = 100
        #expect(await phone.check(.telnet) == .unchecked(.timedOut))
        #expect(phone.time.now == .seconds(30))
    }

    @Test func routerThatNoLongerSpeaksUpnp() async {
        let phone = FakeLook()
        var camera = CheckupSample.host(20, kind: .camera)
        camera.inbound = [CheckupSample.forward(8080, to: 80)]
        phone.checkup([camera])
        // Nobody tells what is still forwarded.
        #expect(await phone.check(.internetDanger) == .unchecked(.routerSilent))
        #expect(await phone.check(.routerUpnp) == .silent)
        phone.router = CheckupSample.host(1)
        #expect(await phone.check(.routerUpnp) == .fixed)
        #expect(phone.store.latest?.actions.contains { $0.knownRule == .internetDanger } == true)
    }

    @Test func theMarkNeedsNoNetwork() async {
        let phone = FakeLook()
        phone.checkup([CheckupSample.host(30, trust: .suspicious)])
        phone.trust = .suspicious
        #expect(await phone.check(.suspiciousDevice) == .silent)
        #expect(phone.log == ["look"])
        phone.trust = .trusted
        phone.links = [CheckupLink(kind: .none)]
        #expect(await phone.check(.suspiciousDevice) == .fixed)
        #expect(phone.log == ["look"])
    }

    @Test func settings() async {
        let phone = FakeLook()
        phone.checkup([]) { facts in
            facts.security = .open
            facts.hasScreenLock = false
            facts.intercepted = true
            facts.substitutesOutside = true
        }
        phone.hasLock = false
        #expect(await phone.check(.screenLockOff) == .still)
        phone.hasLock = true
        #expect(await phone.check(.screenLockOff) == .fixed)
        #expect(await phone.check(.wifiOpen) == .fixed)
        phone.internet = false
        #expect(await phone.check(.httpsIntercepted) == .unchecked(.noInternet))
        phone.internet = true
        #expect(await phone.check(.httpsIntercepted) == .fixed)
        phone.vpn = true
        #expect(await phone.check(.dnsSubstituted) == .unchecked(.vpn))
        phone.vpn = false
        #expect(await phone.check(.dnsSubstituted) == .fixed)
        #expect(!phone.log.contains("scan"))
    }

    @Test func stopLeavesEverythingAsItWas() async {
        let phone = FakeLook()
        let before = phone.checkup([telnet])
        phone.hosts = [CheckupSample.host(30)]
        phone.rechecker.check(.telnet, in: before.id)
        #expect(phone.rechecker.isRunning(.telnet, in: before.id))
        await phone.time.settle()
        phone.rechecker.stop()
        await phone.time.pass { false }
        #expect(phone.rechecker.running == nil)
        #expect(phone.rechecker.note(.telnet, in: before.id) == nil)
        #expect(phone.store.latest == before)
    }

    @Test func notDuringACheckupAndNotInAnOldOne() {
        let phone = FakeLook()
        let old = phone.checkup([telnet]), last = phone.checkup([telnet])
        phone.rechecker.check(.telnet, in: old.id)
        #expect(phone.rechecker.running == nil)
        phone.rechecker.isOtherRunning = { true }
        phone.rechecker.check(.telnet, in: last.id)
        #expect(phone.rechecker.running == nil)
    }

    /// The file keeps it, and one made before this was known is read as it is.
    @Test func theFileKeepsWhatWasFixed() async throws {
        let phone = FakeLook()
        phone.checkup([telnet])
        phone.hosts = [CheckupSample.host(30, trust: .unknown)]
        _ = await phone.check(.telnet)
        let checkup = try #require(phone.store.latest)
        let data = try JSONEncoder().encode(checkup)
        #expect(try JSONDecoder().decode(Checkup.self, from: data) == checkup)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["fixed"] = nil
        #expect(try JSONDecoder().decode(Checkup.self, from: JSONSerialization.data(withJSONObject: object)).fixed == nil)
    }

    @Test func theReportSaysWhatWasFixed() async throws {
        let phone = FakeLook()
        phone.checkup([telnet])
        phone.hosts = [CheckupSample.host(30, trust: .unknown)]
        _ = await phone.check(.telnet)
        let checkup = try #require(phone.store.latest)
        for showsNames in [true, false] {
            let report = CheckupReport(checkup, comparison: nil, showsNames: showsNames, system: "iOS", version: "1")
            let section = try #require(report.sections.first { $0.kind == .fixed })
            #expect(section.lines.count == 1)
            guard case .item(let text) = section.lines[0] else { Issue.record("Not an item"); continue }
            #expect(text.contains("Device 30") == showsNames)
        }
    }
}
