import Foundation
import Observation

/// Looks once more at what one finding of the last checkup is about, and nothing else. In step with CheckupRechecker.kt.
@Observable
final class CheckupRechecker {
    enum Limits {
        static let total: Duration = .seconds(30)
    }

    /// What the last look at a finding came to, for as long as the app is open.
    struct Note: Equatable {
        var outcome: CheckupRecheck.Outcome
        var at: Date
    }

    /// The finding being looked at.
    private(set) var running: CheckupRule?
    /// How many findings were put right: the screen answers each with a tap.
    private(set) var fixes = 0
    private var notes: [CheckupRule: Note] = [:]
    /// The checkup the notes and `running` are about.
    private var id: String?

    private let store: CheckupStore
    private let checks: CheckupChecks
    private let clock: CheckupClock
    /// Whether a checkup of any kind is on its way: it looks at everything anyway.
    @ObservationIgnored var isOtherRunning: () -> Bool = { false }
    @ObservationIgnored private var task: Task<Void, Never>?

    init(store: CheckupStore, checks: CheckupChecks, clock: CheckupClock = .system) {
        self.store = store
        self.checks = checks
        self.clock = clock
    }

    func isRunning(_ rule: CheckupRule, in id: String) -> Bool { running == rule && self.id == id }

    func note(_ rule: CheckupRule, in id: String) -> Note? { self.id == id ? notes[rule] : nil }

    func check(_ rule: CheckupRule, in id: String) {
        guard task == nil, !isOtherRunning(), CheckupRecheck.isPossible(rule), let checkup = store.checkup(id), store.isCurrent(checkup),
              let action = CheckupRecheck.action(rule, in: checkup) else { return }
        if self.id != id { notes = [:] }
        self.id = id
        notes[rule] = nil
        running = rule
        task = Task {
            let found = await clock.limited(Limits.total) { await self.look(rule, action, checkup) }
            guard !Task.isCancelled else { return }
            finish(rule, id, found ?? .none(.unchecked(.timedOut)))
        }
    }

    /// A checkup has begun, or the app has left the screen, where nothing on the network answers.
    func stop() {
        task?.cancel()
        task = nil
        running = nil
    }

    private func finish(_ rule: CheckupRule, _ id: String, _ found: Finding) {
        task = nil
        running = nil
        // Another checkup, or the person's own hand, may have been quicker.
        guard let before = store.checkup(id), store.isCurrent(before), CheckupRecheck.action(rule, in: before) != nil else { return }
        let outcome: CheckupRecheck.Outcome
        switch found {
        case .none(let why): outcome = why
        case .found(let look, let silent):
            store.settle(look, in: id, at: clock.date())
            outcome = CheckupRecheck.outcome(of: rule, before: before, after: store.checkup(id) ?? before, silent: silent)
        }
        notes[rule] = Note(outcome: outcome, at: clock.date())
        if outcome == .fixed { fixes += 1 }
    }

    // MARK: The look

    private enum Finding {
        case found(CheckupRecheck.Look, silent: Int = 0)
        case none(CheckupRecheck.Outcome)
    }

    private func look(_ rule: CheckupRule, _ action: CheckupAction, _ checkup: Checkup) async -> Finding {
        var facts = CheckupFacts(place: checkup.knownPlace, network: checkup.network)
        if rule.block == .phone {
            facts.hasScreenLock = checks.hasScreenLock()
            return settled(.phone, facts)
        }
        // The person's own word needs no network.
        if CheckupRecheck.byMark.contains(rule) {
            facts.hosts = action.subjects.map { CheckupRecheck.host($0, trust: checks.trust($0, checkup.network)) }
            facts.blocks[.devices] = .done
            let look = CheckupRecheck.Look(facts: facts, rules: CheckupRecheck.byMark, devices: Set(action.subjects.map(\.prints)))
            let after = CheckupRecheck.settle(look, in: checkup, known: store.known(checkup.network), at: 0)
            if CheckupRecheck.action(rule, in: after)?.subjects.count != action.subjects.count { return .found(look) }
        }
        let link = await checks.link()
        if let trouble = trouble(link, checkup) { return .none(trouble) }
        let found = await look(rule, action, checkup, link, facts)
        // What was learned is about that network only if the phone has stayed on it.
        if let trouble = trouble(await checks.link(), checkup) { return .none(trouble) }
        return found
    }

    /// Why this is not surely the network of the checkup.
    private func trouble(_ link: CheckupLink, _ checkup: Checkup) -> CheckupRecheck.Outcome? {
        switch link.kind {
        case .none: return .unchecked(.noWifi)
        case .mobile: return .unchecked(.mobileOnly)
        case .wifi, .wired: break
        }
        return switch link.lan.likeness(to: LANNetwork(ssid: checkup.network?.ssid, subnet: checkup.network?.subnet)) {
        case .same: nil
        case .other: .otherNetwork
        case .unclear: .unchecked(link.trouble ?? .noAnswer)
        }
    }

    private func settled(_ block: CheckupBlock, _ facts: CheckupFacts) -> Finding {
        var facts = facts
        facts.blocks[block] = .done
        return .found(CheckupRecheck.Look(facts: facts, rules: CheckupRecheck.rules(of: block)))
    }

    private func look(_ rule: CheckupRule, _ action: CheckupAction, _ checkup: Checkup, _ link: CheckupLink, _ facts: CheckupFacts) async -> Finding {
        var facts = facts
        switch rule.block {
        case .wifi:
            guard let security = link.security, security != .unknown, link.trouble == nil else { return .none(.unchecked(link.trouble ?? .nameHidden)) }
            facts.security = security
            return settled(.wifi, facts)
        case .connection:
            guard await checks.internet(link) else { return .none(.unchecked(.noInternet)) }
            let found = await checks.certificates(link)
            guard found.received >= 2 else { return .none(.unchecked(.noAnswer)) }
            facts.intercepted = found.intercepted
            return settled(.connection, facts)
        case .dns:
            guard await checks.internet(link) else { return .none(.unchecked(.noInternet)) }
            guard await !checks.isVPNOn() else { return .none(.unchecked(.vpn)) }
            var found = CheckupDNS(compared: 0)
            await checks.dns(link) { found = $0 }
            guard found.compared >= 1 else { return .none(.unchecked(.noAnswer)) }
            facts.substitutesOutside = found.substitutesOutside
            facts.substitutesLocally = found.substitutesLocally
            facts.inventsNames = found.inventsNames
            return settled(.dns, facts)
        case .devices, .forwarding:
            guard store.known(checkup.network)?.own ?? (checkup.knownPlace == .own) else { return .none(.unchecked(.foreignNetwork)) }
            guard checks.localNetwork() != .denied else { return .none(.unchecked(.noPermission)) }
            return rule.block == .devices ? await lookAtDevices(rule, action, checkup, facts) : await lookAtForwardings(rule, checkup, facts)
        case .phone, .trackers:
            return .none(.still)
        }
    }

    private func lookAtDevices(_ rule: CheckupRule, _ action: CheckupAction, _ checkup: Checkup, _ facts: CheckupFacts) async -> Finding {
        var facts = facts
        if CheckupRecheck.ofRouter.contains(rule) {
            guard let router = await checks.router(checkup.network) else { return .none(.silent) }
            let subjects = checkup.actions.filter { $0.knownRule?.block == .devices }.flatMap(\.subjects)
            facts.hosts = CheckupRecheck.adopt([router], as: subjects)
        } else {
            let hosts = await checks.look(action.subjects, checkup.network)
            facts.hosts = zip(action.subjects, hosts).compactMap { subject, host in host.map { CheckupRecheck.adopt($0, as: subject) } }
            if facts.hosts.isEmpty { return .none(.silent) }
        }
        facts.blocks[.devices] = .done
        let rules = CheckupRecheck.rules(lookingAt: facts.hosts)
        guard rules.contains(rule) else { return .none(.unchecked(.noAnswer)) }
        let look = CheckupRecheck.Look(facts: facts, rules: rules, devices: Set(facts.hosts.map(\.prints)))
        return .found(look, silent: max(0, action.subjects.count - facts.hosts.count))
    }

    private func lookAtForwardings(_ rule: CheckupRule, _ checkup: Checkup, _ facts: CheckupFacts) async -> Finding {
        var facts = facts
        guard let found = await checks.forwardings(checkup.network) else {
            // The router is there and no longer offers to open ports: that is what turning UPnP off does. What it
            // forwards is another matter, which nobody tells now.
            guard rule == .routerUpnp else { return .none(.unchecked(.routerSilent)) }
            guard await checks.router(checkup.network) != nil else { return .none(.silent) }
            return .found(CheckupRecheck.Look(facts: facts, rules: [.routerUpnp]))
        }
        facts.forwardings = found.mappings
        let subjects = checkup.actions.filter { $0.knownRule?.block == .forwarding }.flatMap(\.subjects)
        facts.hosts = found.hosts.map { CheckupRecheck.adopt($0, as: subjects) } ?? CheckupRecheck.hosts(reachedBy: found.mappings, in: checkup)
        return settled(.forwarding, facts)
    }
}
