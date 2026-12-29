import Foundation

/// How far the person has come with this network since its first checkup. In step with CheckupProgress.kt.
nonisolated struct CheckupProgress: Equatable, Sendable {
    var fixed = 0
    /// As many as there are to fix in the checkup.
    var left = 0
    /// Nobody can say now: the block was not checked, or the device is away.
    var unknown = 0
    /// When the first of them was found. Nil: in this very checkup.
    var since: Int?

    var found: Int { fixed + left + unknown }
    /// Without anything put right there is no progress to speak of.
    var isWorthShowing: Bool { fixed > 0 }

    private struct Problem {
        enum State { case left, fixed, unknown }
        var state: State
        var weight: CheckupWeight
        /// Those not yet seen without it.
        var devices: [[String]]
        var foundIn: Checkup
    }

    /// The same trouble in its several shapes: one that gave way to another no milder is not put right. Some hide the
    /// others: a folder open to guests is not also said to be open without a password.
    private static let families: [Set<CheckupRule>] = [
        [.internetDanger, .internetOpen, .portForwards], [.guestShares, .dataServices], [.wifiOpen, .wifiWep, .wifiWpa1], [.suspiciousDevice, .newDevice], [.dnsSubstituted, .dnsLocal],
    ]

    init() {}

    /// `all` are the checkups that are kept, `current` may be among them. `isSeen` tells whether a device was on the
    /// network during a checkup. A problem is one rule, whatever the number of its devices, as in the list on screen.
    init(_ current: Checkup, among all: [Checkup], isSeen: (Checkup, [String]) -> Bool) {
        guard let network = current.network, network.isRecognisable else { return }
        let earlier = all.filter { old in
            old.id != current.id && old.startedAt < current.startedAt && old.network.map(network.isSame) == true
        }
        var problems: [CheckupRule: Problem] = [:]
        for checkup in earlier.sorted(by: { $0.startedAt < $1.startedAt }) + [current] {
            Self.go(through: checkup, &problems) { isSeen(checkup, $0) }
        }
        func count(_ state: Problem.State) -> Int { problems.values.count { $0.state == state } }
        fixed = count(.fixed)
        left = count(.left)
        unknown = count(.unknown)
        let first = problems.values.map(\.foundIn).min { $0.startedAt < $1.startedAt }
        since = first.flatMap { $0.id == current.id ? nil : $0.finishedAt }
    }

    private static func go(through checkup: Checkup, _ problems: inout [CheckupRule: Problem], isSeen: ([String]) -> Bool) {
        /// The devices that had the problem and are away: nobody knows about them, whatever the others show.
        let away = problems.mapValues { $0.devices.filter { !isSeen($0) } }
        // Put right by another look at it alone: it was there when the checkup ended.
        for fix in checkup.fixed ?? [] {
            guard let rule = fix.action.knownRule, let weight = fix.action.knownWeight, weight != .tip else { continue }
            let rest = away[rule] ?? []
            problems[rule] = Problem(state: rest.isEmpty ? .fixed : .unknown, weight: weight, devices: rest, foundIn: problems[rule]?.foundIn ?? checkup)
        }
        let actions = checkup.actions.filter { $0.knownRule != nil && $0.knownWeight != nil }
        for action in actions {
            guard let rule = action.knownRule, let weight = action.knownWeight else { continue }
            // Hidden, or milder because the device is trusted: it has not gone, and it is not counted either.
            problems[rule] = action.isHidden || weight == .tip ? nil
                : Problem(state: .left, weight: weight, devices: action.subjects.map(\.prints) + (away[rule] ?? []),
                          foundIn: problems[rule]?.foundIn ?? checkup)
        }
        for (rule, problem) in problems where problem.state != .fixed && !actions.contains(where: { $0.knownRule == rule }) {
            let family = families.first { $0.contains(rule) } ?? []
            if rule.block == .trackers {
                // A tag that is not heard may just have left.
                problems[rule] = nil
            } else if !checkup.isDone(rule.block) {
                problems[rule]?.state = .unknown
            } else if let rest = away[rule], !rest.isEmpty {
                problems[rule]?.state = .unknown
                problems[rule]?.devices = rest
            } else if actions.contains(where: { $0.knownRule.map(family.contains) == true && $0.knownWeight ?? .tip >= problem.weight }) {
                problems[rule] = nil
            } else {
                problems[rule]?.state = .fixed
                problems[rule]?.devices = []
            }
        }
    }
}
