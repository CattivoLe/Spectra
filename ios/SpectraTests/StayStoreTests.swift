import Foundation
import Testing
@testable import Spectra

/// The file of the hotel check. The same cases are in StayStoreTest.kt.
@MainActor
struct StayStoreTests {
    private let folder: URL
    private var file: URL { folder.appending(path: "spectra-stays.json") }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "stays-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func write(_ text: String) throws { try Data(text.utf8).write(to: file) }
    private func object() throws -> NSDictionary { try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary) }
    private var files: [String] {
        get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
    }

    private let facts = StayFacts(
        network: StayNetwork(ssid: "Guest Example", subnet: "192.0.2.0/24"),
        blocks: [.network: .done, .air: .unchecked(stay: .noSensor), .trackers: .done], swept: 254, total: 254, seen: 2,
        hosts: [StayHost(ip: "192.0.2.20", name: "IPCAM Example", words: ["IPCAM Example"], hasRTSP: true), StayHost(ip: "192.0.2.21", name: "Neighbour")],
        tags: [StayTag(kind: "tile", name: "Tile", rssi: -60)])

    @discardableResult
    private func record(_ store: StayStore, _ facts: StayFacts? = nil, at second: Double = 1_798_380_000) -> Stay {
        store.record(facts ?? self.facts, startedAt: Date(timeIntervalSince1970: second), finishedAt: Date(timeIntervalSince1970: second + 60))
    }

    // MARK: The example both platforms share

    static let example = """
        {"format":"spectra-stays","version":1,"stays":[{
         "id":"00000000-0000-4000-8000-000000000001","startedAt":1798380000000,"finishedAt":1798380062000,"rules":1,
         "network":{"ssid":"Guest Example","subnet":"192.0.2.0/24"},
         "blocks":{"network":{"state":"done"},"trackers":{"state":"unchecked","reason":"bluetoothOff"}},
         "swept":254,"total":254,"seen":3,
         "findings":[{"id":"1","signs":["rtsp","cameraName"],"weight":"look","name":"IPCAM Example","ip":"192.0.2.20","kind":"camera"}],
         "room":{"room.lens":{"state":"ok","at":1798380050000}}}]}
        """

    @Test func sharedExample() async throws {
        try write(Self.example)
        let before = try object(), store = StayStore(file: file)
        let stay = try #require(store.latest)
        #expect(StayRules.verdict(stay) == .look)
        #expect(stay.unchecked == [.air, .trackers])
        #expect(stay.state(.trackers)?.stayReason == .bluetoothOff)
        #expect(stay.findings.first?.knownSigns == [.rtsp, .cameraName])
        #expect(store.mark(.lens) == .ok)
        store.mark(.lens, .ok, at: Date(milliseconds: 1_798_380_050_000))
        await store.flush()
        #expect(try object() == before)
    }

    @Test func unknownCodesAreWrittenBack() async throws {
        try write(Self.example
            .replacingOccurrences(of: #""bluetoothOff""#, with: #""solarFlare""#)
            .replacingOccurrences(of: #""cameraName""#, with: #""onvif""#)
            .replacingOccurrences(of: #""room":{"#, with: #""room":{"room.attic":{"state":"maybe","at":1},"#))
        let before = try object(), store = StayStore(file: file)
        #expect(store.latest?.state(.trackers)?.stayReason == nil)
        #expect(store.latest?.findings.first?.knownSigns == [.rtsp])
        store.mark(.lens, .ok, at: Date(milliseconds: 1_798_380_050_000))
        await store.flush()
        #expect(try object() == before)
    }

    // MARK: Kept

    @Test func lastCheckSurvivesARestart() async throws {
        let store = StayStore(file: file)
        #expect(store.latest == nil)
        store.begin(inSamePlace: false)
        store.mark(.facing, .odd)
        let stay = record(store)
        store.explain("1", in: stay.id, true)
        store.mark(.lens, .ok)
        await store.flush()
        let again = StayStore(file: file)
        #expect(again.stays == store.stays)
        #expect(again.latest?.findings.first?.explained == true)
        #expect(again.mark(.facing) == .odd)
        #expect(again.mark(.lens) == .ok)
        #expect(again.isLatestSaved)
    }

    @Test func onlyTheLastOneIsKept() async {
        let store = StayStore(file: file)
        record(store)
        let second = record(store, at: 1_798_390_000)
        await store.flush()
        #expect(store.stays == [second])
        #expect(StayStore(file: file).stays == [second])
    }

    @Test func marksAndAnswersCanBeTakenBack() async throws {
        let store = StayStore(file: file)
        let stay = record(store)
        store.explain("1", in: stay.id, true)
        store.explain("1", in: stay.id, false)
        store.mark(.lens, .ok)
        store.mark(.lens, nil)
        #expect(store.latest == stay)
        await store.flush()
        #expect(StayStore(file: file).latest == stay)
    }

    /// Neither a hardware address nor a device with nothing against it.
    @Test func neighboursAndHardwareAddressesStayOut() async throws {
        var facts = facts
        facts.hosts.append(StayHost(ip: "192.0.2.22", name: "IPCAM-AABBCC000001", words: ["IPCAM-AABBCC000001"]))
        facts.senders = [StaySender(maker: "Example Inc.", rate: 40_000, rssi: -50)]
        let store = StayStore(file: file)
        record(store, facts)
        await store.flush()
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("Neighbour"))
        #expect(!text.contains("192.0.2.21"))
        #expect(text.contains("192.0.2.22"))
        #expect(!text.uppercased().contains("AABBCC"))
        #expect(!text.contains(#""mac""#))
    }

    /// Some routers name the network after their hardware address.
    @Test func nameOfTheNetworkIsCleaned() async throws {
        let store = StayStore(file: file)
        func kept(_ ssid: String) -> StayNetwork? {
            var facts = facts
            facts.network?.ssid = ssid
            return record(store, facts).network
        }
        #expect(kept("Guest Example") == StayNetwork(ssid: "Guest Example", subnet: "192.0.2.0/24"))
        #expect(kept("AA:BB:CC:00:00:01") == StayNetwork(subnet: "192.0.2.0/24"))
        #expect(kept("GuestAABBCC000001") == StayNetwork(ssid: "Guest", subnet: "192.0.2.0/24"))
        await store.flush()
        #expect(try !String(contentsOf: file, encoding: .utf8).uppercased().contains("AABBCC"))
    }

    @Test func nothingCheckedAndNothingFoundIsShownNotKept() async throws {
        let store = StayStore(file: file)
        let kept = record(store)
        var empty = StayFacts(blocks: [.network: .unchecked(stay: .noWifi), .air: .unchecked(stay: .noSensor), .trackers: .unchecked(stay: .bluetoothOff)])
        let shown = record(store, empty, at: 1_798_390_000)
        #expect(store.latest == shown)
        #expect(!store.isLatestSaved)
        store.mark(.lens, .odd)
        #expect(store.mark(.lens) == .odd)
        await store.flush()
        #expect(StayStore(file: file).stays == [kept])
        // One finding is enough, whatever was stopped.
        empty.tags = [StayTag(kind: "tile", name: "Tile", rssi: -60)]
        let found = record(store, empty, at: 1_798_400_000)
        #expect(store.isLatestSaved)
        #expect(store.stays == [found])
    }

    // MARK: Files that cannot be read

    @Test func brokenFileIsSetAside() async throws {
        for text in ["{", Self.example.replacingOccurrences(of: #""version":1"#, with: #""version":2"#),
                     Self.example.replacingOccurrences(of: "spectra-stays", with: "spectra-checkups"),
                     // A record without something it has to have.
                     Self.example.replacingOccurrences(of: #""rules":1,"#, with: ""),
                     Self.example.replacingOccurrences(of: #""finishedAt":1798380062000,"#, with: ""),
                     Self.example.replacingOccurrences(of: #""weight":"look","#, with: ""),
                     Self.example.replacingOccurrences(of: #""stays":["#, with: #""stays":[{"id":7},"#),
                     #"{"format":"spectra-stays","version":1}"#] {
            try write(text)
            let store = StayStore(file: file)
            #expect(store.latest == nil)
            let copies = try files
            #expect(copies.count == 1)
            #expect(copies.allSatisfy { $0.hasPrefix("spectra-stays.") && $0.hasSuffix(".bak") })
            #expect(try String(contentsOf: folder.appending(path: copies[0]), encoding: .utf8) == text)
            #expect(store.hasSomethingToDelete)
            store.deleteAll()
            await store.flush()
            #expect(try files == [])
        }
    }

    /// Before the first unlock the file is there and closed. What was done meanwhile is done again on what it holds.
    @Test func closedFileIsNotOverwritten() async throws {
        try write(Self.example)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let store = StayStore(file: file)
        #expect(store.latest == nil)
        let stay = record(store)
        await store.flush()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(try object()["stays"].map { ($0 as? [Any])?.count } == 1)
        #expect(StayStore(file: file).latest?.id == "00000000-0000-4000-8000-000000000001")
        store.loadIfNeeded()
        await store.flush()
        #expect(store.stays == [stay])
        #expect(StayStore(file: file).stays == [stay])
        #expect(try files == ["spectra-stays.json"])
    }

    // MARK: Deleted

    @Test func deletingTheCheck() async throws {
        let store = StayStore(file: file)
        let stay = record(store)
        store.delete(stay.id)
        #expect(store.latest == nil)
        await store.flush()
        #expect(StayStore(file: file).latest == nil)
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("192.0.2"))
    }

    @Test func deletingAllCheckupsTakesThisFileToo() async throws {
        let stays = StayStore(file: file), other = folder.appending(path: "spectra-checkups.json")
        let checkups = CheckupStore(file: other, stays: stays)
        #expect(!checkups.hasSomethingToDelete)
        record(stays)
        #expect(checkups.hasSomethingToDelete)
        await stays.flush()
        try write(try String(contentsOf: file, encoding: .utf8))
        try Data("{".utf8).write(to: folder.appending(path: "spectra-stays.1.bak"))
        checkups.deleteAll()
        #expect(stays.latest == nil)
        await stays.flush()
        #expect(try !files.contains { $0.hasPrefix("spectra-stays") })
    }

    /// The checkups, their file, the date of the reminder and what the system is to show are the same after a hotel check
    /// and everything done with it.
    @Test func checkupsStayAsTheyWere() async throws {
        #expect(Edition.storage.stays != Edition.storage.checkups)
        let other = folder.appending(path: "spectra-checkups.json"), stays = StayStore(file: file)
        let checkups = CheckupStore(file: other, stays: stays), phone = ReminderPhone(now: "2026-12-27 15:00")
        checkups.onChanged = {
            phone.last = checkups.checkups.first?.finished
            phone.reminders.refresh()
        }
        let day = phone.date("2026-12-20 10:00")
        checkups.record(CheckupSample.facts([CheckupSample.host()]), startedAt: day, finishedAt: day)
        await phone.turnOn()
        await checkups.flush()

        func state() async throws -> [String?] {
            // As when the app comes back to the screen.
            phone.last = checkups.checkups.first?.finished
            phone.reminders.refresh()
            await phone.reminders.settled()
            await stays.flush()
            await checkups.flush()
            return [String(decoding: try Data(contentsOf: other), as: UTF8.self), "\(checkups.checkups)", checkups.latest?.id, phone.record,
                    phone.reminders.next?.description, phone.center.times.joined(separator: ","), phone.center.body]
        }
        let before = try await state()
        #expect(phone.center.times.first == "2027-01-20 19:00")

        stays.begin(inSamePlace: false)
        stays.mark(.facing, .odd)
        let start = phone.now.timeIntervalSince1970
        let first = record(stays, at: start)
        #expect(try await state() == before)
        stays.explain("1", in: first.id, true)
        stays.mark(.lens, .ok)
        let second = record(stays, at: start + 600)
        #expect(try await state() == before)
        stays.delete(second.id)
        #expect(try await state() == before)

        // One more checkup does move all of it.
        checkups.record(CheckupSample.facts(), startedAt: phone.now, finishedAt: phone.now)
        let after = try await state()
        #expect(zip(before, after).allSatisfy { $0 != $1 })
        #expect(phone.center.times.first == "2027-01-27 19:00")
    }
}
