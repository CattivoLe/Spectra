import Foundation

/// How urgent a finding is: one scale for every screen. `now` is a fact that lets someone in, read or follow today;
/// `soon` is a weak spot that takes one more step, or a sign without certainty; `tip` is worth knowing and no more.
/// Where the checkup has a rule for the finding, its weight is the answer. No screen judges for itself.
/// The same table as DangerScale.kt, with the same cases in the tests.
nonisolated enum DangerScale {
    // MARK: Devices of the network

    /// What a port finding weighs on a device nobody has vouched for. `inbound` is judged by where the router's rules
    /// lead: see `forward`; here it is the worst it can be.
    static func weight(of code: RiskCode) -> CheckupWeight {
        switch CheckupRules.outcome(of: code) {
        case .action(let rule): rule.weight
        case .nothing: .tip
        case .forwarding:
            switch code {
            case .inbound: CheckupRule.internetDanger.weight
            case .forwardingOn: CheckupRule.portForwards.weight
            default: CheckupRule.routerUpnp.weight
            }
        }
    }

    /// The same on this device: one the owner trusts gets a milder word, as in the checkup. Its card keeps the finding
    /// even when there is nothing left to do about it.
    static func weight(of code: RiskCode, trust: DeviceTrust) -> CheckupWeight {
        let weight = weight(of: code)
        guard trust == .trusted else { return weight }
        switch CheckupRules.outcome(of: code) {
        case .action(let rule) where CheckupRules.aboutDevices.contains(rule): return weight.lowered ?? .tip
        default: return weight
        }
    }

    /// What the router's rules to a device weigh; nil when none leads to it.
    static func inbound(_ host: CheckupHost) -> CheckupWeight? {
        guard let weight = CheckupRules.reach(host)?.weight else { return nil }
        return host.trust == .trusted ? weight.lowered ?? .tip : weight
    }

    /// One rule of the router. A device that is not in the list is unknown, and so is what waits behind the port.
    static func forward(_ rule: PortMapping, to host: CheckupHost?) -> CheckupWeight {
        guard var host else { return CheckupRule.portForwards.weight }
        host.inbound = [rule]
        return inbound(host) ?? CheckupRule.portForwards.weight
    }

    /// A port of the public address that answers from outside. Only its number is known.
    static func openPort(_ port: Int) -> CheckupWeight {
        CheckupRules.dangerousPorts.contains(port) ? CheckupRule.internetDanger.weight : CheckupRule.internetOpen.weight
    }

    static func openPorts(_ ports: [Int]) -> CheckupWeight? { ports.map(openPort).max() }

    /// What the owner said about a device, and whether it has only just come; nil when there is nothing to say.
    static func standing(trust: DeviceTrust, isNew: Bool) -> CheckupWeight? {
        switch trust {
        case .suspicious: CheckupRule.suspiciousDevice.weight
        case .unknown where isNew: CheckupRule.newDevice.weight
        default: nil
        }
    }

    // MARK: Known vulnerabilities

    /// A program is matched by its version, a model by its name alone: the firmware may already have the fix.
    static func vulnerability(_ severity: KnownVulnerability.Severity, exploited: Bool, model: Bool) -> CheckupWeight {
        if exploited { return model ? .soon : .now }
        return severity >= .high ? .soon : .tip
    }

    // MARK: Wi‑Fi

    /// Nil when there is nothing against the protection itself. Someone else's network cannot be fixed, only not trusted.
    static func wifi(_ auth: AuthMode, isOwn: Bool) -> CheckupWeight? {
        switch auth.rawValue {
        case 0: isOwn ? CheckupRule.wifiOpen.weight : CheckupRule.wifiOpenForeign.weight
        case 1: isOwn ? CheckupRule.wifiWep.weight : CheckupRule.wifiOpenForeign.weight
        case 2: CheckupRule.wifiWpa1.weight
        default: nil
        }
    }

    /// Enough frames for an attack, or only something like one.
    static func deauth(_ severity: DeauthEvent.Severity) -> CheckupWeight {
        switch severity {
        case .critical: .now
        case .warning: .soon
        case .info: .tip
        }
    }

    // MARK: Bluetooth

    /// `separated` is what the tag says of its owner; nil when it cannot say.
    static func tracker(_ level: TrackerAssessment.Level, separated: Bool?) -> CheckupWeight {
        switch level {
        case .alert: CheckupRule.trackerFollows.weight
        case .watch: separated == true ? CheckupRule.trackerLost.weight : CheckupRule.trackerNearby.weight
        case .info: .tip
        }
    }

    // MARK: The internet and links

    static let intercepted = CheckupRule.httpsIntercepted.weight
    static let inventedNames = CheckupRule.dnsInvents.weight

    /// The answer was someone else's address, or one of a local network.
    static func substituted(local: Bool) -> CheckupWeight {
        local ? CheckupRule.dnsLocal.weight : CheckupRule.dnsSubstituted.weight
    }

    static func link(_ severity: LinkInspection.Severity) -> CheckupWeight {
        switch severity {
        case .danger: .now
        case .caution: .soon
        case .info: .tip
        }
    }
}

extension Threats.Finding {
    var weight: CheckupWeight { severity == .critical ? .now : .soon }
}

nonisolated extension TrackerAssessment {
    var weight: CheckupWeight { DangerScale.tracker(level, separated: separated) }
}
