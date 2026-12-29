import Testing
import UIKit
@testable import Spectra

/// One set of signs for every conclusion. The same tables as FindingSignTest.kt, case for case.
struct FindingSignTests {
    @Test func everySignHasAShapeOfItsOwn() {
        #expect(FindingSign.allCases.map(\.symbol) == [
            "exclamationmark.octagon.fill", "exclamationmark.triangle.fill", "info.circle.fill", "checkmark.circle.fill", "questionmark.circle.fill",
        ])
        for sign in FindingSign.allCases { #expect(UIImage(systemName: sign.symbol) != nil, "\(sign.symbol)") }
    }

    @Test func aLevelHasOneSign() {
        #expect([CheckupWeight.now, .soon, .tip].map(\.sign) == [.now, .soon, .tip])
        #expect([CardRisk.critical, .warning, .info, .ok].map(\.sign) == [.now, .soon, .tip, .fine])
    }

    @Test func verdictsOfTheCheckup() {
        #expect([CheckupVerdict.act, .improve, .incomplete, .clear].map(\.sign) == [.now, .soon, .unknown, .fine])
    }

    /// Neither red nor a tick: a phone cannot tell that a room is safe, nor that it is not.
    @Test func verdictsOfAStay() {
        #expect([StayVerdict.look, .check, .partial, .quiet].map(\.sign) == [.soon, .soon, .unknown, nil])
        func finding(_ weight: String, explained: Bool? = nil) -> FindingSign {
            StayFinding(id: "a", signs: [], weight: weight, explained: explained).sign
        }
        #expect(["look", "check", "note", "later"].map { finding($0) } == [.soon, .soon, .tip, .tip])
        #expect(finding("look", explained: true) == .tip)
    }

    /// What does not open is a breakdown, not a danger.
    @Test func whatTheConnectionLetsThrough() {
        #expect([InternetAccess.full, .filtered, .whitelistOnly, .none].map(\.sign) == [.fine, .soon, .soon, .soon])
        #expect(ResourceReach(host: "example.com", ok: true, millis: 20).sign == .fine)
        #expect(ResourceReach(host: "example.com", ok: false, millis: nil).sign == .soon)
    }

    @Test func certificates() {
        func seen(trusted: Bool, expected: Bool, error: String? = nil) -> FindingSign {
            TLSObservation(host: "example.com", issuer: nil, trusted: trusted, expected: expected, error: error).sign
        }
        #expect(seen(trusted: true, expected: true) == .fine)
        #expect(seen(trusted: false, expected: true) == .now)
        #expect(seen(trusted: true, expected: false) == .now)
        #expect(seen(trusted: false, expected: false, error: "timed out") == .unknown)
    }

    @Test func links() {
        #expect([LinkInspection.Verdict.noFlags, .caution, .suspicious, .dangerous].map(\.sign) == [.fine, .soon, .soon, .now])
        func finding(_ kind: LinkInspection.Finding.Kind, _ severity: LinkInspection.Severity) -> FindingSign {
            LinkInspection.Finding(kind: kind, severity: severity, text: "").sign
        }
        #expect(finding(.lookalike, .danger) == .now)
        #expect(finding(.shortener, .caution) == .soon)
        #expect(finding(.domainInfo, .info) == .tip)
        #expect(finding(.official, .info) == .fine)
    }
}
