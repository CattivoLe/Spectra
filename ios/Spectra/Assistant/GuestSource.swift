import Foundation

/// Where the summary cards of guests come from. The edition sets it; without one there are no such cards.
@MainActor
struct GuestSource {
    var facts: (_ sensor: String, _ visitor: String, _ sources: AssistantSources, _ now: Date) -> CardFacts? = { _, _, _, _ in nil }
    /// Everybody who came to one sensor.
    var all: (_ sensor: String, _ sources: AssistantSources, _ now: Date) -> CardFacts? = { _, _, _ in nil }
    /// Asks the guest itself for its name: only its own button does that.
    var askName: (_ sensor: String, _ visitor: String) async -> String = { _, _ in "There is nobody to ask." }
}
