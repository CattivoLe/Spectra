import Foundation

/// What a sensor on the phone's network can do that iOS keeps from an app: see which hardware address answers at an IP,
/// and send a packet to everyone. `SensorLink` does the asking.
protocol LANHelper: AnyObject {
    /// The addresses that answered, and what kept the sensor from finding the rest.
    func hardwareAddresses(of ips: [String], on subnet: SubnetInfo, ssid: String?) async -> LANHelp.Found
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

    struct Found: Equatable, Sendable {
        var addresses: [String: MACAddress] = [:]
        var trouble: Trouble?
    }

    /// Why the sensor could not look. The person can do something about most of these, so the app says which it is.
    enum Trouble: Equatable, Sendable {
        case noSensor
        case oldFirmware
        /// It is on no network, and has no password for this one. Nil: iOS does not tell the app the network's name.
        case needsPassword(String?)
        case joinFailed(String)
        /// It is on no network, and this edition does not ask it to join one.
        case notJoined
        case elsewhere
        /// Busy with something else, or silent.
        case noAnswer
    }

    /// How far the question about hardware addresses has come.
    enum Progress: Equatable, Sendable {
        case asking
        case answered
        case trouble(Trouble)
    }

    /// The networks the sensor may join to get to the phone's, best first: that one, and the other band of the same
    /// router, "Home" for "Home-5G". Only those with a password. A guess by name is safe: the sensor's answer counts
    /// only when its router is the phone's.
    static func joinable(_ ssid: String?, saved: [String]) -> [String] {
        guard let ssid, !ssid.isEmpty else { return [] }
        let base = withoutBand(ssid)
        return saved.filter { $0 == ssid } + saved.filter { $0 != ssid && withoutBand($0) == base }
    }

    /// "Home" of "Home-5G", "Home_2.4GHz" and "Home 5".
    private static func withoutBand(_ ssid: String) -> String {
        let base = ssid.replacing(/(?i)(?:[-_ ](?:2|2\.4|5)(?:g|ghz)?|(?:2|2\.4|5)g(?:hz)?)$/, with: "")
        return base.isEmpty ? ssid : base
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
