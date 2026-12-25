import Foundation
import Testing
@testable import Spectra

struct PortRiskTests {
    private func host(_ ports: [Int], scanned: Bool = true, gateway: Bool = false, profile: LANProfile = LANProfile()) -> LANDevice {
        LANDevice(
            ipAddress: "192.168.1.50",
            openPorts: ports.map { DiscoveredPort(number: $0, service: DiscoveredPort.serviceName(for: $0)) },
            portsScanned: scanned,
            isGateway: gateway,
            profile: profile
        )
    }

    @Test func unscannedHostHasNoVerdict() {
        let device = host([23], scanned: false)
        #expect(device.riskFindings.isEmpty)
        #expect(device.riskLevel == nil)
        #expect(!device.needsAttention)
    }

    @Test func benignPortsAreNotFindings() {
        let device = host([443, 8443, 7000, 62078])
        #expect(device.riskFindings.isEmpty)
        #expect(device.riskLevel == nil)
        #expect(PortRisk.level(forPort: 443) == nil)
    }

    @Test func telnetIsHighAndSortsFirst() {
        let device = host([80, 22, 23])
        let findings = device.riskFindings
        #expect(findings.map(\.level) == [.high, .low, .info])
        #expect(findings.first?.ports == [23])
        #expect(device.riskLevel == .high)
        #expect(device.needsAttention)
    }

    private func on5000(_ server: String?, also ports: [Int] = []) -> LANDevice {
        host([5000] + ports, profile: LANProfile(banners: [HTTPBanner(port: 5000, secure: false, status: 200, server: server)]))
    }

    private func name5000(_ device: LANDevice) -> String? {
        device.openPorts.first { $0.number == 5000 }.map(device.serviceName(of:))
    }

    /// Synology's DSM lives on 5000: it is a web page, not UPnP.
    @Test func port5000OfANASIsAWebPage() {
        for device in [on5000("nginx"), on5000(nil), host([5000])] {
            #expect(name5000(device) == "HTTP")
            #expect(device.riskFindings.map(\.title) == [String(localized: "Web page without encryption")])
            #expect(device.riskFindings.first?.ports == [5000])
        }
        let folded = on5000("nginx", also: [80, 1900]).riskFindings
        #expect(folded.first { $0.ports.contains(80) }?.ports == [80, 5000])
        #expect(folded.first { $0.ports.contains(1900) }?.ports == [1900])
    }

    @Test func port5000IsUPnPWhenTheServerSaysSo() {
        let device = on5000("Linux/5.4 UPnP/1.0 MiniUPnPd/2.1", also: [80])
        #expect(name5000(device) == "UPnP")
        #expect(device.riskFindings.first { $0.title == String(localized: "UPnP") }?.ports == [5000])
        #expect(device.riskFindings.first { $0.ports.contains(80) }?.ports == [80])
    }

    @Test func port5000OfAMacIsAirPlay() {
        for device in [on5000("AirTunes/775.3.1"), host([5000, 7000])] {
            #expect(name5000(device) == "AirPlay")
            #expect(device.riskFindings.isEmpty)
        }
    }

    @Test func aScanSavedWithTheOldNameIsReadAnew() {
        let device = on5000("nginx")
        device.openPorts = [DiscoveredPort(number: 5000, service: "UPnP"), DiscoveredPort(number: 1900, service: "UPnP")]
        #expect(device.openPorts.map(device.serviceName(of:)) == ["HTTP", "UPnP"])
    }

    @Test func sshAloneIsOnlyANote() {
        let device = host([22])
        #expect(device.riskLevel == .info)
        #expect(!device.needsAttention)
    }

    @Test func smbPortsFoldIntoOneFinding() {
        let device = host([139, 445])
        let findings = device.riskFindings
        #expect(findings.count == 1)
        #expect(findings[0].ports == [139, 445])
        #expect(findings[0].level == .medium)
    }

    @Test func guestSharesOutrankPlainSMB() {
        let windows = WindowsHost(computerName: "OFFICE-PC", domain: nil, shares: ["Users", "Public"], guestSession: true)
        let device = host([445], profile: LANProfile(windows: windows))
        let findings = device.riskFindings
        #expect(findings.count == 1)
        #expect(findings[0].level == .high)
        #expect(findings[0].detail.contains("Users"))
        #expect(findings[0].ports == [445])

        // A guest session that found no shares is the ordinary SMB note.
        let quiet = WindowsHost(computerName: "OFFICE-PC", domain: nil, shares: [], guestSession: true)
        #expect(host([445], profile: LANProfile(windows: quiet)).riskLevel == .medium)
    }

    @Test func gatewayWebPageIsCalledTheRouterAdminPage() {
        let router = host([80, 443], gateway: true)
        let findings = router.riskFindings
        #expect(findings.count == 1)
        #expect(findings[0].level == .low)
        #expect(findings[0].title != host([80]).riskFindings[0].title)
    }

    @Test func savedHostsAreAssessedTheSameWay() {
        let live = host([3389, 5900])
        let back = SavedLAN(live).device()
        #expect(back.riskFindings == live.riskFindings)
        #expect(back.riskLevel == .medium)
    }
}
