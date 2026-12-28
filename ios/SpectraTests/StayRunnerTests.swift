import Foundation
import Testing
@testable import Spectra

/// The hotel, the phone and the sensor, made up.
@MainActor
private final class FakeRoom {
    let time = FakeTime()
    let store = StayStore(file: FileManager.default.temporaryDirectory.appending(path: "stay-run-\(UUID().uuidString).json"))
    /// What went out or was asked for, in order. Whatever starts with "net" reaches the network.
    private(set) var log: [String] = []

    var link = CheckupLink(kind: .wifi, ssid: "Guest Example", subnet: "192.0.2.0/24")
    var linkTakes: Int?
    var ipv6 = false
    /// Nil: the system does not answer.
    var vpn: Bool? = false
    var internet = true
    var isLANScanning = false
    var localNetwork = LocalNetworkAccess.granted
    /// So many times the question itself fails first.
    var accessFailures = 0
    /// How long the person thinks, in seconds.
    var accessTakes = 0
    var onLocalNetwork: (() -> Void)?
    /// While the devices are being asked.
    var onScan: (() -> Void)?
    var scan = StayNeighbours(hosts: [FakeRoom.camera], swept: 254, total: 254, isSwept: true)
    /// Told before the scan ends.
    var known: StayNeighbours?
    var scanTakes = 20
    var radioTrouble: CheckupReason?
    var isBluetoothAsked = true
    var tags: [StayTag] = []
    var radioTakes = 0
    var isAwake = false

    // The sensor.
    var hasSensor = false
    var isSweeping = false
    var asks = 0
    /// What each scan it is asked for hears; the last goes on.
    var sweeps: [[ClientTraffic]] = [[]]
    var sweepTakes = 10
    var countsClients = true
    var ignoresAsks = false
    /// Which of the scans asked for end before their time.
    var torn: Set<Int> = []
    private var sweep: NetworkStore.Sweep?

    static let camera = StayHost(ip: "192.0.2.20", name: "IPCAM Example", words: ["IPCAM Example"], hasRTSP: true)
    static let router = StayHost(ip: "192.0.2.1", name: "Router", kind: .router, isRouter: true)

    func finishSweep(_ traffic: [ClientTraffic]) {
        isSweeping = false
        sweep = NetworkStore.Sweep(number: (sweep?.number ?? 0) + 1, countsClients: countsClients, traffic: traffic)
    }

    private func ask() {
        asks += 1
        guard !ignoresAsks else { return }
        let heard = sweeps[min(asks, sweeps.count) - 1], isTorn = torn.contains(asks)
        isSweeping = true
        Task {
            await time.sleep(.seconds(isTorn ? 4 : sweepTakes))
            if isTorn { isSweeping = false } else { finishSweep(heard) }
        }
    }

    lazy var runner = StayRunner(store: store, checks: StayChecks(
        link: {
            if let seconds = self.linkTakes { await self.time.sleep(.seconds(seconds)) }
            return self.link
        },
        hasIPv6: { self.ipv6 },
        isVPNOn: {
            if self.vpn == nil { await self.time.sleep(.seconds(1_000)) }
            return self.vpn == true
        },
        internet: { _ in
            self.log.append("net internet")
            await self.time.sleep(.seconds(1))
            return self.internet
        },
        isLANScanning: { self.isLANScanning },
        localNetwork: {
            self.log.append("net access")
            if self.accessTakes > 0 { await self.time.sleep(.seconds(self.accessTakes)) }
            self.onLocalNetwork?()
            if self.accessFailures > 0 {
                self.accessFailures -= 1
                return .failed
            }
            return self.localNetwork
        },
        scan: { _, progress, found in
            self.log.append("net scan")
            if let known = self.known { found(known) }
            progress(0.5)
            await self.time.sleep(.seconds(self.scanTakes))
            self.onScan?()
            return self.scan
        },
        listen: {
            self.log.append("listen")
            if self.radioTakes > 0 { await self.time.sleep(.seconds(self.radioTakes)) }
        },
        listeningTrouble: { self.radioTrouble },
        tags: { _ in
            Dictionary(uniqueKeysWithValues: self.tags.enumerated().map { (UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8($0))), $1) })
        },
        endListening: { self.log.append("endListening") },
        isBluetoothAsked: { self.isBluetoothAsked },
        askBluetooth: {
            self.log.append("askBluetooth")
            await self.time.sleep(.seconds(5))
            self.isBluetoothAsked = true
        },
        sensor: StaySensor(isConnected: { self.hasSensor }, ask: { self.ask() }, isScanning: { self.isSweeping }, sweep: { self.sweep }, hearsOnly24: { true }),
        keepAwake: { self.isAwake = $0 }
    ), clock: time.clock)

    var sent: [String] { log.filter { $0.hasPrefix("net") } }

    func check(withNetwork: Bool = true, inSamePlace: Bool = false) async throws -> (stay: Stay, seconds: Double) {
        await prepare()
        let start = time.now
        runner.start(withNetwork: withNetwork, inSamePlace: inSamePlace)
        await time.pass { !runner.isRunning && !runner.isAsking }
        #expect(!runner.isRunning)
        return (try #require(store.latest), (time.now - start) / .seconds(1))
    }

    func prepare() async {
        let job = Task { await runner.prepare() }
        await time.pass { runner.link != nil }
        await job.value
    }

    /// Leaves the check in the middle.
    func run(withNetwork: Bool = true, until done: () -> Bool) async {
        await prepare()
        runner.start(withNetwork: withNetwork, inSamePlace: false)
        await time.pass(until: done)
        #expect(runner.isRunning)
    }
}

/// The same cases are in StayRunnerTest.kt.
@MainActor
struct StayRunnerTests {
    private func reasons(_ stay: Stay) -> [StayBlock: StayReason] {
        Dictionary(uniqueKeysWithValues: StayBlock.allCases.compactMap { block in stay.state(block)?.stayReason.map { (block, $0) } })
    }

    // MARK: Consent

    @Test func nothingGoesOutBeforeTheConsent() async {
        let room = FakeRoom()
        await room.prepare()
        await room.time.settle()
        #expect(room.runner.hasNetwork)
        #expect(room.log == [])
        #expect(!room.runner.isRunning)
        #expect(room.store.latest == nil)
    }

    @Test func bluetoothOnlySendsNothing() async throws {
        let room = FakeRoom()
        let (stay, seconds) = try await room.check(withNetwork: false)
        #expect(room.log == ["listen", "endListening"])
        #expect(reasons(stay) == [.network: .notAgreed, .air: .noSensor])
        #expect(stay.isDone(.trackers))
        #expect((30...31).contains(seconds))
        #expect(StayRules.verdict(stay) == .partial)
        #expect(stay.network == nil)
        #expect(stay.swept == nil)
    }

    @Test func withoutWiFiThereIsNothingToAgreeAbout() async throws {
        for (kind, reason) in [(CheckupLink.Kind.none, StayReason.noWifi), (.wired, .noWifi), (.mobile, .mobileOnly)] {
            let room = FakeRoom()
            room.link = CheckupLink(kind: kind)
            let (stay, _) = try await room.check(withNetwork: true)
            #expect(!room.runner.hasNetwork)
            #expect(room.sent == [])
            #expect(reasons(stay)[.network] == reason)
        }
    }

    // MARK: The run

    @Test func wholeRun() async throws {
        let room = FakeRoom()
        room.scan.hosts.append(FakeRoom.router)
        let (stay, seconds) = try await room.check()
        #expect(room.sent == ["net internet", "net access", "net scan"])
        #expect(reasons(stay) == [.air: .noSensor])
        #expect(stay.network == StayNetwork(ssid: "Guest Example", subnet: "192.0.2.0/24"))
        #expect([stay.swept, stay.total, stay.seen] == [254, 254, 1])
        #expect(stay.findings.map(\.signs) == [["rtsp", "cameraName"]])
        #expect(StayRules.verdict(stay) == .look)
        #expect((30...31).contains(seconds))
        #expect(room.store.stays == [stay])
        #expect(!room.isAwake)
        #expect(room.runner.progress == 1)
    }

    @Test func everyRunHasItsOwnNumber() async throws {
        let room = FakeRoom()
        #expect(room.runner.current == nil)
        await room.prepare()
        room.runner.start(withNetwork: false, inSamePlace: true)
        #expect(room.runner.current == 1)
        room.runner.stop()
        #expect(room.runner.current == nil)
        room.runner.start(withNetwork: false, inSamePlace: true)
        #expect(room.runner.current == 2)
        room.runner.stop()
    }

    @Test func bluetoothIsAskedAboutBeforeTheRun() async throws {
        let room = FakeRoom()
        room.isBluetoothAsked = false
        _ = try await room.check(withNetwork: false)
        #expect(room.log == ["askBluetooth", "listen", "endListening"])

        let left = FakeRoom()
        left.isBluetoothAsked = false
        await left.prepare()
        left.runner.start(withNetwork: true, inSamePlace: false)
        #expect(left.runner.isAsking)
        await left.time.settle()
        left.runner.interrupt()
        await left.time.pass { false }
        #expect(left.log == ["askBluetooth"])
        #expect(!left.runner.isAsking)
        #expect(left.store.latest == nil)
    }

    @Test func checkupAndThisNeverRunTogether() async {
        let room = FakeRoom()
        await room.prepare()
        room.runner.isOtherRunning = { true }
        room.runner.start(withNetwork: true, inSamePlace: false)
        #expect(!room.runner.isRunning)
        await room.time.settle()
        #expect(room.log == [])
    }

    // MARK: Nobody there

    @Test func networkWithoutNeighbours() async throws {
        func reason(_ change: (FakeRoom) -> Void) async throws -> StayReason? {
            let room = FakeRoom()
            room.scan.hosts = [FakeRoom.router, StayHost(ip: "192.0.2.5", isPhone: true)]
            change(room)
            let (stay, _) = try await room.check()
            #expect(StayRules.verdict(stay) == .partial)
            #expect(stay.seen == 0)
            return stay.state(.network)?.stayReason
        }
        #expect(try await reason { _ in } == .noNeighbours)
        #expect(try await reason { $0.internet = false } == .noInternet)
        #expect(try await reason { $0.vpn = true } == .vpn)
        #expect(try await reason { $0.vpn = true; $0.internet = false } == .vpn)
    }

    /// With somebody there a sign-in page is not in the way.
    @Test func neighboursAreEnough() async throws {
        let room = FakeRoom()
        room.internet = false
        let (stay, _) = try await room.check()
        #expect(stay.isDone(.network))
    }

    /// The last look comes after everybody has been asked: what came up in the middle may have hidden devices.
    @Test func troubleThatCameUpDuringTheScan() async throws {
        func check(_ change: @escaping (FakeRoom) -> Void) async throws -> Stay {
            let room = FakeRoom()
            room.scan.hosts = [StayHost(ip: "192.0.2.30", name: "Neighbour")]
            room.onScan = { change(room) }
            let stay = try await room.check().stay
            #expect(StayRules.verdict(stay) == .partial)
            return stay
        }
        #expect(reasons(try await check { $0.vpn = true })[.network] == .vpn)
        #expect(reasons(try await check { $0.link.ssid = "Example Cafe" })[.network] == .networkChanged)
        #expect(reasons(try await check { $0.link = CheckupLink(kind: .mobile) })[.network] == .networkChanged)
        #expect(reasons(try await check { $0.link.subnet = nil; $0.link.ssid = nil })[.network] == .noAnswer)

        // What has shown itself stays.
        let room = FakeRoom()
        room.onScan = { room.vpn = true }
        let stay = try await room.check().stay
        #expect(reasons(stay)[.network] == .vpn)
        #expect(StayRules.verdict(stay) == .look)

        // Stopped right after the scan, while the tags are still listened for: the change has been noticed already.
        let left = FakeRoom()
        left.onScan = { left.link.ssid = "Example Cafe" }
        await left.run { left.runner.facts.blocks[.network] != nil }
        left.runner.stop()
        #expect(reasons(try #require(left.store.latest))[.network] == .networkChanged)
        #expect(left.store.latest?.findings.isEmpty == true)
    }

    /// On at the start or at the end: devices may have been out of sight, whoever else has answered.
    @Test func vpnAtEitherEnd() async throws {
        func check(_ before: Bool?, _ after: Bool?, hosts: [StayHost] = [FakeRoom.camera], internet: Bool = true) async throws -> Stay {
            let room = FakeRoom()
            room.vpn = before
            room.internet = internet
            room.scan.hosts = hosts
            room.onScan = { room.vpn = after }
            return try await room.check().stay
        }
        for (before, after) in [(true, false), (false, true), (true, nil), (nil, true)] as [(Bool?, Bool?)] {
            let stay = try await check(before, after)
            #expect(reasons(stay)[.network] == .vpn)
            #expect(stay.findings.count == 1)
        }
        // The system kept silent: whether there was one is not known.
        for (before, after) in [(nil, false), (false, nil), (nil, nil)] as [(Bool?, Bool?)] {
            let stay = try await check(before, after)
            #expect(reasons(stay)[.network] == .noAnswer)
            #expect(stay.findings.count == 1)
            #expect(reasons(try await check(before, after, hosts: [], internet: false))[.network] == .noAnswer)
        }
        let everybody = (1...200).map { StayHost(ip: "192.0.2.\($0)") }
        #expect(reasons(try await check(true, false, hosts: everybody))[.network] == .vpn)
        #expect(reasons(try await check(false, nil, hosts: everybody))[.network] == .answersForAll)
        #expect(try await check(false, false).isDone(.network))
    }

    @Test func networkThatAnswersForAll() async throws {
        let room = FakeRoom()
        room.scan.hosts = (1...200).map { StayHost(ip: "192.0.2.\($0)") } + [FakeRoom.camera]
        let (stay, _) = try await room.check()
        #expect(reasons(stay)[.network] == .answersForAll)
        // What has shown itself stays.
        #expect(stay.findings.count == 1)
        // How many devices there are is not known, so no number is kept.
        #expect(stay.seen == nil)
        #expect(stay.swept == 254)
        room.scan.hosts = (1...200).map { StayHost(ip: "192.0.2.\($0)") }
        #expect(StayRules.verdict(try await room.check().stay) == .partial)

        // That says more than that the time ran out, once everybody has been tried.
        for (isSwept, reason) in [(true, StayReason.answersForAll), (false, .timedOut)] {
            let slow = FakeRoom()
            slow.scanTakes = 1_000
            slow.known = StayNeighbours(hosts: room.scan.hosts, swept: 254, total: 254, isSwept: isSwept)
            #expect(reasons(try await slow.check().stay)[.network] == reason)
        }
    }

    /// A small network that was not tried whole is no less in part.
    @Test func partOfASmallNetwork() async throws {
        let room = FakeRoom()
        room.scan = StayNeighbours(hosts: [StayHost(ip: "192.0.2.7")], swept: 128, total: 254, isSwept: true)
        #expect(StayRules.verdict(try await room.check().stay) == .partial)
    }

    @Test func partOfALargeNetwork() async throws {
        let room = FakeRoom()
        room.link.subnet = "198.51.0.0/16"
        room.scan = StayNeighbours(hosts: [StayHost(ip: "198.51.100.7")], swept: 1022, total: 65_534, isSwept: true)
        let (stay, _) = try await room.check()
        #expect(stay.isDone(.network))
        #expect(stay.isPartOfNetwork)
        #expect(StayRules.verdict(stay) == .partial)
    }

    // MARK: The network changes

    @Test func anotherNetworkBeforeTheFirstPacketIsNotTouched() async throws {
        let room = FakeRoom()
        await room.prepare()
        room.link = CheckupLink(kind: .wifi, ssid: "Example Cafe", subnet: "192.0.2.0/24")
        room.runner.start(withNetwork: true, inSamePlace: false)
        await room.time.pass { !room.runner.isRunning }
        #expect(room.sent == [])
        #expect(reasons(try #require(room.store.latest))[.network] == .networkChanged)
    }

    /// The name may go silent or come up at any moment: the same subnet is the same network.
    @Test func nameMissingOnOneSideIsNoOtherNetwork() async throws {
        for (before, after) in [("Guest Example", nil), (nil, "Guest Example")] as [(String?, String?)] {
            let room = FakeRoom()
            room.link.ssid = before
            await room.prepare()
            room.link.ssid = after
            room.runner.start(withNetwork: true, inSamePlace: false)
            await room.time.pass { !room.runner.isRunning }
            #expect(room.sent == ["net internet", "net access", "net scan"])
            let stay = try #require(room.store.latest)
            #expect(stay.isDone(.network))
            #expect(stay.network == StayNetwork(ssid: "Guest Example", subnet: "192.0.2.0/24"))
        }
        // Another subnet is another network, whatever is known of the names.
        let room = FakeRoom()
        await room.prepare()
        room.link = CheckupLink(kind: .wifi, subnet: "198.51.100.0/24")
        room.runner.start(withNetwork: true, inSamePlace: false)
        await room.time.pass { !room.runner.isRunning }
        #expect(room.sent == [])
        #expect(reasons(try #require(room.store.latest))[.network] == .networkChanged)
    }

    /// The name in the record is the one the person was asked about, whatever the phone says by the time of the scan.
    @Test func networkIsNamedAsThePersonWasAsked() async throws {
        func network(_ change: (FakeRoom) -> Void) async throws -> StayNetwork? {
            let room = FakeRoom()
            await room.prepare()
            change(room)
            room.runner.start(withNetwork: true, inSamePlace: false)
            await room.time.pass { !room.runner.isRunning }
            return try #require(room.store.latest).network
        }
        let asked = StayNetwork(ssid: "Guest Example", subnet: "192.0.2.0/24")
        #expect(try await network { $0.link.ssid = nil } == asked)
        #expect(try await network { $0.link = CheckupLink(kind: .wifi) } == asked)
        #expect(try await network { $0.linkTakes = 1_000 } == asked)
    }

    @Test func networkWithoutANameIsKnownByItsSubnet() async throws {
        let room = FakeRoom()
        room.link.ssid = nil
        let (stay, _) = try await room.check()
        #expect(stay.isDone(.network))
        #expect(stay.network == StayNetwork(subnet: "192.0.2.0/24"))
    }

    /// iOS asks about the local network in the middle, and the answer may take a while.
    @Test func networkIsLookedAtAgainAfterTheQuestion() async throws {
        let room = FakeRoom()
        room.onLocalNetwork = { room.link.ssid = "Example Cafe" }
        let (stay, _) = try await room.check()
        #expect(room.sent == ["net internet", "net access"])
        #expect(reasons(stay)[.network] == .networkChanged)
    }

    @Test func changeOfNetworkDropsWhatWasFoundOnIt() async throws {
        let room = FakeRoom()
        room.tags = [StayTag(kind: "tile", name: "Tile", rssi: -60)]
        await room.run { room.store.latest != nil || room.runner.facts.isDone(.network) }
        room.link = CheckupLink(kind: .wifi, ssid: "Example Cafe", subnet: "198.51.100.0/24")
        await room.time.pass { !room.runner.isRunning }
        let stay = try #require(room.store.latest)
        #expect(reasons(stay)[.network] == .networkChanged)
        #expect(stay.findings.map(\.signs) == [["trackerNearby"]])
        #expect(stay.swept == nil && stay.total == nil && stay.seen == nil)
        #expect(stay.network?.ssid == "Guest Example")
        #expect(stay.isDone(.trackers))
    }

    @Test func changeNoticedByTheScanDropsItsFindings() async throws {
        let room = FakeRoom()
        room.scan.trouble = .networkChanged
        let (stay, _) = try await room.check()
        #expect(reasons(stay)[.network] == .networkChanged)
        #expect(stay.findings.isEmpty)
    }

    /// The Wi‑Fi went away and came back, the same one.
    @Test func brokenConnectionLeavesTheFindings() async throws {
        for hosts in [[FakeRoom.camera], [FakeRoom.camera] + (100...250).map { StayHost(ip: "192.0.2.\($0)") }] {
            let room = FakeRoom()
            room.scan.hosts = hosts
            room.scan.trouble = .noAnswer
            let (stay, _) = try await room.check()
            #expect(reasons(stay)[.network] == .noAnswer)
            #expect(stay.findings.map(\.signs) == [["rtsp", "cameraName"]])
            #expect(stay.network?.ssid == "Guest Example")
        }
    }

    @Test func silenceAtTheEndLeavesTheFindings() async throws {
        let room = FakeRoom()
        await room.run { room.runner.facts.isDone(.network) }
        room.linkTakes = 200
        await room.time.pass { !room.runner.isRunning }
        let stay = try #require(room.store.latest)
        #expect(reasons(stay)[.network] == .noAnswer)
        #expect(stay.findings.count == 1)

        // The name alone went silent.
        let same = FakeRoom()
        await same.run { same.runner.facts.isDone(.network) }
        same.link.ssid = nil
        await same.time.pass { !same.runner.isRunning }
        #expect(try #require(same.store.latest).isDone(.network))
    }

    // MARK: Troubles

    @Test func networkWithoutIPv4() async throws {
        let room = FakeRoom()
        room.link.subnet = nil
        room.ipv6 = true
        let (stay, _) = try await room.check()
        #expect(room.sent == [])
        #expect(reasons(stay)[.network] == .ipv6Only)
        #expect(StayRules.verdict(stay) == .partial)
    }

    @Test func refusals() async throws {
        let room = FakeRoom()
        room.localNetwork = .denied
        room.radioTrouble = .noPermission
        let (stay, _) = try await room.check()
        #expect(!room.sent.contains("net scan"))
        #expect(reasons(stay) == [.network: .noPermission, .air: .noSensor, .trackers: .noPermission])
        // Nothing was checked and nothing found: shown, not kept.
        #expect(room.store.unsaved == stay)
        #expect(room.store.stays == [])
        room.radioTrouble = .bluetoothOff
        #expect(reasons(try await room.check().stay)[.trackers] == .bluetoothOff)
    }

    /// Until iOS has a clear yes every packet is dropped, and the network would look empty.
    @Test func questionAboutTheLocalNetworkIsWaitedFor() async throws {
        // Unknown.
        let unknown = FakeRoom()
        unknown.localNetwork = .undetermined
        #expect(reasons(try await unknown.check().stay)[.network] == .noPermission)
        #expect(unknown.sent == ["net internet", "net access"])

        // A late yes, in time.
        let late = FakeRoom()
        late.accessTakes = 70
        #expect(try await late.check().stay.isDone(.network))
        #expect(late.sent == ["net internet", "net access", "net scan"])

        // No answer while the step lasts; one that comes later starts nothing.
        let never = FakeRoom()
        never.accessTakes = 125
        let (stay, seconds) = try await never.check()
        #expect(reasons(stay)[.network] == .noPermission)
        #expect((120...122).contains(seconds))
        await never.time.pass { false }
        #expect(never.sent == ["net internet", "net access"])
        #expect(never.store.latest == stay)
    }

    /// The question itself may fail. Nobody has refused anything then, and it is asked again while the step lasts.
    @Test func failureToAskAboutTheLocalNetworkIsNoRefusal() async throws {
        let once = FakeRoom()
        once.accessFailures = 2
        #expect(try await once.check().stay.isDone(.network))
        #expect(once.sent == ["net internet", "net access", "net access", "net access", "net scan"])

        let always = FakeRoom()
        always.accessFailures = .max
        let (stay, seconds) = try await always.check()
        #expect(reasons(stay)[.network] == .noAnswer)
        #expect((120...122).contains(seconds))
        #expect(!always.sent.contains("net scan"))

        // On another network it is not asked any more.
        let moved = FakeRoom()
        moved.accessFailures = 1
        moved.onLocalNetwork = { moved.link.ssid = "Example Cafe" }
        #expect(reasons(try await moved.check().stay)[.network] == .networkChanged)
        #expect(moved.sent == ["net internet", "net access"])

        // Failed, then refused.
        let refused = FakeRoom()
        refused.accessFailures = 1
        refused.localNetwork = .denied
        #expect(reasons(try await refused.check().stay)[.network] == .noPermission)
    }

    /// Five seconds for each answer of the phone itself.
    @Test func phoneThatKeepsSilent() async throws {
        let first = FakeRoom()
        await first.prepare()
        first.linkTakes = 1_000
        first.runner.start(withNetwork: true, inSamePlace: false)
        await first.time.pass { first.runner.facts.blocks[.network] != nil }
        #expect(first.time.now == .seconds(5))
        #expect(first.runner.facts.blocks[.network] == .unchecked(stay: .noAnswer))
        #expect(first.sent == [])

        // Silent after the question about the local network.
        let later = FakeRoom()
        later.onLocalNetwork = { later.linkTakes = 1_000 }
        await later.run { later.runner.facts.blocks[.network] != nil }
        #expect(later.time.now <= .seconds(7))
        #expect(later.runner.facts.blocks[.network] == .unchecked(stay: .noAnswer))
        #expect(later.sent == ["net internet", "net access"])

        // It has not said which network it is on, so there was nothing to agree about.
        let never = FakeRoom()
        never.runner.start(withNetwork: true, inSamePlace: false)
        await never.time.pass { !never.runner.isRunning }
        #expect(reasons(try #require(never.store.latest))[.network] == .noAnswer)
        #expect(never.sent == [])

        let radio = FakeRoom()
        radio.radioTakes = 1_000
        let (stay, seconds) = try await radio.check(withNetwork: false)
        #expect(reasons(stay)[.trackers] == .noAnswer)
        #expect((5...6).contains(seconds))
    }

    /// Thirty seconds in all: what is in the way stops the count, and it goes on afterwards.
    @Test func bluetoothThatWentAwayAndCameBack() async throws {
        let room = FakeRoom()
        room.scanTakes = 60
        await room.run { room.time.now >= .seconds(20) }
        room.radioTrouble = .bluetoothOff
        await room.time.pass { room.time.now >= .seconds(40) }
        #expect(!room.runner.facts.isDone(.trackers))
        room.radioTrouble = nil
        await room.time.pass { room.time.now >= .seconds(48) }
        #expect(!room.runner.facts.isDone(.trackers))
        await room.time.pass { room.time.now >= .seconds(52) }
        #expect(room.runner.facts.isDone(.trackers))
        await room.time.pass { !room.runner.isRunning }
        #expect(try #require(room.store.latest).isDone(.trackers))
    }

    /// While the sensor or the scan is at work the run goes on, and Bluetooth may come back.
    @Test func bluetoothThatCameBackIsHeardOut() async throws {
        func seconds(_ room: FakeRoom) -> Double { room.time.now / .seconds(1) }
        // The network is ready by the time Bluetooth goes, and the sensor is lost as it comes back.
        let room = FakeRoom()
        room.scanTakes = 5
        room.hasSensor = true
        room.ignoresAsks = true
        await room.run { room.time.now >= .seconds(7) }
        room.radioTrouble = .bluetoothOff
        await room.time.pass { room.time.now >= .seconds(20) }
        #expect(room.runner.facts.isDone(.network))
        (room.radioTrouble, room.hasSensor) = (nil, false)
        await room.time.pass { !room.runner.isRunning }
        let stay = try #require(room.store.latest)
        #expect(stay.isDone(.trackers))
        #expect(reasons(stay) == [.air: .noAnswer])
        #expect((42...45).contains(seconds(room)))

        // It was off from the start.
        let late = FakeRoom()
        late.hasSensor = true
        late.ignoresAsks = true
        late.radioTrouble = .bluetoothOff
        await late.run(withNetwork: false) { late.time.now >= .seconds(31) }
        late.radioTrouble = nil
        await late.time.pass { late.time.now >= .seconds(33) }
        late.hasSensor = false
        await late.time.pass { !late.runner.isRunning }
        #expect(try #require(late.store.latest).isDone(.trackers))
        #expect((61...62).contains(seconds(late)))

        // With nothing else to do it is not waited for.
        let alone = FakeRoom()
        alone.radioTrouble = .bluetoothOff
        let (record, passed) = try await alone.check(withNetwork: false)
        #expect(reasons(record) == [.network: .notAgreed, .air: .noSensor, .trackers: .bluetoothOff])
        #expect(passed < 1)
    }

    @Test func lastTroubleOfBluetoothIsNamed() async throws {
        func room() async -> FakeRoom {
            let room = FakeRoom()
            room.hasSensor = true
            room.ignoresAsks = true
            room.radioTrouble = .bluetoothOff
            await room.run(withNetwork: false) { room.time.now >= .seconds(10) }
            return room
        }
        let changed = await room()
        changed.radioTrouble = .noPermission
        await changed.time.pass { !changed.runner.isRunning }
        #expect(reasons(try #require(changed.store.latest))[.trackers] == .noPermission)

        // Back again, and then stopped: that is why there was not enough.
        let stopped = await room()
        stopped.radioTrouble = nil
        await stopped.time.pass { stopped.time.now >= .seconds(15) }
        stopped.runner.stop()
        #expect(reasons(try #require(stopped.store.latest))[.trackers] == .stopped)
    }

    @Test func tagKeepsItsStrongestSignal() async throws {
        let room = FakeRoom()
        room.tags = [StayTag(kind: "tile", name: "Tile", rssi: -60)]
        await room.run(withNetwork: false) { room.time.now >= .seconds(5) }
        room.tags[0].rssi = -90
        await room.time.pass { room.time.now >= .seconds(10) }
        // Out of the list, and still heard in this check.
        room.tags = []
        await room.time.pass { !room.runner.isRunning }
        #expect(try #require(room.store.latest).findings.map(\.rssi) == [-60])
        // The next check begins anew.
        #expect(try await room.check(withNetwork: false).stay.findings.isEmpty)
    }

    /// The time ran out, but the VPN was there from the start.
    @Test func vpnIsNamedEvenWhenTheTimeRanOut() async throws {
        for before in [true, false] {
            let room = FakeRoom()
            room.vpn = before
            room.scanTakes = 1_000
            room.known = StayNeighbours(hosts: [FakeRoom.camera], swept: 254, total: 254, isSwept: true)
            await room.run { room.sent.contains("net scan") }
            room.vpn = !before
            await room.time.pass { !room.runner.isRunning }
            let stay = try #require(room.store.latest)
            #expect(reasons(stay)[.network] == .vpn)
            #expect(stay.findings.count == 1)
        }
        // The scan's own trouble says less.
        let room = FakeRoom()
        room.vpn = true
        room.scan.trouble = .noAnswer
        #expect(reasons(try await room.check().stay)[.network] == .vpn)
        // Nobody was asked at all: the refusal alone is why.
        room.localNetwork = .denied
        #expect(reasons(try await room.check().stay)[.network] == .noPermission)
    }

    @Test func scanThatTakesTooLongLeavesWhatItHasFound() async throws {
        let room = FakeRoom()
        room.scanTakes = 1_000
        room.known = StayNeighbours(hosts: [FakeRoom.camera], swept: 254, total: 254, isSwept: true)
        let (stay, seconds) = try await room.check()
        #expect(reasons(stay)[.network] == .timedOut)
        #expect(stay.findings.count == 1)
        #expect(StayRules.verdict(stay) == .look)
        #expect((120...122).contains(seconds))
    }

    @Test func scanOfTheLANTabGoesFirst() async throws {
        let room = FakeRoom()
        room.isLANScanning = true
        await room.run { room.time.now >= .seconds(40) }
        #expect(room.sent == ["net internet"])
        room.isLANScanning = false
        await room.time.pass { !room.runner.isRunning }
        #expect(room.sent == ["net internet", "net access", "net scan"])
        #expect(try #require(room.store.latest).isDone(.network))

        let endless = FakeRoom()
        endless.isLANScanning = true
        #expect(reasons(try await endless.check().stay)[.network] == .timedOut)
        #expect(!endless.sent.contains("net scan"))
    }

    // MARK: Stopped

    @Test func stopKeepsWhatWasFound() async throws {
        let room = FakeRoom()
        room.known = StayNeighbours(hosts: [FakeRoom.camera], swept: 128, total: 254)
        room.tags = [StayTag(kind: "tile", name: "Tile", rssi: -60)]
        await room.run { room.sent.contains("net scan") }
        await room.time.settle()
        room.runner.stop()
        let stay = try #require(room.store.latest)
        #expect(!room.runner.isRunning)
        #expect(!room.isAwake)
        #expect(reasons(stay) == [.network: .stopped, .air: .noSensor, .trackers: .stopped])
        #expect(stay.findings.map(\.signs) == [["rtsp", "cameraName"], ["trackerNearby"]])
        #expect(room.store.isLatestSaved)
        // Whatever comes in later changes nothing.
        await room.time.pass { false }
        #expect(room.store.latest == stay)
        #expect(room.log.last == "endListening")
    }

    @Test func backgroundEndsTheRun() async throws {
        let room = FakeRoom()
        await room.run { room.sent.contains("net scan") }
        room.runner.interrupt()
        #expect(reasons(try #require(room.store.latest)) == [.network: .interrupted, .air: .noSensor, .trackers: .interrupted])
        // Not running: nothing to end.
        let last = room.store.latest
        room.runner.interrupt()
        #expect(room.store.latest == last)
    }

    // MARK: The room

    @Test func marksStayInTheSamePlaceOnly() async throws {
        let room = FakeRoom()
        await room.run { room.sent.contains("net scan") }
        room.store.mark(.lens, .ok)
        #expect(room.store.mark(.lens) == .ok)
        await room.time.pass { !room.runner.isRunning }
        #expect(room.store.latest?.mark(.lens) == .ok)
        room.store.mark(.sockets, .odd)
        #expect(StayRules.verdict(try #require(room.store.latest)) == .look)

        let again = try await room.check(inSamePlace: true).stay
        #expect(again.mark(.lens) == .ok)
        #expect(again.mark(.sockets) == .odd)
        let new = try await room.check(inSamePlace: false).stay
        #expect(new.room.isEmpty)
    }

    /// Without a hardware address nobody can tell that it is the same device.
    @Test func explainedIsNotCarriedOver() async throws {
        let room = FakeRoom()
        let stay = try await room.check().stay
        room.store.explain("1", in: stay.id, true)
        #expect(StayRules.verdict(try #require(room.store.latest)) == .quiet)
        #expect(StayRules.verdict(try await room.check(inSamePlace: true).stay) == .look)
    }

    // MARK: The sensor

    private func traffic(_ last: UInt8 = 1, up: UInt32 = 50_000, rssi: Int = -60) -> ClientTraffic {
        ClientTraffic(mac: BSSID(bytes: [0xAA, 0xBB, 0xCC, 0, 0, last]), bssid: BSSID(bytes: [0xAA, 0xBB, 0xCC, 0, 1, 0]), channel: 6, rssi: rssi,
                      listenMs: 1_000, upBytes: up, upFrames: 50, downBytes: 1_000, downFrames: 20, busySlots: 9)
    }

    @Test func threeScansInARow() async throws {
        let room = FakeRoom()
        room.hasSensor = true
        room.sweeps = [[traffic(rssi: -70)], [traffic(rssi: -65)], [traffic(rssi: -80)]]
        let (stay, seconds) = try await room.check(withNetwork: false)
        #expect(room.sent == [])
        #expect(stay.isDone(.air))
        #expect(stay.findings.map(\.signs) == [["stream"]])
        #expect(stay.findings.map(\.rssi) == [-65])
        #expect(stay.findings.map(\.rate) == [50_000])
        #expect(stay.findings.map(\.name) == [nil])
        #expect(room.asks == 3)
        #expect((30...32).contains(seconds))
        // By the sensor that is connected when it is shown.
        #expect(room.runner.hearsOnly24)
        room.hasSensor = false
        #expect(!room.runner.hearsOnly24)
    }

    @Test func twoScansAreNotEnough() async throws {
        let room = FakeRoom()
        room.hasSensor = true
        room.sweeps = [[traffic()], [traffic()], [], []]
        let stay = try await room.check(withNetwork: false).stay
        #expect(stay.isDone(.air))
        #expect(stay.findings.isEmpty)
    }

    /// One scan that missed it takes two more: five are asked for at most.
    @Test func oneMissedScan() async throws {
        let room = FakeRoom()
        room.hasSensor = true
        room.sweeps = [[traffic()], [traffic()], [], [traffic()], [traffic()]]
        let (stay, seconds) = try await room.check(withNetwork: false)
        #expect(stay.findings.map(\.signs) == [["stream"]])
        #expect(room.asks == 5)
        #expect((50...53).contains(seconds))
    }

    /// Another is asked for instead, within the five.
    @Test func scanCutShortDoesNotCount() async throws {
        let room = FakeRoom()
        room.hasSensor = true
        room.sweeps = [[traffic()]]
        room.torn = [1, 3]
        let (stay, seconds) = try await room.check(withNetwork: false)
        #expect(stay.isDone(.air))
        #expect(stay.findings.map(\.signs) == [["stream"]])
        #expect(room.asks == 5)
        #expect((38...42).contains(seconds))

        let few = FakeRoom()
        few.hasSensor = true
        few.sweeps = [[traffic()]]
        few.torn = [1, 2, 3]
        let short = try await few.check(withNetwork: false)
        #expect(reasons(short.stay)[.air] == .timedOut)
        #expect(short.stay.findings.isEmpty)
        #expect(few.asks == 5)
        #expect((125...126).contains(short.seconds))

        // One begun before the run was cut short: it is over all the same.
        let foreign = FakeRoom()
        foreign.hasSensor = true
        foreign.isSweeping = true
        foreign.sweeps = [[traffic()]]
        await foreign.run(withNetwork: false) { foreign.time.now >= .seconds(3) }
        #expect(foreign.asks == 0)
        foreign.isSweeping = false
        await foreign.time.pass { !foreign.runner.isRunning }
        #expect(foreign.asks == 3)
        #expect(try #require(foreign.store.latest).findings.count == 1)
    }

    /// The fourth and the fifth are for somebody who is not named yet.
    @Test func namedSenderNeedsNoMoreScans() async throws {
        let room = FakeRoom()
        room.hasSensor = true
        room.sweeps = [[traffic(1)], [traffic(1), traffic(2)], [traffic(1), traffic(2)], [traffic(2)]]
        let stay = try await room.check(withNetwork: false).stay
        #expect(room.asks == 4)
        #expect(stay.findings.count == 2)
    }

    @Test func scanBegunBeforeTheRunDoesNotCount() async throws {
        let room = FakeRoom()
        room.hasSensor = true
        room.isSweeping = true
        room.sweeps = [[traffic()], [traffic()], []]
        await room.run(withNetwork: false) { room.time.now >= .seconds(3) }
        #expect(room.asks == 0)
        room.finishSweep([traffic()])
        await room.time.pass { !room.runner.isRunning }
        let stay = try #require(room.store.latest)
        #expect(stay.isDone(.air))
        #expect(stay.findings.isEmpty)
    }

    /// The ESP32-C5 needs 29 seconds for both bands, and its own scan may be on when the check begins.
    @Test func sensorThatHearsBothBandsHasTheTime() async throws {
        let room = FakeRoom()
        room.hasSensor = true
        room.isSweeping = true
        room.sweepTakes = 29
        room.sweeps = [[traffic()]]
        await room.run(withNetwork: false) { room.time.now >= .seconds(29) }
        room.finishSweep([traffic()])
        await room.time.pass { !room.runner.isRunning }
        let stay = try #require(room.store.latest)
        #expect(stay.isDone(.air))
        #expect(stay.findings.count == 1)
    }

    /// The Wi‑Fi tab may have heard the same device at home.
    @Test func countBeginsAnewEachTime() async throws {
        let room = FakeRoom()
        room.hasSensor = true
        room.sweeps = [[traffic()], [traffic()], [traffic()], []]
        #expect(try await room.check(withNetwork: false).stay.findings.count == 1)
        #expect(try await room.check(withNetwork: false).stay.findings.isEmpty)
    }

    @Test func sensorThatCannot() async throws {
        let old = FakeRoom()
        old.hasSensor = true
        old.countsClients = false
        let stay = try await old.check(withNetwork: false).stay
        #expect(reasons(stay)[.air] == .sensorOld)
        #expect(old.asks == 1)

        let lost = FakeRoom()
        lost.hasSensor = true
        lost.sweeps = [[traffic()]]
        await lost.run(withNetwork: false) { lost.asks == 2 }
        lost.hasSensor = false
        await lost.time.pass { !lost.runner.isRunning }
        #expect(reasons(try #require(lost.store.latest))[.air] == .noAnswer)

        let silent = FakeRoom()
        silent.hasSensor = true
        silent.ignoresAsks = true
        let (record, seconds) = try await silent.check(withNetwork: false)
        #expect(reasons(record)[.air] == .timedOut)
        #expect((125...126).contains(seconds))
        // The sensor is an extra: without it the tags alone decide.
        #expect(record.isDone(.trackers))
    }
}

struct SensorSweepTests {
    private func finish(_ id: UInt16, clients: Int?) -> SensorProtocol.Message {
        .scanFinished(scanID: id, count: 0, duration: .seconds(5), stationCount: 0, probeCount: 0, clientCount: clients)
    }

    /// Only a whole scan says who was there, and only a sensor that counts by client says who sends.
    @Test func onlyWholeScansCount() {
        let store = NetworkStore()
        store.handle(finish(1, clients: 0))
        #expect(store.lastSweep == nil)
        store.handle(.scanStarted(scanID: 2))
        #expect(store.lastSweep == nil)
        store.handle(finish(2, clients: 0))
        #expect(store.lastSweep == NetworkStore.Sweep(number: 1, countsClients: true, traffic: []))
        store.handle(.scanStarted(scanID: 3))
        store.handle(finish(3, clients: nil))
        #expect(store.lastSweep == NetworkStore.Sweep(number: 2, countsClients: false, traffic: []))
        store.clear()
        #expect(store.lastSweep == nil)
    }
}
