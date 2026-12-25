import Foundation
import Testing
@testable import Spectra

@Suite(.serialized)
struct HistoryStoreTests {
    private func reading(_ bytes: [UInt8], rssi: Int = -60) -> AccessPointReading {
        AccessPointReading(
            bssid: BSSID(bytes: bytes),
            rssi: rssi,
            channel: 6,
            secondaryChannel: .none,
            auth: .wpa2PSK,
            pairwiseCipher: .ccmp,
            groupCipher: .ccmp,
            capabilities: [],
            countryCode: nil,
            ssidBytes: Data("Net".utf8)
        )
    }

    private func network(_ bytes: [UInt8], first: Date, last: Date, rssi: Int = -60) -> TrackedNetwork {
        TrackedNetwork(
            latest: reading(bytes, rssi: rssi),
            firstSeen: first,
            lastSeen: last,
            samples: [.init(date: last, rssi: rssi)]
        )
    }

    private func ble(_ id: UUID, first: Date, last: Date, rssi: Int = -50) -> SavedBLE {
        let device = BLEDevice(id: id, rssi: rssi, seen: first)
        device.lastSeen = last
        device.samples = [.init(id: 0, date: last, rssi: rssi)]
        return SavedBLE(device)
    }

    @Test func mergeNetworksUnionsAndKeepsEarliestFirstSeen() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        let a = [network([0, 0, 0, 0, 0, 1], first: t0, last: t0)]
        let b = [
            network([0, 0, 0, 0, 0, 1], first: t1, last: t1, rssi: -40),
            network([0, 0, 0, 0, 0, 2], first: t1, last: t1),
        ]
        let merged = HistoryStore.mergeNetworks(a, b)
        #expect(merged.count == 2)
        let one = merged.first { $0.id == BSSID(bytes: [0, 0, 0, 0, 0, 1]) }
        #expect(one?.firstSeen == t0)
        #expect(one?.lastSeen == t1)
        #expect(one?.latest.rssi == -40) // newer reading wins
        #expect(one?.samples.count == 2)
    }

    @Test func mergeBluetoothUnionsSamplesAndSeen() {
        let id = UUID()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        let merged = HistoryStore.mergeBLE([ble(id, first: t0, last: t0)], [ble(id, first: t1, last: t1)])
        #expect(merged.count == 1)
        #expect(merged[0].firstSeen == t0)
        #expect(merged[0].lastSeen == t1)
        #expect(merged[0].samples.count == 2)
    }

    @Test func mergeLinesDedupesByTitle() {
        let existing = [HistoryLine(title: "A", detail: "", trailing: "")]
        let incoming = [
            HistoryLine(title: "A", detail: "x", trailing: ""),
            HistoryLine(title: "B", detail: "", trailing: ""),
        ]
        #expect(HistoryStore.mergeLines(existing, incoming).map(\.title) == ["A", "B"])
    }

    @Test func upsertMergesSameDaySamePlace() {
        let store = HistoryStore()
        store.clear()
        let t0 = Date()
        let id1 = UUID(), id2 = UUID()
        let a = BLEDevice(id: id1, rssi: -50, seen: t0)
        store.upsertBluetooth([a], source: "This iPhone")
        let b = BLEDevice(id: id1, rssi: -45, seen: t0)
        let c = BLEDevice(id: id2, rssi: -70, seen: t0)
        store.upsertBluetooth([b, c], source: "This iPhone")
        #expect(store.entries.count == 1)
        #expect(store.entries[0].bluetooth.count == 2)
        store.clear()
    }

    private func host(_ ip: String) -> LANDevice {
        LANDevice(ipAddress: ip, firstSeen: .now, lastSeen: .now)
    }

    @Test func eachNetworkKeepsItsOwnSession() {
        let store = HistoryStore()
        store.clear()
        store.upsertLAN([host("192.168.1.2")], networkKey: "lan:home", networkLabel: "Home", source: "This iPhone")
        store.upsertLAN([host("192.168.1.3")], networkKey: "lan:home", networkLabel: "Home", source: "This iPhone")
        store.upsertLAN([host("10.0.0.2")], networkKey: "lan:office", networkLabel: "Office", source: "This iPhone")
        #expect(store.entries.count == 2)
        #expect(store.entries.first { $0.placeKey == "lan:home" }?.lan.count == 2)
        store.clear()
    }

    @Test func eachTabClearsOnlyItsOwnRecords() throws {
        let store = HistoryStore()
        store.clear()
        store.upsertLAN([host("192.168.1.2")], networkKey: "lan:home", networkLabel: "Home", source: "This iPhone")
        var snapshot = LinkSnapshot()
        snapshot.status = .online
        store.upsertConnection(SavedConnection(viaVpn: false, viaCellular: true, snapshot: snapshot),
                               networkKey: "lan:home", networkLabel: "Home", source: "This iPhone")
        store.upsertBluetooth([BLEDevice(id: UUID(), rssi: -50, seen: .now)], source: "This iPhone")
        #expect(store.entries.count == 2)
        let session = try #require(store.entries.first { $0.kind == .lan })
        #expect(session.connections.first?.viaCellular == true)

        store.clear(imported: false, area: .lan)
        #expect(store.entries.forArea(.lan).isEmpty)
        #expect(store.entries.forArea(.internet).count == 1)
        #expect(store.entries.forArea(.bluetooth).count == 1)

        store.delete(session.id, area: .internet)
        #expect(!store.entries.contains { $0.id == session.id })
        #expect(store.entries.count == 1)
        store.clear()
    }

    @Test func importedSessionDoesNotAbsorbNewScans() throws {
        let store = HistoryStore()
        store.clear()
        store.clear(imported: true)
        let shared = HistoryEntry(
            kind: .bluetooth, savedAt: .now, source: "Other phone", placeKey: "",
            bluetooth: [SavedBLE(BLEDevice(id: UUID(), rssi: -60, seen: .now))]
        )
        let file = HistoryDocument.file([shared], from: "Other phone")
        #expect(store.importDocument(Data(file.contents.utf8)) == 1)
        #expect(store.importDocument(Data(file.contents.utf8)) == 0, "the same session is not imported twice")
        store.upsertBluetooth([BLEDevice(id: UUID(), rssi: -50, seen: .now)], source: "This iPhone")
        #expect(store.entries.count == 2)
        store.clear()
        #expect(store.entries.count == 1, "clearing this phone's sessions leaves the imported shelf")
        store.clear(imported: true)
    }

    @Test func sensorCaptureDoesNotMergeIntoPhoneSession() {
        let store = HistoryStore()
        store.clear()
        store.upsertBluetooth([BLEDevice(id: UUID(), rssi: -50, seen: .now)], source: "This iPhone")
        let record = SensorProtocol.SavedRecord(
            kind: .bluetooth, captureID: 42, unix: 0, index: 0, total: 1,
            title: "Beacon", detail: "", trailing: "-60"
        )
        _ = store.ingest(record, source: "Cardputer")
        // The phone session and the sensor capture stay distinct entries.
        #expect(store.entries.count == 2)
        // The board sends a record again until it is acknowledged: that must not double it.
        _ = store.ingest(record, source: "Cardputer")
        #expect(store.entries.count == 2)
        #expect(store.entries.first { $0.captureID == 42 }?.lines.count == 1)
        store.clear()
    }

    @Test func nearbyGeoSessionsMergeButFarOnesDoNot() {
        let store = HistoryStore()
        store.clear()
        store.locationProvider = { (55.7500, 37.6100) }
        store.upsertBluetooth([BLEDevice(id: UUID(), rssi: -50, seen: .now)], source: "This iPhone")
        // ~45 m away (0.0004° lat): same session.
        store.locationProvider = { (55.7504, 37.6100) }
        store.upsertBluetooth([BLEDevice(id: UUID(), rssi: -50, seen: .now)], source: "This iPhone")
        #expect(store.entries.count == 1)
        // ~330 m away: a new card.
        store.locationProvider = { (55.7530, 37.6100) }
        store.upsertBluetooth([BLEDevice(id: UUID(), rssi: -50, seen: .now)], source: "This iPhone")
        #expect(store.entries.count == 2)
        store.clear()
    }

    @Test func metresApproximatesDistance() {
        // 0.001° of latitude is about 111 m.
        #expect(abs(HistoryStore.metres(55.75, 37.61, 55.751, 37.61) - 111.3) < 1)
    }
}
