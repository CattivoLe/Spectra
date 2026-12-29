import Foundation

/// What the Wi‑Fi tab says of the sensors that stand guard while none scans. Only the Full edition has any.
nonisolated struct GuardSummary: Equatable {
    var title: String
    var detail: String
    var symbol: String
    /// Under the empty list: why there are no networks.
    var note: String
}
