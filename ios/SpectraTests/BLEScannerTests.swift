import Foundation
import Testing
@testable import Spectra

struct BLEScannerTests {
    /// The demo devices stand in for the radio the simulator lacks. No awaits: the switch is one for the whole app.
    @MainActor
    @Test func checkupGivesThePauseBack() {
        UserDefaults.standard.set(true, forKey: "screenshotDemo")
        defer { UserDefaults.standard.removeObject(forKey: "screenshotDemo") }
        let scanner = BLEScanner()
        scanner.start()
        scanner.stop()
        #expect(!scanner.isHearing)
        scanner.listenForCheckup()
        #expect(scanner.isHearing)
        // Leaving the Bluetooth tab does not end the checkup's listening.
        scanner.leave()
        #expect(scanner.isHearing)
        scanner.endCheckupListening()
        #expect(!scanner.isHearing)
        scanner.resumeUnlessPaused()
        #expect(!scanner.isHearing)
        #expect(!scanner.isScanning)

        // Somebody listening on the tab goes on listening after the checkup.
        scanner.start()
        scanner.listenForCheckup()
        scanner.endCheckupListening()
        #expect(scanner.isScanning)
        #expect(scanner.isHearing)
        scanner.stop()
        #expect(!scanner.isHearing)
    }

    /// Stop on the tab, while the checkup listens: the tab rests, its list stands still, and the checkup hears on.
    @MainActor
    @Test func stopOnTheTabIsNotAStopOfTheCheckup() throws {
        UserDefaults.standard.set(true, forKey: "screenshotDemo")
        defer { UserDefaults.standard.removeObject(forKey: "screenshotDemo") }
        let scanner = BLEScanner()
        let store = NetworkStore()
        let checks = CheckupChecks.app(lan: LANScanner(), ble: scanner, networks: store, sensor: SensorLink(store: store, history: HistoryStore()))
        let tile = BLEFields(serviceData: ["FEED": Data([1, 2])]), first = UUID(), second = UUID()
        scanner.resumeUnlessPaused()
        scanner.listenForCheckup()
        scanner.absorb(tile, from: first, peripheralName: nil, rssi: -60)

        scanner.stop()
        #expect(scanner.state == .idle)
        #expect(scanner.isHearing)
        #expect(checks.listeningTrouble() == nil)
        scanner.absorb(tile, from: first, peripheralName: "Example Tag", rssi: -40)
        scanner.absorb(tile, from: second, peripheralName: nil, rssi: -50)
        let row = try #require(scanner.devices[first])
        #expect(scanner.devices.count == 1)
        #expect(row.packetCount == 1)
        #expect(row.peripheralName == nil)
        #expect(checks.tags().count == 2)
        #expect(scanner.heard[first]?.packetCount == 2)

        // The checkup is over: the radio is off, the pause is still there, and the list has not moved.
        scanner.endCheckupListening()
        #expect(!scanner.isHearing)
        #expect(scanner.state == .idle)
        #expect(scanner.devices.count == 1)

        // Out of sight it takes in what was heard; back again it is still paused.
        scanner.leave()
        #expect(scanner.devices.count == 2)
        #expect(scanner.devices[first]?.peripheralName == "Example Tag")
        scanner.resumeUnlessPaused()
        #expect(scanner.state == .idle)
        #expect(!scanner.isHearing)
    }

    @MainActor
    @Test func pausedTabOpenedDuringTheCheckupStandsStill() {
        UserDefaults.standard.set(true, forKey: "screenshotDemo")
        defer { UserDefaults.standard.removeObject(forKey: "screenshotDemo") }
        let scanner = BLEScanner()
        scanner.resumeUnlessPaused()
        scanner.stop()
        scanner.leave()
        scanner.listenForCheckup()
        scanner.absorb(BLEFields(localName: "Example 1"), from: UUID(), peripheralName: nil, rssi: -60)
        #expect(scanner.devices.count == 1)
        scanner.resumeUnlessPaused()
        #expect(scanner.state == .idle)
        scanner.absorb(BLEFields(localName: "Example 2"), from: UUID(), peripheralName: nil, rssi: -60)
        #expect(scanner.devices.count == 1)
        // Scan brings it up to date at once.
        scanner.start()
        #expect(scanner.isScanning)
        #expect(scanner.devices.count == 2)
        scanner.endCheckupListening()
        #expect(scanner.isHearing)
        scanner.clear()
        scanner.stop()
        #expect(!scanner.isHearing)
    }

    @Test func aCopyOfADeviceGoesItsOwnWay() {
        let start = Date.now
        let device = BLEDevice(id: UUID(), rssi: -60, seen: start)
        let packet = BLEAdvertisement.parse(BLEFields(localName: "Example", manufacturerData: Data([0x4C, 0x00, 0x10, 0x01, 0x0B]), serviceUUIDs: ["180F"],
                                                      serviceData: ["FEED": Data([1])], txPower: -12, isConnectable: true))
        for second in 1...3 { device.absorb(packet, peripheralName: "Example Tag", rssi: -40, at: start.addingTimeInterval(Double(second))) }
        let copy = BLEDevice(copying: device)
        for (a, b) in zip(Mirror(reflecting: device).children, Mirror(reflecting: copy).children) where a.label != "_$observationRegistrar" {
            #expect(String(describing: a.value) == String(describing: b.value), "\(a.label ?? "")")
        }
        copy.absorb(packet, peripheralName: nil, rssi: -40, at: start.addingTimeInterval(60))
        #expect(device.lastSeen == start.addingTimeInterval(3))
        #expect(copy.presentFor(at: start.addingTimeInterval(60)) == 60)
    }

    @Test func companyAndServiceNames() {
        #expect(BLENumbers.company(id: 0x004C) == "Apple, Inc.")
        #expect(BLENumbers.company(id: 0x00E0) == "Google")
        #expect(BLENumbers.company(id: 0x02E5) == "Espressif Systems (Shanghai) Co., Ltd.")
        #expect(BLENumbers.serviceName(uuid: "180F") == "Battery Service")
        #expect(BLENumbers.serviceName(uuid: "0000180d-0000-1000-8000-00805f9b34fb") == "Heart Rate")
        #expect(BLENumbers.serviceName(uuid: "FE2C") == "Fast Pair Service")
        #expect(BLENumbers.canonical("0000180F-0000-1000-8000-00805F9B34FB") == "180F")
    }

    @Test func airPodsProBattery() {
        let advertisement = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([
            0x4C, 0x00, 0x07, 0x06, 0x01, 0x0E, 0x20, 0x55, 0x98, 0x70,
        ])))
        #expect(advertisement.companyName == "Apple, Inc.")
        guard case .proximity(let pairing) = advertisement.apple.first else {
            Issue.record("expected proximity pairing")
            return
        }
        #expect(pairing.modelID == 0x0E20)
        #expect(pairing.modelName == "AirPods Pro")
        #expect(pairing.leftBattery == 80)
        #expect(pairing.rightBattery == 90)
        #expect(pairing.caseBattery == 0)
        #expect(pairing.leftCharging)
        #expect(pairing.rightCharging)
        #expect(pairing.caseCharging)
    }

    @Test func missingBudIsNotABatteryReading() {
        let advertisement = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([
            0x4C, 0x00, 0x07, 0x06, 0x01, 0x0E, 0x20, 0x55, 0x9F, 0x4F,
        ])))
        guard case .proximity(let pairing) = advertisement.apple.first else {
            Issue.record("expected proximity pairing")
            return
        }
        #expect(pairing.rightBattery == 90)
        #expect(pairing.leftBattery == nil)
        #expect(pairing.caseBattery == nil)
        #expect(pairing.caseCharging)
        #expect(!pairing.leftCharging)
        #expect(!pairing.rightCharging)
    }

    @Test func iBeacon() {
        let advertisement = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([
            0x4C, 0x00, 0x02, 0x15,
            0xE2, 0xC5, 0x6D, 0xB5, 0xDF, 0xFB, 0x48, 0xD2,
            0xB0, 0x60, 0xD0, 0xF5, 0xA7, 0x10, 0x96, 0xE0,
            0x00, 0x01, 0x00, 0x02, 0xC5,
        ])))
        guard case .iBeacon(let uuid, let major, let minor, let power) = advertisement.apple.first else {
            Issue.record("expected an iBeacon")
            return
        }
        #expect(uuid == UUID(uuidString: "E2C56DB5-DFFB-48D2-B060-D0F5A71096E0"))
        #expect(major == 1)
        #expect(minor == 2)
        #expect(power == -59)
    }

    @Test func nearbyInfoAndHandoffShareOneAdvertisement() {
        let advertisement = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([
            0x4C, 0x00,
            0x10, 0x01, 0x0B,
            0x0C, 0x01, 0x00,
        ])))
        #expect(advertisement.apple.count == 2)
        guard case .nearbyInfo(let activity) = advertisement.apple[0] else {
            Issue.record("expected Nearby Info")
            return
        }
        #expect(activity == .active)
        guard case .handoff = advertisement.apple[1] else {
            Issue.record("expected Handoff")
            return
        }
    }

    @Test func truncatedMessageIsDropped() {
        let advertisement = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([
            0x4C, 0x00, 0x10, 0x05, 0x0B,
        ])))
        #expect(advertisement.companyID == 0x004C)
        #expect(advertisement.apple.isEmpty)
    }

    @Test func otherCompaniesStayUnparsed() {
        let advertisement = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([0xE0, 0x00, 0xAA])))
        #expect(advertisement.companyName == "Google")
        #expect(advertisement.manufacturerPayload == Data([0xAA]))
        #expect(advertisement.apple.isEmpty)
        let reserved = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([0xFF, 0xFF])))
        #expect(reserved.companyID == 0xFFFF)
        #expect(reserved.apple.isEmpty)
    }

    @Test func homeKitAndHeySiriNameTheProduct() {
        let light = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([
            0x4C, 0x00, 0x06, 0x09,
            0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x05, 0x00,
        ])))
        guard case .homeKit(let category) = light.apple.first else {
            Issue.record("expected HomeKit")
            return
        }
        #expect(category == "Lightbulb")

        let phone = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([
            0x4C, 0x00, 0x08, 0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02,
        ])))
        guard case .heySiri(let device) = phone.apple.first else {
            Issue.record("expected Hey Siri")
            return
        }
        #expect(device == "iPhone")
    }

    @Test func servicesCollapseTheBluetoothBaseUUID() {
        let advertisement = BLEAdvertisement.parse(BLEFields(
            localName: "Kitchen",
            serviceUUIDs: ["180F", "0000180D-0000-1000-8000-00805F9B34FB"],
            overflowServiceUUIDs: ["180F"],
            serviceData: ["FE2C": Data([1, 2, 3])],
            txPower: -12,
            isConnectable: true
        ))
        #expect(advertisement.services.compactMap(\.name) == ["Battery Service", "Heart Rate"])
        #expect(advertisement.services.map(\.uuid) == ["180F", "180D"])
        #expect(advertisement.serviceData.first?.name == "Fast Pair Service")
        #expect(advertisement.txPower == -12)
        #expect(advertisement.isConnectable == true)
    }

    @Test func laterPacketsFillInTheDeviceWithoutDroppingTheName() {
        let device = BLEDevice(id: UUID(), rssi: -40, seen: .now)
        let first = BLEAdvertisement.parse(BLEFields(
            localName: "Kitchen",
            manufacturerData: Data([0x4C, 0x00, 0x10, 0x01, 0x0B]),
            serviceUUIDs: ["180F"]
        ))
        device.absorb(first, peripheralName: nil, rssi: -40, at: .now)
        let second = BLEAdvertisement.parse(BLEFields(
            manufacturerData: Data([0x4C, 0x00, 0x12, 0x01, 0x00]),
            serviceUUIDs: ["180D"]
        ))
        device.absorb(second, peripheralName: "Kitchen speaker", rssi: -41, at: .now.addingTimeInterval(0.1))

        #expect(device.displayName == "Kitchen")
        #expect(device.peripheralName == "Kitchen speaker")
        #expect(device.services.map(\.uuid) == ["180F", "180D"])
        #expect(device.apple.count == 2)
        #expect(device.samples.count == 1)
        #expect(device.rssi == -40)

        device.absorb(second, peripheralName: nil, rssi: 127, at: .now.addingTimeInterval(0.4))
        #expect(device.rssi == -40)
        #expect(device.packetCount == 3)
    }

    @Test func aNoisySignalDoesNotMoveTheRowUntilTheChangeHolds() {
        let device = BLEDevice(id: UUID(), rssi: -60, seen: .now)
        let advertisement = BLEAdvertisement.parse(BLEFields())
        var time = Date.now
        for rssi in [-59, -62, -57, -61, -58] {
            time = time.addingTimeInterval(0.3)
            device.absorb(advertisement, peripheralName: nil, rssi: rssi, at: time)
        }
        #expect(device.orderRSSI == -60)

        time = time.addingTimeInterval(0.3)
        device.absorb(advertisement, peripheralName: nil, rssi: -45, at: time)
        time = time.addingTimeInterval(0.3)
        device.absorb(advertisement, peripheralName: nil, rssi: -45, at: time)
        #expect(device.orderRSSI > -60)
    }

    @Test func findMyOutranksATransientAirDrop() {
        let device = BLEDevice(id: UUID(), rssi: -70, seen: .now)
        let both = BLEAdvertisement.parse(BLEFields(manufacturerData: Data([
            0x4C, 0x00,
            0x05, 0x01, 0x00,
            0x12, 0x01, 0x00,
        ])))
        device.absorb(both, peripheralName: nil, rssi: -70, at: .now)
        #expect(device.displayName == String(localized: "Find My"))
    }
}
