import Foundation
import Testing
@testable import Spectra

/// How the checkup shares the scan of the LAN tab. In the simulator a scan gives the demo devices at once.
struct CheckupScanTests {
    private let lan = LANScanner(knownHosts: KnownHosts(defaults: UserDefaults(suiteName: "checkup-scan-\(UUID().uuidString)")!))

    private var checks: CheckupChecks {
        let store = NetworkStore()
        return .app(lan: lan, ble: BLEScanner(), networks: store, sensor: SensorLink(store: store, history: HistoryStore()),
                    defaults: UserDefaults(suiteName: "checkup-scan-\(UUID().uuidString)")!)
    }

    /// Asks for a scan and comes back before it says that it is scanning.
    private func begin<T: Sendable>(_ scan: @escaping @MainActor () async -> T) async -> Task<T, Never> {
        let job = Task { await scan() }
        while !lan.isUnderway { await Task.yield() }
        #expect(!lan.isScanning)
        return job
    }

    @Test func stopReachesAScanThatHasNotShownItselfYet() async {
        let checks = checks
        let job = await begin(checks.scan)
        checks.cancelScan()
        #expect(await job.value.trouble == .stopped)
        #expect(lan.devices.isEmpty)
        #expect(lan.lastFinish == nil)
        #expect(lan.state == .idle)
    }

    @Test func scanThePersonStartedGoesOnWithoutTheCheckup() async {
        let checks = checks
        // The task begins only after this scan has been asked for, and before it ends.
        let job = Task { await checks.scan() }
        lan.scan()
        await Task.yield()
        checks.cancelScan()
        #expect(await job.value.trouble == nil)
        #expect(lan.lastFinish?.number == 1)
    }

    @Test func clearingTheListIsNotAStop() async {
        _ = await lan.finishedScan()
        let checks = checks
        let job = await begin(checks.scan)
        lan.clear()
        let scan = await job.value
        #expect(scan.trouble == nil)
        #expect(!scan.hosts.isEmpty)
        #expect(scan.number == 2)
    }

    @Test func numbersAreNotUsedAgainAfterClearing() async {
        let checks = checks
        let first = await checks.scan().number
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
        #expect(CheckupAccess.location(isDecided: false, isAuthorized: false, isNameOn: false) == .notAsked)
        #expect(CheckupAccess.location(isDecided: true, isAuthorized: false, isNameOn: true) == .denied)
        #expect(CheckupAccess.location(isDecided: true, isAuthorized: true, isNameOn: false) == .nameOff)
        #expect(CheckupAccess.location(isDecided: true, isAuthorized: true, isNameOn: true) == .allowed)
    }
}
