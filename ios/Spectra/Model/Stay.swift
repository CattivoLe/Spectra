import Foundation

// The check of a hotel room or a rented flat: what the phone can notice of cameras and tags there. It is the second mode
// of the checkup. The codes, the rules and the file are the same on Android (Stay.kt); nothing here knows about the
// screen, the network or the clock.

/// What is checked, in the order it is shown.
nonisolated enum StayBlock: String, CaseIterable, Sendable {
    case network, air, trackers
}

/// Why a block was not checked. Those the checkup has too keep its words.
nonisolated enum StayReason: String, CaseIterable, Sendable {
    case noPermission, noWifi, mobileOnly, ipv6Only, vpn, noInternet, captivePortal, bluetoothOff, unsupported, noAnswer
    case timedOut, networkChanged, stopped, interrupted
    /// "Bluetooth only".
    case notAgreed
    /// Nobody but the phone and the router has answered.
    case noNeighbours
    /// Too many addresses answered to be devices.
    case answersForAll
    case noSensor, sensorOld
}

nonisolated enum StayWeight: String, CaseIterable, Comparable, Sendable {
    case look, check, note

    /// `look` is the greatest.
    static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }

    private var rank: Int {
        switch self {
        case .look: 2
        case .check: 1
        case .note: 0
        }
    }
}

/// What speaks for a camera or a tag, in the order it is told.
nonisolated enum StaySign: String, CaseIterable, Sendable {
    /// Answered RTSP on 554 or 8554.
    case rtsp
    /// Its UPnP type is a camera, video surveillance or a doorbell.
    case upnpCamera
    /// It is called like a camera.
    case cameraName
    /// Its hardware address belongs to a company that makes cameras.
    case cameraMaker
    /// The sensor heard it send all the time.
    case stream
    /// A tag that says it is away from its owner.
    case trackerLost
    /// A tag that cannot say.
    case trackerNearby
}

nonisolated enum StayVerdict: String, CaseIterable, Sendable {
    case look, check, partial, quiet
}

/// What a person looks at in the room, in order.
nonisolated enum StayRoomItem: String, CaseIterable, Sendable {
    case listing = "room.listing"
    case facing = "room.facing"
    case sockets = "room.sockets"
    case lens = "room.lens"
    case belongings = "room.belongings"
}

// MARK: - The saved record

nonisolated extension CheckupBlockState {
    static func unchecked(stay reason: StayReason) -> CheckupBlockState { CheckupBlockState(state: "unchecked", reason: reason.rawValue) }

    var stayReason: StayReason? { isDone ? nil : reason.flatMap(StayReason.init) }
}

nonisolated struct StayNetwork: Codable, Equatable, Sendable {
    var ssid: String?
    var subnet: String?
}

/// A device or a kind of tag that something speaks for. A hardware address is never a part of it.
nonisolated struct StayFinding: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var signs: [String]
    var weight: String
    var name: String?
    var ip: String?
    /// `DeviceArt` by name, told without the signs of a camera; absent when nothing is known.
    var kind: String?
    var maker: String?
    /// The strongest signal, dBm.
    var rssi: Int?
    /// Bytes a second, for what the sensor heard.
    var rate: Int?
    /// The code of the tag's kind.
    var value: String?
    /// How many tags of the kind there are.
    var count: Int?
    /// Set only when the person has sorted it out.
    var explained: Bool?

    var isExplained: Bool { explained == true }
    var knownWeight: StayWeight? { StayWeight(rawValue: weight) }
    var knownSigns: [StaySign] { StaySign.allCases.filter { signs.contains($0.rawValue) } }
    var isTag: Bool { signs.contains(StaySign.trackerLost.rawValue) || signs.contains(StaySign.trackerNearby.rawValue) }
}

/// A mark in the list of the room.
nonisolated struct StayMark: Codable, Equatable, Sendable {
    enum State: String, Sendable { case ok, odd }
    var state: String
    var at: Int

    var known: State? { State(rawValue: state) }
}

/// Codes are kept as they were read: one this version does not know is skipped on screen and written back unchanged.
nonisolated struct Stay: Codable, Equatable, Sendable, Identifiable {
    var id: String
    /// Unix milliseconds.
    var startedAt: Int
    var finishedAt: Int
    /// The version of the rules it was judged by.
    var rules: Int
    var network: StayNetwork?
    var blocks: [String: CheckupBlockState]
    /// Addresses that were tried, all there are in the subnet, and neighbours that answered.
    var swept: Int?
    var total: Int?
    var seen: Int?
    var findings: [StayFinding]
    var room: [String: StayMark]

    var finished: Date { Date(milliseconds: finishedAt) }

    func state(_ block: StayBlock) -> CheckupBlockState? { blocks[block.rawValue] }
    func isDone(_ block: StayBlock) -> Bool { state(block)?.isDone == true }
    var unchecked: [StayBlock] { StayBlock.allCases.filter { !isDone($0) } }
    func mark(_ item: StayRoomItem) -> StayMark.State? { room[item.rawValue]?.known }

    /// Only a part of a large network was tried.
    var isPartOfNetwork: Bool {
        guard let swept, let total else { return false }
        return swept < total
    }

    /// Worth keeping: something was checked or found.
    var isWorthSaving: Bool { !findings.isEmpty || StayBlock.allCases.contains(where: isDone) }
}

// MARK: - What a run has learned

/// A device of the network, as the scan has met it.
nonisolated struct StayHost: Equatable, Sendable {
    var ip: String
    /// What to call it on the screen.
    var name: String?
    /// Everything it calls itself: names, model, UPnP maker, the title and the realm of its page.
    var words: [String] = []
    /// What it looks like without the signs of a camera.
    var kind = DeviceArt.unknown
    /// By its hardware address.
    var maker: String?
    var upnpType: String?
    var hasRTSP = false
    var isRouter = false
    var isPhone = false
}

/// A device the sensor heard sending all the time, in three sweeps.
nonisolated struct StaySender: Equatable, Sendable {
    var maker: String?
    /// Bytes a second.
    var rate: Int
    var rssi: Int
}

/// A tag heard nearby.
nonisolated struct StayTag: Equatable, Sendable {
    /// `findMy`, `findMyDevice`, `tile`, `smartTag`, `chipolo`, `pebblebee` or `other`.
    var kind: String
    var name: String
    /// Whether it says it is away from its owner; nil when it cannot say.
    var separated: Bool?
    var rssi: Int
}

nonisolated struct StayFacts: Equatable, Sendable {
    var network: StayNetwork?
    var blocks: [StayBlock: CheckupBlockState] = [:]
    var swept: Int?
    var total: Int?
    var seen: Int?
    var hosts: [StayHost] = []
    var senders: [StaySender] = []
    var tags: [StayTag] = []

    func isDone(_ block: StayBlock) -> Bool { blocks[block]?.isDone == true }
}
