import Foundation

/// Where a recorded connection is: its recording (nil is the live one), its number there and when it began. The
/// start tells a connection of this recording from the one that had the same number in another.
nonisolated struct TrafficRef: Hashable, Sendable {
    var session: String?
    var flow: Int64
    var startedAt: Int64
    /// The request in it; nil for the connection itself.
    var index: Int?

    /// What a saved card keeps: numbers only, nothing of the request itself.
    var text: String { "\(session ?? "")|\(flow)|\(startedAt)|\(index.map(String.init) ?? "")" }
}

nonisolated extension TrafficRef {
    init?(_ text: String) {
        let parts = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, let flow = Int64(parts[1]), let started = Int64(parts[2]) else { return nil }
        self.init(session: parts[0].isEmpty ? nil : parts[0], flow: flow, startedAt: started, index: Int(parts[3]))
    }
}
