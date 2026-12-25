import Foundation

/// The Store edition records no traffic of the phone.
final class RecordedTraffic {
    func facts(_ subject: CardSubject, local: [String: String]) -> CardFacts? { nil }
    func prepare(_ subject: CardSubject, local: [String: String]) async {}
    var digest: (date: Date, text: String)? { nil }
    func localPeers(hosts: Set<String>) -> [AssistantSnapshot.LocalPeer] { [] }
    var hosts: [AssistantSnapshot.TrafficHost] { [] }
    func repeatRequest(_ ref: TrafficRef?) async -> String { "This app records no traffic." }
}
