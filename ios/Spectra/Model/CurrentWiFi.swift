import NetworkExtension
import Observation

/// The Wi‑Fi network the phone itself is on, as iOS reports it.
@Observable
final class CurrentWiFi {
    /// The SSID the phone is currently joined to. Nil when it is on no network, or on one the app is not allowed to see.
    private(set) var ssid: String?
    /// The access point the phone is associated with, when iOS reports it.
    private(set) var bssid: BSSID?

    /// True when the phone is on `ssid`, as iOS reports it.
    func isOn(_ ssid: String) -> Bool { self.ssid == ssid }

    /// True when `network` is the access point the phone is on: by BSSID when
    /// iOS reports one, otherwise by name.
    func isCurrent(_ network: TrackedNetwork) -> Bool {
        if let bssid { return bssid == network.id }
        guard let ssid, let name = network.revealedSSID ?? network.latest.ssid else { return false }
        return ssid == name
    }

    func refresh() async {
        let current = await Self.fetch()
        ssid = current?.ssid
        bssid = current.flatMap { BSSID(string: $0.bssid) }
    }

    /// The phone was taken off the network: nothing until iOS is asked again.
    func clear() {
        ssid = nil
        bssid = nil
    }

    private static func fetch() async -> (ssid: String, bssid: String)? {
        await withCheckedContinuation { continuation in
            NEHotspotNetwork.fetchCurrent { network in
                continuation.resume(returning: network.map { ($0.ssid, $0.bssid) })
            }
        }
    }
}
