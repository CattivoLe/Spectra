import Foundation
import Testing
@testable import Spectra

/// Mirrors LanHelpTest.kt.
struct LANHelpTests {
    private let mac = MACAddress(bytes: [0x3C, 0x22, 0xFB, 0x11, 0x22, 0x33])
    private let pc = MACAddress(bytes: [0x8C, 0xEC, 0x4B, 0x21, 0x32, 0x43])
    private let router = MACAddress(bytes: [0x50, 0xC7, 0xBF, 0x12, 0x34, 0x56])

    @Test func eachHostKeepsItsOwnAddress() {
        let own = LANHelp.own(["192.168.1.10": mac, "192.168.1.70": pc], known: [:], gateway: "192.168.1.1")
        #expect(own == ["192.168.1.10": mac, "192.168.1.70": pc])
    }

    @Test func anAddressSeveralHostsShareIsNobodys() {
        // The router answers for .10, and the host known as .20 for .70.
        let found = ["192.168.1.1": router, "192.168.1.10": router, "192.168.1.70": pc]
        #expect(LANHelp.own(found, known: ["192.168.1.20": pc], gateway: "192.168.1.1").isEmpty)
    }

    @Test func theRouterAndKnownHostsAreLeftAlone() {
        let own = LANHelp.own(["192.168.1.1": router, "192.168.1.70": mac], known: ["192.168.1.70": pc], gateway: "192.168.1.1")
        #expect(own.isEmpty)
    }

    @Test func theSensorHasToBeOnThePhonesNetwork() {
        let place = LANHelp.Place(ip: "192.168.1.77", prefix: 24, gateway: "192.168.1.1")
        func phone(_ ip: String, _ mask: String = "255.255.255.0", gateway: String, guess: Bool = false) -> SubnetInfo {
            SubnetInfo(localIP: ip, netmask: mask, gateway: gateway, gatewayIsGuess: guess)
        }
        #expect(place.isOn(phone("192.168.1.23", gateway: "192.168.1.1")))
        #expect(!place.isOn(phone("192.168.2.23", gateway: "192.168.2.1")))
        #expect(!place.isOn(phone("192.168.1.23", "255.255.254.0", gateway: "192.168.1.1")))
        // Another network with the same addresses.
        #expect(!place.isOn(phone("192.168.1.23", gateway: "192.168.1.254")))
        #expect(place.isOn(phone("192.168.1.23", gateway: "192.168.1.254", guess: true)))
    }

    @Test func theOtherBandOfTheRouterWillDo() {
        let saved = ["Cafe", "Attic", "Attic-5", "Home_2.4GHz", "5G"]
        #expect(LANHelp.joinable("Attic-5", saved: saved) == ["Attic-5", "Attic"])
        #expect(LANHelp.joinable("Attic", saved: saved) == ["Attic", "Attic-5"])
        #expect(LANHelp.joinable("Home_5G", saved: saved) == ["Home_2.4GHz"])
        #expect(LANHelp.joinable("Home", saved: ["Home2", "Home 5"]) == ["Home 5"])
        #expect(LANHelp.joinable("5G", saved: ["", "5G", "Cafe"]) == ["5G"])
        #expect(LANHelp.joinable(nil, saved: saved).isEmpty)
    }

    @Test func theSensorOnlyAddsToWhatThePhoneSent() {
        #expect(WakeOnLAN.Outcome.direct.with(.sent) == .sensor)
        #expect(WakeOnLAN.Outcome.denied.with(.sent) == .sensor)
        #expect(WakeOnLAN.Outcome.direct.with(.elsewhere) == .directSensorElsewhere)
        #expect(WakeOnLAN.Outcome.failed.with(.elsewhere) == .failed)
        #expect(WakeOnLAN.Outcome.direct.with(.unavailable) == .direct)
    }
}
