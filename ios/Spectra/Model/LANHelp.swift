import Foundation

/// What a sensor on the phone's network can do that iOS keeps from an app: see which hardware address answers at an IP,
/// and send a packet to everyone. `SensorLink` does the asking.
protocol LANHelper: AnyObject {
    /// The addresses that answered. Empty when there is no sensor to ask, or it is not on `subnet`.
    func hardwareAddresses(of ips: [String], on subnet: SubnetInfo, ssid: String?) async -> [String: MACAddress]
    func wake(_ address: MACAddress, last ip: String, on subnet: SubnetInfo, ssid: String?) async -> LANHelp.Wake
}

/// The shapes of the sensor's answers `0x27` and `0x28`. Mirrors LanHelp.kt; the bytes are in docs/protocol.md.
nonisolated enum LANHelp {
    /// As many addresses as one command takes.
    static let atOnce = 32

    enum Status: Equatable, Sendable {
        case ok, notJoined, noPassword, joinFailed, busy, otherNetwork, failed

        init(raw: UInt8) {
            switch raw {
            case 0: self = .ok
            case 1: self = .notJoined
            case 2: self = .noPassword
            case 3: self = .joinFailed
            case 4: self = .busy
            case 5: self = .otherNetwork
            default: self = .failed
            }
        }
    }

    /// Where the sensor is.
    struct Place: Equatable, Sendable {
        var ip: String
        var prefix: Int
        var gateway: String

        /// Two networks can use the same addresses, a home one and its neighbour's: the router's address has to match
        /// too, unless the phone only guesses at its own.
        @MainActor func isOn(_ subnet: SubnetInfo) -> Bool {
            prefix == subnet.cidr && subnet.contains(ip) && (subnet.gatewayIsGuess || subnet.gateway == gateway)
        }
    }

    struct Answer: Equatable, Sendable {
        var id: UInt8
        var status: Status
        var place: Place
    }

    /// One `0x27`: a long list comes in several.
    struct Addresses: Equatable, Sendable {
        var answer: Answer
        var part: Int
        var parts: Int
        var found: [String: MACAddress]
    }

    enum Wake: Equatable, Sendable {
        /// The sensor sent the packet to the whole subnet.
        case sent
        /// There is a sensor, but it is not on this network.
        case elsewhere
        /// No sensor, an older one, or it could not.
        case unavailable
    }

    /// Whoever answers at an address is not always its owner: a router may answer for others, and an Apple TV does for
    /// a sleeping Mac. An address several hosts share says nothing about any of them. The router is left out as well:
    /// its address keys the network in History, which must not change because a sensor happened to be near.
    @MainActor static func own(_ found: [String: MACAddress], known: [String: MACAddress], gateway: String?) -> [String: MACAddress] {
        var owners: [MACAddress: Set<String>] = [:]
        for (ip, address) in Array(found) + Array(known) { owners[address, default: []].insert(ip) }
        return found.filter { ip, address in
            ip != gateway && known[ip] == nil && owners[address]?.count == 1 && WakeOnLAN.isOneCard(address.bytes)
        }
    }
}
