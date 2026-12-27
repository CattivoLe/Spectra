import Foundation
import Testing
@testable import Spectra

/// Two cameras of one model give out one maker's name. The cases have the same names in CheckupSameNameTest.kt.
struct CheckupSameNameTests {
    private typealias Sample = CheckupSample

    private let store = CheckupStore(file: FileManager.default.temporaryDirectory.appending(path: "same-name-\(UUID().uuidString).json"))

    /// `number` is the end of its hardware address, `last` of its IP address.
    private func camera(_ number: Int, at last: Int, mac: Bool, telnet: Bool = false, rtsp: Bool = false) -> CheckupHost {
        var risks: [RiskCode: [Int]] = [:]
        if telnet { risks[.telnet] = [23] }
        if rtsp { risks[.rtsp] = [554] }
        var host = Sample.host(last, kind: .camera, trust: .unknown, risks: risks)
        host.name = "ipcam"
        host.prints = (mac ? ["mac:AA:BB:CC:00:00:0\(number)"] : []) + ["name:ipcam", "ip:192.0.2.\(last)"]
        return host
    }

    @discardableResult
    private func run(_ time: Int, _ hosts: CheckupHost...) -> Checkup {
        store.record(Sample.facts(hosts), startedAt: Date(milliseconds: time), finishedAt: Date(milliseconds: time + 10))
    }

    private func new(_ checkup: Checkup) -> [String?] {
        checkup.actions.first { $0.knownRule == .newDevice }?.subjects.map(\.ip) ?? []
    }

    @Test(arguments: [false, true]) func secondOneIsNew(mac: Bool) {
        run(100, camera(2, at: 20, mac: mac))
        // It stays news until the person marks it.
        for time in [200, 300] {
            #expect(new(run(time, camera(2, at: 20, mac: mac), camera(3, at: 21, mac: mac))) == ["192.0.2.21"])
        }
        #expect(store.networks[0].devices.map(\.prints) == [camera(2, at: 20, mac: mac).prints, camera(3, at: 21, mac: mac).prints])
        #expect(store.networks[0].devices.map(\.firstSeen) == [110, 210])
    }

    @Test(arguments: [false, true]) func orderOfTheListDoesNotMatter(mac: Bool) {
        run(100, camera(2, at: 20, mac: mac))
        #expect(new(run(200, camera(3, at: 21, mac: mac), camera(2, at: 20, mac: mac))) == ["192.0.2.21"])
    }

    @Test(arguments: [false, true]) func bothFromTheStartAreNotNew(mac: Bool) {
        run(100, camera(2, at: 20, mac: mac), camera(3, at: 21, mac: mac))
        #expect(store.networks[0].devices.count == 2)
        #expect(new(run(200, camera(2, at: 20, mac: mac), camera(3, at: 21, mac: mac))) == [])
        // One moved, then both.
        #expect(new(run(300, camera(2, at: 20, mac: mac), camera(3, at: 35, mac: mac))) == [])
        #expect(new(run(400, camera(2, at: 40, mac: mac), camera(3, at: 41, mac: mac))) == [])
        #expect(store.networks[0].devices.count == 2)
    }

    @Test(arguments: [false, true]) func movedOneIsNotNew(mac: Bool) {
        run(100, camera(2, at: 20, mac: mac))
        #expect(new(run(200, camera(2, at: 35, mac: mac))) == [])
        // The hardware address is not seen every time.
        #expect(new(run(300, camera(2, at: 36, mac: !mac))) == [])
        #expect(store.networks[0].devices.count == 1)
    }

    @Test(arguments: [false, true]) func hidingOneDoesNotHideTheOther(mac: Bool) throws {
        let first = run(100, camera(2, at: 20, mac: mac, telnet: true))
        store.hide(try #require(first.actions.first { $0.knownRule == .telnet }))
        func isHidden(_ checkup: Checkup) -> Bool? { checkup.actions.first { $0.knownRule == .telnet }?.isHidden }
        #expect(isHidden(run(200, camera(2, at: 35, mac: mac, telnet: true))) == true)
        #expect(isHidden(run(300, camera(2, at: 20, mac: mac, telnet: true), camera(3, at: 21, mac: mac, telnet: true))) == false)
        // The hidden one is on the network and fixed: this is the other.
        #expect(isHidden(run(400, camera(2, at: 20, mac: mac), camera(3, at: 21, mac: mac, telnet: true))) == false)
    }

    @Test(arguments: [false, true]) func problemWentFromOneToTheOther(mac: Bool) throws {
        run(100, camera(2, at: 20, mac: mac, telnet: true, rtsp: true), camera(3, at: 21, mac: mac, rtsp: true))
        let now = run(200, camera(2, at: 20, mac: mac, rtsp: true), camera(3, at: 21, mac: mac, telnet: true, rtsp: true))
        let change = try #require(store.comparison(of: now))
        #expect(change.fixed.map(\.subject?.ip) == ["192.0.2.20"])
        #expect(change.new.map(\.subject?.ip) == ["192.0.2.21"])
        #expect(change.gone == [])
    }

    @Test(arguments: [false, true]) func oneThatLeftIsNotFixed(mac: Bool) throws {
        run(100, camera(2, at: 20, mac: mac, telnet: true), camera(3, at: 21, mac: mac))
        let change = try #require(store.comparison(of: run(200, camera(3, at: 21, mac: mac))))
        #expect(change.fixed == [])
        #expect(change.gone.map(\.subject?.ip) == ["192.0.2.20"])
    }

    /// Only one of them is there, even at the same address: by the hardware address it is another one.
    @Test func replacedOneIsNew() throws {
        let first = run(100, camera(2, at: 20, mac: true, telnet: true))
        store.hide(try #require(first.actions.first { $0.knownRule == .telnet }))
        let now = run(200, camera(3, at: 20, mac: true, telnet: true))
        #expect(new(now) == ["192.0.2.20"])
        #expect(now.actions.first { $0.knownRule == .telnet }?.isHidden == false)
        let change = try #require(store.comparison(of: now))
        #expect(change.new.map(\.rule) == [.telnet, .newDevice])
        #expect(store.networks[0].devices.count == 2)
    }

    /// Both have moved, and nothing tells which one was hidden.
    @Test func hiddenOneInDoubtIsShown() throws {
        let first = run(100, camera(2, at: 20, mac: false, telnet: true))
        store.hide(try #require(first.actions.first { $0.knownRule == .telnet }))
        for hosts in [[camera(2, at: 35, mac: false), camera(3, at: 36, mac: false, telnet: true)],
                      [camera(3, at: 35, mac: false, telnet: true), camera(2, at: 36, mac: false)]] {
            let actions = CheckupRules.actions(Sample.facts(hosts), known: nil)
            let telnet = try #require(actions.first { $0.knownRule == .telnet })
            #expect(!CheckupRules.isCovered(telnet, on: Sample.home, by: store.hidden, among: hosts))
        }
    }

    /// Two cameras kept as one device, as it was before they were told apart.
    @Test func devicesKeptAsOneComeApart() {
        let merged = CheckupKnownDevice(prints: ["mac:AA:BB:CC:00:00:03", "mac:AA:BB:CC:00:00:02", "name:ipcam", "ip:192.0.2.21"], firstSeen: 1, lastSeen: 1)
        let cameras = [camera(2, at: 20, mac: true), camera(3, at: 21, mac: true)]
        let apart = CheckupRules.devices([merged], seeing: cameras, at: 5)
        #expect(apart.map(\.prints) == [cameras[1].prints, cameras[0].prints])
        #expect(apart.map(\.firstSeen) == [1, 5])
        #expect(CheckupRules.devices(apart, seeing: cameras.reversed(), at: 9).map(\.prints) == apart.map(\.prints))
    }

    /// Behind a repeater devices share its hardware address: each is still itself, and a third one is not told from them.
    @Test func oneHardwareAddressStandsForSeveral() {
        func device(_ name: String, _ last: Int) -> [String] { ["mac:AA:BB:CC:00:00:09", "name:\(name)", "ip:192.0.2.\(last)"] }
        let known = [device("lamp", 20), device("plug", 21)]
        #expect(CheckupRules.match([device("plug", 30), device("lamp", 20)], to: known) == [1, 0])
        #expect(CheckupRules.match([device("lamp", 20), device("plug", 21), device("lock", 22)], to: known) == [0, 1, 0])
    }

    /// The button of an action leads to its own device, whatever the order of the list.
    @Test(arguments: [false, true]) func surestMatchWins(mac: Bool) {
        let list = [camera(2, at: 20, mac: mac).prints, camera(3, at: 21, mac: mac).prints]
        #expect(CheckupRules.index(of: list[1], in: list) == 1)
        #expect(CheckupRules.index(of: ["name:ipcam", "ip:192.0.2.21"], in: list) == 1)
    }
}
