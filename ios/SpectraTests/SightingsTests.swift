import Foundation
import Testing
@testable import Spectra

/// When Bluetooth devices were first met; networks and hosts are in `UsageFeedbackTests`.
struct BluetoothSightingsTests {
    private let early = Date(timeIntervalSince1970: 1_000)
    private let late = Date(timeIntervalSince1970: 900_000)
    private let tag = UUID(uuidString: "B1E10000-0000-4000-8000-00000000000A")!

    private func bluetooth(_ date: Date) -> HistoryEntry {
        HistoryEntry(kind: .bluetooth, savedAt: date, source: "This iPhone", placeKey: "",
                     bluetooth: [SavedBLE(BLEDevice(id: tag, rssi: -60, seen: date))])
    }

    @Test func aBluetoothDeviceKeepsTheEarliestDateOfAllSessions() {
        let new = bluetooth(late)
        let sightings = Sightings([new, bluetooth(early)])
        #expect(sightings.first(bluetooth: tag) == early)
        #expect(new.dated(by: sightings).bluetooth.first?.firstSeen == early)
        #expect(sightings.first(bluetooth: UUID()) == nil)
    }
}

extension HistoryStoreTests {
    /// A new session takes the date of the old one, and clearing History forgets it.
    @Test func aNewSessionKeepsTheDateOfAnOldOne() throws {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let file = base.appendingPathComponent(Edition.storage.history)
        let previous = try? Data(contentsOf: file)
        defer {
            if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) }
        }
        let id = UUID()
        let early = Date(timeIntervalSince1970: 1_000)
        let old = HistoryEntry(kind: .bluetooth, savedAt: early, source: "This iPhone", placeKey: "",
                               bluetooth: [SavedBLE(BLEDevice(id: id, rssi: -60, seen: early))])
        try JSONEncoder().encode([old]).write(to: file)

        let store = HistoryStore()
        store.upsertBluetooth([BLEDevice(id: id, rssi: -50, seen: .now)], source: "This iPhone")
        #expect(store.entries.count == 2)
        #expect(store.entries.first?.bluetooth.first?.firstSeen == early)
        #expect(store.sightings.first(bluetooth: id) == early)

        store.clear()
        #expect(store.sightings.first(bluetooth: id) == nil)
    }
}
