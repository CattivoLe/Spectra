import Foundation
import Testing
@testable import Spectra

/// Two cameras of one model give out one maker's name: the second one is new to the network. The cases have the same
/// names in KnownHostsSameNameTest.kt.
struct KnownHostsSameNameTests {
    private let defaults = UserDefaults(suiteName: "known-hosts-\(UUID().uuidString)")!
    private let network = "lan:net:192.0.2.0/24"

    /// `number` is the end of its hardware address, `last` of its IP address.
    private func device(_ number: Int, at last: Int, mac: Bool, name: String? = "ipcam.local") -> LANDevice {
        LANDevice(ipAddress: "192.0.2.\(last)", macAddress: mac ? MACAddress(string: "AA:BB:CC:00:00:0\(number)") : nil, hostnames: name.map { [$0] } ?? [])
    }

    /// The new ones of a scan, after a restart.
    @discardableResult
    private func scan(_ day: Double, _ devices: LANDevice...) -> [String] {
        KnownHosts(defaults: defaults).classify(devices, network: network, now: Date(timeIntervalSince1970: day * 86_400)).newIPs
    }

    @Test(arguments: [false, true]) func secondOneIsNew(mac: Bool) {
        scan(1, device(2, at: 20, mac: mac))
        let second = device(3, at: 21, mac: mac)
        #expect(scan(2, second, device(2, at: 20, mac: mac)) == ["192.0.2.21"])
        #expect(second.isNew)
        // Known from now on.
        #expect(scan(3, device(2, at: 20, mac: mac), device(3, at: 21, mac: mac)) == [])
    }

    @Test(arguments: [false, true]) func bothFromTheStartAreNotNew(mac: Bool) {
        scan(1, device(2, at: 20, mac: mac), device(3, at: 21, mac: mac))
        #expect(scan(2, device(2, at: 20, mac: mac), device(3, at: 21, mac: mac)) == [])
        // One moved, then both.
        #expect(scan(3, device(2, at: 20, mac: mac), device(3, at: 35, mac: mac)) == [])
        #expect(scan(4, device(2, at: 40, mac: mac), device(3, at: 41, mac: mac)) == [])
    }

    @Test(arguments: [false, true]) func movedOneIsNotNewAndItsOldAddressIsFree(mac: Bool) {
        scan(1, device(2, at: 20, mac: mac))
        #expect(scan(2, device(2, at: 35, mac: mac)) == [])
        #expect(scan(3, device(2, at: 35, mac: mac), device(3, at: 20, mac: mac)) == ["192.0.2.20"])
    }

    @Test func replacedOneIsNew() {
        scan(1, device(2, at: 20, mac: true))
        #expect(scan(2, device(3, at: 20, mac: true)) == ["192.0.2.20"])
        #expect(scan(3, device(2, at: 20, mac: true)) == [])
    }

    @Test(arguments: [false, true]) func firstSeenIsItsOwn(mac: Bool) {
        let first = device(2, at: 20, mac: mac), second = device(3, at: 21, mac: mac)
        scan(1, first)
        scan(2, first, second)
        let known = KnownHosts(defaults: defaults)
        #expect(known.firstSeen(first, network: network) == Date(timeIntervalSince1970: 86_400))
        #expect(known.firstSeen(second, network: network) == Date(timeIntervalSince1970: 2 * 86_400))
    }

    /// The name may have come late: a known address is still enough for one that is not told to be another.
    @Test func otherNameAtAKnownAddressIsNotNew() {
        scan(1, device(2, at: 20, mac: false, name: "lamp"))
        #expect(scan(2, device(2, at: 20, mac: false, name: "plug")) == [])
        #expect(scan(3, device(2, at: 20, mac: false, name: "plug"), device(3, at: 40, mac: false, name: "lamp")) == [])
    }

    /// What was kept before told no device from another. One that was away during the first scan since is still known.
    @Test(arguments: [false, true]) func memorySavedBeforeStillCounts(mac: Bool) throws {
        let first = device(2, at: 20, mac: mac), away = device(4, at: 30, mac: mac, name: "phone-of-guest")
        let day = Date(timeIntervalSince1970: 86_400)
        var old = KnownHosts.Network(baselineAt: day)
        for print in first.fingerprints + away.fingerprints { old.firstSeen[print] = day }
        defaults.set(try JSONEncoder().encode([network: old]), forKey: KnownHosts.storageKey)
        #expect(scan(2, device(3, at: 21, mac: mac), first) == ["192.0.2.21"])
        #expect(scan(3, first, device(4, at: 41, mac: mac, name: "phone-of-guest")) == [])
        #expect(scan(4, first, device(3, at: 21, mac: mac), away) == [])
    }
}
