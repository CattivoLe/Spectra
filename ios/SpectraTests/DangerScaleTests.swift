import Foundation
import Testing
@testable import Spectra

/// One finding, one level, on every screen. The tables are those of DangerScaleTest.kt, case for case.
struct DangerScaleTests {
    private func device(_ ports: [Int] = [], trust: DeviceTrust = .unknown, isNew: Bool = false, gateway: Bool = false,
                        phone: Bool = false, profile: LANProfile = LANProfile()) -> LANDevice {
        let device = LANDevice(ipAddress: "192.168.1.50", openPorts: ports.map { DiscoveredPort(number: $0, service: "") }, portsScanned: true,
                               isGateway: gateway, isLocalDevice: phone, isNew: isNew, profile: profile)
        device.trust = trust
        return device
    }

    private func rule(_ outside: Int, to inside: Int, only: String? = nil) -> PortMapping {
        PortMapping(externalPort: outside, internalPort: inside, internalClient: "192.168.1.50", proto: "TCP", description: nil, enabled: true,
                    leaseSeconds: 0, remoteHost: only)
    }

    // MARK: Devices of the network

    /// The level on a device nobody has vouched for, then on a trusted one.
    private static let codes: [RiskCode: (CheckupWeight, CheckupWeight)] = [
        .telnet: (.now, .soon), .adb: (.now, .soon), .redis: (.now, .soon), .guestShares: (.now, .soon),
        .ftp: (.soon, .tip), .rdp: (.soon, .tip), .vnc: (.soon, .tip), .appleRemote: (.soon, .tip), .webmin: (.soon, .tip),
        .smb: (.soon, .tip), .nfs: (.soon, .tip), .mqtt: (.soon, .tip), .database: (.soon, .tip), .rtsp: (.soon, .tip),
        // The router's own settings: a mark on the device does not make them milder.
        .tr069: (.soon, .soon), .forwardingOn: (.soon, .soon), .routerWebPage: (.tip, .tip), .upnpControl: (.tip, .tip),
        .rpc: (.tip, .tip), .upnp: (.tip, .tip), .mail: (.tip, .tip), .webPage: (.tip, .tip), .devServer: (.tip, .tip),
        .print: (.tip, .tip), .ssh: (.tip, .tip),
    ]

    @Test func everyPortFindingHasItsLevel() {
        for code in RiskCode.allCases where code != .inbound {
            #expect(Self.codes[code] != nil, "\(code) has no level")
            #expect(DangerScale.weight(of: code, trust: .unknown) == Self.codes[code]?.0, "\(code)")
            #expect(DangerScale.weight(of: code, trust: .trusted) == Self.codes[code]?.1, "\(code)")
        }
    }

    @Test func theListTheCardAndTheTileAgree() {
        let shared = device([445])
        #expect(shared.riskFindings.map(\.weight) == [.soon])
        #expect(shared.weight == .soon && shared.needsAttention)
        #expect(shared.weight(ofPort: 445) == .soon)
        let open = device([22, 23, 445])
        #expect(open.riskFindings.map(\.weight) == [.now, .soon, .tip])
        #expect(open.weight == .now)
        #expect([22, 23, 445, 443].map(open.weight(ofPort:)) == [.tip, .now, .soon, nil])
        let trusted = device([445], trust: .trusted)
        #expect(trusted.weight == .tip && !trusted.needsAttention)
        #expect(trusted.riskFindings.count == 1)
    }

    /// The checkup and the LAN tab say the same of the same device.
    @Test func theCheckupAgreesWithTheCard() {
        for trust in [DeviceTrust.unknown, .trusted] {
            for port in PortRisk.ports.sorted() {
                let device = device([port], trust: trust)
                let facts = CheckupFacts(blocks: [.devices: .done], hosts: [CheckupHost(device)])
                let known = CheckupKnownNetwork(CheckupNetwork(ssid: "Home"), own: true)
                let action = CheckupRules.actions(facts, known: known).first { $0.rule != CheckupRule.reviewDevices.rawValue }
                #expect((action?.knownWeight ?? .tip) == (device.riskWeight ?? .tip), "port \(port), \(trust)")
            }
        }
    }

    @Test func aRuleOfTheRouterIsJudgedByWhereItLeads() {
        func inbound(_ rule: PortMapping, _ ports: [Int], trust: DeviceTrust = .unknown) -> CheckupWeight? {
            device(ports, trust: trust, profile: LANProfile(inbound: [rule])).riskFindings.first { $0.code == .inbound }?.weight
        }
        #expect(inbound(rule(3389, to: 3389), [3389]) == .now)
        #expect(inbound(rule(3389, to: 3389), [3389], trust: .trusted) == .soon)
        #expect(inbound(rule(25, to: 25), [25]) == .soon)
        #expect(inbound(rule(3389, to: 3389, only: "203.0.113.7"), [3389]) == .soon)
        #expect(DangerScale.forward(rule(3389, to: 3389), to: nil) == .soon)
    }

    @Test func theOwnersMarkAndANewcomerCount() {
        #expect(device(trust: .suspicious).weight == .now)
        #expect(device(trust: .suspicious).needsAttention)
        #expect(device(isNew: true).weight == .soon)
        #expect(device([23], isNew: true).weight == .now)
        #expect(device(trust: .trusted, isNew: true).weight == nil)
        #expect(device(isNew: true, gateway: true).standing == nil)
        #expect(device(isNew: true, phone: true).standing == nil)
        #expect(device().weight == nil && !device().needsAttention)
    }

    @Test func portsSeenFromOutside() {
        for port in [22, 80, 443, 3389, 8080] { #expect(DangerScale.openPort(port) == .now, "\(port)") }
        for port in [25, 9100, 51413] { #expect(DangerScale.openPort(port) == .soon, "\(port)") }
        #expect(DangerScale.openPorts([25, 22]) == .now)
        #expect(DangerScale.openPorts([]) == nil)
    }

    @Test func vulnerabilities() {
        func weight(_ severity: KnownVulnerability.Severity, _ exploited: Bool, _ model: Bool) -> CheckupWeight {
            DangerScale.vulnerability(severity, exploited: exploited, model: model)
        }
        #expect(weight(.medium, true, false) == .now)
        #expect(weight(.critical, true, true) == .soon)
        #expect(weight(.critical, false, false) == .soon)
        #expect(weight(.high, false, true) == .soon)
        for severity in [KnownVulnerability.Severity.medium, .low, .unknown] { #expect(weight(severity, false, false) == .tip) }
    }

    // MARK: Wi‑Fi

    /// By the number of the mode: on the person's own network, then on someone else's.
    @Test func protectionOfWiFi() {
        let table: [Int: (CheckupWeight, CheckupWeight)] = [0: (.now, .soon), 1: (.now, .soon), 2: (.soon, .soon)]
        for mode in 0...16 {
            let auth = AuthMode(rawValue: UInt8(mode))
            #expect(DangerScale.wifi(auth, isOwn: true) == table[mode]?.0, "\(mode)")
            #expect(DangerScale.wifi(auth, isOwn: false) == table[mode]?.1, "\(mode)")
        }
    }

    @Test func framesAndFindingsOnTheAir() {
        #expect([DeauthEvent.Severity.critical, .warning, .info].map(DangerScale.deauth) == [.now, .soon, .tip])
        func finding(_ severity: Threats.Severity) -> Threats.Finding {
            Threats.Finding(id: "a", kind: .evilTwin, severity: severity, title: "", detail: "")
        }
        #expect(finding(.critical).weight == .now)
        #expect(finding(.warning).weight == .soon)
    }

    // MARK: Bluetooth

    @Test func tags() {
        #expect(DangerScale.tracker(.alert, separated: true) == .now)
        #expect(DangerScale.tracker(.alert, separated: nil) == .now)
        #expect(DangerScale.tracker(.watch, separated: true) == .soon)
        #expect(DangerScale.tracker(.watch, separated: nil) == .tip)
        #expect(DangerScale.tracker(.info, separated: false) == .tip)
    }

    // MARK: The internet, links, summaries

    @Test func theConnection() {
        #expect(DangerScale.intercepted == .now)
        #expect(DangerScale.substituted(local: false) == .now)
        #expect(DangerScale.substituted(local: true) == .soon)
        #expect(DangerScale.inventedNames == .tip)
    }

    @Test func links() {
        #expect([LinkInspection.Severity.danger, .caution, .info].map(DangerScale.link) == [.now, .soon, .tip])
    }

    @Test func aSummaryTakesTheLevelOfTheFinding() {
        #expect([CheckupWeight.now, .soon, .tip].map { CardRisk($0) } == [.critical, .warning, .info])
        #expect(["Open", "WEP", "WPA", "WPA/WPA2", "WPA2", "WPA3"].map { AssistantCards.securityLevel($0, isOwn: true) }
            == [.critical, .critical, .warning, .info, .ok, .ok])
        #expect(["Open", "WEP", "WPA"].map { AssistantCards.securityLevel($0, isOwn: false) } == [.warning, .warning, .warning])
        #expect([CardRisk.critical, .warning, .info].map(\.label) == [CheckupWeight.now, .soon, .tip].map(\.label))
    }
}
