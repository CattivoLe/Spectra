import Foundation

/// How much an open service should worry the owner of the network.
nonisolated enum RiskLevel: Int, Comparable, Sendable {
    /// Worth knowing, nothing to fix: SSH on a Mac, a printer's queue.
    case info
    /// Unencrypted or unnecessary, but not a way in by itself.
    case low
    /// A service that is attacked for its passwords, or that hands out data.
    case medium
    /// Clear-text logins, debug shells, services known for no password at all.
    case high

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .high: String(localized: "High risk")
        case .medium: String(localized: "Needs attention")
        case .low: String(localized: "Low risk")
        case .info: String(localized: "Note")
        }
    }
}

/// Which rule a finding comes from. The titles are translated, so code compares these. The same codes as on Android.
nonisolated enum RiskCode: String, CaseIterable, Sendable {
    case telnet, ftp, tr069, adb, redis, rdp, vnc, appleRemote, smb, nfs, mqtt, database, rtsp, webmin
    case rpc, upnp, mail, webPage, devServer, print, ssh
    /// The router lets the internet in to this host.
    case inbound
    /// On the router: it has forwardings on.
    case forwardingOn
    /// On the router: it takes orders over UPnP.
    case upnpControl
    case guestShares
    /// The router's own page without encryption.
    case routerWebPage
}

/// One thing the port scan says about a host, with the ports behind it.
nonisolated struct RiskFinding: Identifiable, Equatable, Sendable {
    var code: RiskCode
    var level: RiskLevel
    var title: String
    var detail: String
    var ports: [Int]
    var id: String { title }
}

/// Reads an open-port list the way a security review would: which services
/// send passwords in the clear, which are known for shipping without one,
/// and which merely deserve a glance. Pure: nothing is probed or logged in.
nonisolated enum PortRisk {
    private struct Rule {
        var code: RiskCode
        var ports: Set<Int>
        var level: RiskLevel
        var title: String
        var detail: String
    }

    private static let rules: [Rule] = [
        Rule(code: .telnet, ports: [23], level: .high,
             title: String(localized: "Telnet"),
             detail: String(localized: "Logins cross the network in clear text. Telnet is the first door botnets try, usually with factory passwords.")),
        Rule(code: .ftp, ports: [21], level: .high,
             title: String(localized: "FTP"),
             detail: String(localized: "Passwords and files are sent unencrypted; anyone on the Wi-Fi can read them.")),
        Rule(code: .tr069, ports: [7547], level: .high,
             title: String(localized: "TR-069 remote management"),
             detail: String(localized: "The port an internet provider uses to manage routers. Flaws in it have let worms in; it should not answer on the Wi-Fi.")),
        Rule(code: .adb, ports: [5555], level: .high,
             title: String(localized: "Android debugging (ADB)"),
             detail: String(localized: "Network debugging gives a shell on the device without a password. Turn it off when not in use.")),
        Rule(code: .redis, ports: [6379], level: .high,
             title: String(localized: "Redis"),
             detail: String(localized: "Redis accepts commands without a password unless it was configured with one.")),
        Rule(code: .rdp, ports: [3389], level: .medium,
             title: String(localized: "Remote Desktop"),
             detail: String(localized: "RDP is constantly tried with guessed passwords. Make sure the account has a strong one.")),
        Rule(code: .vnc, ports: [5900], level: .medium,
             title: String(localized: "VNC screen sharing"),
             detail: String(localized: "VNC often runs with a weak password or none, and its traffic is not encrypted.")),
        Rule(code: .appleRemote, ports: [3283], level: .medium,
             title: String(localized: "Apple Remote Desktop"),
             detail: String(localized: "The Mac can be controlled from the network. Fine if you set it up; otherwise turn off Remote Management.")),
        Rule(code: .smb, ports: [139, 445], level: .medium,
             title: String(localized: "File sharing (SMB)"),
             detail: String(localized: "Shared folders are reachable from the Wi-Fi. Check that each share asks for a password.")),
        Rule(code: .nfs, ports: [2049], level: .medium,
             title: String(localized: "NFS shares"),
             detail: String(localized: "NFS trusts the client's word about who is asking. Anyone on the network can usually mount an unrestricted export.")),
        Rule(code: .mqtt, ports: [1883], level: .medium,
             title: String(localized: "MQTT broker"),
             detail: String(localized: "Smart-home messages pass through here. Many brokers accept connections without a login, which lets anyone read sensors and send commands.")),
        Rule(code: .database, ports: [3306, 5432], level: .medium,
             title: String(localized: "Database"),
             detail: String(localized: "A database answers on the network. It should listen on localhost only unless other machines need it.")),
        Rule(code: .rtsp, ports: [554, 8554], level: .medium,
             title: String(localized: "Video stream (RTSP)"),
             detail: String(localized: "The camera's stream is reachable from the Wi-Fi. Many cameras ship with a default password; change it.")),
        Rule(code: .webmin, ports: [10000], level: .medium,
             title: String(localized: "Webmin"),
             detail: String(localized: "A server administration panel. Keep it updated and behind a strong password.")),
        Rule(code: .rpc, ports: [111, 135], level: .low,
             title: String(localized: "RPC services"),
             detail: String(localized: "Legacy remote-procedure ports. Rarely needed on a home network and often a hint that other old services are on.")),
        Rule(code: .upnp, ports: [1900, 49152], level: .low,
             title: String(localized: "UPnP"),
             detail: String(localized: "UPnP lets any device on the Wi-Fi reconfigure this one without a login. On a router it can open ports to the internet.")),
        Rule(code: .mail, ports: [25, 110, 143], level: .low,
             title: String(localized: "Unencrypted mail"),
             detail: String(localized: "Mail protocols without TLS. Passwords may cross the network in the clear.")),
        Rule(code: .webPage, ports: [80, 81, 5000, 8000, 8001, 8008, 8080, 8081, 8888, 9000, 9090], level: .low,
             title: String(localized: "Web page without encryption"),
             detail: String(localized: "Anything typed into this page, like a password, crosses the Wi-Fi unencrypted.")),
        Rule(code: .devServer, ports: [3000], level: .low,
             title: String(localized: "Development server"),
             detail: String(localized: "A developer tool is listening on the network. Such servers are not built to be reachable by others.")),
        Rule(code: .print, ports: [9100, 515], level: .low,
             title: String(localized: "Open print queue"),
             detail: String(localized: "Anyone on the Wi-Fi can send print jobs.")),
        Rule(code: .ssh, ports: [22], level: .info,
             title: String(localized: "SSH"),
             detail: String(localized: "Remote login is on. Safe with a strong password or keys; a factory password is not.")),
    ]

    /// Every port with a rule.
    static var ports: Set<Int> { rules.reduce(into: []) { $0.formUnion($1.ports) } }

    /// The level of one open port, or nil when it is nothing to note.
    static func level(forPort port: Int) -> RiskLevel? {
        rules.first { $0.ports.contains(port) }?.level
    }

    /// What the host's open ports and probes say, worst first. Empty when the
    /// ports have not been scanned or none of them is of note.
    static func findings(for device: LANDevice) -> [RiskFinding] {
        guard device.portsScanned else { return [] }
        let open = Set(device.openPorts.map(\.number))
        var findings: [RiskFinding] = []

        let inbound = device.profile.inbound.filter(\.enabled)
        if !inbound.isEmpty {
            let list = inbound.map { "\($0.proto) \($0.externalPort)" }.formatted(.list(type: .and))
            findings.append(RiskFinding(
                code: .inbound,
                level: .high,
                title: String(localized: "Reachable from the internet"),
                detail: String(localized: "The router forwards \(list) from the internet to this device. Anyone online can try those ports, not just people on the Wi-Fi."),
                ports: Array(Set(inbound.map(\.internalPort))).sorted()
            ))
        }
        if device.isGateway, let table = device.profile.portForwarding, table.supported {
            let active = table.mappings.filter(\.enabled)
            if !active.isEmpty {
                findings.append(RiskFinding(
                    code: .forwardingOn,
                    level: .medium,
                    title: String(localized: "Port forwarding is on"),
                    detail: String(localized: "\(active.count) rules lead from the internet to devices on this network. Each one is a door; keep only the ones you set up yourself."),
                    ports: []
                ))
            }
            findings.append(RiskFinding(
                code: .upnpControl,
                level: .low,
                title: String(localized: "UPnP port control"),
                detail: String(localized: "Any device on the Wi-Fi can ask the router to open a port to the internet, without a login. Turn UPnP off in the router unless a game console or similar needs it."),
                ports: []
            ))
        }

        if let windows = device.profile.windows, windows.guestSession, !windows.shares.isEmpty {
            findings.append(RiskFinding(
                code: .guestShares,
                level: .high,
                title: String(localized: "Shares open to guests"),
                detail: String(localized: "\(windows.shares.formatted(.list(type: .and))) accepted a connection without a password. Anyone on the Wi-Fi can read them."),
                ports: [445].filter(open.contains)
            ))
        }

        for rule in rules {
            var hit = rule.ports.intersection(open).sorted()
            if open.contains(5000) {
                // The number alone does not say what this one is.
                if rule.ports.contains(80), device.port5000 != .web { hit.removeAll { $0 == 5000 } }
                if rule.ports.contains(1900), device.port5000 == .upnp { hit = (hit + [5000]).sorted() }
            }
            guard !hit.isEmpty else { continue }
            // The shares finding above already covers SMB on that host.
            if rule.ports.contains(445), findings.contains(where: { $0.code == .guestShares }) { continue }
            if rule.ports.contains(1900), findings.contains(where: { $0.code == .upnpControl }) { continue }
            var finding = RiskFinding(code: rule.code, level: rule.level, title: rule.title, detail: rule.detail, ports: hit)
            if device.isGateway, rule.ports.contains(80) {
                finding.code = .routerWebPage
                finding.title = String(localized: "Router admin page without encryption")
                finding.detail = String(localized: "The router's password crosses the Wi-Fi in the clear when you log in. Use the https address if the router offers one.")
            } else if device.isGateway, rule.ports.contains(23) {
                finding.detail = String(localized: "Telnet on a router is how most router botnets got in. Turn it off in the router's settings.")
            }
            findings.append(finding)
        }

        return findings.sorted { a, b in
            if a.level != b.level { return a.level > b.level }
            return (a.ports.first ?? 0) < (b.ports.first ?? 0)
        }
    }

    /// The worst level among the host's findings; nil when there is none.
    static func level(for device: LANDevice) -> RiskLevel? {
        findings(for: device).map(\.level).max()
    }
}

/// Port 5000 has three common owners: a NAS or another server with a web page, UPnP, and a Mac that receives AirPlay.
nonisolated enum Port5000 {
    case web, upnp, airPlay
}

extension LANDevice {
    /// Told by the server's own answer. Without one it counts as a web page, which it most often is.
    var port5000: Port5000 {
        if let server = profile.banners.first(where: { $0.port == 5000 })?.server?.lowercased() {
            if server.contains("airtunes") { return .airPlay }
            return server.contains("upnp") ? .upnp : .web
        }
        return openPorts.contains { $0.number == 7000 } ? .airPlay : .web
    }

    /// The service on a port. Scans saved by older versions have "UPnP" for every 5000.
    func serviceName(of port: DiscoveredPort) -> String {
        guard port.number == 5000 else { return port.service }
        switch port5000 {
        case .web: return "HTTP"
        case .upnp: return "UPnP"
        case .airPlay: return "AirPlay"
        }
    }

    var riskFindings: [RiskFinding] { PortRisk.findings(for: self) }
    var riskLevel: RiskLevel? { PortRisk.level(for: self) }
    /// Medium or worse: the host gets a mark in the list and counts in the summary.
    var needsAttention: Bool { (riskLevel ?? .info) >= .medium }
}
