import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A made-up password in a file that the person leaves where nobody should look. Whoever tries it at a trap has read the
/// file. Mirrors TrapSecrets.kt.
nonisolated struct TrapBait: Codable, Hashable, Identifiable, Sendable {
    var id: String
    /// Where the file lies, in the person's words.
    var place: String
    var user: String
    var password: String
    var created: Date
    /// When a guest tried it for the first time.
    var taken: Date?

    static func make(place: String, now: Date = .now) -> TrapBait {
        func word() -> String { words.randomElement()! }
        // Looks like one a person made up, and nobody hits upon it by chance: it only means something when it comes from the file.
        return TrapBait(id: UUID().uuidString, place: place, user: "admin",
                        password: "\(word())-\(Int.random(in: 1000...9999))-\(word())-\(Int.random(in: 10...99))", created: now)
    }

    /// Every service of a trap can be entered by its web page.
    func file(for status: TrapStatus) -> TrapBaitFile {
        let name = switch status.mask {
        case .storage: "nas.txt"
        case .camera: "camera.txt"
        case .linux: "server.txt"
        }
        let address = status.ip.map { "\nhttp://\($0)" } ?? ""
        return TrapBaitFile(name: name, text: "\(status.name)\(address)\nlogin: \(user)\npassword: \(password)\n")
    }

    static let words = [
        "Amber", "Anchor", "Autumn", "Barley", "Basil", "Beacon", "Birch", "Breeze", "Canyon", "Cedar", "Cherry", "Clover", "Copper", "Coral",
        "Cotton", "Daisy", "Ember", "Falcon", "Feather", "Forest", "Garden", "Ginger", "Harbor", "Hazel", "Heron", "Island", "Jasmin", "Juniper",
        "Lagoon", "Lantern", "Linden", "Maple", "Marble", "Meadow", "Melon", "Mirror", "Nutmeg", "Orchid", "Otter", "Pebble", "Pepper", "Planet",
        "Poplar", "Quartz", "Raven", "Ribbon", "River", "Saffron", "Sparrow", "Spruce", "Summer", "Thistle", "Thunder", "Timber", "Tulip",
        "Velvet", "Violet", "Walnut", "Willow", "Winter",
    ]
}

nonisolated struct TrapBaitFile: Equatable, Transferable {
    var name: String
    var text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { Data($0.text.utf8) }
            .suggestedFileName { $0.name }
    }
}

/// Whose password a guest has tried.
nonisolated enum TrapFind: Hashable, Sendable {
    case bait(id: String, place: String)
    /// The password of a network saved in the app.
    case network(String)
}

/// What a tried password is compared with, on this phone only.
nonisolated struct TrapSecrets {
    var baits: [TrapBait]
    var networks: [SavedWiFiNetwork]

    func find(_ password: String) -> TrapFind? {
        guard !password.isEmpty else { return nil }
        if let bait = baits.first(where: { $0.password == password }) { return .bait(id: bait.id, place: bait.place) }
        return networks.first { $0.password == password }.map { .network($0.ssid) }
    }

    /// Each once, in the order they were tried.
    func finds(in tries: [TrapTry]) -> [TrapFind] {
        tries.compactMap { find($0.password) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// What a guest asked for, without a password that was part of the address: `rtsp://admin:secret@…`. Mirrors TrapSecrets.kt.
nonisolated enum TrapRequest {
    static let hidden = "•••"
    /// The sensor cuts a request here, so the end of an address may be missing.
    private static let limit = 48

    static func hidingPassword(_ request: String) -> String {
        let named = request.replacingOccurrences(of: "((?:password|passwd|pass|pwd)=)[^&;/\\s]+", with: "$1\(hidden)",
                                                 options: [.regularExpression, .caseInsensitive])
        guard let scheme = named.range(of: "://"), let colon = named[scheme.upperBound...].firstIndex(of: ":") else { return named }
        let start = named[...colon]
        let rest = named[named.index(after: colon)...]
        if let at = rest.lastIndex(of: "@") { return start + hidden + rest[at...] }
        // No @: a port, or a password whose end was cut off.
        let port = rest.prefix { $0 != "/" }
        let isPort = port.count <= 5 && port.allSatisfy { $0.isASCII && $0.isNumber } && (port.count < rest.count || request.count < limit)
        return isPort ? named : start + hidden
    }

    /// Nothing of a sign-in in the address: `rtsp://admin:•••@host/live` becomes `rtsp://host/live`. Takes what
    /// `hidingPassword` returns.
    static func withoutSignIn(_ request: String) -> String {
        guard let scheme = request.range(of: "://") else { return request }
        let start = request[..<scheme.upperBound], rest = request[scheme.upperBound...]
        if let mark = rest.range(of: ":\(hidden)") {
            let after = rest[mark.upperBound...]
            // Without an @ the host was cut off together with the end of the password.
            return String(start + (after.hasPrefix("@") ? after.dropFirst() : ""))
        }
        // A name alone.
        let host = rest.prefix { $0 != "/" }
        return host.lastIndex(of: "@").map { String(start + rest[rest.index(after: $0)...]) } ?? request
    }
}
