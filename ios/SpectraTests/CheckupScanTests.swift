import Foundation
import Testing
@testable import Spectra

/// How the checkup shares the scan of the LAN tab. In the simulator a scan gives the demo devices at once.
struct CheckupScanTests {
    private let home = CheckupLink(kind: .wifi, ssid: "Example Home", subnet: "192.0.2.0/24")

    private let lan = LANScanner(knownHosts: KnownHosts(defaults: UserDefaults(suiteName: "checkup-scan-\(UUID().uuidString)")!))

    private var checks: CheckupChecks {
        let store = NetworkStore()
        return .app(lan: lan, ble: BLEScanner(), networks: store, sensor: SensorLink(store: store, history: HistoryStore()),
                    defaults: UserDefaults(suiteName: "checkup-scan-\(UUID().uuidString)")!)
    }

    /// Asks for a scan and comes back before it says that it is scanning.
    private func begin<T: Sendable>(_ scan: @escaping @MainActor () async -> T) async -> Task<T, Never> {
        let before = lan.launches
        let job = if #available(iOS 26, *) { Task.immediate { await scan() } } else { Task { await scan() } }
        while lan.launches == before { await Task.yield() }
        #expect(lan.isUnderway)
        #expect(!lan.isScanning)
        return job
    }

    @Test func stopReachesAScanThatHasNotShownItselfYet() async {
        let checks = checks
        let job = await begin { await checks.scan(home) }
        checks.cancelScan()
        #expect(await job.value.trouble == .stopped)
        #expect(lan.devices.isEmpty)
        #expect(lan.lastFinish == nil)
        #expect(lan.state == .idle)
    }

    @Test func scanThePersonStartedGoesOnWithoutTheCheckup() async {
        let checks = checks
        // The task begins only after this scan has been asked for, and before it ends.
        let job = Task { await checks.scan(home) }
        lan.scan()
        await Task.yield()
        checks.cancelScan()
        #expect(await job.value.trouble == nil)
        #expect(lan.lastFinish?.number == 1)
    }

    /// The LAN tab's Stop and Scan, one after the other: what goes on now is the person's.
    @Test func scanThatTookThePlaceOfTheCheckupsGoesOn() async {
        let checks = checks
        let job = await begin { await checks.scan(home) }
        lan.stop()
        lan.scan()
        checks.cancelScan()
        #expect(lan.isUnderway)
        let scan = await job.value
        #expect(scan.trouble == nil)
        #expect(!scan.isOwn)
        #expect(lan.lastFinish?.number == 1)
    }

    @Test func scanOfTheCheckupIsItsOwn() async {
        let checks = checks
        let scan = await checks.scan(home)
        #expect(scan.isOwn)
        // It is over: the next one is not the checkup's to stop.
        lan.scan()
        checks.cancelScan()
        #expect(lan.isUnderway)
    }

    /// The list holds only what was found after that, and it is no stop either.
    @Test func clearingTheListLeavesNoAnswer() async {
        _ = await lan.finishedScan()
        let checks = checks
        let job = await begin { await checks.scan(home) }
        lan.clear()
        let scan = await job.value
        #expect(scan.trouble == .noAnswer)
        #expect(scan.hosts.isEmpty)
        // The next one is whole again.
        #expect(await checks.scan(home).trouble == nil)
    }

    // MARK: Before the first packet

    /// The question about local network access may stay on the screen for a minute.
    @Test func networkIsLookedAtAgainAfterTheWait() async {
        let network = LANNetwork(ssid: "Example Home", subnet: "192.0.2.0/24")
        func entry(_ now: LANNetwork?, isSure: Bool, access: LocalNetworkAccess = .granted) async -> LANNetwork.Entry {
            var hasAnswered = false
            return await network.entry(isSure: isSure, access: { await Task.yield(); hasAnswered = true; return access },
                                       now: { hasAnswered ? now : network })
        }
        let cafe = LANNetwork(ssid: "Example Cafe", subnet: "192.0.2.0/24"), moved = LANNetwork(subnet: "198.51.100.0/24")
        let nameless = LANNetwork(subnet: "192.0.2.0/24")
        for isSure in [false, true] {
            #expect(await entry(network, isSure: isSure) == .open)
            #expect(await entry(network, isSure: isSure, access: .undetermined) == .open)
            #expect(await entry(network, isSure: isSure, access: .denied) == .denied)
            #expect(await entry(cafe, isSure: isSure) == .moved(.other))
            #expect(await entry(moved, isSure: isSure) == .moved(.other))
            #expect(await entry(nil, isSure: isSure) == .gone)
        }
        // The person's own scan goes on without the name, as before; the checkup's does not.
        #expect(await entry(nameless, isSure: false) == .open)
        #expect(await entry(nameless, isSure: true) == .moved(.unclear))
    }

    @Test func networksAreComparedByWhatIsKnownOfBoth() {
        let home = LANNetwork(ssid: "Example Home", subnet: "192.0.2.0/24")
        #expect(LANNetwork(ssid: "Example Home").likeness(to: home) == .same)
        #expect(home.likeness(to: LANNetwork(ssid: "Example Home")) == .same)
        #expect(LANNetwork(ssid: "Example Home", subnet: "198.51.100.0/24").likeness(to: home) == .other)
        #expect(LANNetwork(subnet: "192.0.2.0/24").likeness(to: home) == .unclear)
        #expect(LANNetwork(subnet: "192.0.2.0/24").likeness(to: LANNetwork(subnet: "192.0.2.0/24")) == .same)
        #expect(LANNetwork().likeness(to: LANNetwork()) == .unclear)
    }

    @Test func numbersAreNotUsedAgainAfterClearing() async {
        let checks = checks
        let first = await checks.scan(home).number
        lan.clear()
        _ = await lan.finishedScan()
        #expect(lan.lastFinish?.number != first)
    }

    @Test func onlyAScanOfThisNetworkTellsThatADeviceIsAway() {
        let gone = CheckupSubject(name: "Example", ip: "192.168.1.99", prints: ["name:example", "ip:192.168.1.99"], weight: "soon")
        let home = CheckupNetwork(subnet: "192.168.1.0/24")
        #expect(!lan.isMissing(gone, on: home))
        lan.loadDemo()
        #expect(lan.isMissing(gone, on: home))
        #expect(!lan.isMissing(gone, on: CheckupNetwork(subnet: "192.0.2.0/24")))
        var there = gone
        there.prints = ["ip:192.168.1.20"]
        #expect(!lan.isMissing(there, on: home))
        lan.clear()
        #expect(!lan.isMissing(gone, on: home))
    }

    @Test func locationWithTheNameTurnedOff() {
        #expect(CheckupAccess.location(isDecided: false, isAuthorized: false, isPrecise: false, isNameOn: false) == .notAsked)
        #expect(CheckupAccess.location(isDecided: true, isAuthorized: false, isPrecise: true, isNameOn: true) == .denied)
        #expect(CheckupAccess.location(isDecided: true, isAuthorized: true, isPrecise: true, isNameOn: false) == .nameOff)
        #expect(CheckupAccess.location(isDecided: true, isAuthorized: true, isPrecise: true, isNameOn: true) == .allowed)
    }

    /// Only "no permission" has a hint and the button to the settings.
    @Test func approximateLocationIsAMissingPermission() {
        let approximate = CheckupAccess.location(isDecided: true, isAuthorized: true, isPrecise: false, isNameOn: true)
        #expect(approximate == .denied)
        #expect(approximate.whyNoName == .noPermission)
        #expect(CheckupAccess.nameOff.whyNoName == .noPermission)
        #expect(CheckupAccess.allowed.whyNoName == .nameHidden)
    }
}
