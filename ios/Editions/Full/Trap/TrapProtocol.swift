import Foundation

// The trap of protocol version 13 (docs/protocol.md): what goes to the sensor and what comes back. Mirrors TrapProtocol.kt.

/// What the trap pretends to be.
nonisolated enum TrapMask: UInt8, CaseIterable, Codable, Identifiable, Sendable {
    case storage = 0
    case camera = 1
    case linux = 2

    var id: UInt8 { rawValue }

    /// The bits of the open ports in the sensor's message count in this order.
    var ports: [UInt16] {
        switch self {
        case .storage: [21, 22, 80, 445, 548, 5000]
        case .camera: [23, 80, 554, 8080]
        case .linux: [22, 80, 3306, 5900, 8080]
        }
    }

    /// The name the sensor takes when it is given none.
    var usualName: String {
        switch self {
        case .storage: "NAS-Backup"
        case .camera: "IPCamera-02"
        case .linux: "srv-files"
        }
    }
}

nonisolated enum TrapService: UInt8, Codable, Sendable {
    case ssh = 0, telnet, ftp, http, smb, afp, rtsp, mysql, vnc

    var name: String {
        switch self {
        case .ssh: "SSH"
        case .telnet: "Telnet"
        case .ftp: "FTP"
        case .http: "HTTP"
        case .smb: "SMB"
        case .afp: "AFP"
        case .rtsp: "RTSP"
        case .mysql: "MySQL"
        case .vnc: "VNC"
        }
    }
}

/// How far a guest went, the most alarming last.
nonisolated enum TrapLevel: UInt8, Codable, Comparable, Sendable {
    case touch = 0, talk, scan, login

    static func < (a: TrapLevel, b: TrapLevel) -> Bool { a.rawValue < b.rawValue }
}

/// One attempt to sign in. The name may be empty, the password is not.
nonisolated struct TrapTry: Codable, Hashable, Sendable {
    var user: String
    var password: String
}

/// `0x29`: one address at one port. Sent again under the same number when it does something more.
nonisolated struct TrapGuest: Equatable, Sendable {
    var seq: UInt32
    var revision: UInt8
    /// Seconds before the message; nil when the sensor cannot tell.
    var firstAge: UInt32?
    var lastAge: UInt32?
    var ip: String
    var mac: String?
    var port: UInt16
    var service: UInt8
    var level: TrapLevel
    var sentPassword: Bool
    var knocks: Int
    var logins: Int
    var users: String
    var request: String
    var client: String
    /// Only those the sensor has not told a phone about: it forgets them once they are confirmed.
    var tries: [TrapTry]

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 36, b[0] == TrapProtocol.guest else { return nil }
        func u16(_ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 }
        func u32(_ at: Int) -> UInt32 { UInt32(u16(at)) | UInt32(u16(at + 2)) << 16 }
        func age(_ at: Int) -> UInt32? { u32(at) == .max ? nil : u32(at) }
        seq = u32(1)
        revision = b[5]
        firstAge = age(6)
        lastAge = age(10)
        ip = b[14..<18].map(String.init).joined(separator: ".")
        mac = b[18..<24].allSatisfy { $0 == 0 } ? nil : b[18..<24].map { String(format: "%02X", $0) }.joined(separator: ":")
        port = UInt16(u16(24))
        service = b[26]
        // A level from later firmware is at least as bad as the worst one known here.
        level = TrapLevel(rawValue: b[27]) ?? .login
        sentPassword = b[28] & 0x01 != 0
        knocks = u16(29)
        logins = u16(31)
        var at = 33
        guard let users = TrapProtocol.text(b, &at), let request = TrapProtocol.text(b, &at), let client = TrapProtocol.text(b, &at),
              let tries = TrapProtocol.text(b, &at) else {
            return nil
        }
        self.users = users
        self.request = request
        self.client = client
        self.tries = tries.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            return parts.count == 2 ? TrapTry(user: String(parts[0]), password: String(parts[1])) : nil
        }
    }
}

/// `0x2A`: how the trap is set and how it is doing.
nonisolated struct TrapStatus: Equatable, Codable, Sendable {
    enum State: UInt8, Codable, Sendable {
        case off = 0, joining, onGuard, noNetwork, badPassword
    }

    var isTrap: Bool
    var mask: TrapMask
    var state: State
    var ip: String?
    var ports: [UInt16]
    /// Guests the sensor had to forget before a phone came for them.
    var dropped: Int
    var name: String
    var ssid: String

    init(isTrap: Bool, mask: TrapMask, state: State, ip: String?, ports: [UInt16], dropped: Int, name: String, ssid: String) {
        self.isTrap = isTrap
        self.mask = mask
        self.state = state
        self.ip = ip
        self.ports = ports
        self.dropped = dropped
        self.name = name
        self.ssid = ssid
    }

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 14, b[0] == TrapProtocol.state, let mask = TrapMask(rawValue: b[2]), let state = State(rawValue: b[3]) else { return nil }
        isTrap = b[1] == 1
        self.mask = mask
        self.state = state
        ip = b[4..<8].allSatisfy { $0 == 0 } ? nil : b[4..<8].map(String.init).joined(separator: ".")
        let open = Int(b[8]) | Int(b[9]) << 8
        ports = mask.ports.enumerated().filter { open >> $0.offset & 1 == 1 }.map(\.element)
        dropped = Int(b[10]) | Int(b[11]) << 8
        var at = 12
        guard let name = TrapProtocol.text(b, &at), let ssid = TrapProtocol.text(b, &at) else { return nil }
        self.name = name
        self.ssid = ssid
    }
}

/// What the person asks of a trap. An empty network keeps the one the sensor has, with its password.
nonisolated struct TrapSetup: Equatable, Sendable {
    var mask: TrapMask
    var name: String
    var ssid: String
    var password: String

    /// Nil when the network's name or password does not fit: half of either is another one.
    var command: Data? {
        guard ssid.utf8.count <= 32, password.utf8.count <= 64 else { return nil }
        var data = Data([TrapProtocol.setRole, 1, mask.rawValue])
        for text in [Self.fitted(name), ssid, ssid.isEmpty ? "" : password] { data += TrapProtocol.bytes(text) }
        return data
    }

    /// The sensor keeps 24 bytes of the name; letters are not cut in half.
    static func fitted(_ name: String, _ limit: Int = 24) -> String {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.utf8.count > limit { name.removeLast() }
        return name
    }
}

nonisolated enum TrapProtocol {
    static let setRole: UInt8 = 0x12
    static let ackGuest: UInt8 = 0x13
    static let setClock: UInt8 = 0x14
    static let setNtfy: UInt8 = 0x19
    static let setNtfyWords: UInt8 = 0x1A
    static let setNtfyQuiet: UInt8 = 0x1B
    static let testNtfy: UInt8 = 0x1C
    static let guest: UInt8 = 0x29
    static let state: UInt8 = 0x2A
    static let ntfyState: UInt8 = 0x2E

    static func ack(_ guest: TrapGuest) -> Data {
        Data([ackGuest]) + bytes(guest.seq) + [guest.revision]
    }

    /// Also tells the sensor that this phone knows the trap: it answers with its state and every guest it remembers.
    static func clock(_ now: Date) -> Data {
        Data([setClock]) + bytes(UInt32(clamping: Int(now.timeIntervalSince1970)))
    }

    private static func bytes(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 24)]
    }

    static func bytes(_ text: String) -> Data { Data([UInt8(text.utf8.count)]) + Data(text.utf8) }

    /// A length and that many bytes.
    static func text(_ b: [UInt8], _ at: inout Int) -> String? {
        guard at < b.count, at + 1 + Int(b[at]) <= b.count else { return nil }
        let end = at + 1 + Int(b[at])
        defer { at = end }
        return String(decoding: b[(at + 1)..<end], as: UTF8.self)
    }
}
