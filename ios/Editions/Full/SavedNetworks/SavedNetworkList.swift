import Foundation
import Observation

/// The networks the app keeps with their passwords, and their exchange with the sensor: it hands over what it has
/// joined, and draws the list it gets back. The Store edition has a type of the same name that keeps nothing.
@Observable
final class SavedNetworkList {
    private let store = KnownNetworks()
    /// Bumped when the stored passwords change, so views reading them redraw.
    private var revision = 0
    /// Sends a command to the sensor, when one is connected. Set by `SensorLink`.
    @ObservationIgnored var send: (SensorProtocol.Command) -> Void = { _ in }

    /// Every network the app keeps, newest first: the password, or "" for an open one.
    var all: [SavedWiFiNetwork] {
        _ = revision
        return store.all()
    }

    /// Names of the networks a password is stored for.
    var knownSSIDs: Set<String> { Set(all.filter { !$0.password.isEmpty }.map(\.ssid)) }

    /// The stored password for this network name, or nil when none was saved.
    func password(for ssid: String) -> String? {
        all.first { $0.ssid == ssid && !$0.password.isEmpty }?.password
    }

    /// A sensor that is on no network may join the phone's to help it.
    static let letsSensorJoin = true

    /// The networks it may join for that: the phone's own or its other band, when the app gave the sensor the password.
    func joinable(_ ssid: String?) -> [String] {
        LANHelp.joinable(ssid, saved: all.filter { !$0.password.isEmpty }.map(\.ssid))
    }

    /// Adds or replaces a network by hand; the sensor gets it too when it has a password.
    func save(ssid: String, password: String) {
        let name = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.remember(ssid: name, password: password)
        revision += 1
        if !password.isEmpty { send(.rememberWifi(ssid: name, password: password)) }
    }

    /// Drops a network from the app's list. The sensor's own copy goes with the next full list it is sent.
    func forget(ssid: String) {
        store.forget(ssid: ssid)
        revision += 1
        push()
    }

    /// A password that just put the phone on `ssid`. Kept with the sensor's
    /// list and handed to the Cardputer, so either can rejoin.
    func rememberJoined(ssid: String, password: String) {
        guard !password.isEmpty else {
            // An open network goes on the phone's own list only; there is nothing for the sensor to keep.
            if !store.all().contains(where: { $0.ssid == ssid }) {
                store.remember(ssid: ssid, password: "")
                revision += 1
            }
            return
        }
        store.remember(ssid: ssid, password: password)
        revision += 1
        send(.rememberWifi(ssid: ssid, password: password))
    }

    /// A network the sensor joined by itself. After the last one it gets the whole list back.
    func receive(ssid: String, password: String, isLast: Bool) {
        store.remember(ssid: ssid, password: password)
        revision += 1
        guard isLast else { return }
        send(.ackKnown)
        push()
    }

    /// The sensor draws this list. Eighty is as many as its screen buffer keeps.
    func push() {
        send(.resetKnown)
        for network in store.all().filter({ !$0.password.isEmpty }).prefix(80) {
            send(.rememberWifi(ssid: network.ssid, password: network.password))
        }
    }
}
