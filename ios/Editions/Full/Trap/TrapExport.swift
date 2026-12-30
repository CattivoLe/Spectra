import Foundation

/// The guests of one trap as a history file, for Plexis Graph. It has no password a guest tried, no bait and nothing that
/// tells which board the sensor is. Mirrors TrapExport.kt key for key.
nonisolated enum TrapExport {
    /// Changes only when a key gets another meaning.
    static let version = 1

    struct Guest {
        var visitor: TrapVisitor
        /// The person's label or what the device is called; never its maker or address.
        var name: String?
    }

    struct Trap {
        /// Stays the same for the sensor. It is not the sensor's own id: on Android that is its hardware address.
        var id: String
        var status: TrapStatus?
        /// The last one known: a trap that is joining its network has none in the status.
        var ip: String?
    }

    /// Nil when only this phone has been at the trap. `from` and `source` are those of the history's own files.
    static func file(_ trap: Trap, guests: [Guest], secrets: TrapSecrets, from: String, source: String, now: Date = .now) -> Exporter.File? {
        let guests = guests.filter { !$0.visitor.isOwn }
        guard !guests.isEmpty else { return nil }
        let words = Words(guests, secrets)
        var section: [String: Any] = ["version": version, "guests": guests.map { guest($0, words) }]
        section["mask"] = trap.status.map { key($0.mask) }
        section["name"] = trap.status?.name.nonEmpty
        section["ip"] = trap.ip
        var entry: [String: Any] = ["id": trap.id, "kind": "trap", "savedAt": now.milliseconds, "source": source, "trap": section]
        entry["placeKey"] = trap.status?.ssid.nonEmpty.map { "lan:ssid:\($0)" }
        let root: [String: Any] = ["from": from, "entries": [entry]]
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return Exporter.File(name: "spectra-trap-\(stamp(now)).json", contents: String(decoding: data, as: UTF8.self))
    }

    private static func guest(_ guest: Guest, _ words: Words) -> [String: Any] {
        let visitor = guest.visitor
        var object: [String: Any] = ["ip": visitor.ip, "visits": visitor.visits.map { visit($0, words) }]
        object["mac"] = visitor.mac
        object["name"] = guest.name?.nonEmpty
        if let scan = TrapScan(visitor.visits) { object["scan"] = scan.tool.map { ["tool": $0] } ?? [:] }
        let finds = words.secrets.finds(in: visitor.tries)
        var matches: [String] = []
        if finds.contains(where: { if case .network = $0 { true } else { false } }) { matches.append("network") }
        if finds.contains(where: { if case .bait = $0 { true } else { false } }) { matches.append("bait") }
        if !matches.isEmpty { object["matches"] = matches }
        return object
    }

    private static func visit(_ visit: TrapVisit, _ words: Words) -> [String: Any] {
        var object: [String: Any] = [
            "ip": visit.ip, "port": Int(visit.port), "level": key(visit.level), "heardAt": visit.heard.milliseconds,
            "knocks": visit.knocks, "logins": visit.logins, "sentPassword": visit.sentPassword,
        ]
        object["service"] = TrapService(rawValue: visit.service).map { "\($0)" }
        object["firstSeen"] = visit.first?.milliseconds
        object["lastSeen"] = visit.last?.milliseconds
        let users = words.users(visit)
        if !users.isEmpty { object["users"] = users }
        object["request"] = words.clean(visit.request).nonEmpty
        object["client"] = words.clean(visit.client).nonEmpty
        return object
    }

    private static func key(_ mask: TrapMask) -> String {
        switch mask {
        case .storage: "storage"
        case .camera: "camera"
        case .linux: "linux"
        }
    }

    private static func key(_ level: TrapLevel) -> String {
        switch level {
        case .touch: "touch"
        case .talk: "talk"
        case .scan: "scan"
        case .login: "login"
        }
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter.string(from: date)
    }

    /// The guests' own words, without the passwords known to be in them.
    private struct Words {
        let secrets: TrapSecrets
        private let passwords: [String]

        init(_ guests: [Guest], _ secrets: TrapSecrets) {
            self.secrets = secrets
            let all = guests.flatMap { $0.visitor.tries.map(\.password) } + secrets.baits.map(\.password) + secrets.networks.map(\.password)
            // A short one is a common word. The longest first: one may be a part of another.
            passwords = Set(all.filter { $0.count >= 6 }).sorted { $0.count > $1.count }
        }

        /// The names tried in one visit, each once. The sensor's line has no room for all of them, so the attempts come
        /// first. A name that is a bait or the password of a saved network was typed into the wrong field: it stays out.
        func users(_ visit: TrapVisit) -> [String] {
            let all = (visit.tries ?? []).map(\.user) + visit.users.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            var seen = Set<String>()
            return all.filter { !$0.isEmpty && secrets.find($0) == nil && seen.insert($0).inserted }
        }

        func clean(_ text: String) -> String {
            let hidden = passwords.reduce(TrapRequest.hidingPassword(text)) { $0.replacingOccurrences(of: $1, with: TrapRequest.hidden) }
            return TrapRequest.withoutSignIn(hidden)
        }
    }
}

private nonisolated extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
