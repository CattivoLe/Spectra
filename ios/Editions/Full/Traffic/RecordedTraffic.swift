import Foundation
import Observation

/// The phone's own traffic from the Traffic screen, as the assistant reads it: the cards of a recording, of a request,
/// of an endpoint and of a connection. The Store edition has a type of the same name that never has any.
@MainActor
@Observable
final class RecordedTraffic {
    /// Traffic recorded on the Traffic screen, handed over with its ✨ button.
    struct Recording: Sendable {
        var name: String
        var flows: [TrafficFlow]
        var keptAt: Date
    }

    /// Where the cards of recorded requests read the recordings. Set once at launch.
    @ObservationIgnored var library = TrafficLibrary()
    /// Cards worked out off the main thread just before they are shown, newest last.
    @ObservationIgnored private var ready: [(subject: CardSubject, facts: CardFacts)] = []
    private(set) var recording: Recording?
    /// The traffic the Traffic screen holds right now, read when the assistant is asked about recorded traffic
    /// without the button: the live list, or else the newest saved session. Set once at launch.
    var held: @MainActor () -> Recording? = { nil }

    /// What the assistant reads as the recorded traffic: the one handed over last, else whatever the screen holds.
    var current: Recording? { recording ?? held() }

    func keep(_ flows: [TrafficFlow], name: String, at date: Date = Date()) {
        recording = Recording(name: name, flows: flows, keptAt: date)
    }

    // MARK: Cards

    /// `local`: devices of the user's own network by their address, as the LAN scan names them.
    func facts(_ subject: CardSubject, local: [String: String]) -> CardFacts? {
        prepared(subject) ?? work(subject, local: local, bodies: false)?()
    }

    func prepare(_ subject: CardSubject, local: [String: String]) async {
        guard let work = work(subject, local: local, bodies: true),
              let facts = await Task.detached(priority: .userInitiated, operation: work).value else { return }
        ready.removeAll { $0.subject == subject }
        ready.append((subject, facts))
        if ready.count > 4 { ready.removeFirst() }
    }

    func prepared(_ subject: CardSubject) -> CardFacts? { ready.last { $0.subject == subject }?.facts }

    private func work(_ subject: CardSubject, local: [String: String], bodies: Bool) -> (@Sendable () -> CardFacts?)? {
        let library = library
        func context(_ session: String?, _ flows: [TrafficFlow]) -> TrafficCards.Context {
            TrafficCards.Context(session: session, flows: flows, bodies: bodies ? library.bodies(session) : nil,
                                 recording: library.recording(), local: local)
        }
        switch subject {
        case .traffic:
            guard let recording = current else { return nil }
            return {
                AssistantCards.traffic(recording.flows, name: recording.name,
                                       digest: TrafficDigest.text(recording.flows, name: recording.name, origin: Self.origin),
                                       local: local)
            }
        case .request(let ref):
            guard let index = ref.index, let (session, flow) = library.find(ref) else { return nil }
            let context = context(session, library.flows(session) ?? [flow])
            return { TrafficCards.request(flow, index, context) }
        case .connection(let ref):
            guard let (session, flow) = library.find(ref) else { return nil }
            let context = context(session, library.flows(session) ?? [flow])
            return { TrafficCards.connection(flow, context) }
        case .endpoint(let session, let key):
            guard let flows = library.flows(session) else { return nil }
            let context = context(session, flows)
            return { TrafficCards.endpoint(key, context) }
        default:
            return nil
        }
    }

    // MARK: What the other cards read of it

    private nonisolated static let origin = "recorded on the phone (Traffic screen)"

    var digest: (date: Date, text: String)? {
        current.map { ($0.keptAt, TrafficDigest.text($0.flows, name: $0.name, origin: Self.origin)) }
    }

    func localPeers(hosts: Set<String>) -> [AssistantSnapshot.LocalPeer] { Self.localPeers(current?.flows ?? [], hosts: hosts) }

    var hosts: [AssistantSnapshot.TrafficHost] { Self.trafficHosts(current?.flows ?? []) }

    /// The devices of the local network the phone's recorded traffic went to, busiest first.
    nonisolated static func localPeers(_ flows: [TrafficFlow], hosts: Set<String>) -> [AssistantSnapshot.LocalPeer] {
        var peers: [String: AssistantSnapshot.LocalPeer] = [:]
        for flow in flows where hosts.contains(flow.destination) && flow.kind != .dns {
            var peer = peers[flow.destination] ?? AssistantSnapshot.LocalPeer(address: flow.destination, connections: 0)
            peer.connections += 1
            if flow.kind == .http && !flow.tls { peer.cleartext = true }
            peers[flow.destination] = peer
        }
        return peers.values.sorted { ($0.connections, $1.address) > ($1.connections, $0.address) }
    }

    /// The servers the phone's recorded traffic named (TLS server name, Host header or DNS answer), busiest first.
    nonisolated static func trafficHosts(_ flows: [TrafficFlow], limit: Int = 300) -> [AssistantSnapshot.TrafficHost] {
        var counts: [String: Int] = [:]
        for flow in flows where flow.kind != .dns {
            guard let host = flow.host?.lowercased(), !host.isEmpty else { continue }
            counts[host, default: 0] += 1
        }
        return counts.map { AssistantSnapshot.TrafficHost(host: $0.key, connections: $0.value) }
            .sorted { ($0.connections, $1.host) > ($1.connections, $0.host) }.prefix(limit).map { $0 }
    }

    // MARK: Steps

    /// Sends a recorded request once more as it was, and says how the answer differs.
    func repeatRequest(_ ref: TrafficRef?) async -> String {
        guard let ref, let index = ref.index,
              let (session, flow) = library.find(ref), flow.exchanges.indices.contains(index) else {
            return "The recorded request is no longer there."
        }
        let exchange = flow.exchanges[index]
        guard ["GET", "HEAD"].contains(exchange.method.uppercased()) else {
            return "Only a request that changes nothing on the server (GET, HEAD) is sent again by itself."
        }
        let body = exchange.requestBodyStored ? library.body(session, flow.id, index, true) : nil
        return TrafficCards.compare(exchange, await RequestRepeater.send(RepeatRequest.from(flow, exchange, body: body)))
    }
}

extension TrafficSniffer {
    /// What the cards of recorded requests read the recordings through.
    var library: TrafficLibrary {
        TrafficLibrary(
            live: { [weak self] in self?.flows ?? [] },
            saved: { [weak self] in self?.saved ?? [] },
            recording: { [weak self] in self?.running ?? false },
            body: { [weak self] session, flow, index, request in
                self?.body(sessionID: session, flowID: flow, index: index, request: request)
            }
        )
    }

    /// A Map Local rule that answers a recorded request with the response it got.
    func localRule(_ flow: TrafficFlow, _ index: Int, sessionID: String?) -> MapRule {
        let exchange = flow.exchanges[index]
        var text = exchange.responseJson ?? ""
        if exchange.responseBodyStored,
           let data = body(sessionID: sessionID, flowID: flow.id, index: index, request: false) {
            switch BodyPreview.of([UInt8](data), contentType: exchange.header("Content-Type", response: true)) {
            case .json(let value), .text(let value): text = value
            default: break
            }
        }
        let type = exchange.header("Content-Type", response: true)?.components(separatedBy: ";").first?
            .trimmingCharacters(in: .whitespaces) ?? "application/json"
        return MapRule(host: flow.host ?? flow.destination, path: exchange.path, status: exchange.status ?? 200,
                       contentType: type, body: text)
    }

    /// What a card about the live list is called.
    var recordingName: String { running ? String(localized: "Recording in progress") : String(localized: "Current recording") }

    static func name(of session: TrafficSession) -> String {
        let stopped = Date(timeIntervalSince1970: Double(session.stoppedAt) / 1000)
        return String(localized: "Saved session of \(stopped.formatted(.dateTime.day().month().hour().minute()))")
    }

    /// The traffic to hand the assistant: the live list while there is one, else the newest saved session.
    var assistantRecording: RecordedTraffic.Recording? {
        if !flows.isEmpty {
            let last = flows.map(\.lastAt).max().map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? Date()
            return RecordedTraffic.Recording(name: recordingName, flows: flows, keptAt: last)
        }
        guard let session = saved.first else { return nil }
        let stopped = Date(timeIntervalSince1970: Double(session.stoppedAt) / 1000)
        return RecordedTraffic.Recording(name: Self.name(of: session),
                                      flows: session.flows, keptAt: stopped)
    }
}
