import Foundation
import Testing
@testable import Spectra

/// The phone's name lookups against an independent resolver's. The same cases as DnsCompareTest.kt.
struct DNSCompareTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func oneAddressInCommonIsTheSameSite() {
        #expect(DNSCompare.judge(system: ["93.184.216.34"], independent: ["93.184.216.34"]) == .same)
        #expect(DNSCompare.judge(system: ["1.2.3.4", "142.250.1.5"], independent: ["142.250.1.5", "142.250.1.6"]) == .same)
    }

    @Test func aLocalAddressForAPublicSiteIsASubstitution() {
        #expect(DNSCompare.judge(system: ["192.168.1.1"], independent: ["142.250.1.5"]) == .local("192.168.1.1"))
        // A filter's sinkhole is one too.
        #expect(DNSCompare.judge(system: ["0.0.0.0"], independent: ["142.250.1.5"]) == .local("0.0.0.0"))
        #expect(DNSCompare.judge(system: ["8.8.4.4", "10.0.0.7"], independent: ["142.250.1.5"]) == .local("10.0.0.7"))
    }

    @Test func differentPublicAddressesNeedTheCertificateToTell() {
        // A large site answers from another of its servers: not a substitution by itself.
        #expect(DNSCompare.judge(system: ["151.101.1.1"], independent: ["151.101.65.1"]) == .differs("151.101.1.1"))
    }

    @Test func nothingToCompareIsNotAVerdict() {
        #expect(DNSCompare.judge(system: [], independent: ["1.1.1.1"]) == .unknown)
        #expect(DNSCompare.judge(system: ["1.1.1.1"], independent: []) == .unknown)
        // An IPv6-only answer is left alone: only IPv4 is compared.
        #expect(DNSCompare.judge(system: ["64:ff9b::5db8:d822"], independent: ["93.184.216.34"]) == .unknown)
    }

    @Test func publicAndLocalAddressesAreToldApart() {
        for address in ["8.8.8.8", "93.184.216.34", "172.32.0.1", "100.63.0.1", "198.20.0.1", "223.255.255.1"] { #expect(DNSCompare.isPublic(address), "\(address)") }
        for address in ["10.1.2.3", "192.168.0.1", "172.16.0.1", "172.31.255.255", "127.0.0.1", "169.254.1.1", "100.64.0.1", "100.127.0.1",
                        "0.0.0.0", "198.18.0.1", "224.0.0.1", "255.255.255.255"] {
            #expect(!DNSCompare.isPublic(address), "\(address)")
        }
        for text in ["", "1.2.3", "1.2.3.4.5", "256.1.1.1", "a.b.c.d", "::1", "1..2.3"] {
            #expect(DNSCompare.ipv4(text) == nil, "\(text)")
            #expect(!DNSCompare.isPublic(text))
        }
    }

    @Test func theIndependentAnswerIsReadFromJSON() {
        let json = #"{"Status":0,"Answer":[{"name":"www.apple.com","type":5,"TTL":300,"data":"www.apple.com.edgekey.net."},"#
            + #"{"name":"e6858.dsce9.akamaiedge.net","type":1,"TTL":20,"data":"23.45.67.89"},{"name":"x","type":1,"TTL":20,"data":"23.45.67.90"}]}"#
        #expect(DNSCompare.addresses(inJSON: Data(json.utf8)) == ["23.45.67.89", "23.45.67.90"])
        #expect(DNSCompare.addresses(inJSON: Data(#"{"Status":3}"#.utf8)).isEmpty)
        #expect(DNSCompare.addresses(inJSON: Data("<html>blocked</html>".utf8)).isEmpty)
    }

    private func link(_ compared: Int?, _ substituted: DNSSubstitution...) -> AssistantSnapshot.Link {
        var link = AssistantSnapshot.Link(checkedAt: now)
        link.status = "online"
        link.dnsCompared = compared
        link.dnsSubstituted = substituted
        return link
    }

    @Test func theCardsSayWhatTheComparisonShowed() {
        let fine = link(4)
        #expect(InternetCards.dnsFindings(fine) == [CardFinding(risk: .ok, text: String(localized: "Name lookups give the real addresses: \(4) well-known sites match an independent resolver."))])
        // A card about something else does not carry the good news along.
        #expect(InternetCards.dnsFindings(fine, quiet: true).isEmpty)
        #expect(AssistantDigest.dnsLines(fine).count == 1 && AssistantDigest.dnsLines(fine)[0].contains("4 well-known sites"))

        let bad = link(4, DNSSubstitution(name: "www.google.com", got: "203.0.113.9", local: false), DNSSubstitution(name: "www.apple.com", got: "192.168.1.1", local: true))
        let found = InternetCards.dnsFindings(bad, quiet: true)
        #expect(found.count == 2)
        #expect(found[0] == CardFinding(risk: .critical, text: String(localized: "Name lookups are being redirected: \("www.google.com") gets the address \("203.0.113.9"), which an independent resolver does not give and which does not prove to be that site.")))
        #expect(found[1] == CardFinding(risk: .warning, text: String(localized: "The DNS resolver answers \("www.apple.com") with a local address (\("192.168.1.1")): a filter or a redirect on the router or the phone.")))
        let lines = AssistantDigest.dnsLines(bad)
        #expect(lines[0].hasPrefix("- DNS substitution: www.google.com is answered with 203.0.113.9"))
        #expect(lines[1].contains("the local address 192.168.1.1"))
        // Never compared: not a word, good or bad.
        #expect(InternetCards.dnsFindings(link(nil)).isEmpty)
        #expect(AssistantDigest.dnsLines(link(nil)).isEmpty)
    }

    @Test func theLocalNetworkCardCarriesASubstitution() {
        var s = AssistantSnapshot()
        s.hosts = [AssistantSnapshot.Host(ip: "192.168.1.1", name: "Router", isGateway: true)]
        s.link = link(4, DNSSubstitution(name: "www.google.com", got: "203.0.113.9", local: false))
        #expect(AssistantCards.lan(s, now: now).findings.contains { $0.risk == .critical && $0.text.contains("www.google.com") })
        s.link = link(4)
        #expect(!AssistantCards.lan(s, now: now).findings.contains { $0.text == String(localized: "Name lookups give the real addresses: \(4) well-known sites match an independent resolver.") })
    }

    @Test func aSavedCheckKeepsTheComparison() throws {
        var report = DNSReport(configured: ["192.168.1.1"])
        report.compared = 4
        report.substituted = [DNSSubstitution(name: "www.google.com", got: "203.0.113.9", local: false)]
        #expect(try JSONDecoder().decode(DNSReport.self, from: JSONEncoder().encode(report)) == report)
        // A check saved before the comparison existed reads as not compared.
        let old = try JSONDecoder().decode(DNSReport.self, from: Data(#"{"configured":["192.168.1.1"]}"#.utf8))
        #expect(old.compared == nil && old.substituted == nil)
    }

    // MARK: Side by side

    /// Counts those who are waiting, and lets them go once all are there.
    private actor Gate {
        private var count = 0
        private(set) var most = 0
        func pass(_ expected: Int) async {
            count += 1
            most = max(most, count)
            for _ in 0..<200 where most < expected { try? await Task.sleep(for: .milliseconds(10)) }
            count -= 1
        }
    }

    /// A stand-in server that keeps silent takes the whole time allowed, so four in a row would not fit into the checkup's limit.
    @Test func certificatesAreAskedForAtOnce() async throws {
        let gate = Gate()
        let result = await DNSInspector.compare(DNSCompare.names, judge: { _ in .differs("203.0.113.9") },
                                                isGenuine: { _, _ in await gate.pass(DNSCompare.names.count); return false }, each: { _ in })
        #expect(await gate.most == DNSCompare.names.count)
        let found = try #require(result)
        #expect(found.compared == 4)
        #expect(found.substituted.map(\.name) == DNSCompare.names.sorted())
        #expect(found.substituted.allSatisfy { !$0.local && $0.got == "203.0.113.9" })
    }

    @MainActor
    @Test func eachNameIsToldAsSoonAsItIsCompared() async throws {
        var told: [String] = []
        let names = ["a.example", "b.example", "c.example", "d.example"]
        let result = await DNSInspector.compare(names, judge: { name in
            switch name {
            case "a.example": .differs("203.0.113.9")
            case "b.example": .local("192.0.2.1")
            case "c.example": .same
            default: .unknown
            }
        }, isGenuine: { _, _ in try? await Task.sleep(for: .milliseconds(300)); return false }, each: { told.append($0.name) })
        #expect(Set(told) == ["a.example", "b.example", "c.example"])
        #expect(told.last == "a.example")
        let found = try #require(result)
        // The whole answer is the same whatever came first.
        #expect(found.compared == 3)
        #expect(found.substituted == [DNSSubstitution(name: "a.example", got: "203.0.113.9", local: false),
                                      DNSSubstitution(name: "b.example", got: "192.0.2.1", local: true)])
        #expect(await DNSInspector.compare(["d.example"], judge: { _ in .unknown }, isGenuine: { _, _ in true }, each: { _ in }) == nil)
    }
}
