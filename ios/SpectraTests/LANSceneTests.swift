import Foundation
import Testing
@testable import Spectra

struct LANSceneTests {
    private typealias Host = LANSceneLayout.Host

    private func plain(_ count: Int, from first: Int = 100) -> [Host] {
        (0..<count).map { Host(ip: "192.168.1.\(first + $0)", art: .laptop) }
    }

    @Test func smallNetworkFitsWhole() {
        let layout = LANSceneLayout(hosts: plain(4))
        #expect(layout.places.count == 4)
        #expect(layout.left == 0)
    }

    @Test func emptyNetworkHasNoPlaces() {
        let layout = LANSceneLayout(hosts: [])
        #expect(layout.places.isEmpty)
        #expect(layout.left == 0)
    }

    @Test func bigNetworkStopsAtCapacityAndNeverSharesASpot() {
        let layout = LANSceneLayout(hosts: plain(40))
        #expect(layout.places.count == LANSceneLayout.capacity)
        #expect(layout.left == 40 - LANSceneLayout.capacity)
        for (index, place) in layout.places.enumerated() {
            #expect(!layout.places[(index + 1)...].contains { $0.slot == place.slot })
        }
    }

    @Test func riskyHostsComeBeforeNewAndUnknownOnes() {
        var hosts = plain(20)
        hosts.append(Host(ip: "medium", art: .storage, weight: .soon))
        hosts.append(Host(ip: "new", art: .unknown, isNew: true))
        hosts.append(Host(ip: "high", art: .camera, weight: .now))
        let order = LANSceneLayout(hosts: hosts).places.map(\.host.ip)
        #expect(Array(order.prefix(3)) == ["high", "medium", "new"])
    }

    @Test func whatIsGoodToKnowIsNotAProblem() {
        let layout = LANSceneLayout(hosts: [Host(ip: "a", art: .printer, weight: .tip), Host(ip: "b", art: .camera, weight: .soon)])
        #expect(layout.places.filter(\.needsAttention).map(\.host.ip) == ["b"])
    }

    @Test func thisPhoneStaysOnItsSpotWhateverTheNetwork() {
        let phone = Host(ip: "me", art: .phone, isLocal: true)
        let alone = LANSceneLayout(hosts: [phone]).places.first { $0.host.isLocal }
        let risky = (0..<12).map { Host(ip: "r\($0)", art: .camera, weight: .now) }
        let crowded = LANSceneLayout(hosts: risky + [phone])
        #expect(crowded.places.count == LANSceneLayout.capacity)
        #expect(alone != nil)
        #expect(crowded.places.first { $0.host.isLocal }?.slot == alone?.slot)
    }

    @Test func devicesStandInsideTheScene() {
        let hosts = plain(6) + [Host(ip: "me", art: .phone, isLocal: true)]
        for place in LANSceneLayout(hosts: hosts).places {
            let half = 32 * place.slot.scale
            #expect(place.slot.x - half >= 0 && place.slot.x + half <= LANSceneLayout.size.width)
            #expect(place.slot.y - 50 * place.slot.scale >= 0 && place.slot.y <= LANSceneLayout.size.height)
        }
    }

    // MARK: Drawings

    private func host(_ name: String, ports: [Int] = [], gateway: Bool = false, local: Bool = false, profile: LANProfile = LANProfile()) -> LANDevice {
        LANDevice(
            ipAddress: "192.168.1.50", hostnames: [name],
            openPorts: ports.map { DiscoveredPort(number: $0, service: DiscoveredPort.serviceName(for: $0)) },
            portsScanned: !ports.isEmpty, isGateway: gateway, isLocalDevice: local, profile: profile
        )
    }

    @Test func namesPickTheDrawing() {
        #expect(host("DiskStation.local").art == .storage)
        #expect(host("MacBook-Pro.local").art == .laptop)
        #expect(host("HP-Printer.local").art == .printer)
        #expect(host("raspberrypi.local").art == .board)
        #expect(host("Sonos-One.local").art == .speaker)
    }

    @Test func speakersFromSmartHomeMakersAreNotDrawnAsSensors() {
        let sonos = LANDevice(ipAddress: "192.168.1.50", macAddress: MACAddress(string: "78:28:CA:0A:0B:0C"), hostnames: ["Sonos-One.local"])
        #expect(sonos.art == .speaker)
    }

    @Test func routerAndThisPhoneOutrankTheName() {
        #expect(host("DiskStation.local", gateway: true).art == .router)
        #expect(host("DiskStation.local", local: true).art == .phone)
    }

    @Test func aHostNothingIsKnownAboutIsNotDrawnAsAComputer() {
        #expect(LANDevice(ipAddress: "192.168.1.77").art == .unknown)
        let windows = LANProfile(windows: WindowsHost(computerName: "OFFICE", domain: "HOME", shares: [], guestSession: false))
        #expect(LANDevice(ipAddress: "192.168.1.78", profile: windows).art == .desktop)
    }
}
