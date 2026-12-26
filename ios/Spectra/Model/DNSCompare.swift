import Foundation

/// One name the phone's resolver answered with an address an independent resolver does not give.
struct DNSSubstitution: Codable, Equatable, Hashable, Sendable {
    var name: String
    /// What the phone's resolver answered.
    var got: String
    /// The answer is an address of a local network: a filter or a redirect close by, on the router or the phone.
    var local: Bool
}

/// The comparison of the phone's name lookups with an independent resolver's: are the answers the real ones?
///
/// The same site is served from many addresses, and two honest resolvers often give different ones, so a difference
/// alone proves nothing. An answer counts as substituted when it is a local address where a public one is expected,
/// or when it differs and the server at that address cannot show the site's certificate. Pure rules; the lookups
/// themselves are in `DNSInspector`. Mirrors the Android `core/DnsCompare.kt`.
nonisolated enum DNSCompare {
    /// Names every network should resolve honestly: large, stable, served over HTTPS, and not on family filters'
    /// lists. They are the same for everyone, so asking about them tells the independent resolver nothing.
    static let names = ["example.com", "www.wikipedia.org", "www.google.com", "www.apple.com"]

    enum Verdict: Equatable, Sendable {
        /// At least one address in common.
        case same
        /// A local address instead of a public one.
        case local(String)
        /// Public on both sides and nothing in common: only the certificate can tell.
        case differs(String)
        /// One side gave no IPv4 address: nothing to compare.
        case unknown
    }

    /// A name that could be compared; no substitution is an honest answer.
    struct Answer: Equatable, Sendable {
        var name: String
        var substitution: DNSSubstitution?
    }

    static func judge(system: [String], independent: [String]) -> Verdict {
        let mine = system.filter { ipv4($0) != nil }
        let theirs = independent.filter { ipv4($0) != nil }
        guard let first = mine.first, !theirs.isEmpty else { return .unknown }
        if !Set(mine).isDisjoint(with: theirs) { return .same }
        if let inside = mine.first(where: { !isPublic($0) }), theirs.allSatisfy(isPublic) { return .local(inside) }
        return .differs(first)
    }

    /// The A records of a DNS-over-HTTPS answer in JSON (`application/dns-json`).
    static func addresses(inJSON data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = root["Answer"] as? [[String: Any]] else { return [] }
        return answers.compactMap { answer in
            guard (answer["type"] as? Int) == 1, let text = answer["data"] as? String, ipv4(text) != nil else { return nil }
            return text
        }
    }

    static func ipv4(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let bytes = parts.compactMap { UInt8($0) }
        return bytes.count == 4 ? bytes : nil
    }

    /// An address a site on the internet can have: not private, shared, loopback, link-local, test or reserved space.
    static func isPublic(_ text: String) -> Bool {
        guard let b = ipv4(text) else { return false }
        switch (b[0], b[1]) {
        case (0, _), (10, _), (127, _): return false
        case (100, 64...127): return false          // shared address space of providers
        case (169, 254): return false
        case (172, 16...31): return false
        case (192, 168): return false
        case (198, 18...19): return false           // benchmarking
        case (224..., _): return false              // multicast and reserved
        default: return true
        }
    }
}
