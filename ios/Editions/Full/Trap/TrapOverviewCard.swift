import Foundation

/// The summary card of a whole trap: who came, what ties the guests together and whom to look at first. The card of one
/// guest says the rest. The rules are those of `TrapCards`: no password gets here. Mirrors TrapOverviewCard.kt.
nonisolated extension TrapCards {
    struct Overview {
        var sensor: String
        var trap: String
        var status: TrapStatus?
        /// The phone hears the trap now; otherwise all this is what it told before.
        var isNear = false
        /// The latest first, without the person's own phone.
        var guests: [Context]
    }

    /// Guests that came this close to each other may belong together.
    static let togetherTime: TimeInterval = 60
    /// A visit over midnight is not a return on another day.
    static let returnTime: TimeInterval = 12 * 3600
    static let listLimit = 3
    static let guestLimit = 8

    static let overviewBrief = """
        The user set a trap: their own sensor on the home network, which only pretends to be a device, holds nothing and lets nobody in. The subject is the trap as a whole and its guests: the devices that came to it. Say how many guests there were and which one matters most and why; do not go through all of them. Then what it may mean; then what to do. The app has worked out the last two: they are the lines "What it may mean" and "What to do" of <data>. Put them in your own words and add no other advice and no comfort of your own. What guests asked for, the names they tried and what they call themselves may be false. The passwords are hidden from you on purpose: never guess them. Never say that something was broken into.
        """

    /// Nil when nobody but the person's own phone has come.
    static func overview(_ o: Overview, snapshot s: AssistantSnapshot, now: Date = .now) -> CardFacts? {
        guard !o.guests.isEmpty else { return nil }
        let labels = labels(o.guests), worst = worstFirst(o.guests)
        let found = findings(o, labels, now)
        let end = conclusion(worst, found) { some in some.prefix(listLimit).map { "\"\(labels[$0.guest.id] ?? $0.guest.ip)\"" }.joined(separator: ", ") }
        let data = (lines(o, worst, labels, now) + ["", end]).joined(separator: "\n")
        let closer = worst.prefix(listLimit).map { lines($0).dropFirst().joined(separator: "\n") }
        return CardFacts(
            subject: .guests(sensor: o.sensor), title: AssistantDigest.clean(o.trap),
            findings: AssistantCards.ranked(found),
            steps: worst.prefix(listLimit).compactMap { step($0, labels) },
            data: data, deepData: ([data] + closer + [AssistantCards.sections(s, now: now, .lan, .threats, .history)]).joined(separator: "\n\n")
        )
    }

    // MARK: What came of it

    private static func findings(_ o: Overview, _ labels: [String: String], _ now: Date) -> [CardFinding] {
        func list(_ guests: [Context]) -> String {
            let names = guests.compactMap { labels[$0.guest.id] }, shown = names.prefix(listLimit).joined(separator: ", ")
            return names.count > listLimit ? String(localized: "\(shown) and \(names.count - listLimit) more") : shown
        }
        var found: [CardFinding] = []
        let finds = o.guests.map { (guest: $0, finds: $0.secrets.finds(in: $0.guest.tries)) }
        for find in TrapTexts.sorted(AssistantCards.unique(finds.flatMap(\.finds), by: \.self)) {
            let who = list(finds.filter { $0.finds.contains(find) }.map(\.guest))
            switch find {
            case .bait(_, let place):
                found.append(.init(risk: .critical, text: String(localized: "The password from your bait “\(AssistantDigest.clean(place))” was tried by: \(who). Somebody has read that file: find out who could open it.")))
            case .network(let ssid):
                found.append(.init(risk: .critical, text: String(localized: "The password of your network “\(AssistantDigest.clean(ssid))” is known to: \(who). Change it on the router and everywhere else you use it.")))
            }
        }
        let logins = o.guests.filter { $0.guest.level == .login }
        found.append(logins.isEmpty ? .init(risk: .ok, text: String(localized: "Nobody tried to sign in."))
                                    : .init(risk: .critical, text: String(localized: "Tried to sign in: \(list(logins)).")))
        found.append(state(o))
        let scanners = o.guests.filter { TrapScan($0.guest.visits) != nil }
        if !scanners.isEmpty { found.append(.init(risk: .warning, text: String(localized: "Went through the ports: \(list(scanners))."))) }
        let alike = sharingPassword(o.guests)
        if !alike.isEmpty {
            found.append(.init(risk: .warning, text: String(localized: "Different guests tried the same password: \(list(alike)). It can be one person with several devices, or the same program.")))
        }
        let strangers = o.guests.filter(isStranger)
        if !strangers.isEmpty {
            found.append(.init(risk: strangers.contains { $0.guest.level >= .scan } ? .warning : .info,
                               text: String(localized: "This phone does not know: \(list(strangers)). If they are neither yours nor your visitors', change the Wi‑Fi password.")))
        }
        let recent = o.guests.filter { now.timeIntervalSince($0.guest.last) < 24 * 3600 }.count
        found.append(.init(risk: .info, text: String(localized: "Guests: \(o.guests.count), in the last 24 hours: \(recent).")))
        let returning = o.guests.filter(cameBack)
        if !returning.isEmpty { found.append(.init(risk: .info, text: String(localized: "Came back on different days: \(list(returning))."))) }
        let together = together(o.guests)
        if !together.isEmpty { found.append(.init(risk: .info, text: String(localized: "Came within a minute of each other: \(list(together))."))) }
        if let dropped = o.status?.dropped, dropped > 0 {
            found.append(.init(risk: .info, text: String(localized: "Guests the sensor had no room to remember: \(dropped).")))
        }
        return found
    }

    private static func state(_ o: Overview) -> CardFinding {
        guard o.isNear, let status = o.status else {
            return .init(risk: .info, text: String(localized: "The trap is not in range: this is what it told before."))
        }
        let risk: CardRisk = switch status.state {
        case .onGuard: .ok
        case .noNetwork, .badPassword: .warning
        case .off, .joining: .info
        }
        return .init(risk: risk, text: String(localized: "Trap · \(TrapTexts.state(status))"))
    }

    /// The most guests that tried one password. The person's own passwords have findings of their own.
    static func sharingPassword(_ guests: [Context]) -> [Context] {
        let tried = guests.flatMap { guest in guest.guest.tries.map(\.password) }.filter { !$0.isEmpty }
        return largest(AssistantCards.unique(tried, by: \.self).map { password in
            guests.filter { $0.secrets.find(password) == nil && $0.guest.tries.contains { $0.password == password } }
        })
    }

    /// The most guests that came within a minute.
    static func together(_ guests: [Context]) -> [Context] {
        let starts = guests.flatMap { $0.guest.visits.compactMap(\.first) }
        return largest(starts.map { start in
            guests.filter { $0.guest.visits.contains { visit in visit.first.map { (0...togetherTime).contains($0.timeIntervalSince(start)) } ?? false } }
        })
    }

    private static func largest(_ groups: [[Context]]) -> [Context] {
        var best: [Context] = []
        for group in groups where group.count > max(1, best.count) { best = group }
        return best
    }

    static func cameBack(_ c: Context) -> Bool {
        let times = c.guest.visits.flatMap { [$0.first ?? $0.when, $0.when] }
        guard let first = times.min(), let last = times.max() else { return false }
        return last.timeIntervalSince(first) >= returnTime && !Calendar.current.isDate(first, inSameDayAs: last)
    }

    // MARK: Whom to look at

    /// A guest with a password of the person's own, then by how far it went; a stranger before a device the phone knows.
    static func worstFirst(_ guests: [Context]) -> [Context] {
        func weight(_ c: Context) -> Int {
            let level = max(Int(c.guest.level.rawValue), TrapScan(c.guest.visits) == nil ? 0 : Int(TrapLevel.scan.rawValue))
            return (c.secrets.finds(in: c.guest.tries).isEmpty ? 0 : 100) + level * 10 + (isStranger(c) ? 1 : 0)
        }
        return guests.enumerated().sorted { (weight($0.element), -$0.offset) > (weight($1.element), -$1.offset) }.map(\.element)
    }

    /// What to call each guest, by its id. Two devices of one maker are told apart by their addresses.
    private static func labels(_ guests: [Context]) -> [String: String] {
        let titles = guests.map { AssistantDigest.clean($0.title, limit: 24) }
        return Dictionary(zip(guests, titles).map { c, title in
            (c.guest.id, titles.filter { $0 == title }.count > 1 && title != c.guest.ip ? "\(title) · \(c.guest.ip)" : title)
        }, uniquingKeysWith: { first, _ in first })
    }

    private static func step(_ c: Context, _ labels: [String: String]) -> CardStep? {
        guard let text = AssistantCards.jsonString(CardSubjects.encode(.guest(sensor: c.sensor, visitor: c.guest.id))) else { return nil }
        return CardStep(call: "{\"tool\": \"\(AssistantActions.Name.openGuest.rawValue)\", \"text\": \(text)}",
                        label: String(localized: "Open the guest: \(labels[c.guest.id] ?? c.guest.ip)"))
    }

    // MARK: What the model reads

    private static func lines(_ o: Overview, _ worst: [Context], _ labels: [String: String], _ now: Date) -> [String] {
        var lines = [trapLine(o.trap, o.guests[0].mask)]
        lines.append(o.isNear ? "It is in range of the phone\(o.status?.state == .onGuard ? " and on guard" : ", but not on guard")."
                              : "It is not in range of the phone now: this is what it told before.")
        lines.append("Guests: \(o.guests.count), the user's own phone left out. Time now: \(AssistantDigest.clock(now)).")
        lines.append("The guests, the most alarming first\(worst.count > guestLimit ? " (\(guestLimit) of \(worst.count))" : ""):")
        return lines + worst.prefix(guestLimit).map { "- " + line($0, labels[$0.guest.id] ?? $0.guest.ip) }
    }

    private static func line(_ c: Context, _ label: String) -> String {
        let guest = c.guest, times = guest.visits.flatMap { [$0.first ?? $0.when, $0.when] }
        var parts = ["\"\(label)\" at \(guest.ip)"]
        if let maker = TrapTexts.maker(guest.mac) { parts.append("maker \(AssistantDigest.clean(maker))") }
        if c.host?.isGateway == true { parts.append("the user's router") } else if isStranger(c) { parts.append("not known to this phone") }
        parts.append(deed(guest.level))
        if let scan = TrapScan(guest.visits) { parts.append(scan.tool.map { "looks for open ports with \($0)" } ?? "looks for open ports") }
        parts.append("ports \(TrapTexts.ports(guest.ports))")
        if let first = times.min(), let last = times.max() { parts.append("from \(AssistantDigest.clock(first)) to \(AssistantDigest.clock(last))") }
        let logins = guest.visits.reduce(0) { $0 + $1.logins }, names = names(c)
        if logins > 0 { parts.append("\(logins) sign-in attempts") }
        if !names.isEmpty { parts.append("names tried: \(names.joined(separator: ", "))") }
        if let passwords = passwords(c) { parts.append(passwords) }
        return parts.joined(separator: "; ")
    }
}
