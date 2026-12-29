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
        guard visits.contains(where: { $0.level == .scan }) || Self.isSweep(visits) else { return nil }
        // This app on another phone. It asks single devices too, so its name alone says nothing.
        if visits.contains(where: { $0.client.hasPrefix("Spectra") }) { tool = "Spectra" }
    }

    /// A guest that goes on to sign in is not told as a scan any more, but the times stay.
    private static func isSweep(_ visits: [TrapVisit]) -> Bool {
        let knocks = visits.compactMap { visit in visit.first.map { (time: $0, port: visit.port) } }
        return knocks.contains { start in
            Set(knocks.filter { (0...window).contains($0.time.timeIntervalSince(start.time)) }.map(\.port)).count >= ports
        }
    }
}
