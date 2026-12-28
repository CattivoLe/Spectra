import Foundation
import Observation

/// One board the phone knows. Boards of a kind all advertise the same name, so the person may give each its own.
nonisolated struct RememberedSensor: Codable, Equatable, Identifiable {
    /// CoreBluetooth's identifier: it is the same on this phone for ever, and another on every other phone.
    var id: String
    /// The name in its firmware, such as ESP32-C5; "" until it was connected once.
    var board: String
    var title: String?
    /// It stands guard on a network instead of scanning.
    var isTrap: Bool?
}

/// Every sensor connected on this phone and not removed since. One of them scans for the Wi‑Fi tab (`SensorLink`); the
/// ones that stand guard keep links of their own.
@Observable
final class SensorRoster {
    static let shared = SensorRoster()
    static let key = "sensors"

    private(set) var sensors: [RememberedSensor]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sensors = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([RememberedSensor].self, from: $0) } ?? []
    }

    subscript(_ id: String) -> RememberedSensor? { sensors.first { $0.id == id } }

    var traps: [RememberedSensor] { sensors.filter { $0.isTrap == true } }
    var scanners: [RememberedSensor] { sensors.filter { $0.isTrap != true } }

    /// The person's own name for it, or that of the board; the second nameless board of a kind gets a number.
    func name(of id: String) -> String {
        guard let sensor = self[id] else { return String(localized: "Spectra sensor") }
        if let title = sensor.title { return title }
        let board = sensor.board.isEmpty ? String(localized: "Spectra sensor") : sensor.board
        let alike = sensors.filter { $0.title == nil && $0.board == sensor.board }
        guard let at = alike.firstIndex(where: { $0.id == id }), at > 0 else { return board }
        return "\(board) (\(at + 1))"
    }

    func add(_ id: String, board: String) {
        if let index = sensors.firstIndex(where: { $0.id == id }) {
            guard !board.isEmpty, sensors[index].board != board else { return }
            sensors[index].board = board
        } else {
            sensors.append(RememberedSensor(id: id, board: board))
        }
        save()
    }

    func setTrap(_ id: String, _ isTrap: Bool) {
        change(id) { $0.isTrap = isTrap ? true : nil }
    }

    func rename(_ id: String, _ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        change(id) { $0.title = title.isEmpty || title == $0.board ? nil : String(title.prefix(40)) }
    }

    func remove(_ id: String) {
        sensors.removeAll { $0.id == id }
        save()
    }

    private func change(_ id: String, _ change: (inout RememberedSensor) -> Void) {
        guard let index = sensors.firstIndex(where: { $0.id == id }) else { return }
        let before = sensors[index]
        change(&sensors[index])
        if sensors[index] != before { save() }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(sensors), forKey: Self.key)
    }
}
