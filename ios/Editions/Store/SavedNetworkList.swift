/// The Store edition keeps no networks and no passwords, and takes none from the sensor.
final class SavedNetworkList {
    var send: (SensorProtocol.Command) -> Void = { _ in }
    var knownSSIDs: Set<String> { [] }
    func password(for ssid: String) -> String? { nil }
    /// The sensor is never asked to join a network: it helps only on one chosen on its own keyboard.
    static let letsSensorJoin = false
    func joinable(_ ssid: String?) -> [String] { [] }
    func receive(ssid: String, password: String, isLast: Bool) {}
    func push() {}
}
