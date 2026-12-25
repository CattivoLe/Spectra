import Foundation
import Testing
@testable import Spectra

struct BLEKindTests {
    @Test(arguments: [
        ("Mi Smart Band 8", DeviceArt.band), ("Galaxy Watch6 (3F2A)", .watch), ("Galaxy Buds2 Pro", .earbuds), ("Galaxy S24", .phone), ("Galaxy Fit3 (0A1B)", .band), ("Galaxy Book4", .laptop),
        ("JBL Flip 6", .speaker), ("JBL Tune 520BT", .headphones), ("[TV] Samsung 7 Series", .tv), ("MX Master 3S", .mouse),
        ("Keychron K2", .keyboard), ("DualSense Wireless Controller", .gamepad), ("ELK-BLEDOM", .bulb), ("MacBook Air — Анна", .laptop),
        ("WH-1000XM5", .headphones), ("Apple TV", .box), ("Polar H10 7A1B2C3D", .band), ("Яндекс Станция", .speaker),
    ])
    func theNameTells(name: String, art: DeviceArt) {
        #expect(BLEKind.art(name: name) == art)
    }

    @Test(arguments: ["Matvey", "Bandwidth", "LE_123456", "Watchman's gate", "N0CTX", ""])
    func aWordInsideAnotherTellsNothing(name: String) {
        #expect(BLEKind.art(name: name) == nil)
    }

    @Test func servicesTellForTheNameless() {
        #expect(BLEKind.art(services: ["180F", "180D"]) == .band)
        #expect(BLEKind.art(services: ["1812"]) == .keyboard)
        #expect(BLEKind.art(services: ["180F", "180A"]) == nil)
    }

    @Test func windowsNamesItsMachine() {
        #expect(BLEKind.art(microsoftBeacon: Data([0x01, 0x0F, 0x22])) == .laptop)
        #expect(BLEKind.art(microsoftBeacon: Data([0x01, 0x29, 0x22])) == .desktop)
        #expect(BLEKind.art(microsoftBeacon: Data([0x03, 0x00])) == nil)
        #expect(BLEKind.art(microsoftBeacon: Data([0x01])) == nil)
    }

    @Test func onlyAMakerOfOneThingTells() {
        #expect(BLEKind.art(company: "Garmin International, Inc.") == .watch)
        #expect(BLEKind.art(company: "Samsung Electronics Co. Ltd.") == nil)
    }

    @MainActor @Test func theDevicePutsItTogether() {
        let device = BLEDevice(id: UUID(), rssi: -60, seen: .now)
        device.companyName = "Xiaomi Inc."
        #expect(device.art == .unknown)
        device.localName = "Mi Smart Band 8"
        #expect(device.art == .band)
    }
}
