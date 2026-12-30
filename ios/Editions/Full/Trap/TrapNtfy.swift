import Foundation

// Notices of a trap through an ntfy server, of protocol version 15 (docs/protocol.md): the sensor sends them by itself while
// no phone is near. It keeps the settings, and every phone of the owner reads them from it. Mirrors TrapNtfy.kt.

/// `0x2E`: how the notices are set and how they are doing.
nonisolated struct TrapNtfy: Equatable, Sendable {
    enum Result: Equatable, Sendable {
        case never, sending, sent
        /// No answer at all.
        case noServer
        /// Another answer than a yes.
        case refused(http: Int)
    }

    var isOn: Bool
    /// Also when a phone has confirmed the guest.
    var isAlways: Bool
    /// The sensor has an access token and does not tell it.
    var hasToken: Bool
    var result: Result
    var lastSent: Date?
    /// Guests the server was not told about yet.
    var waiting: Int
    var server: String
    /// Empty when nothing was ever set.
    var topic: String

    init(isOn: Bool = false, isAlways: Bool = false, hasToken: Bool = false, result: Result = .never, lastSent: Date? = nil, waiting: Int = 0, server: String = "", topic: String = "") {
        self.isOn = isOn
        self.isAlways = isAlways
        self.hasToken = hasToken
        self.result = result
        self.lastSent = lastSent
        self.waiting = waiting
        self.server = server
        self.topic = topic
    }

    init?(_ data: Data, at now: Date = .now) {
        let b = [UInt8](data)
        guard b.count >= 12, b[0] == TrapProtocol.ntfyState else { return nil }
        isOn = b[1] & Self.on != 0
        isAlways = b[1] & Self.always != 0
        hasToken = b[1] & Self.token != 0
        switch b[2] {
        case 0: result = .never
        case 1: result = .sending
        case 2: result = .sent
        case 3: result = .noServer
        default: result = .refused(http: Int(b[3]) | Int(b[4]) << 8)
        }
        let age = b[5..<9].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        lastSent = age == .max ? nil : now.addingTimeInterval(-Double(age))
        waiting = Int(b[9])
        var at = 10
        guard let server = TrapProtocol.text(b, &at), let topic = TrapProtocol.text(b, &at) else { return nil }
        self.server = server
        self.topic = topic
    }

    fileprivate static let on: UInt8 = 0x01, always: UInt8 = 0x02, token: UInt8 = 0x04

    static let publicServer = "https://ntfy.sh"

    /// The name is all that keeps others out, so it is long and random.
    static func newTopic() -> String {
        "spectra-" + String((0..<24).map { _ in "abcdefghijkmnpqrstuvwxyz23456789".randomElement()! })
    }

    /// The address as the sensor needs it, or nil when it is none.
    static func server(_ typed: String) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard text.utf8.count <= 64, text.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }), let url = URLComponents(string: text),
              ["http", "https"].contains(url.scheme), url.host?.isEmpty == false, url.query == nil, url.fragment == nil, url.user == nil else { return nil }
        return text
    }

    /// What the sensor is told: the settings with these changes.
    struct Setup: Equatable, Sendable {
        var isOn: Bool
        var isAlways: Bool
        var server: String
        var topic: String
        /// Nil keeps the one the sensor has, as long as the server stays.
        var token: String?

        init(_ now: TrapNtfy) {
            isOn = now.isOn
            isAlways = now.isAlways
            server = now.server.isEmpty ? TrapNtfy.publicServer : now.server
            topic = now.topic.isEmpty ? TrapNtfy.newTopic() : now.topic
        }

        /// Nil when the token does not fit: half of it is another one.
        var command: Data? {
            let token = token ?? ""
            guard token.utf8.count <= 64, token.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return nil }
            let flags = (isOn ? TrapNtfy.on : 0) | (isAlways ? TrapNtfy.always : 0) | (self.token == nil ? TrapNtfy.token : 0)
            return Data([TrapProtocol.setNtfy, flags]) + TrapProtocol.bytes(server) + TrapProtocol.bytes(topic) + TrapProtocol.bytes(token)
        }
    }

    /// The sensor has no languages: it says what the phone gave it.
    static func words(_ texts: [String]) -> Data {
        texts.reduce(Data([TrapProtocol.setNtfyWords])) { $0 + TrapProtocol.bytes(TrapSetup.fitted($1, 80)) }
    }

    /// Visitors not to report, by hardware address or, without one, by IP. The sensor keeps 32.
    static func quiet(_ visitors: Set<String>) -> Data {
        let rows = visitors.sorted().compactMap { visitor -> Data? in
            let isMAC = visitor.contains(":")
            let bytes = visitor.split(separator: isMAC ? ":" : ".").compactMap { UInt8($0, radix: isMAC ? 16 : 10) }
            guard bytes.count == (isMAC ? 6 : 4) else { return nil }
            return Data([isMAC ? 1 : 0]) + bytes + [UInt8](repeating: 0, count: 6 - bytes.count)
        }.prefix(32)
        return rows.reduce(Data([TrapProtocol.setNtfyQuiet, UInt8(rows.count)]), +)
    }
}
