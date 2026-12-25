import Foundation
import Testing
@testable import Spectra

/// What the ✨ buttons hand the assistant: one Wi‑Fi network, a device's GATT read,
/// and the plain request «подключись к …» that the app now runs itself.
@MainActor
struct AssistantHandoverTests {
    // MARK: One Wi‑Fi network

    // MARK: GATT

    private static func device(_ name: String, rssi: Int = -50) -> BLEDevice {
        let device = BLEDevice(id: UUID(), rssi: rssi, seen: .now)
        device.absorb(BLEAdvertisement.parse(BLEFields(localName: name)), peripheralName: nil, rssi: rssi, at: .now)
        return device
    }

    @Test func theLastGATTReadTravelsWithABluetoothQuestion() {
        var snapshot = AssistantSnapshot()
        snapshot.bluetooth = [AssistantSnapshot.Bluetooth(name: "Momentum 3", rssi: -50)]
        let read = GATTRead(deviceID: UUID(), name: "Momentum 3", rssi: -50, services: [
            GATTService(uuid: "180A", name: "Device Information", characteristics: [
                GATTCharacteristic(uuid: "2A29", properties: "Read", value: Data("Sennheiser".utf8)),
            ]),
        ], readAt: .now)
        snapshot.gatt = GATTDigest.text(read, intro: "Read just now from")
        let text = AssistantDigest.section(.bluetooth, snapshot: snapshot)
        #expect(text.contains("Device Information"))
        #expect(text.contains("Sennheiser"))
    }

}
