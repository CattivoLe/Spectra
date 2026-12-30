import StoreKit
import SwiftUI

/// When to ask for a rating in the App Store: a few checkups on, after one with good news, and rarely. iOS decides
/// whether its window is shown and does not tell, so all that is kept is when and in which version the app has asked.
nonisolated enum RatingRule {
    static let leastCheckups = 3
    static let leastAge: TimeInterval = 3 * 86400
    /// The news has to be of today: the last checkup may be weeks old.
    static let freshness: TimeInterval = 86400
    /// iOS shows no more than three in a year.
    static let pause: TimeInterval = 120 * 86400

    struct Asked: Equatable {
        var version: String
        var at: Date
    }

    /// Nothing urgent, or something put right and nothing red left. With the findings in sight only the first will do.
    static func isGoodNews(_ checkup: Checkup, comparison: CheckupComparison?, isResultInSight: Bool, now: Date) -> Bool {
        guard checkup.isWorthSaving else { return false }
        let fixes = (checkup.fixed ?? []).filter { $0.action.knownWeight != .tip }
        let last = ([checkup.finished] + fixes.map(\.date)).max() ?? checkup.finished
        guard now.timeIntervalSince(last) < freshness else { return false }
        switch CheckupRules.verdict(checkup) {
        case .clear: return true
        case .act: return false
        case .improve, .incomplete:
            return !isResultInSight && (!fixes.isEmpty || comparison?.fixed.isEmpty == false)
        }
    }

    /// Whether the person knows the app well enough and was not asked lately. `kept` are the saved checkups.
    static func isDue(kept: [Checkup], asked: Asked?, version: String, now: Date) -> Bool {
        guard kept.count >= leastCheckups, let first = kept.map(\.finished).min(), now.timeIntervalSince(first) >= leastAge else { return false }
        guard let asked else { return true }
        return asked.version != version && now.timeIntervalSince(asked.at) >= pause
    }
}

nonisolated extension RatingRule.Asked {
    private static let versionKey = "ratingAskedVersion", dateKey = "ratingAskedAt"

    static func last(in defaults: UserDefaults = .standard) -> Self? {
        guard let version = defaults.string(forKey: versionKey), let at = defaults.object(forKey: dateKey) as? Date else { return nil }
        return Self(version: version, at: at)
    }

    func remember(in defaults: UserDefaults = .standard) {
        defaults.set(version, forKey: Self.versionKey)
        defaults.set(at, forKey: Self.dateKey)
    }
}

extension Edition {
    /// Asks for a rating on the Checkup tab once the person is back from a result with good news.
    struct RatingRequest: ViewModifier {
        /// The checkup whose result was read, while nothing else goes on in the tab.
        var read: String?
        /// The result stands beside the list, findings and all.
        var isResultInSight: Bool

        @Environment(CheckupStore.self) private var store
        @Environment(\.scenePhase) private var scenePhase
        @Environment(\.requestReview) private var requestReview

        /// Another look may put a finding right: that is news too.
        private struct Moment: Equatable {
            var checkup: String
            var fixes: Int
        }

        private var moment: Moment? {
            guard scenePhase == .active, let read, let checkup = store.latest, checkup.id == read else { return nil }
            return Moment(checkup: read, fixes: checkup.fixed?.count ?? 0)
        }

        func body(content: Content) -> some View {
            content.task(id: moment) {
                guard moment != nil else { return }
                do { try await Task.sleep(for: .seconds(isResultInSight ? 5 : 2)) } catch { return }
                ask()
            }
        }

        private func ask() {
            #if DEBUG && targetEnvironment(simulator)
            if ScreenshotDemo.isOn { return }
            #endif
            let now = Date.now, version = AppLinks.shortVersion
            guard let checkup = store.latest, checkup.id == read, !UIApplication.shared.hasWindowOnTop,
                  RatingRule.isDue(kept: store.checkups, asked: .last(), version: version, now: now),
                  RatingRule.isGoodNews(checkup, comparison: store.comparison(of: checkup), isResultInSight: isResultInSight, now: now)
            else { return }
            RatingRule.Asked(version: version, at: now).remember()
            requestReview()
        }
    }
}
