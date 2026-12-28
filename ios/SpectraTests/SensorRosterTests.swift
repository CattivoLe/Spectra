import Foundation
import Testing
@testable import Spectra

/// Mirrors SensorRosterTest.kt.
struct SensorRosterTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "roster-test-\(UUID().uuidString)")! }

    @Test func aSensorIsListedOnceAndLearnsItsBoard() {
        let roster = SensorRoster(defaults: defaults())
        roster.add("a", board: "")
        roster.add("a", board: "ESP32-C5")
        roster.add("a", board: "")
        #expect(roster.sensors == [RememberedSensor(id: "a", board: "ESP32-C5")])
    }

    @Test func boardsOfAKindAreTold() {
        let roster = SensorRoster(defaults: defaults())
        for id in ["a", "b", "c"] { roster.add(id, board: "ESP32-C5") }
        #expect(["a", "b", "c"].map(roster.name) == ["ESP32-C5", "ESP32-C5 (2)", "ESP32-C5 (3)"])
        roster.rename("b", "  Hallway ")
        #expect(["a", "b", "c"].map(roster.name) == ["ESP32-C5", "Hallway", "ESP32-C5 (2)"])
        // No name of its own again.
        roster.rename("b", " ")
        #expect(roster.name(of: "b") == "ESP32-C5 (2)")
    }

    @Test func rolesSplitTheList() {
        let roster = SensorRoster(defaults: defaults())
        roster.add("a", board: "M5Cardputer")
        roster.add("b", board: "ESP32-S3")
        roster.setTrap("b", true)
        #expect(roster.scanners.map(\.id) == ["a"])
        #expect(roster.traps.map(\.id) == ["b"])
        roster.setTrap("b", false)
        #expect(roster.traps.isEmpty)
    }

    @Test func theListIsKept() {
        let defaults = defaults()
        let roster = SensorRoster(defaults: defaults)
        roster.add("a", board: "ESP32-S3")
        roster.add("b", board: "ESP32-C5")
        roster.rename("b", "Attic")
        roster.setTrap("b", true)
        roster.remove("a")
        #expect(SensorRoster(defaults: defaults).sensors == [RememberedSensor(id: "b", board: "ESP32-C5", title: "Attic", isTrap: true)])
    }

    @Test func infoSaysTheRole() throws {
        func info(_ role: String) throws -> SensorInfo {
            try JSONDecoder().decode(SensorInfo.self, from: Data(#"{"proto":13,"fw":"1.15.0","chip":"ESP32-C5","bands":["2.4","5"],"interval":30\#(role)}"#.utf8))
        }
        #expect(try info(#","role":1"#).isTrap)
        #expect(try !info(#","role":0"#).isTrap)
        // Firmware before the trap says nothing.
        #expect(try !info("").isTrap)
    }
}
