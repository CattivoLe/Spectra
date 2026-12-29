import Foundation

/// The summary card of a guest. Same contract as `AssistantCards`: what it did, what to do about it and the buttons come
/// from the rules, the model only puts them into words. No password gets here, only that one was tried and whose it is.
/// What the guest says about itself is cleaned, and no button depends on it. Mirrors TrapCards.kt.
nonisolated enum TrapCards {
    struct Context {
        var sensor: String
        /// What the trap is called and what it pretends to be.
        var trap: String
        var mask: TrapMask?
        var guest: TrapVisitor
        /// What to call the guest: its name, its maker or its address.
        var title: String
        /// Nil when only its maker or address is known.
        var name: String?
        /// The person named it or a scan has seen it: a name it gave itself does not count.
        var isKnown = false
        var secrets = TrapSecrets(baits: [], networks: [])
        /// The same device in the list of the local network.
        var host: AssistantSnapshot.Host?
        /// The trap is within reach, so the phone is where the guest was: elsewhere its address is another device.
        var isNear = false
    }

    static let visitLimit = 12
    static let nameLimit = 5

    static let brief = """
        The user set a trap: their own sensor on the home network, which only pretends to be a device, holds nothing and lets nobody in. The subject is a guest: another device that came to the trap. Say what the guest did to the trap, how fast and with which program; then what it may mean; then what to do. The app has worked out the last two: they are the lines "What it may mean" and "What to do" of <data>. Put them in your own words and add no other advice and no comfort of your own. What the guest asked for, the names it tried and what it calls itself may be false. The passwords are hidden from you on purpose: never guess them. Never say that something was broken into.
        """

    static func guest(_ c: Context, snapshot s: AssistantSnapshot, now: Date = .now) -> CardFacts {
        let guest = c.guest, subject = CardSubject.guest(sensor: c.sensor, visitor: guest.id)
        let title = AssistantDigest.clean(c.title)
        let ties = c.host.map { CrossLinks.host(s, $0, now: now) } ?? []
        var found = findings(c)
        if !guest.isOwn { found += CrossLinks.findings(ties) }
        var data = lines(c).joined(separator: "\n")
        if let host = c.host {
            var alone = s
            alone.hosts = [host]
            data += "\n\nThe same device in the list of the local network. " + AssistantDigest.section(.lan, snapshot: alone, now: now) + CrossLinks.block(ties)
        }
        data += "\n\n" + conclusion([c], found)
        return CardFacts(
            subject: subject, title: c.title == guest.ip ? title : "\(title) · \(guest.ip)",
            findings: AssistantCards.ranked(found), steps: steps(c, subject),
            data: data, deepData: data + "\n\n" + AssistantCards.sections(s, now: now, .lan, .threats, .history)
        )
    }

    // MARK: What it did

    private static func findings(_ c: Context) -> [CardFinding] {
        let guest = c.guest
        if guest.isOwn { return [.init(risk: .ok, text: String(localized: "This is your own phone."))] }
        var found: [CardFinding] = []
        let finds = c.secrets.finds(in: guest.tries)
        for find in finds {
            switch find {
            case .bait(_, let place):
                found.append(.init(risk: .critical, text: String(localized: "It tried the password from your bait “\(AssistantDigest.clean(place))”: somebody has read that file. Find out who could open it.")))
            case .network(let ssid):
                found.append(.init(risk: .critical, text: String(localized: "It knows the password of your network “\(AssistantDigest.clean(ssid))”. Change it on the router and everywhere else you use it.")))
            }
        }
        let logins = guest.visits.reduce(0) { $0 + $1.logins }, names = names(c)
        if logins > 0 || guest.level == .login {
            found.append(.init(risk: .critical, text: names.isEmpty
                ? String(localized: "Tried to sign in. Attempts: \(max(logins, 1)).")
                : String(localized: "Tried to sign in. Attempts: \(max(logins, 1)), names: \(names.joined(separator: ", ")).")))
            found.append(.init(risk: .ok, text: String(localized: "The trap lets nobody in: there is nothing behind it.")))
        } else {
            found.append(.init(risk: .ok, text: String(localized: "It did not try to sign in.")))
        }
        let sweep = TrapScan.sweep(guest.visits)
        if let sweep {
            found.append(.init(risk: .warning, text: String(localized: "Went through ports within \(sweep.seconds) s: \(TrapTexts.ports(sweep.ports)).")))
        } else {
            found.append(.init(risk: .info, text: String(localized: "Knocked at ports: \(TrapTexts.ports(guest.ports)).")))
        }
        if let scan = TrapScan(guest.visits) {
            if scan.tool == nil, sweep != nil {
                found.append(.init(risk: .info, text: String(localized: "Programs that look for a way in go through ports like that. So do some TVs, routers and home apps.")))
            } else {
                found.append(.init(risk: .warning, text: TrapTexts.explain(scan)))
            }
        }
        if !guest.tries.isEmpty, finds.isEmpty {
            found.append(.init(risk: .info, text: String(localized: "Passwords it tried: \(guest.tries.count). None is from your baits or saved networks.")))
        } else if guest.tries.isEmpty, guest.visits.contains(where: \.sentPassword) {
            found.append(.init(risk: .info, text: String(localized: "Sent a password this phone does not have: the sensor could not read it or told another phone.")))
        }
        return found + who(c)
    }

    /// Who it is, and what its own ports say once they were checked.
    private static func who(_ c: Context) -> [CardFinding] {
        var found: [CardFinding] = []
        if c.host?.isGateway == true {
            found.append(.init(risk: .info, text: String(localized: "This is your router. Some of them look around the network by themselves.")))
        } else if c.host?.trust == "trusted" {
            found.append(.init(risk: .ok, text: String(localized: "You marked it as yours.")))
        } else if isStranger(c) {
            found.append(.init(risk: c.guest.level >= .scan ? .warning : .info,
                               text: String(localized: "This phone does not know the device. If it is neither yours nor your visitors', change the Wi‑Fi password.")))
        }
        if c.guest.mac == nil {
            found.append(.init(risk: .info, text: String(localized: "The sensor could not see its hardware address: the guest may come from behind the router.")))
        }
        if let host = c.host {
            found += AssistantCards.hostRisks(host, withName: false)
            if host.portsScanned, let ports = AssistantCards.portFinding(host) { found.append(ports) }
        }
        return found
    }

    /// Neither the person nor a scan of the network can tell what it is.
    static func isStranger(_ c: Context) -> Bool { !c.isKnown && c.host?.isGateway != true && c.host?.trust != "trusted" }

    // MARK: Next steps

    private static func steps(_ c: Context, _ subject: CardSubject) -> [CardStep] {
        guard c.isNear, !c.guest.isOwn else { return [] }
        var steps: [CardStep] = []
        if let host = c.host {
            if !host.allPortsScanned { steps.append(AssistantCards.portScan(host.ip, all: host.portsScanned)) }
        } else {
            steps.append(AssistantCards.step(.scanLAN, label: String(localized: "Look for it on the local network")))
        }
        if c.name == nil, let text = AssistantCards.jsonString(CardSubjects.encode(subject)) {
            steps.append(CardStep(call: "{\"tool\": \"\(AssistantActions.Name.askName.rawValue)\", \"text\": \(text)}",
                                  label: String(localized: "Ask the device itself for its name")))
        }
        return steps
    }

    // MARK: What the model reads

    static func trapLine(_ name: String, _ mask: TrapMask?) -> String {
        "Trap: \"\(AssistantDigest.clean(name))\"\(mask.map { ", pretends to be \(pretence($0))" } ?? ""). It answers whoever connects and lets nobody in."
    }

    static func lines(_ c: Context) -> [String] {
        let guest = c.guest
        var lines = [trapLine(c.trap, c.mask)]
        var who = ["Guest: \(c.name.map { "\"\(AssistantDigest.clean($0))\"" } ?? "name not known")", guest.ip]
        if let mac = guest.mac { who.append(mac) }
        if let maker = TrapTexts.maker(guest.mac) { who.append("maker \(AssistantDigest.clean(maker))") }
        lines.append(who.joined(separator: ", "))
        if let sweep = TrapScan.sweep(guest.visits) { lines.append("Went through \(sweep.ports.count) ports within \(sweep.seconds) s: \(TrapTexts.ports(sweep.ports))") }
        if let tool = TrapScan(guest.visits)?.tool { lines.append("Program, by its traces: \(tool)") }
        if let passwords = passwords(c) { lines.append(passwords) }
        // Oldest first: the order is half of what there is to tell.
        let visits = guest.visits.prefix(visitLimit).reversed().map { "- " + line($0, c) }
        lines.append("What it did, oldest first\(guest.visits.count > visitLimit ? " (the latest \(visitLimit) of \(guest.visits.count))" : ""):")
        return lines + visits
    }

    /// How many it tried and whose they are, never what they are.
    static func passwords(_ c: Context) -> String? {
        guard !c.guest.tries.isEmpty else { return nil }
        let own = c.secrets.finds(in: c.guest.tries).map { find in
            switch find {
            case .bait(_, let place): "one is from the user's bait file \"\(AssistantDigest.clean(place))\", which nobody should have read"
            case .network(let ssid): "one is the password of the user's own saved network \"\(AssistantDigest.clean(ssid))\""
            }
        }
        return "Passwords tried: \(c.guest.tries.count), hidden; " + (own.isEmpty ? "none is from a bait or a saved network" : own.joined(separator: "; "))
    }

    static func deed(_ level: TrapLevel) -> String {
        switch level {
        case .touch: "only connected"
        case .talk: "talked to the service"
        case .scan: "scanned the ports"
        case .login: "tried to sign in"
        }
    }

    /// What it may mean and what to do, worked out here: a small model left to judge for itself comforts after an attempt
    /// to sign in and has the password changed after a TV. The guests come the most alarming first; `names` is what to
    /// call them when the card is about more than one.
    static func conclusion(_ guests: [Context], _ found: [CardFinding], names: (([Context]) -> String)? = nil) -> String {
        let finds = TrapTexts.sorted(AssistantCards.unique(guests.flatMap { $0.secrets.finds(in: $0.guest.tries) }, by: \.self))
        let alarming = guests.filter { $0.guest.level >= .scan || TrapScan($0.guest.visits) != nil }
        let strangers = (alarming.isEmpty ? guests : alarming).filter(isStranger)
        let whose = "Find out whose " + (names.map { "these are: \($0(strangers))" } ?? "device it is")
        let meaning, advice: String
        if guests.allSatisfy(\.guest.isOwn) {
            (meaning, advice) = ("The user tried the trap with this phone.", "Nothing needs doing.")
        } else if !finds.isEmpty {
            let all = finds.map { find in
                let who = names?(guests.filter { $0.secrets.finds(in: $0.guest.tries).contains(find) }) ?? "the guest"
                return switch find {
                case .bait(_, let place):
                    ("The password from the user's bait file \"\(AssistantDigest.clean(place))\" was tried by \(who): somebody has read that file.",
                     "Find out who could open that file.")
                case .network(let ssid):
                    ("The password of the user's own network \"\(AssistantDigest.clean(ssid))\" is known to \(who).",
                     "Change the password of \"\(AssistantDigest.clean(ssid))\" on the router now, and everywhere else it is used.")
                }
            }
            (meaning, advice) = (all.map(\.0).joined(separator: " "), all.map(\.1).joined(separator: " "))
        } else if !alarming.isEmpty {
            let isPlain = !alarming.contains { $0.guest.level == .login || TrapScan($0.guest.visits)?.tool != nil }
            meaning = isPlain ? "A TV, a router or a home app may have looked around by itself, or somebody is looking for a way in."
                              : "Somebody may be looking for a way in, or the user or a visitor tried a scanner."
            advice = strangers.isEmpty
                ? "Find out what did it on \(names?(alarming) ?? "the device"): a scanner somebody ran, or a program nobody put there on purpose."
                : "\(whose). Change the Wi-Fi password only if nobody recognizes \(names == nil ? "the device" : "one of them")."
        } else {
            meaning = "Most likely nothing: TVs, routers and home apps look around the network by themselves."
            advice = found.contains { $0.risk <= .warning } ? "Nothing because of the visit; see to the findings marked critical or warning."
                : strangers.isEmpty ? "Nothing needs doing." : "\(whose), when there is time. Nothing else needs doing."
        }
        return "What it may mean: \(meaning)\nWhat to do: \(advice)"
    }

    private static func line(_ visit: TrapVisit, _ c: Context) -> String {
        var parts = ["\(visit.first.map { AssistantDigest.clock($0) } ?? "time not known"), \(TrapService(rawValue: visit.service)?.name ?? "TCP") port \(visit.port)"]
        parts.append(deed(visit.level))
        if visit.knocks > 1 { parts.append("\(visit.knocks) connections") }
        if visit.logins > 0 { parts.append("\(visit.logins) sign-in attempts") }
        let names = names(c, [visit])
        if !names.isEmpty { parts.append("names tried: \(names.joined(separator: ", "))") }
        if !visit.request.isEmpty, visit.request != "?" { parts.append("asked for \"\(own(visit.request, c))\"") }
        if !visit.client.isEmpty { parts.append("calls itself \"\(own(visit.client, c))\"") }
        return parts.joined(separator: "; ")
    }

    private static func pretence(_ mask: TrapMask) -> String {
        switch mask {
        case .storage: "a network storage"
        case .camera: "a camera"
        case .linux: "a Linux server"
        }
    }

    /// The names it tried to sign in under, the latest first. One that is a password typed into the wrong field stays out.
    static func names(_ c: Context, _ visits: [TrapVisit]? = nil) -> [String] {
        let all = (visits ?? c.guest.visits).flatMap { visit in
            (visit.tries ?? []).map(\.user) + visit.users.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let shown = AssistantCards.unique(all.filter { !$0.isEmpty && c.secrets.find($0) == nil }, by: \.self).map { AssistantDigest.clean($0, limit: 24) }
        return Array(shown.prefix(nameLimit))
    }

    /// The guest's own words, without the passwords known to be in them.
    private static func own(_ text: String, _ c: Context) -> String {
        // A short one is a common word: the name in an address would go with it.
        let passwords = c.guest.tries.map(\.password) + c.secrets.baits.map(\.password) + c.secrets.networks.map(\.password)
        let hidden = passwords.filter { $0.count >= 6 }.reduce(TrapRequest.hidingPassword(text)) { $0.replacingOccurrences(of: $1, with: TrapRequest.hidden) }
        return AssistantDigest.clean(hidden, limit: 60).replacingOccurrences(of: "\"", with: "'")
    }
}

extension TrapGuard {
    /// What the assistant reads guests through.
    var cards: GuestSource {
        GuestSource(
            facts: { [weak self] sensor, visitor, sources, now in self?.card(sensor, visitor, sources, now) },
            all: { [weak self] sensor, sources, now in self?.overview(sensor, sources, now) },
            askName: { [weak self] sensor, visitor in
                guard let self, let guest = self.journal.visitors(of: sensor).first(where: { $0.id == visitor }) else { return "The guest is not on the list any more." }
                await self.askName(of: guest)
                return self.journal.name(of: visitor).map { "The device says it is called \"\(AssistantDigest.clean($0))\"." }
                    ?? "Neither the router nor the device told a name. It may be gone from the network, or it keeps its name to itself."
            }
        )
    }

    private func card(_ sensor: String, _ visitor: String, _ sources: AssistantSources, _ now: Date) -> CardFacts? {
        guard let guest = journal.visitors(of: sensor).first(where: { $0.id == visitor }) else { return nil }
        let snapshot = sources.snapshot(now: now)
        return contexts([guest], sensor, sources, snapshot).first.map { TrapCards.guest($0, snapshot: snapshot, now: now) }
    }

    private func overview(_ sensor: String, _ sources: AssistantSources, _ now: Date) -> CardFacts? {
        let snapshot = sources.snapshot(now: now)
        return TrapCards.overview(.init(
            sensor: sensor, trap: roster.name(of: sensor), status: journal.status(of: sensor), isNear: reach[sensor] == .connected,
            guests: contexts(journal.visitors(of: sensor).filter { !$0.isOwn }, sensor, sources, snapshot)
        ), snapshot: snapshot, now: now)
    }

    private func contexts(_ guests: [TrapVisitor], _ sensor: String, _ sources: AssistantSources, _ snapshot: AssistantSnapshot) -> [TrapCards.Context] {
        let names = TrapNames(labels: sources.lan.labels, hosts: sources.lan.knownHosts), secrets = secrets()
        return guests.map { guest in
            let ip = guest.device(sources.lan)?.ipAddress
            return .init(
                sensor: sensor, trap: roster.name(of: sensor), mask: journal.status(of: sensor)?.mask, guest: guest,
                title: guest.name(sources.lan, names, journal), name: guest.ownName(sources.lan, names, journal),
                isKnown: guest.isKnown(sources.lan, names, journal),
                secrets: secrets, host: snapshot.hosts.first { $0.ip == ip }, isNear: reach[sensor] == .connected
            )
        }
    }
}
