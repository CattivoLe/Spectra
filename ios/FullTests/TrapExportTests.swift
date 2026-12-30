import Foundation
import Testing
@testable import Spectra

/// Mirrors TrapExportTest.kt: the same guests, the same text. Plexis Graph keeps that text as its `trap.json`.
struct TrapExportTests {
    private let sensor = "MARK-SENSOR-1"
    private let now = Date(timeIntervalSince1970: 1_767_000_000)
    private let secrets = TrapSecrets(
        baits: [TrapBait(id: "MARK-BAIT-ID", place: "MARK-PLACE-1", user: "admin", password: "MARK-BAIT-1", created: .distantPast)],
        networks: [SavedWiFiNetwork(ssid: "MARK-SSID-1", password: "MARK-NETWORK-1")]
    )

    /// A message of the sensor. `at` and `first` are seconds after 1 766 990 000, `last` too.
    private func receive(
        _ journal: TrapJournal, _ seq: UInt8, ip: UInt8, mac: UInt8? = nil, port: UInt16, service: UInt8, level: TrapLevel, at: Int, first: Int?, last: Int? = nil,
        knocks: UInt8 = 1, logins: UInt8 = 0, users: String = "", request: String = "", client: String = "", tries: [(String, String)] = [], isOwn: Bool = false
    ) {
        func u32(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        func age(_ time: Int?) -> [UInt8] { u32(time.map { UInt32(at - $0) } ?? .max) }
        func text(_ text: String) -> [UInt8] { [UInt8(text.utf8.count)] + Array(text.utf8) }
        var bytes: [UInt8] = [TrapProtocol.guest] + u32(UInt32(seq)) + [1] + age(first) + age(last ?? first) + [192, 0, 2, ip]
        bytes += mac.map { [2, 0, 0, 0, 0, $0] } ?? [0, 0, 0, 0, 0, 0]
        bytes += [UInt8(port & 0xFF), UInt8(port >> 8), service, level.rawValue, logins > 0 ? 1 : 0, knocks, 0, logins, 0]
        bytes += text(users) + text(request) + text(client) + text(tries.map { "\($0.0)\t\($0.1)" }.joined(separator: "\n"))
        journal.receive(TrapGuest(Data(bytes))!, from: sensor, isOwn: isOwn, at: Date(timeIntervalSince1970: 1_766_990_000 + Double(at)))
    }

    private func status(ip: String?) -> TrapStatus {
        TrapStatus(isTrap: true, mask: .camera, state: ip == nil ? .joining : .onGuard, ip: ip, ports: [23, 80, 554, 8080], dropped: 0, name: "IPCamera-02", ssid: "HomeNet")
    }

    private func own(_ journal: TrapJournal) {
        receive(journal, 60, ip: 60, port: 80, service: 3, level: .talk, at: 9000, first: 9000, request: "GET /spectra-check-0a1b2c3d", client: "Spectra", isOwn: true)
    }

    private func guests(_ journal: TrapJournal) {
        // Goes through the ports, then signs in with the bait among others.
        receive(journal, 1, ip: 21, mac: 0x21, port: 80, service: 3, level: .talk, at: 75, first: 0,
                request: "GET /nice%20ports%2C/Tri%6Eity.txt%2ebak", client: "Mozilla/5.0 (compatible; Nmap Scripting Engine;")
        receive(journal, 2, ip: 21, mac: 0x21, port: 554, service: 6, level: .touch, at: 75, first: 2)
        receive(journal, 3, ip: 21, mac: 0x21, port: 8080, service: 3, level: .touch, at: 75, first: 4)
        receive(journal, 4, ip: 21, mac: 0x21, port: 23, service: 1, level: .login, at: 75, first: 10, last: 70, knocks: 2, logins: 3,
                users: "admin, root", tries: [("admin", "MARK-GUEST-1"), ("root", "MARK-BAIT-1"), ("admin", "12345")])
        // No address of the board, no time, a service of later firmware.
        receive(journal, 5, ip: 22, port: 8080, service: 42, level: .touch, at: 2000, first: nil)
        // One device under two addresses.
        receive(journal, 6, ip: 23, mac: 0x23, port: 554, service: 6, level: .touch, at: 3000, first: 3000)
        receive(journal, 7, ip: 33, mac: 0x23, port: 80, service: 3, level: .talk, at: 4000, first: 4000, request: "GET /")
        receive(journal, 8, ip: 25, port: 554, service: 6, level: .login, at: 5000, first: 5000, logins: 1, users: "guest",
                request: "DESCRIBE rtsp://guest:MARK-GUEST-2@192.0.2.50/live", client: "player MARK-GUEST-2", tries: [("guest", "MARK-GUEST-2")])
        // One name had no room in the line, another is a password typed into the wrong field.
        receive(journal, 9, ip: 24, port: 8080, service: 3, level: .login, at: 6040, first: 6000, last: 6040, logins: 3, users: "guest, admin, MARK-NETWORK-1",
                request: "GET /user=admin&password=MARK-GUEST-3", client: "curl/8.7.1",
                tries: [("a-login-the-line-had-no-room-for", "MARK-GUEST-3"), ("guest", "MARK-NETWORK-1"), ("MARK-NETWORK-1", "MARK-GUEST-4")])
    }

    private func file(_ journal: TrapJournal, id: String? = nil) -> Exporter.File? {
        var trap = journal.exported(sensor)
        if let id { trap.id = id }
        let guests = journal.visitors(of: sensor).map { TrapExport.Guest(visitor: $0, name: $0.mac == "02:00:00:00:00:21" ? "test-laptop" : nil) }
        return TrapExport.file(trap, guests: guests, secrets: secrets, from: "Test Phone", source: "Test source", now: now)
    }

    private func sorted(_ text: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: Data(text.utf8)), options: [.sortedKeys, .prettyPrinted])
        return String(decoding: data, as: UTF8.self)
    }

    @Test func theFileIsTheSameOnBothPhones() throws {
        let journal = TrapJournal(file: nil)
        journal.setStatus(status(ip: "192.0.2.50"), of: sensor)
        guests(journal)
        own(journal)
        // The sensor joins its network anew: the address is remembered.
        journal.setStatus(status(ip: nil), of: sensor)
        let file = try #require(file(journal, id: "5e0f7a52-3c1b-4d8e-9a60-0c2d4e6f8a10"))
        #expect(try sorted(file.contents) == sorted(Self.expected))
        #expect(file.name.wholeMatch(of: /spectra-trap-\d{8}-\d{4}\.json/) != nil)
    }

    @Test func noPasswordBaitOrSensorIsInTheFile() throws {
        let journal = TrapJournal(file: nil)
        guests(journal)
        own(journal)
        // They are in what the export is made of.
        let kept = String(decoding: try JSONEncoder().encode(journal.document), as: UTF8.self)
        for mark in ["MARK-GUEST-1", "MARK-GUEST-2", "MARK-GUEST-3", "MARK-GUEST-4", "MARK-BAIT-1", "MARK-NETWORK-1", "MARK-SENSOR-1"] { #expect(kept.contains(mark)) }
        let text = try #require(file(journal)).contents
        #expect(!text.contains("MARK-"))
        #expect(!text.contains("12345\""))
        // Nor is this phone.
        #expect(!text.contains("192.0.2.60") && !text.contains("spectra-check"))
    }

    @Test func thisPhoneAloneIsNotExported() {
        let journal = TrapJournal(file: nil)
        #expect(file(journal) == nil)
        own(journal)
        #expect(file(journal) == nil)
    }

    @Test func theTrapKeepsItsIdAndAddress() async throws {
        let place = FileManager.default.temporaryDirectory.appending(path: "trap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: place) }
        let journal = TrapJournal(file: place)
        journal.setStatus(status(ip: "192.0.2.50"), of: sensor)
        journal.setStatus(status(ip: nil), of: sensor)
        guests(journal)
        let first = journal.exported(sensor)
        #expect(UUID(uuidString: first.id) != nil && first.id == first.id.lowercased() && first.ip == "192.0.2.50")
        #expect(journal.exported("another").id != first.id)
        journal.clear(sensor)
        #expect(journal.exported(sensor).id == first.id)
        await journal.flush()
        let again = TrapJournal(file: place)
        #expect(again.document == journal.document)
        #expect(again.exported(sensor).id == first.id && again.exported(sensor).ip == "192.0.2.50")
        again.remove(sensor)
        #expect(again.document.exports?[sensor] == nil)
        #expect(again.exported(sensor).id != first.id)
    }

    /// Written by 2.4.0, with the address only in the status.
    @Test func aJournalWithoutExportsIsRead() async throws {
        let place = FileManager.default.temporaryDirectory.appending(path: "trap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: place) }
        var old = TrapJournal.Document()
        old.statuses[sensor] = status(ip: "192.0.2.50")
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("exports"))
        try data.write(to: place)
        let journal = TrapJournal(file: place)
        #expect(journal.document == old)
        journal.setStatus(status(ip: nil), of: sensor)
        #expect(journal.exported(sensor).ip == "192.0.2.50")
        await journal.flush()
    }

    @Test func aSignInIsCutOutOfAnAddress() {
        let cases = [
            ("GET /", "GET /"),
            ("DESCRIBE rtsp://192.0.2.50:554/live", "DESCRIBE rtsp://192.0.2.50:554/live"),
            ("DESCRIBE rtsp://192.0.2.50/live@2x", "DESCRIBE rtsp://192.0.2.50/live@2x"),
            ("OPTIONS rtsp://guest@192.0.2.50:554/live", "OPTIONS rtsp://192.0.2.50:554/live"),
            ("DESCRIBE rtsp://guest:Attic-2019@192.0.2.50/live", "DESCRIBE rtsp://192.0.2.50/live"),
            ("OPTIONS rtsp://guest:a@b/c:d@192.0.2.50/", "OPTIONS rtsp://192.0.2.50/"),
            ("OPTIONS rtsp://guest:Attic", "OPTIONS rtsp://"),
            ("DESCRIBE /user=admin&password=Attic&channel=1", "DESCRIBE /user=admin&password=•••&channel=1"),
        ]
        for (request, left) in cases { #expect(TrapRequest.withoutSignIn(TrapRequest.hidingPassword(request)) == left) }
    }

    private static let expected = """
        {
          "from": "Test Phone",
          "entries": [{
            "id": "5e0f7a52-3c1b-4d8e-9a60-0c2d4e6f8a10",
            "kind": "trap",
            "savedAt": 1767000000000,
            "source": "Test source",
            "placeKey": "lan:ssid:HomeNet",
            "trap": {
              "version": 1,
              "mask": "camera",
              "name": "IPCamera-02",
              "ip": "192.0.2.50",
              "guests": [
                {
                  "ip": "192.0.2.24",
                  "matches": ["network"],
                  "visits": [
                    {"ip": "192.0.2.24", "port": 8080, "service": "http", "level": "login",
                     "firstSeen": 1766996000000, "lastSeen": 1766996040000, "heardAt": 1766996040000,
                     "knocks": 1, "logins": 3, "users": ["a-login-the-line-had-no-room-for", "guest", "admin"], "sentPassword": true,
                     "request": "GET /user=admin&password=•••", "client": "curl/8.7.1"}
                  ]
                },
                {
                  "ip": "192.0.2.25",
                  "visits": [
                    {"ip": "192.0.2.25", "port": 554, "service": "rtsp", "level": "login",
                     "firstSeen": 1766995000000, "lastSeen": 1766995000000, "heardAt": 1766995000000,
                     "knocks": 1, "logins": 1, "users": ["guest"], "sentPassword": true,
                     "request": "DESCRIBE rtsp://192.0.2.50/live", "client": "player •••"}
                  ]
                },
                {
                  "ip": "192.0.2.33",
                  "mac": "02:00:00:00:00:23",
                  "visits": [
                    {"ip": "192.0.2.33", "port": 80, "service": "http", "level": "talk",
                     "firstSeen": 1766994000000, "lastSeen": 1766994000000, "heardAt": 1766994000000,
                     "knocks": 1, "logins": 0, "sentPassword": false, "request": "GET /"},
                    {"ip": "192.0.2.23", "port": 554, "service": "rtsp", "level": "touch",
                     "firstSeen": 1766993000000, "lastSeen": 1766993000000, "heardAt": 1766993000000,
                     "knocks": 1, "logins": 0, "sentPassword": false}
                  ]
                },
                {
                  "ip": "192.0.2.22",
                  "visits": [
                    {"ip": "192.0.2.22", "port": 8080, "level": "touch", "heardAt": 1766992000000,
                     "knocks": 1, "logins": 0, "sentPassword": false}
                  ]
                },
                {
                  "ip": "192.0.2.21",
                  "mac": "02:00:00:00:00:21",
                  "name": "test-laptop",
                  "scan": {"tool": "Nmap"},
                  "matches": ["bait"],
                  "visits": [
                    {"ip": "192.0.2.21", "port": 23, "service": "telnet", "level": "login",
                     "firstSeen": 1766990010000, "lastSeen": 1766990070000, "heardAt": 1766990075000,
                     "knocks": 2, "logins": 3, "users": ["admin", "root"], "sentPassword": true},
                    {"ip": "192.0.2.21", "port": 8080, "service": "http", "level": "touch",
                     "firstSeen": 1766990004000, "lastSeen": 1766990004000, "heardAt": 1766990075000,
                     "knocks": 1, "logins": 0, "sentPassword": false},
                    {"ip": "192.0.2.21", "port": 554, "service": "rtsp", "level": "touch",
                     "firstSeen": 1766990002000, "lastSeen": 1766990002000, "heardAt": 1766990075000,
                     "knocks": 1, "logins": 0, "sentPassword": false},
                    {"ip": "192.0.2.21", "port": 80, "service": "http", "level": "talk",
                     "firstSeen": 1766990000000, "lastSeen": 1766990000000, "heardAt": 1766990075000,
                     "knocks": 1, "logins": 0, "sentPassword": false,
                     "request": "GET /nice%20ports%2C/Tri%6Eity.txt%2ebak", "client": "Mozilla/5.0 (compatible; Nmap Scripting Engine;"}
                  ]
                }
              ]
            }
          }]
        }
        """
}
