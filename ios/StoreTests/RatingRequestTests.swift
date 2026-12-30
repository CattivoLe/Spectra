import Foundation
import Testing
@testable import Spectra

/// When the app asks for a rating. Asked too early or over a list of problems, people answer with one star.
struct RatingRequestTests {
    private static let day: TimeInterval = 86400
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func checkup(daysAgo: Double, _ rules: [CheckupRule] = [], missed: Set<CheckupBlock> = [], fixed: [CheckupFix]? = nil) -> Checkup {
        let at = (now - daysAgo * Self.day).milliseconds
        return Checkup(id: "\(at)", startedAt: at - 1000, finishedAt: at, rules: 1, place: "own", network: nil,
                       blocks: Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.map {
                           ($0.rawValue, missed.contains($0) ? CheckupBlockState.unchecked(.timedOut) : .done)
                       }),
                       actions: rules.map { CheckupAction(rule: $0.rawValue, weight: $0.weight.rawValue, subjects: []) }, fixed: fixed)
    }

    private func fix(_ rule: CheckupRule, daysAgo: Double, weight: CheckupWeight? = nil) -> CheckupFix {
        CheckupFix(rule: rule.rawValue, weight: (weight ?? rule.weight).rawValue, subjects: [], at: (now - daysAgo * Self.day).milliseconds)
    }

    private func isGood(_ checkup: Checkup, fixedSinceLast: Bool = false, inSight: Bool = false) -> Bool {
        var comparison = CheckupComparison()
        if fixedSinceLast { comparison.fixed = [CheckupChange(rule: .ftp)] }
        return RatingRule.isGoodNews(checkup, comparison: comparison, isResultInSight: inSight, now: now)
    }

    private func isDue(_ days: [Double], asked: RatingRule.Asked? = nil) -> Bool {
        RatingRule.isDue(kept: days.map { checkup(daysAgo: $0) }, asked: asked, version: "2.5.0", now: now)
    }

    @Test func nothingUrgentIsGoodNews() {
        #expect(isGood(checkup(daysAgo: 0)))
        #expect(isGood(checkup(daysAgo: 0), inSight: true))
        // Not known is not good.
        #expect(!isGood(checkup(daysAgo: 0, missed: [.devices])))
        // Only the phone itself was looked at.
        #expect(!isGood(checkup(daysAgo: 0, missed: Set(CheckupBlock.allCases).subtracting([.phone]))))
    }

    @Test func problemsAreNot() {
        #expect(CheckupRule.telnet.weight == .now && CheckupRule.ftp.weight == .soon)
        #expect(!isGood(checkup(daysAgo: 0, [.telnet])))
        #expect(!isGood(checkup(daysAgo: 0, [.ftp])))
    }

    @Test func somethingPutRightIsUnlessItIsStillRed() {
        #expect(isGood(checkup(daysAgo: 0, [.ftp]), fixedSinceLast: true))
        #expect(isGood(checkup(daysAgo: 0, [.ftp], fixed: [fix(.telnet, daysAgo: 0)])))
        #expect(!isGood(checkup(daysAgo: 0, [.telnet]), fixedSinceLast: true))
        #expect(!isGood(checkup(daysAgo: 0, [.telnet], fixed: [fix(.ftp, daysAgo: 0)])))
        // A tip is no achievement.
        #expect(!isGood(checkup(daysAgo: 0, [.ftp], fixed: [fix(.telnet, daysAgo: 0, weight: .tip)])))
    }

    /// On an open iPhone Duo the findings stay beside the list.
    @Test func neverOverFindings() {
        #expect(!isGood(checkup(daysAgo: 0, [.ftp]), fixedSinceLast: true, inSight: true))
        #expect(!isGood(checkup(daysAgo: 0, [.ftp], fixed: [fix(.telnet, daysAgo: 0)]), inSight: true))
    }

    @Test func oldNewsIsNoNews() {
        #expect(isGood(checkup(daysAgo: 0.9)))
        #expect(!isGood(checkup(daysAgo: 1.1)))
        #expect(isGood(checkup(daysAgo: 5, fixed: [fix(.telnet, daysAgo: 0.1)])))
    }

    @Test func notBeforeTheAppIsKnown() {
        #expect(!isDue([]))
        #expect(!isDue([0, 5]))
        #expect(!isDue([0, 1, 2.9]))
        #expect(isDue([0, 1, 3]))
    }

    @Test func onceInAVersionAndInFourMonths() {
        let days = [0.0, 200, 300]
        #expect(!isDue(days, asked: .init(version: "2.5.0", at: now - 150 * Self.day)))
        #expect(!isDue(days, asked: .init(version: "2.4.0", at: now - 119 * Self.day)))
        #expect(isDue(days, asked: .init(version: "2.4.0", at: now - 120 * Self.day)))
        // The clock was set back since.
        #expect(!isDue(days, asked: .init(version: "2.4.0", at: now + 10 * Self.day)))
    }

    @Test func whatWasAskedIsKept() throws {
        let suite = "rating-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(RatingRule.Asked.last(in: defaults) == nil)
        let asked = RatingRule.Asked(version: "2.5.0", at: now)
        asked.remember(in: defaults)
        #expect(RatingRule.Asked.last(in: defaults) == asked)
    }

    @Test func theLinkOpensTheReviewForm() {
        #expect(AppLinks.review.absoluteString == "https://apps.apple.com/app/id6832088075?action=write-review")
    }
}
