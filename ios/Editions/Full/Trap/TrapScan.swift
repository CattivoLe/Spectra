import Foundation

/// A guest that looks for open ports rather than for something at one of them. Mirrors TrapScan.kt.
nonisolated struct TrapScan: Equatable, Sendable {
    /// The program, when it gives itself away.
    var tool: String?

    /// The sensor counts the same way.
    static let window: TimeInterval = 10
    static let ports = 3

    /// What a program leaves in the client's name or in the request, in small letters. The sensor keeps 48 characters of each.
    private static let traces = [
        ("nmap", "Nmap"), ("nice%20ports", "Nmap"), ("masscan", "masscan"), ("zgrab", "ZGrab"), ("nikto", "Nikto"),
        ("gobuster", "Gobuster"), ("dirbuster", "DirBuster"), ("fuzz faster", "ffuf"),
    ]

    /// Nil when the guest does not look like one.
    init?(_ visits: [TrapVisit]) {
        let words = visits.map { "\($0.client)\n\($0.request)".lowercased() }
        tool = Self.traces.first { trace, _ in words.contains { $0.contains(trace) } }?.1
        guard tool == nil else { return }
        guard visits.contains(where: { $0.level == .scan }) || Self.sweep(visits) != nil else { return nil }
        // This app on another phone. It asks single devices too, so its name alone says nothing.
        if visits.contains(where: { $0.client.hasPrefix("Spectra") }) { tool = "Spectra" }
    }

    /// The most ports it went through at once, and how long that took. A guest that goes on to sign in is not told as a
    /// scan any more, but the times stay.
    static func sweep(_ visits: [TrapVisit]) -> (ports: [UInt16], seconds: Int)? {
        let knocks = visits.compactMap { visit in visit.first.map { (time: $0, port: visit.port) } }
        var best: (ports: [UInt16], seconds: Int)?
        for start in knocks {
            let near = knocks.map { (after: $0.time.timeIntervalSince(start.time), port: $0.port) }.filter { (0...window).contains($0.after) }
            let found = Set(near.map(\.port)).sorted()
            guard found.count >= max(ports, (best?.ports.count ?? 0) + 1) else { continue }
            best = (found, max(1, Int((near.map(\.after).max() ?? 0).rounded())))
        }
        return best
    }
}
