import CoreLocation
import Foundation
import NetworkExtension
import Observation

/// The name of the joined Wi-Fi, when the user lets the app read it. iOS ties
/// the network name to location access, so this is opt-in: without it the
/// scanner tells networks apart by the router's address alone.
@Observable
final class WiFiInfo: NSObject, CLLocationManagerDelegate {
    /// How the network is protected, as far as iOS says: WPA and WPA2 with a password are one kind to it.
    nonisolated enum Security: Equatable, Sendable {
        case open, wep, personal, enterprise, unknown

        /// Unknown counts as secure: no warning without proof.
        init(_ type: NEHotspotNetworkSecurityType) {
            self = switch type {
            case .open: .open
            case .WEP: .wep
            case .personal: .personal
            case .enterprise: .enterprise
            default: .unknown
            }
        }
    }

    struct Network: Equatable {
        var ssid: String
        var bssid: String?
        var security: Security
        /// False on a network without a password.
        var isSecure: Bool { security != .open }

        init(ssid: String, bssid: String?, security: Security) {
            self.ssid = ssid
            self.bssid = bssid
            self.security = security
        }

        init(ssid: String, bssid: String?, isSecure: Bool) {
            self.init(ssid: ssid, bssid: bssid, security: isSecure ? .unknown : .open)
        }

        /// Whether to warn about it. iOS's word is not enough: a password kept for the network, or the sensor hearing
        /// it protected, says otherwise, and a false warning is worse than none.
        func isOpen(savedPassword: String?, heard: [AuthMode.Strength]) -> Bool {
            !isSecure && (savedPassword ?? "").isEmpty && heard.allSatisfy { $0 == .none }
        }

        /// The same, from the lists that know.
        func isOpen(networks: NetworkStore, sensor: SensorLink) -> Bool {
            let heard = networks.networks.values
                .filter { ($0.revealedSSID ?? $0.latest.ssid) == ssid }
                .map(\.latest.auth.strength)
            return isOpen(savedPassword: sensor.knownPassword(for: ssid), heard: heard)
        }
    }

    private(set) var current: Network?
    private(set) var authorization: CLAuthorizationStatus
    /// Location may be allowed only approximately: iOS gives no network name then.
    private(set) var isPrecise: Bool
    /// The user asked for the Wi-Fi name to be used. Persisted.
    private(set) var enabled: Bool

    private let manager = CLLocationManager()
    private let defaults: UserDefaults
    private let storageKey = "useWiFiName"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: storageKey)
        authorization = manager.authorizationStatus
        isPrecise = manager.accuracyAuthorization == .fullAccuracy
        super.init()
        manager.delegate = self
    }

    var isAuthorized: Bool {
        authorization == .authorizedWhenInUse || authorization == .authorizedAlways
    }

    /// The person has answered the system's question, one way or the other.
    var isDecided: Bool { authorization != .notDetermined }

    /// Turned on, but iOS will not hand over the name until location access is granted.
    var needsLocationAccess: Bool {
        enabled && (authorization == .denied || authorization == .restricted)
    }

    /// Turns the feature on and asks for location access the first time.
    func enable() {
        enabled = true
        defaults.set(true, forKey: storageKey)
        if authorization == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            Task { await refresh() }
        }
    }

    func disable() {
        enabled = false
        defaults.set(false, forKey: storageKey)
        current = nil
    }

    func setEnabled(_ on: Bool) {
        if on { enable() } else { disable() }
    }

    /// Reads the current network. Nil when off, not allowed, or not on Wi-Fi.
    func refresh() async {
        guard enabled, isAuthorized else {
            current = nil
            return
        }
        #if targetEnvironment(simulator)
        // The simulator has no Wi-Fi to ask about; an open demo network lets
        // the warning be seen.
        current = Network(ssid: "Home Wi-Fi", bssid: nil, isSecure: false)
        #else
        current = await withCheckedContinuation { (continuation: CheckedContinuation<Network?, Never>) in
            NEHotspotNetwork.fetchCurrent { network in
                continuation.resume(returning: network.map {
                    Network(ssid: $0.ssid, bssid: $0.bssid.isEmpty ? nil : $0.bssid,
                            security: Security($0.securityType))
                })
            }
        }
        #endif
    }

    /// `NEHotspotNetwork.isSecure` is filled in only for a hotspot helper; from
    /// `fetchCurrent` it is always false, so every network looked open. The
    /// security type is what `fetchCurrent` really reports.
    nonisolated static func isSecure(_ type: NEHotspotNetworkSecurityType) -> Bool {
        Security(type) != .open
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        let isPrecise = manager.accuracyAuthorization == .fullAccuracy
        Task { @MainActor in
            authorization = status
            self.isPrecise = isPrecise
            await refresh()
        }
    }
}
