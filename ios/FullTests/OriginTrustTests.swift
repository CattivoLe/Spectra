import Foundation
import Testing
@testable import Spectra

struct OriginTrustTests {
    private func authority() throws -> (ca: LocalCertificateAuthority, dir: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("origin-trust-\(UUID().uuidString)")
        return (try LocalCertificateAuthority.open(dir, guard: PlainKeyGuard()), dir)
    }

    @Test func theNameAndTheIssuerBothCount() throws {
        let (ca, dir) = try authority()
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = Data(ca.certificateDER)
        let chain = [Data(ca.leafDER(for: "api.example.com")), root]
        #expect(OriginTrust.problem(chain: chain, host: "api.example.com", anchors: [root]) == nil)
        #expect(OriginTrust.problem(chain: chain, host: "bank.example.com", anchors: [root]) == .wrongName)
        // The phone's own roots do not include this one, though the server sent it along.
        #expect(OriginTrust.problem(chain: chain, host: "api.example.com") == .untrusted)
    }

    @Test func anAddressIsCheckedLikeAName() throws {
        let (ca, dir) = try authority()
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = Data(ca.certificateDER)
        #expect(OriginTrust.problem(chain: [Data(ca.leafDER(for: "api.example.com")), root], host: "192.0.2.1", anchors: [root]) == .wrongName)
    }

    @Test func whatCannotBeReadIsNotTrusted() {
        #expect(OriginTrust.problem(chain: [], host: "example.com") == .untrusted)
        #expect(OriginTrust.problem(chain: [Data([1, 2, 3])], host: "example.com") == .untrusted)
    }

    /// Recordings saved before the check have no such field.
    @Test func anOldRecordingStillOpens() throws {
        var flow = TrafficSamples.flow()
        var fields = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(flow)) as? [String: Any])
        #expect(fields["serverProblem"] == nil)
        fields.removeValue(forKey: "serverProblem")
        #expect(try JSONDecoder().decode(TrafficFlow.self, from: JSONSerialization.data(withJSONObject: fields)) == flow)
        flow.serverProblem = .expired
        #expect(try JSONDecoder().decode(TrafficFlow.self, from: JSONEncoder().encode(flow)).serverProblem == .expired)
    }

    @Test func theCardWarnsAndDoesNotCallItFine() {
        var flow = TrafficSamples.flow()
        flow.serverProblem = .wrongName
        let facts = AssistantCards.traffic([flow], name: "Recording", digest: "d")
        #expect(facts.findings.contains { $0.risk == .warning && $0.text.contains("1") })
    }
}
