import Foundation

/// The card of a whole traffic recording.
nonisolated extension AssistantCards {
    /// `local`: devices of the user's own network by their address, as the LAN scan names them.
    static func traffic(_ flows: [TrafficFlow], name: String, digest: String, local: [String: String] = [:]) -> CardFacts {
        var found: [CardFinding] = []
        var digest = digest
        // Servers that are devices of the user's own network: the LAN scan knows them by the same address.
        let peers = RecordedTraffic.localPeers(flows, hosts: Set(local.keys))
        if !peers.isEmpty {
            func who(_ peer: AssistantSnapshot.LocalPeer) -> String { "\(local[peer.address] ?? peer.address) (\(peer.address))" }
            let names = peers.prefix(3).map(who).joined(separator: ", ") + (peers.count > 3 ? " +\(peers.count - 3)" : "")
            found.append(.init(risk: .info, text: String(localized: "The phone talked to devices on your network: \(names).")))
            digest += "\nServers that are devices of the user's own local network, by the LAN scan: "
                + peers.prefix(6).map { "\(who($0)) ×\($0.connections)\($0.cleartext ? ", plain HTTP" : "")" }.joined(separator: "; ") + "."
        }
        if flows.isEmpty {
            found.append(.init(risk: .info, text: String(localized: "Nothing was recorded: no connections went out.")))
        } else {
            let cleartext = Array(Set(flows.filter { $0.kind == .http && !$0.tls }.map(\.title))).sorted()
            if !cleartext.isEmpty {
                let hosts = cleartext.prefix(3).map { AssistantDigest.clean($0, limit: 30) }.joined(separator: ", ")
                found.append(.init(risk: .warning, text: String(localized: "Unencrypted HTTP to \(hosts): what was sent can be read on the way.")))
            }
            found += endpointFindings(flows)
            let servers = Set(flows.map(\.title)).count
            let apps = Set(flows.compactMap(\.app)).count
            var line = String(localized: "\(flows.count) connections to \(servers) servers.")
            if apps > 0 { line += " " + String(localized: "Apps: \(apps).") }
            found.append(.init(risk: .info, text: line))
            let busiest = Dictionary(grouping: flows, by: \.title).max { a, b in
                a.value.reduce(0) { $0 + $1.sent + $1.received } < b.value.reduce(0) { $0 + $1.sent + $1.received }
            }
            if let busiest { found.append(.init(risk: .info, text: String(localized: "Most data went to \(AssistantDigest.clean(busiest.key, limit: 40))."))) }
            let refused = flows.filter(\.refused).count
            if refused > 0 { found.append(.init(risk: .info, text: String(localized: "\(refused) connections refused Spectra's certificate."))) }
            let stopped = flows.count { $0.serverProblem != nil }
            if stopped > 0 { found.append(.init(risk: .warning, text: String(localized: "Connections stopped because the server's certificate is not trusted: \(stopped)."))) }
            if cleartext.isEmpty { found.append(.init(risk: .ok, text: String(localized: "Everything went encrypted."))) }
        }
        return CardFacts(subject: .traffic, title: name, findings: ranked(found), steps: [], data: digest, deepData: digest)
    }

    /// What the recording's endpoints show: secrets in addresses, the one that fails, the slowest, the busiest, trackers.
    private static func endpointFindings(_ flows: [TrafficFlow]) -> [CardFinding] {
        let groups = EndpointGroup.build(flows)
        guard !groups.isEmpty else { return [] }
        var found: [CardFinding] = []
        let scans = TrafficAudit.scan(RequestHit.all(flows).filter { !$0.exchange.method.isEmpty })
        for issue in TrafficAudit.issues(scans) where [.secretUnencrypted, .secretInAddress, .tracker].contains(issue.kind) {
            found.append(issue.finding)
        }
        func name(_ group: EndpointGroup) -> String { AssistantDigest.clean(group.endpoint.key, limit: 60) }
        if let failing = groups.filter({ $0.errors > 0 }).max(by: { $0.errors < $1.errors }) {
            found.append(.init(risk: .warning, text: String(localized: "Fails most often: \(name(failing)), errors \(failing.errors) of \(failing.hits.count).")))
        }
        if let slowest = groups.max(by: { ($0.typicalMs ?? 0) < ($1.typicalMs ?? 0) }), let typical = slowest.typicalMs, typical >= TrafficAudit.slowTypicalMs {
            found.append(.init(risk: .warning, text: String(localized: "Slowest: \(name(slowest)), usually \(TrafficAudit.duration(typical)).")))
        }
        if let busiest = groups.first, busiest.hits.count > 1 {
            found.append(.init(risk: .info, text: String(localized: "Most requested: \(name(busiest)), \(busiest.hits.count) times; endpoints in all: \(groups.count).")))
        }
        return found
    }
}
