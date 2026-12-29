import Foundation

/// Another look at one finding of the last checkup: only the device or the setting it is about. What the look says goes
/// into that checkup. Pure, and in step with CheckupRecheck.kt.
nonisolated enum CheckupRecheck {
    /// What one look has found.
    struct Look: Equatable, Sendable {
        /// Only the block that was looked at is done. The devices keep the prints they have in the checkup.
        var facts: CheckupFacts
        /// What the look settles; every other action stays as it was.
        var rules: Set<CheckupRule>
        /// The prints of the devices that were looked at and answered. Nil: it was not about single devices.
        var devices: Set<[String]>?
    }

    enum Outcome: Equatable, Sendable {
        case fixed
        /// On so many of the devices.
        case partly(fixed: Int, of: Int)
        case still
        /// The device did not answer. That is not the same as fixed: it may be asleep.
        case silent
        case otherNetwork
        case unchecked(CheckupReason)
    }

    /// A tag that keeps silent for half a minute may still be there, the list of devices is for the person to look
    /// through, and someone else's network is not theirs to put right.
    static func isPossible(_ rule: CheckupRule) -> Bool {
        rule.block != .trackers && rule != .reviewDevices && rule != .wifiOpenForeign
    }

    /// Settled by the mark the person gives the device.
    static let byMark: Set<CheckupRule> = [.suspiciousDevice, .newDevice]

    /// These are about the router and name no device.
    static let ofRouter: Set<CheckupRule> = [.tr069, .routerHttp]

    /// An open port is all that is seen: whether there is a password behind it is not.
    static let hidesPassword: Set<CheckupRule> = [.camera, .remoteAccess, .dataServices, .redis]

    static func rules(of block: CheckupBlock) -> Set<CheckupRule> {
        Set(CheckupRule.allCases.filter { $0.block == block && isPossible($0) })
    }

    /// What a look at `hosts` alone settles.
    static func rules(lookingAt hosts: [CheckupHost]) -> Set<CheckupRule> {
        var all = rules(of: .devices)
        if !hosts.contains(where: \.isRouter) { all.subtract(ofRouter) }
        if hosts.contains(where: \.guestsUnknown) { all.remove(.guestShares) }
        return all
    }

    /// The hosts under the prints and names the checkup has for them, so that what is said of both can be put together.
    static func adopt(_ hosts: [CheckupHost], as subjects: [CheckupSubject]) -> [CheckupHost] {
        var hosts = hosts, taken: Set<Int> = []
        for subject in subjects {
            guard let index = CheckupRules.index(of: subject.prints, in: hosts.map(\.prints)), taken.insert(index).inserted else { continue }
            hosts[index] = adopt(hosts[index], as: subject)
        }
        return hosts
    }

    static func adopt(_ host: CheckupHost, as subject: CheckupSubject) -> CheckupHost {
        var host = host
        host.prints = subject.prints
        host.name = host.name ?? subject.name
        return host
    }

    /// What is known of a device without looking at it.
    static func host(_ subject: CheckupSubject, trust: DeviceTrust = .unknown) -> CheckupHost {
        CheckupHost(ip: subject.ip ?? "", name: subject.name, kind: subject.kind.flatMap(DeviceArt.init) ?? .unknown, prints: subject.prints, trust: trust)
    }

    /// The devices the forwardings lead to, when there is no list of the network's devices. Nothing else is known of
    /// them, so what was a danger stays one for as long as anything leads there.
    static func hosts(reachedBy forwardings: [PortMapping], in checkup: Checkup) -> [CheckupHost] {
        var met: Set<[String]> = []
        return [CheckupRule.internetDanger, .internetOpen].flatMap { rule in
            (action(rule, in: checkup)?.subjects ?? []).filter { met.insert($0.prints).inserted }.map { subject in
                var host = host(subject)
                host.inbound = forwardings.filter { $0.internalClient == subject.ip }
                if rule == .internetDanger { host.webPorts = Set(host.inbound.map(\.internalPort)) }
                return host
            }
        }
    }

    static func action(_ rule: CheckupRule, in checkup: Checkup) -> CheckupAction? { checkup.actions.first { $0.knownRule == rule } }

    /// The checkup with what the look has found in it. `isHidden` says whether an action is one the person hid.
    static func settle(_ look: Look, in checkup: Checkup, known: CheckupKnownNetwork?, at now: Int, isHidden: (CheckupAction) -> Bool = { _ in false }) -> Checkup {
        let found = CheckupRules.actions(look.facts, known: known).filter { $0.knownRule.map(look.rules.contains) == true }
        var actions: [CheckupAction] = [], fixes: [CheckupFix] = []
        for old in checkup.actions {
            guard let rule = old.knownRule, look.rules.contains(rule) else {
                actions.append(old)
                continue
            }
            let new = found.first { $0.rule == old.rule }
            func fix(_ subjects: [CheckupSubject]) {
                if !old.isHidden { fixes.append(CheckupFix(rule: old.rule, weight: old.weight, subjects: subjects, value: old.value, at: now)) }
            }
            if old.subjects.isEmpty {
                if var new {
                    new.hidden = hidden(new, was: old) || isHidden(new) ? true : nil
                    actions.append(new)
                } else {
                    fix([])
                }
                continue
            }
            let still = new?.subjects ?? []
            let looked = old.subjects.filter { look.devices?.contains($0.prints) ?? true }
            let gone = looked.filter { subject in
                // It got worse: that is no fix.
                !still.contains { $0.prints == subject.prints } && CheckupRules.worse(rule, subject).map { isAbout(subject, $0, in: found) } != true
            }
            if !gone.isEmpty { fix(gone) }
            let left = CheckupRules.ordered(old.subjects.filter { !looked.contains($0) } + still)
            guard let worst = left.first else { continue }
            var action = CheckupAction(rule: old.rule, weight: worst.weight, subjects: left, value: new?.value ?? old.value)
            action.hidden = hidden(action, was: old) || isHidden(action) ? true : nil
            actions.append(action)
        }
        for var new in found where !checkup.actions.contains(where: { $0.rule == new.rule }) {
            new.hidden = isHidden(new) ? true : nil
            actions.append(new)
        }
        var result = checkup
        result.actions = actions.sorted(by: CheckupRules.goesFirst)
        result.fixed = merged((checkup.fixed ?? []) + fixes, without: actions)
        return result
    }

    private static func isAbout(_ subject: CheckupSubject, _ rule: CheckupRule, in actions: [CheckupAction]) -> Bool {
        actions.first { $0.knownRule == rule }?.subjects.contains { $0.prints == subject.prints } == true
    }

    /// What was hidden stays so while it is no worse and about no other device.
    private static func hidden(_ action: CheckupAction, was old: CheckupAction) -> Bool {
        old.isHidden && (action.knownWeight ?? .now) <= (old.knownWeight ?? .tip)
            && action.subjects.allSatisfy { subject in old.subjects.contains { $0.prints == subject.prints } }
    }

    /// One entry for a rule, without what has come back since. Nil when nothing is left.
    private static func merged(_ fixes: [CheckupFix], without actions: [CheckupAction]) -> [CheckupFix]? {
        var result: [CheckupFix] = []
        for var fix in fixes {
            if let action = actions.first(where: { $0.rule == fix.rule }) {
                fix.subjects.removeAll { subject in action.subjects.contains { $0.prints == subject.prints } }
                if fix.subjects.isEmpty { continue }
            }
            if let index = result.firstIndex(where: { $0.rule == fix.rule }) {
                result[index].subjects += fix.subjects.filter { subject in !result[index].subjects.contains { $0.prints == subject.prints } }
                result[index].at = fix.at
            } else {
                result.append(fix)
            }
        }
        return result.isEmpty ? nil : result
    }

    /// What the look came to for `rule`. `silent` is how many of its devices did not answer.
    static func outcome(of rule: CheckupRule, before: Checkup, after: Checkup, silent: Int = 0) -> Outcome {
        guard let old = action(rule, in: before), let new = action(rule, in: after) else { return .fixed }
        let gone = old.subjects.count { subject in !new.subjects.contains { $0.prints == subject.prints } }
        if gone > 0 { return .partly(fixed: gone, of: old.subjects.count) }
        return silent > 0 && silent >= old.subjects.count ? .silent : .still
    }
}
