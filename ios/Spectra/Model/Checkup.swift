import Foundation

// The checkup: one run of the app's own checks, what they found and what to do about it. The codes, the rules and the
// file are the same on Android (Checkup.kt); nothing here knows about the screen, the network or the clock.

/// What is checked, in the order it is shown.
nonisolated enum CheckupBlock: String, CaseIterable, Sendable {
    case wifi, devices, forwarding, connection, dns, trackers, phone

    /// Unchecked, they keep the verdict from being `clear`.
    static let essential: [CheckupBlock] = [.wifi, .devices, .connection, .dns]
    /// They say something about the network the phone is on, so a change of network voids them.
    static let ofNetwork: Set<CheckupBlock> = [.wifi, .devices, .forwarding, .connection, .dns]
}

/// Why a block was not checked.
nonisolated enum CheckupReason: String, CaseIterable, Sendable {
    case noPermission, nameHidden, noWifi, mobileOnly, wired, foreignNetwork, ipv6Only, vpn, noInternet, captivePortal
    case bluetoothOff, unsupported, routerSilent, noAnswer, timedOut, networkChanged, stopped, interrupted
}

nonisolated enum CheckupWeight: String, CaseIterable, Comparable, Sendable {
    case now, soon, tip

    /// `now` is the greatest.
    static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }

    private var rank: Int {
        switch self {
        case .now: 2
        case .soon: 1
        case .tip: 0
        }
    }

    /// One step down, for a device the owner trusts; nil is not worth showing.
    var lowered: CheckupWeight? {
        switch self {
        case .now: .soon
        case .soon: .tip
        case .tip: nil
        }
    }
}

/// Every rule, in the order of the table: at equal weight an earlier one goes first.
nonisolated enum CheckupRule: String, CaseIterable, Sendable {
    case internetDanger, adb, telnet, guestShares, redis, httpsIntercepted, dnsSubstituted, wifiOpen, wifiWep, screenLockOff
    case trackerFollows, suspiciousDevice
    case newDevice, internetOpen, portForwards, remoteAccess, dataServices, camera, ftp, tr069, dnsLocal
    /// Android only: iOS does not tell WPA from WPA2.
    case wifiWpa1
    case trackerLost
    /// Android only.
    case oldPatch
    case wifiOpenForeign
    /// Android only.
    case usbDebugging
    case routerUpnp, routerHttp, dnsInvents, trackerNearby, reviewDevices

    /// Grows when rules are added: a rule the last checkup did not have is not news.
    static let version = 1
    /// The version of the table this rule came with.
    var since: Int { 1 }

    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    var block: CheckupBlock {
        switch self {
        case .internetDanger, .internetOpen, .portForwards, .routerUpnp: .forwarding
        case .adb, .telnet, .guestShares, .redis, .suspiciousDevice, .newDevice, .remoteAccess, .dataServices, .camera, .ftp,
             .tr069, .routerHttp, .reviewDevices: .devices
        case .httpsIntercepted: .connection
        case .dnsSubstituted, .dnsLocal, .dnsInvents: .dns
        case .wifiOpen, .wifiWep, .wifiWpa1, .wifiOpenForeign: .wifi
        case .screenLockOff, .oldPatch, .usbDebugging: .phone
        case .trackerFollows, .trackerLost, .trackerNearby: .trackers
        }
    }

    var weight: CheckupWeight {
        switch self {
        case .internetDanger, .adb, .telnet, .guestShares, .redis, .httpsIntercepted, .dnsSubstituted, .wifiOpen, .wifiWep,
             .screenLockOff, .trackerFollows, .suspiciousDevice: .now
        case .newDevice, .internetOpen, .portForwards, .remoteAccess, .dataServices, .camera, .ftp, .tr069, .dnsLocal, .wifiWpa1,
             .trackerLost, .oldPatch, .wifiOpenForeign: .soon
        case .usbDebugging, .routerUpnp, .routerHttp, .dnsInvents, .trackerNearby, .reviewDevices: .tip
        }
    }
}

nonisolated enum CheckupVerdict: String, CaseIterable, Sendable {
    case act, improve, incomplete, clear
}

/// Whose network it was.
nonisolated enum CheckupPlace: String, Sendable {
    case own, foreign
    /// No Wi‑Fi and no cable.
    case none
}

// MARK: - The saved record

/// What a network is told by. A subnet alone does not tell one: 192.168.1.0/24 is at home and in the café.
nonisolated struct CheckupNetwork: Codable, Equatable, Sendable {
    var ssid: String?
    /// The router's hardware address.
    var gateway: String?
    var subnet: String?

    var isRecognisable: Bool { ssid != nil || gateway != nil }

    func isSame(as other: CheckupNetwork) -> Bool {
        if let ssid, let theirs = other.ssid { return ssid == theirs }
        guard let gateway, let theirs = other.gateway else { return false }
        return gateway == theirs
    }

    /// What was learned now, over what was known before.
    func filled(from earlier: CheckupNetwork) -> CheckupNetwork {
        CheckupNetwork(ssid: ssid ?? earlier.ssid, gateway: gateway ?? earlier.gateway, subnet: subnet ?? earlier.subnet)
    }
}

/// Codes are kept as they were read: one this version does not know is skipped on screen and written back unchanged.
nonisolated struct CheckupBlockState: Codable, Equatable, Sendable {
    var state: String
    var reason: String?

    static let done = CheckupBlockState(state: "done")
    static func unchecked(_ reason: CheckupReason) -> CheckupBlockState { CheckupBlockState(state: "unchecked", reason: reason.rawValue) }

    var isDone: Bool { state == "done" }
    var why: CheckupReason? { isDone ? nil : reason.flatMap(CheckupReason.init) }
}

/// A device or a tag an action is about.
nonisolated struct CheckupSubject: Codable, Equatable, Sendable {
    var name: String?
    var ip: String?
    /// `DeviceArt` by name; absent when nothing is known.
    var kind: String?
    /// The open ports behind the rule, in order; only `remoteAccess` and `dataServices` tell one port from another.
    var ports: [Int]?
    /// What the device is recognised by: see `LANDevice.fingerprints`. For a tag its kind, since its address changes.
    var prints: [String]
    var weight: String

    var title: String { name ?? ip ?? "" }
}

nonisolated struct CheckupAction: Codable, Equatable, Sendable, Identifiable {
    var rule: String
    var weight: String
    /// Empty for a rule that is not about a device.
    var subjects: [CheckupSubject]
    /// Set only when hidden.
    var hidden: Bool?
    /// Minutes, a date or a tag's kind, for the text.
    var value: String?

    /// One rule gives one action.
    var id: String { rule }
    var isHidden: Bool { hidden == true }
    var knownRule: CheckupRule? { CheckupRule(rawValue: rule) }
    var knownWeight: CheckupWeight? { CheckupWeight(rawValue: weight) }
}

/// What was an action until another look found it put right.
nonisolated struct CheckupFix: Codable, Equatable, Sendable, Identifiable {
    var rule: String
    /// How urgent it was.
    var weight: String
    /// The devices it was put right on; empty for a rule that is not about a device.
    var subjects: [CheckupSubject]
    var value: String?
    /// Unix milliseconds.
    var at: Int

    var id: String { rule }
    var date: Date { Date(milliseconds: at) }
    var action: CheckupAction { CheckupAction(rule: rule, weight: weight, subjects: subjects, value: value) }
}

nonisolated struct Checkup: Codable, Equatable, Sendable, Identifiable {
    var id: String
    /// Unix milliseconds.
    var startedAt: Int
    var finishedAt: Int
    /// The version of the rules it was judged by.
    var rules: Int
    var place: String
    var network: CheckupNetwork?
    var blocks: [String: CheckupBlockState]
    /// All of them, hidden ones and those that did not fit the list included.
    var actions: [CheckupAction]
    /// The devices of earlier actions that were not on the network, by their prints: settled when the checkup is recorded,
    /// so one that comes back later does not change it. Empty: all were there. Nil: recorded before this was kept, or on
    /// a network that cannot be told from another.
    var unseen: [[String]]?
    /// What was put right since, by another look at it alone. Nil: nothing.
    var fixed: [CheckupFix]?

    var finished: Date { Date(milliseconds: finishedAt) }
    var knownPlace: CheckupPlace { CheckupPlace(rawValue: place) ?? .none }

    func state(_ block: CheckupBlock) -> CheckupBlockState? { blocks[block.rawValue] }
    func isDone(_ block: CheckupBlock) -> Bool { state(block)?.isDone == true }

    var checkedCount: Int { CheckupBlock.allCases.count(where: isDone) }
    var unchecked: [CheckupBlock] { CheckupBlock.allCases.filter { !isDone($0) } }
    /// Worth keeping: something besides the phone itself was checked.
    var isWorthSaving: Bool { CheckupBlock.allCases.contains { $0 != .phone && isDone($0) } }
}

/// A network the person answered about, and the devices it has shown.
nonisolated struct CheckupKnownNetwork: Codable, Equatable, Sendable {
    var ssid: String?
    var gateway: String?
    var subnet: String?
    var own: Bool
    /// When its devices were first looked at: what came later is new.
    var baselineAt: Int?
    var devices: [CheckupKnownDevice]

    var network: CheckupNetwork {
        get { CheckupNetwork(ssid: ssid, gateway: gateway, subnet: subnet) }
        set { (ssid, gateway, subnet) = (newValue.ssid, newValue.gateway, newValue.subnet) }
    }

    init(_ network: CheckupNetwork, own: Bool) {
        ssid = network.ssid
        gateway = network.gateway
        subnet = network.subnet
        self.own = own
        devices = []
    }
}

nonisolated struct CheckupKnownDevice: Codable, Equatable, Sendable {
    var prints: [String]
    var firstSeen: Int
    var lastSeen: Int
}

/// What the person hid. It comes back by itself when it gets worse or a new device has it.
nonisolated struct CheckupHidden: Codable, Equatable, Sendable {
    var rule: String
    var weight: String
    /// Absent for tags and the phone: those are hidden everywhere.
    var network: CheckupNetwork?
    var prints: [String]
    var at: Int
}

/// A mark in the checklist.
nonisolated struct CheckupMark: Codable, Equatable, Sendable {
    enum State: String, Sendable { case done, skip }
    var state: String
    var at: Int

    var known: State? { State(rawValue: state) }
    var date: Date { Date(milliseconds: at) }
}

nonisolated extension Date {
    init(milliseconds: Int) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
    var milliseconds: Int { Int((timeIntervalSince1970 * 1000).rounded()) }
}
