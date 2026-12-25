import Darwin
import Foundation

/// The Wake-on-LAN packet, and sending it. Mirrors WakeOnLan.kt.
///
/// A network card left on in a sleeping computer watches for its own address repeated sixteen times and
/// switches the computer on. Nothing ever answers, so sending is all the app can report.
nonisolated enum WakeOnLAN {
    /// The discard port: nothing listens there, the card only looks for the pattern.
    static let port: UInt16 = 9

    /// Datagrams get lost, and the first one to a quiet address may wait for ARP.
    static let repeats = 3
    static let repeatAfter: Duration = .milliseconds(150)

    /// What became of the packet. None of these says that the computer is awake: there is no reply to tell by.
    enum Outcome: Equatable, Sendable {
        /// Sent to every host of the subnet.
        case sent
        /// Sent to the computer's last address only. iOS refuses a broadcast to an app without the entitlement
        /// `com.apple.developer.networking.multicast`, which Apple gives on request and Spectra does not have.
        case direct
        /// Like `direct`, and the connected sensor could not send it to everyone either: it is not on this network.
        case directSensorElsewhere
        /// The sensor sent it to every host of the subnet.
        case sensor
        /// The phone is not on the network the device was seen on.
        case away
        /// The person turned down local network access.
        case denied
        case failed
        /// The phone and the sensor have no hardware address to put in the packet.
        case needsAddress

        // A Samsung TV on standby: it is asked to turn on, and says whether it did.
        case tvTurnedOn
        case tvStaysOff
        case tvIsOn
        /// Its owner has just let the app control it.
        case tvAllowed
        case tvRefused
        case tvNeedsPermission

        /// About the packet, so the address it carries may be what is wrong.
        var isAboutPacket: Bool {
            switch self {
            case .sent, .direct, .directSensorElsewhere, .sensor, .failed: true
            default: false
            }
        }

        /// What came of it once the sensor was asked too.
        func with(_ sensor: LANHelp.Wake) -> Outcome {
            switch sensor {
            case .sent: .sensor
            case .elsewhere: self == .direct ? .directSensorElsewhere : self
            case .unavailable: self
            }
        }
    }

    /// Six bytes of FF, then the hardware address sixteen times: 102 bytes.
    static func packet(for address: [UInt8]) -> [UInt8] {
        [UInt8](repeating: 0xFF, count: 6) + (0..<16).flatMap { _ in address }
    }

    /// The bytes of an address as people type or paste it: `AA:BB:CC:00:00:01`, `aa-bb-cc-00-00-01`,
    /// `aabb.cc00.0001` or `AABBCC000001`. Nil for anything else, and for an address no single network card can have.
    static func parse(_ text: String) -> [UInt8]? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUsual = typed.wholeMatch(of: /[0-9A-Fa-f]{2}([:\-])[0-9A-Fa-f]{2}(\1[0-9A-Fa-f]{2}){4}/) != nil
            || typed.wholeMatch(of: /[0-9A-Fa-f]{4}\.[0-9A-Fa-f]{4}\.[0-9A-Fa-f]{4}/) != nil
            || typed.wholeMatch(of: /[0-9A-Fa-f]{12}/) != nil
        guard isUsual else { return nil }
        let digits = Array(typed.filter(\.isHexDigit))
        let bytes = stride(from: 0, to: 12, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
        return isOneCard(bytes) ? bytes : nil
    }

    /// The lowest bit of the first byte marks a group of cards; broadcast is one of those.
    static func isOneCard(_ bytes: [UInt8]) -> Bool {
        bytes.count == 6 && bytes[0] & 0x01 == 0 && bytes.contains { $0 != 0 }
    }

    /// Sends the packet to `everyone`, the subnet's broadcast address, and to `alone`, where the computer was last seen.
    static func send(_ address: [UInt8], everyone: String?, alone: String) async -> Outcome {
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return .failed }
        defer { close(sock) }
        var on: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))

        let packet = packet(for: address)
        var toEveryone = false, toOne = false
        for round in 0..<repeats {
            if round > 0 { try? await Task.sleep(for: repeatAfter) }
            if let everyone, send(packet, to: everyone, over: sock) { toEveryone = true }
            if send(packet, to: alone, over: sock) { toOne = true }
        }
        return toEveryone ? .sent : toOne ? .direct : .failed
    }

    /// Whether the system took the datagram. Without the entitlement it refuses a broadcast right here.
    private static func send(_ packet: [UInt8], to ip: String, over sock: Int32) -> Bool {
        guard let value = parseIP(ip) else { return false }
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = port.bigEndian
        target.sin_addr.s_addr = value.bigEndian
        let taken = withUnsafePointer(to: &target) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(sock, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return taken == packet.count
    }
}

extension LANDevice {
    /// Computers, network storage and hosts nothing is known about: a computer behind a firewall is often one of
    /// those. TVs and players often can be woken too, but their owner may not know the address, so only once it is
    /// known. Anything else when its owner has given an address to wake it by.
    func canWake(typed: MACAddress?) -> Bool {
        guard !isGateway, !isLocalDevice else { return false }
        if typed != nil || mayBeSamsungTV { return true }
        switch art {
        case .laptop, .desktop, .storage, .unknown: return true
        case .tv, .box, .speaker: return macAddress != nil
        default: return false
        }
    }
}
