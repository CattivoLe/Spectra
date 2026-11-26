import Foundation

/// Whether a network protects its management frames (802.11w, "PMF"). A deauthentication attack is forged
/// "disconnect" frames, and they only work on a device whose link to the network is not protected this way.
///
/// The sensor reports the security type, not the PMF bits of the beacon, so this is what the type implies: WPA3 and
/// OWE cannot be used without PMF, a WPA2/WPA3 network offers it without insisting, WEP and WPA cannot have it,
/// and plain WPA2 may go either way. Mirrors the Android `core/FrameProtection.kt`, where the phone's own scan
/// can also say it outright.
nonisolated enum FrameProtection: String, Sendable, Equatable {
    /// Every device on the network is protected.
    case required
    /// Offered: a device that joined the old way is not protected.
    case optional
    /// The security type has no such protection.
    case none
    case unknown

    init(auth: AuthMode) {
        switch auth.rawValue {
        case 6, 9, 10, 11, 13, 14: self = .required   // WPA3 (PSK, extended key, Enterprise), OWE, DPP
        case 7, 12, 15: self = .optional              // the WPA2/WPA3 mixes
        case 0, 1, 2: self = .none                    // Open, WEP, WPA
        default: self = .unknown                      // WPA2, WPA/WPA2, WPA2 Enterprise, WAPI, anything new
        }
    }

    /// The value on a network's screen.
    var title: String {
        switch self {
        case .required: String(localized: "Required")
        case .optional: String(localized: "Optional")
        case .none: String(localized: "pmf.none", defaultValue: "No", comment: "A Wi-Fi network without protected management frames")
        case .unknown: String(localized: "Not known")
        }
    }

    /// The same for the model, in English.
    var words: String {
        switch self {
        case .required: "required: every device on it ignores forged disconnect frames"
        case .optional: "optional: only devices that joined with WPA3 ignore forged disconnect frames"
        case .none: "not possible with this security: forged disconnect frames work on it"
        case .unknown: "not known: the scan does not show it, and a WPA2 network often runs without it"
        }
    }
}
