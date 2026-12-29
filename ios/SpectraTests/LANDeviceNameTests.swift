import Foundation
import Testing
@testable import Spectra

struct LANDeviceNameTests {
    @Test func identifiersAreNotNames() {
        #expect(LANDevice.isWeakHostname("1b067baf05912b622b215c7a9d3e4f01"))
        #expect(LANDevice.isWeakHostname("3fa85f64-5717-4562-b3fc-2c963f66afa6"))
        #expect(!LANDevice.isWeakHostname("living-room-tv"))
        #expect(!LANDevice.isWeakHostname("MacBook-Pro"))
        #expect(!LANDevice.isWeakHostname("cafe"))
    }

    @Test func hexHostnameGivesWayToTheMaker() throws {
        let device = LANDevice(
            ipAddress: "192.168.1.117",
            macAddress: MACAddress(bytes: [0x00, 0x07, 0xAB, 0x01, 0x02, 0x03]),
            hostnames: ["1b067baf05912b622b215c7a9d3e4f01.local"],
            firstSeen: .now,
            lastSeen: .now
        )
        let maker = try #require(device.manufacturer)
        #expect(device.displayName == maker)
    }

    /// Whatever the row shows is found, the kind of device too.
    @Test func searchFindsTheKind() {
        let camera = LANDevice(ipAddress: "192.0.2.60", macAddress: MACAddress(string: "44:19:B6:10:20:30"), hostnames: ["front-door"])
        #expect(camera.notable == .camera)
        let kind = String(localized: "Camera")
        #expect(camera.matches(kind.lowercased()))
        #expect(camera.matches("192.0.2.60") && camera.matches("front") && camera.matches("44:19"))
        #expect(!camera.matches("printer"))
        let router = LANDevice(ipAddress: "192.0.2.1", isGateway: true)
        #expect(router.matches(String(localized: "Gateway").lowercased()))
        #expect(!router.matches(kind))
    }
}
