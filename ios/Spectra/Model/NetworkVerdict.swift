import Foundation

/// What the card of a Wi‑Fi network says of its protection in one line, and what to do about it. The level comes from
/// `DangerScale`. Pure, and the same as NetworkVerdict.kt.
struct NetworkVerdict: Equatable {
    enum Kind: Equatable {
        case open, weak
        /// The password itself is good, but WPS or TKIP lets it down.
        case settings
        /// OWE: anyone may join, and each connection is still encrypted.
        case encryptedOpen
        case fine
        case unknown
    }

    var kind: Kind
    /// Nil when nothing is asked for.
    var weight: CheckupWeight?
    var isOwn = false
    var protection = ""

    init(_ reading: AccessPointReading, isOwn: Bool) {
        self.isOwn = isOwn
        protection = reading.auth.name
        let weight = DangerScale.wifi(reading.auth, isOwn: isOwn)
        switch reading.auth.rawValue {
        case 0: (kind, self.weight) = (.open, weight)
        case 1, 2: (kind, self.weight) = (.weak, weight)
        case 16...: kind = .unknown
        default:
            if Self.hasWeakSetting(reading) {
                (kind, self.weight) = (.settings, .soon)
            } else {
                kind = reading.auth == .owe ? .encryptedOpen : .fine
            }
        }
    }

    static func hasWPS(_ reading: AccessPointReading) -> Bool { reading.capabilities.contains(.wps) }
    static func hasTKIP(_ reading: AccessPointReading) -> Bool { reading.groupCipher == .tkip || reading.pairwiseCipher == .tkip }
    private static func hasWeakSetting(_ reading: AccessPointReading) -> Bool { hasWPS(reading) || hasTKIP(reading) }

    var sign: FindingSign { weight?.sign ?? (kind == .unknown ? .unknown : .fine) }

    var title: String {
        switch kind {
        case .open: String(localized: "No password on this network")
        case .weak: String(localized: "Its protection is out of date: \(protection)")
        case .settings: String(localized: "A router setting weakens the protection")
        case .encryptedOpen: String(localized: "No password, but traffic is encrypted")
        case .fine: String(localized: "No problems with the protection")
        case .unknown: String(localized: "Unknown kind of protection")
        }
    }

    /// What to do, or what it means. Someone else's network cannot be fixed, only not trusted.
    var advice: String? {
        switch kind {
        case .open:
            isOwn
                ? String(localized: "Anyone nearby can join it and see your devices. Set a password in the router.")
                : String(localized: "People nearby can overhear what is sent without encryption. Use mobile data for passwords, payments and work.")
        case .weak:
            isOwn
                ? String(localized: "It is easy to break. Choose WPA2 or WPA3 in the router.")
                : String(localized: "It is easy to break. Use mobile data for passwords, payments and work.")
        case .settings:
            isOwn
                ? String(localized: "Turn off what is named below in the router.")
                : String(localized: "If this is your router, turn off what is named below.")
        case .encryptedOpen: String(localized: "Anyone can join, but people nearby cannot read what you send.")
        case .fine: nil
        case .unknown: String(localized: "Spectra cannot judge it.")
        }
    }
}
