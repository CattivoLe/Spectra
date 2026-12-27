import Foundation
import Testing
@testable import Spectra

/// Two cameras of one model give out one maker's name, and only one is labelled. The cases have the same names in
/// DeviceLabelsSameNameTest.kt.
struct DeviceLabelsSameNameTests {
    private let defaults = UserDefaults(suiteName: "labels-\(UUID().uuidString)")!
    private let hall = DeviceLabel(name: "Hall", trust: .trusted), yard = DeviceLabel(name: "Yard", trust: .trusted)

    /// `number` is the end of its hardware address, `last` of its IP address.
    private func camera(_ number: Int, at last: Int, mac: Bool) -> LANDevice {
        LANDevice(ipAddress: "192.0.2.\(last)", macAddress: mac ? MACAddress(string: "AA:BB:CC:00:00:0\(number)") : nil, hostnames: ["ipcam.local"])
    }

    /// As a scan does, after a restart.
    @discardableResult
    private func scan(_ devices: LANDevice...) -> DeviceLabels {
        let labels = DeviceLabels(defaults: defaults)
        labels.apply(to: devices)
        return labels
    }

    @Test(arguments: [false, true]) func secondOneIsNotTrusted(mac: Bool) {
        let first = camera(2, at: 20, mac: mac), second = camera(3, at: 21, mac: mac)
        scan(first).set(hall, for: first)
        let labels = scan(second, first)
        #expect(first.trust == .trusted)
        #expect(second.trust == .unknown)
        #expect(second.customName == nil)
        #expect(labels.label(for: second) == nil)
        // So the checkup reports it.
        let known = CheckupSample.known(devices: [CheckupKnownDevice(prints: first.fingerprints, firstSeen: 1_000, lastSeen: 1_000)])
        let actions = CheckupRules.actions(CheckupSample.facts([first, second].map { CheckupHost($0) }), known: known)
        #expect(actions.first { $0.knownRule == .newDevice }?.subjects.map(\.ip) == ["192.0.2.21"])
    }

    @Test(arguments: [false, true]) func eachKeepsItsOwnLabel(mac: Bool) {
        let first = camera(2, at: 20, mac: mac), second = camera(3, at: 21, mac: mac)
        scan(first, second).set(hall, for: first)
        scan(first, second).set(yard, for: second)
        #expect([first, second].map(\.customName) == ["Hall", "Yard"])
        let labels = scan(second, first)
        #expect([first, second].map(\.customName) == ["Hall", "Yard"])
        labels.set(DeviceLabel(), for: second)
        scan(first, second)
        #expect([first, second].map(\.customName) == ["Hall", nil])
    }

    @Test(arguments: [false, true]) func movedOneKeepsItsLabel(mac: Bool) {
        let first = camera(2, at: 20, mac: mac)
        scan(first).set(hall, for: first)
        let moved = camera(2, at: 35, mac: mac), bare = camera(2, at: 36, mac: false)
        scan(moved)
        #expect(moved.customName == "Hall")
        scan(bare)
        #expect(bare.customName == "Hall")
    }

    /// It moved, another one came, and nothing tells which of them was labelled. The label given again is of one only.
    @Test func inDoubtNeitherIsTrusted() {
        let old = camera(2, at: 20, mac: false), first = camera(2, at: 35, mac: false), second = camera(3, at: 21, mac: false)
        scan(old).set(hall, for: old)
        let labels = scan(first, second)
        #expect([first, second].map(\.trust) == [.unknown, .unknown])
        labels.set(hall, for: first)
        scan(first, second)
        #expect([first, second].map(\.customName) == ["Hall", nil])
    }

    /// Better no name than the other one's.
    @Test func bothMovedDoNotSwapLabels() {
        let first = camera(2, at: 20, mac: false), second = camera(3, at: 21, mac: false)
        scan(first, second).set(hall, for: first)
        scan(first, second).set(yard, for: second)
        let moved = [camera(3, at: 35, mac: false), camera(2, at: 36, mac: false)]
        scan(moved[0], moved[1])
        #expect(moved.map(\.customName) == [nil, nil])
    }

    @Test func otherHardwareAddressIsAnotherDevice() {
        let first = camera(2, at: 20, mac: true), second = camera(3, at: 20, mac: true)
        scan(first).set(hall, for: first)
        scan(second)
        #expect(second.trust == .unknown)
    }

    /// Labels saved before they said whose they are.
    @Test(arguments: [false, true]) func labelsSavedBeforeAreToldApartToo(mac: Bool) throws {
        let first = camera(2, at: 20, mac: mac), second = camera(3, at: 21, mac: mac), moved = camera(2, at: 35, mac: mac)
        defaults.set(try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: first.fingerprints.map { ($0, hall) })), forKey: "deviceLabels")
        scan(moved)
        #expect(moved.customName == "Hall")
        let labels = scan(second, first)
        #expect([first, second].map(\.customName) == ["Hall", nil])
        labels.set(yard, for: second)
        scan(second, first)
        #expect([first, second].map(\.customName) == ["Hall", "Yard"])
    }
}
