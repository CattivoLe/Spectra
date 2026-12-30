import Foundation
import Network
import Testing
@testable import Spectra

/// Mirrors TrapTest.kt. The messages are those of the firmware's own tests.
struct TrapTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func data(_ hex: String) -> Data {
        let digits = Array(hex.filter { !$0.isWhitespace })
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0..<$0 + 2]), radix: 16)! })
    }

    private let login = """
        29 04030201 05 3C000000 0A000000 C0A80132 3C22FB112233 901F 03 03 01 0200 0100
        05 61646D696E 05 474554202F 06 6375726C2F38 0E 61646D696E 09 7365637265742D31
        """

    private func guest(
        seq: UInt32 = 1, revision: UInt8 = 1, ip: UInt8 = 50, port: UInt16 = 22, level: UInt8 = 0, knocks: UInt8 = 1, logins: UInt8 = 0,
        age: UInt8 = 0, mac: String = "3C22FB112233", tries: String = ""
    ) -> TrapGuest {
        var bytes = Data([0x29, UInt8(seq), 0, 0, 0, revision, age, 0, 0, 0, age, 0, 0, 0, 192, 168, 1, ip])
        bytes += data(mac)
        bytes += [UInt8(port & 0xFF), UInt8(port >> 8), 0, level, 0, knocks, 0, logins, 0, 0, 0, 0, UInt8(tries.utf8.count)] + Array(tries.utf8)
        return TrapGuest(bytes)!
    }

    // MARK: Messages

    @Test func aGuestIsRead() throws {
        let guest = try #require(TrapGuest(data(login)))
        #expect(guest.seq == 0x0102_0304)
        #expect(guest.revision == 5)
        #expect(guest.firstAge == 60)
        #expect(guest.lastAge == 10)
        #expect(guest.ip == "192.168.1.50")
        #expect(guest.mac == "3C:22:FB:11:22:33")
        #expect(guest.port == 8080)
        #expect(TrapService(rawValue: guest.service) == .http)
        #expect(guest.level == .login)
        #expect(guest.sentPassword)
        #expect(guest.knocks == 2)
        #expect(guest.logins == 1)
        #expect(guest.users == "admin")
        #expect(guest.request == "GET /")
        #expect(guest.client == "curl/8")
        #expect(guest.tries == [TrapTry(user: "admin", password: "secret-1")])
        #expect(TrapProtocol.ack(guest) == data("13 04030201 05"))
    }

    @Test func aGuestMayLackTheTimeAndTheAddress() throws {
        let guest = try #require(TrapGuest(data("29 01000000 01 FFFFFFFF FFFFFFFF 0A000005 000000000000 1600 00 00 00 0100 0000 00 00 00 00")))
        #expect(guest.firstAge == nil)
        #expect(guest.lastAge == nil)
        #expect(guest.mac == nil)
        #expect(guest.level == .touch)
    }

    @Test func aBrokenGuestIsNone() {
        let whole = data(login)
        for length in 0..<whole.count { #expect(TrapGuest(whole.prefix(length)) == nil) }
        #expect(TrapGuest(data("2A") + whole.dropFirst()) == nil)
    }

    @Test func theStateIsRead() throws {
        let whole = data("2A 01 01 02 C0A80132 0F00 0200 03 43616D 04 686F6D65")
        let status = try #require(TrapStatus(whole))
        #expect(status == TrapStatus(isTrap: true, mask: .camera, state: .onGuard, ip: "192.168.1.50", ports: [23, 80, 554, 8080], dropped: 2, name: "Cam", ssid: "home"))
        for length in 0..<whole.count { #expect(TrapStatus(whole.prefix(length)) == nil) }
    }

    @Test func settingsAreWritten() {
        #expect(TrapSetup(mask: .camera, name: " Cam ", ssid: "home", password: "secret").command
            == data("12 01 01 03 43616D 04 686F6D65 06 736563726574"))
        // The network stays: no password goes out without a name.
        #expect(TrapSetup(mask: .linux, name: "", ssid: "", password: "secret").command == data("12 01 02 00 00 00"))
        #expect(SensorProtocol.backToScanning == data("12 00"))
        #expect(TrapProtocol.clock(Date(timeIntervalSince1970: 0x0102_0304)) == data("14 04030201"))
    }

    @Test func settingsThatDoNotFitAreRefused() {
        #expect(TrapSetup(mask: .storage, name: "", ssid: String(repeating: "я", count: 17), password: "").command == nil)
        #expect(TrapSetup(mask: .storage, name: "", ssid: "home", password: String(repeating: "x", count: 65)).command == nil)
        // A long name is cut between letters: 24 bytes are 12 Cyrillic ones.
        #expect(TrapSetup.fitted(String(repeating: "я", count: 20)) == String(repeating: "я", count: 12))
        #expect(TrapSetup.fitted("x" + String(repeating: "я", count: 20)) == "x" + String(repeating: "я", count: 11))
    }

    // MARK: Journal

    @Test func aGuestOfferedAgainIsNoNews() {
        let journal = TrapJournal(file: nil)
        #expect(journal.receive(guest(), from: "a", at: now) != nil)
        #expect(journal.receive(guest(), from: "a", at: now) == nil)
        #expect(journal.receive(guest(), from: "b", at: now) != nil)
        #expect(journal.document.visits.count == 2)
    }

    @Test func aNewerRevisionReplacesTheVisit() {
        let journal = TrapJournal(file: nil)
        journal.receive(guest(), from: "a", at: now)
        let more = journal.receive(guest(revision: 2, level: 3, knocks: 2, logins: 1), from: "a", at: now.addingTimeInterval(20))
        #expect(more?.level == .login)
        #expect(journal.document.visits.count == 1)
        #expect(journal.document.visits[0].knocks == 2)
        #expect(journal.document.visits[0].first == now)
        #expect(journal.document.visits[0].heard == now)
        // Only words were learned: kept, not told.
        #expect(journal.receive(guest(revision: 3, level: 3, knocks: 2, logins: 1), from: "a", at: now) == nil)
        #expect(journal.document.visits[0].revision == 3)
    }

    @Test func passwordsAreGatheredAndNotToldTwice() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "trap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let journal = TrapJournal(file: file)
        journal.receive(guest(level: 3, logins: 2, tries: "root\tsecret-1\n\tpa ss:я"), from: "a", at: now)
        // The rest of them comes under a newer revision, and is no news by itself.
        #expect(journal.receive(guest(revision: 2, level: 3, logins: 2, tries: "root\tsecret-1\nroot\tsecret-2"), from: "a", at: now) == nil)
        // The same message over a wider link holds more.
        #expect(journal.receive(guest(revision: 2, level: 3, logins: 2, tries: "root\tsecret-3"), from: "a", at: now) == nil)
        // Once confirmed they come no more, and what is known stays.
        journal.receive(guest(revision: 3, level: 3, logins: 2), from: "a", at: now)
        let all = [TrapTry(user: "root", password: "secret-1"), TrapTry(user: "", password: "pa ss:я"), TrapTry(user: "root", password: "secret-2"), TrapTry(user: "root", password: "secret-3")]
        #expect(journal.visitors(of: "a").first?.tries == all)
        await journal.flush()
        #expect(TrapJournal(file: file).document == journal.document)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        journal.clear("a")
        await journal.flush()
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("secret"))
    }

    @Test func anErasedSensorCountsAnew() {
        let journal = TrapJournal(file: nil)
        journal.receive(guest(ip: 50), from: "a", at: now)
        #expect(journal.receive(guest(ip: 51), from: "a", at: now) != nil)
        #expect(journal.document.visits.map(\.ip) == ["192.168.1.51"])
    }

    @Test func clearedGuestsDoNotComeBack() {
        let journal = TrapJournal(file: nil)
        journal.receive(guest(seq: 1), from: "a", at: now)
        journal.receive(guest(seq: 2, port: 80), from: "a", at: now)
        journal.receive(guest(seq: 1), from: "b", at: now)
        journal.clear("a")
        #expect(journal.document.visits.map(\.sensor) == ["b"])
        #expect(journal.receive(guest(seq: 1), from: "a", at: now) == nil)
        #expect(journal.visitors(of: "a").isEmpty)
        // It has knocked again since.
        #expect(journal.receive(guest(seq: 1, revision: 2, knocks: 2), from: "a", at: now) != nil)
    }

    @Test func visitsAreGroupedByDevice() {
        let journal = TrapJournal(file: nil)
        journal.receive(guest(seq: 1, ip: 50, port: 80, age: 90), from: "a", at: now)
        journal.receive(guest(seq: 2, ip: 51, port: 23, level: 2, age: 30), from: "a", at: now)
        journal.receive(guest(seq: 3, ip: 60, age: 60, mac: "000000000000"), from: "a", at: now)
        let visitors = journal.visitors(of: "a")
        #expect(visitors.map(\.id) == ["3C:22:FB:11:22:33", "192.168.1.60"])
        #expect(visitors[0].ip == "192.168.1.51")
        #expect(visitors[0].ports == [23, 80])
        #expect(visitors[0].level == .scan)
    }

    @Test func theJournalIsBounded() {
        let journal = TrapJournal(file: nil)
        for index in 0..<(TrapJournal.limit + 5) {
            journal.receive(guest(seq: UInt32(index % 250), ip: 50, port: UInt16(index / 250 + 1)), from: "s\(index / 250)", at: now.addingTimeInterval(Double(index)))
        }
        #expect(journal.document.visits.count == TrapJournal.limit)
        // The oldest went.
        #expect(!journal.document.visits.contains { $0.when < now.addingTimeInterval(5) })
    }

    @Test func theJournalIsKept() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "trap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let journal = TrapJournal(file: file)
        journal.receive(guest(), from: "a", isOwn: true, at: now)
        journal.mute("3C:22:FB:11:22:33", true)
        journal.setStatus(TrapStatus(data("2A 01 01 02 C0A80132 0F00 0200 03 43616D 04 686F6D65"))!, of: "a")
        await journal.flush()
        let read = TrapJournal(file: file)
        #expect(read.document == journal.document)
        #expect(read.isMuted("3C:22:FB:11:22:33"))
        #expect(read.visitors(of: "a").first?.isOwn == true)
        read.remove("a")
        #expect(read.document.visits.isEmpty && read.status(of: "a") == nil)
    }

    // MARK: Alerts

    @Test func aScanIsOneNotice() {
        var planner = TrapAlertPlanner()
        let first = planner.note("g", level: .touch, port: 22, at: now)
        #expect(first.due == now.addingTimeInterval(2))
        let second = planner.note("g", level: .touch, port: 80, at: now.addingTimeInterval(1))
        #expect(second.due == first.due)
        #expect(second.news.ports == [22, 80])
    }

    @Test func theSameDeedsWaitAMinuteAndWorseOnesDoNot() {
        var planner = TrapAlertPlanner()
        _ = planner.note("g", level: .talk, port: 22, at: now)
        let same = planner.note("g", level: .talk, port: 80, at: now.addingTimeInterval(10))
        #expect(same.due == now.addingTimeInterval(62))
        // Told already, so not told again.
        #expect(same.news.ports == [80])
        let worse = planner.note("g", level: .login, port: 21, users: ["admin"], at: now.addingTimeInterval(20))
        #expect(worse.due == now.addingTimeInterval(22))
        #expect(worse.news == .init(level: .login, ports: [21, 80], users: ["admin"]))
        // Not as bad as before, but the pause is over.
        let later = planner.note("g", level: .touch, port: 22, at: now.addingTimeInterval(200))
        #expect(later.due == now.addingTimeInterval(202))
        #expect(later.news == .init(level: .touch, ports: [22]))
    }

    @Test func aPasswordOfOnesOwnDoesNotWait() {
        var planner = TrapAlertPlanner()
        let home = TrapFind.network("home"), bait = TrapFind.bait(id: "1", place: "Laptop")
        _ = planner.note("g", level: .login, port: 23, at: now)
        let found = planner.note("g", level: .login, port: 23, finds: [home], at: now.addingTimeInterval(10))
        #expect(found.due == now.addingTimeInterval(12))
        #expect(found.news.finds == [home])
        // The same one again waits, another does not.
        #expect(planner.note("g", level: .login, port: 23, finds: [home], at: now.addingTimeInterval(20)).due == now.addingTimeInterval(72))
        #expect(planner.note("g", level: .login, port: 23, finds: [bait], at: now.addingTimeInterval(30)).due == now.addingTimeInterval(32))
        #expect(TrapTexts.sorted([home, bait]).first == bait)
    }

    // MARK: Passwords of one's own

    @Test func passwordsAreCompared() {
        let bait = TrapBait(id: "1", place: "Laptop", user: "admin", password: "Bait-1", created: now)
        let secrets = TrapSecrets(baits: [bait], networks: [SavedWiFiNetwork(ssid: "open", password: ""), SavedWiFiNetwork(ssid: "home", password: "secret-1")])
        #expect(secrets.find("secret-1") == .network("home"))
        #expect(secrets.find("Secret-1") == nil)
        #expect(secrets.find("") == nil)
        let tries = ["x", "Bait-1", "secret-1", "Bait-1"].map { TrapTry(user: "root", password: $0) }
        #expect(secrets.finds(in: tries) == [.bait(id: "1", place: "Laptop"), .network("home")])
    }

    @Test func aBaitIsMadeKeptAndTaken() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "trap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let journal = TrapJournal(file: file)
        let bait = journal.addBait("Laptop", at: now), other = journal.addBait("Cloud", at: now)
        #expect(bait.password != other.password)
        // The sensor keeps 64 bytes of a password, printable ones, and the web page's form changes nothing in these.
        #expect(bait.password.wholeMatch(of: /[A-Za-z]+-\d{4}-[A-Za-z]+-\d{2}/) != nil && bait.password.utf8.count <= 64)
        journal.takeBait(bait.id, at: now)
        journal.takeBait(bait.id, at: now.addingTimeInterval(60))
        journal.remove("a")
        await journal.flush()
        let read = TrapJournal(file: file)
        #expect(read.baits.map(\.place) == ["Cloud", "Laptop"])
        #expect(read.baits.map(\.taken) == [nil, now])
        read.removeBait(other.id)
        #expect(read.baits.map(\.id) == [bait.id])
        let status = TrapStatus(isTrap: true, mask: .camera, state: .onGuard, ip: "192.168.1.77", ports: [80], dropped: 0, name: "Cam", ssid: "home")
        #expect(bait.file(for: status) == TrapBaitFile(name: "camera.txt", text: "Cam\nhttp://192.168.1.77\nlogin: admin\npassword: \(bait.password)\n"))
    }

    @Test func onlyNewAttemptsAreCompared() {
        let journal = TrapJournal(file: nil)
        let first = guest(level: 3, logins: 1, tries: "root\ta")
        #expect(journal.fresh(first, from: "a").count == 1)
        journal.receive(first, from: "a", at: now)
        #expect(journal.fresh(first, from: "a").isEmpty)
        #expect(journal.fresh(guest(revision: 2, level: 3, logins: 2, tries: "root\ta\nroot\tb"), from: "a") == [TrapTry(user: "root", password: "b")])
        journal.clear("a")
        #expect(journal.fresh(first, from: "a").isEmpty)
    }

    // MARK: Check

    @Test func theCheckKnocksAtTheWebPage() async throws {
        #expect(TrapCheck.port(of: TrapStatus(isTrap: true, mask: .camera, state: .onGuard, ip: nil, ports: [23, 8080], dropped: 0, name: "", ssid: "")) == 8080)
        // The sensor keeps 48 letters of a request.
        #expect("GET \(TrapCheck.newPath())".utf8.count <= 48)
        let listener = try NWListener(using: .tcp, on: .any)
        let (requests, box) = AsyncStream<String>.makeStream()
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, _ in
                box.yield(String(decoding: data ?? Data(), as: UTF8.self))
                connection.send(content: Data("HTTP/1.1 200 OK\r\n\r\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let (ready, isReady) = AsyncStream<Void>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0 { isReady.yield() } }
        listener.start(queue: .global())
        for await _ in ready { break }
        let port = try #require(listener.port?.rawValue)
        #expect(await TrapKnock.knock("127.0.0.1", port: port, path: "/spectra-check-1"))
        for await request in requests {
            #expect(request.hasPrefix("GET /spectra-check-1 HTTP/1.1\r\n"))
            break
        }
        listener.cancel()
        // Nobody listens on the discard port.
        #expect(await TrapKnock.knock("127.0.0.1", port: 9, path: "/", limit: .seconds(1)) == false)
    }

    // MARK: Passwords in an address

    @Test func aPasswordInAnAddressIsNotShown() {
        let cases = [
            ("GET /", "GET /"),
            ("OPTIONS *", "OPTIONS *"),
            ("DESCRIBE rtsp://192.0.2.50:554/live", "DESCRIBE rtsp://192.0.2.50:554/live"),
            ("OPTIONS rtsp://192.0.2.50:554", "OPTIONS rtsp://192.0.2.50:554"),
            ("OPTIONS rtsp://guest@192.0.2.50:554/live", "OPTIONS rtsp://guest@192.0.2.50:554/live"),
            ("DESCRIBE rtsp://guest:Attic-2019@192.0.2.50/live", "DESCRIBE rtsp://guest:•••@192.0.2.50/live"),
            ("OPTIONS rtsp://guest:a@b/c:d@192.0.2.50/", "OPTIONS rtsp://guest:•••@192.0.2.50/"),
            ("DESCRIBE rtsp://guest:12345678901234567890123456", "DESCRIBE rtsp://guest:•••"),
            ("DESCRIBE rtsp://a-guest-with-a-very-long-na:1234", "DESCRIBE rtsp://a-guest-with-a-very-long-na:•••"),
            ("OPTIONS rtsp://guest:Attic", "OPTIONS rtsp://guest:•••"),
            ("DESCRIBE /user=admin&password=Attic&channel=1", "DESCRIBE /user=admin&password=•••&channel=1"),
            ("GET /login;PWD=Attic-2019/x", "GET /login;PWD=•••/x"),
            ("GET /user=admin&password=&channel=1", "GET /user=admin&password=&channel=1"),
        ]
        for (request, shown) in cases { #expect(TrapRequest.hidingPassword(request) == shown) }
    }

    // MARK: Scanners

    private func visit(_ port: UInt16, at seconds: TimeInterval? = 0, level: TrapLevel = .touch, request: String = "", client: String = "") -> TrapVisit {
        var visit = TrapVisit(guest(seq: UInt32(port % 251), port: port), from: "a", at: now, isOwn: false)
        visit.first = seconds.map { now.addingTimeInterval($0) }
        visit.level = level
        visit.request = request
        visit.client = client
        return visit
    }

    @Test func aScannerIsKnownByItsTraces() {
        #expect(TrapScan([visit(80, client: "Mozilla/5.0 (compatible; Nmap Scripting Engine;")])?.tool == "Nmap")
        #expect(TrapScan([visit(22, client: "SSH-2.0-Nmap-SSH2-Hostkey")])?.tool == "Nmap")
        #expect(TrapScan([visit(80, request: "GET /nice%20ports%2C/Tri%6Eity.txt%2ebak")])?.tool == "Nmap")
        #expect(TrapScan([visit(80, client: "masscan/1.3 (https://github.com/robertdavidgr")])?.tool == "masscan")
        #expect(TrapScan([visit(80, client: "Mozilla/5.0 zgrab/0.x")])?.tool == "ZGrab")
        #expect(TrapScan([visit(80, request: "GET /", client: "curl/8.7.1")]) == nil)
        #expect(TrapScan([]) == nil)
    }

    @Test func severalPortsWithinSecondsAreAScan() {
        #expect(TrapScan([visit(22), visit(80, at: 4), visit(445, at: 10)]) != nil)
        #expect(TrapScan([visit(22), visit(80, at: 4), visit(445, at: 11)]) == nil)
        #expect(TrapScan([visit(22), visit(80, at: 4), visit(80, at: 5)]) == nil)
        // An hour later, after somebody else's knock.
        #expect(TrapScan([visit(21, at: -3600), visit(22), visit(80, at: 4), visit(445, at: 9)])?.tool == nil)
        // Without times nothing is known; the sensor's own word is enough.
        #expect(TrapScan([visit(22, at: nil), visit(80, at: nil), visit(445, at: nil)]) == nil)
        #expect(TrapScan([visit(22, at: nil, level: .scan)]) != nil)
        // It signs in later: a scan still.
        #expect(TrapScan([visit(22, level: .login), visit(80, level: .login), visit(445, level: .login)]) != nil)
    }

    @Test func thisAppIsAScannerOnlyWhenItScans() {
        #expect(TrapScan([visit(80, client: "Spectra")]) == nil)
        #expect(TrapScan([visit(80, level: .scan, client: "Spectra")])?.tool == "Spectra")
    }

    // MARK: Names

    private let mac = "3C:22:FB:11:22:33"

    @Test func aGuestIsNamedAfterAnEarlierScan() {
        let names = TrapNames(hosts: [
            ["mac:3C:22:FB:11:22:33", "name:office-pc", "ip:192.168.1.7"], ["name:printer", "ip:192.168.1.50"],
            ["name:tv", "ip:192.168.1.60"], ["name:tablet", "ip:192.168.1.60"], ["ip:192.168.1.61"], ["mac:00:11:22:33:44:55", "name:nas", "ip:192.168.1.62"],
        ])
        // The hardware address is surer than the one on the network.
        #expect(names.host(ip: "192.168.1.50", mac: mac) == "office-pc")
        #expect(names.host(ip: "192.168.1.50", mac: nil) == "printer")
        #expect(names.host(ip: "192.168.1.50", mac: "AA:BB:CC:00:00:01") == "printer")
        // Two devices had it, one has no name, one is another device.
        #expect(names.host(ip: "192.168.1.60", mac: nil) == nil)
        #expect(names.host(ip: "192.168.1.61", mac: nil) == nil)
        #expect(names.host(ip: "192.168.1.62", mac: "AA:BB:CC:00:00:01") == nil)
        #expect(names.host(ip: "192.168.1.62", mac: nil) == "nas")
    }

    @Test func thePersonsLabelIsFound() {
        let names = TrapNames(
            labels: [
                "mac:3C:22:FB:11:22:33": DeviceLabel(name: "My laptop"), "name:printer": DeviceLabel(name: "Printer in the hall"),
                "name:office-pc": DeviceLabel(name: "Work", prints: ["mac:00:11:22:33:44:55", "name:office-pc"]), "name:tv": DeviceLabel(trust: .trusted),
            ],
            hosts: [["name:printer", "ip:192.168.1.50"], ["name:tv", "ip:192.168.1.60"]]
        )
        #expect(names.label(ip: "192.168.1.9", mac: mac, kept: nil) == "My laptop")
        #expect(names.label(ip: "192.168.1.50", mac: nil, kept: nil) == "Printer in the hall")
        #expect(names.label(ip: "192.168.1.9", mac: nil, kept: "Printer.local") == "Printer in the hall")
        // The same name on another card is another device.
        #expect(names.label(ip: "192.168.1.9", mac: "AA:BB:CC:00:00:01", kept: "Office-PC") == nil)
        #expect(names.label(ip: "192.168.1.9", mac: nil, kept: "Office-PC") == "Work")
        #expect(names.label(ip: "192.168.1.60", mac: nil, kept: nil) == nil)
    }

    @Test func namesAreKeptAsLongAsTheirGuests() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "trap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let journal = TrapJournal(file: file)
        journal.setName("Nobody", of: mac)
        #expect(journal.name(of: mac) == nil)
        journal.receive(guest(), from: "a", at: now)
        journal.receive(guest(), from: "b", at: now)
        journal.setName("Office-PC", of: mac)
        await journal.flush()
        #expect(TrapJournal(file: file).name(of: mac) == "Office-PC")
        journal.clear("a")
        #expect(journal.name(of: mac) == "Office-PC")
        journal.remove("b")
        #expect(journal.name(of: mac) == nil)
    }

    @Test func aNoticeNamesTheGuest() async throws {
        let traps = try standingGuard()
        var shown: [(name: String?, scan: TrapScan?)] = [], asked: [Bool] = []
        traps.known = { TrapNames() }
        traps.showNotice = { shown.append(($3, $4)) }
        traps.ask = { _, directly in asked.append(directly); return directly ? nil : "Office-PC" }
        traps.receive(message(1, request: "GET /nice%20ports"), from: "a")
        #expect(shown.count == 1 && shown[0].name == nil && shown[0].scan?.tool == "Nmap")
        // The router tells the name before the notice is due: it is put in place of the first one.
        for _ in 0..<200 where shown.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(shown.count == 2 && shown[1].name == "Office-PC")
        #expect(traps.journal.name(of: mac) == "Office-PC")
        traps.receive(message(2, request: "GET /"), from: "a")
        #expect(shown.last?.name == "Office-PC")
        // The guest itself was never asked.
        #expect(asked == [false])
    }

    @Test func aSilentGuestStaysWithoutAName() async throws {
        let traps = try standingGuard()
        traps.known = { TrapNames() }
        traps.showNotice = { _, _, _, _, _ in }
        traps.ask = { _, _ in nil }
        traps.receive(message(1), from: "a")
        let guest = try #require(traps.journal.visitors(of: "a").first)
        await traps.askName(of: guest)
        #expect(traps.asking[guest.id] == false)
        traps.forgetAsking(guest.id)
        #expect(traps.asking.isEmpty)
        traps.ask = { _, _ in "Office-PC" }
        await traps.askName(of: guest)
        #expect(traps.asking.isEmpty && traps.journal.name(of: mac) == "Office-PC")
    }

    /// A guard without Bluetooth: messages are handed to it.
    private func standingGuard() throws -> TrapGuard {
        let name = "trap-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let traps = TrapGuard(roster: SensorRoster(defaults: defaults), journal: TrapJournal(file: nil))
        traps.savedNetworks = { [SavedWiFiNetwork(ssid: "home", password: "secret-1")] }
        traps.receive(data("2A 01 01 02 C0A8014D 0F00 0000 03 43616D 04 686F6D65"), from: "a")
        return traps
    }

    private func message(_ seq: UInt8, request: String = "", tries: String = "") -> Data {
        Data([0x29, seq, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 203, 0, 113, 9]) + data("3C22FB112233")
            + [80, 0, 3, tries.isEmpty ? 1 : 3, tries.isEmpty ? 0 : 1, 1, 0, tries.isEmpty ? 0 : 1, 0, 0, UInt8(request.utf8.count)] + Array(request.utf8) + [0, UInt8(tries.utf8.count)] + Array(tries.utf8)
    }

    @Test func theCheckPassesOnceTheSensorTells() async throws {
        let traps = try standingGuard()
        var asked: [String] = []
        traps.showCheck = { id, _ in asked.append(id); return true }
        traps.knock = { ip, port, path in
            #expect(ip == "192.168.1.77" && port == 80)
            // Somebody else's knock at the same time is not it.
            traps.receive(self.message(1, request: "GET /"), from: "a")
            #expect(traps.checks["a"] == .knocking)
            traps.receive(self.message(2, request: "GET \(path)"), from: "a")
            return true
        }
        await traps.check("a")
        while traps.checks["a"]?.isRunning == true { await Task.yield() }
        #expect(traps.checks["a"] == .passed(notices: true))
        #expect(asked == ["a"])
        // The phone is recognized by its request, whatever its address.
        #expect(traps.journal.document.visits.map(\.isOwn) == [true, nil])
        traps.forgetCheck("a")
        #expect(traps.checks.isEmpty)
    }

    @Test func theCheckTellsWhatFailed() async throws {
        let traps = try standingGuard()
        traps.knock = { _, _, _ in false }
        await traps.check("a")
        #expect(traps.checks["a"] == .noAnswer)
        traps.knock = { _, _, _ in true }
        await traps.check("a", patience: .milliseconds(10))
        #expect(traps.checks["a"] == .notTold)
    }

    @Test func aTriedBaitIsTaken() throws {
        let traps = try standingGuard()
        let bait = traps.journal.addBait("Laptop", at: now)
        traps.receive(message(1, tries: "admin\tother"), from: "a")
        #expect(traps.journal.baits[0].taken == nil)
        traps.receive(message(2, tries: "admin\t\(bait.password)\nadmin\tsecret-1"), from: "a")
        #expect(traps.journal.baits[0].taken != nil)
        #expect(traps.secrets().finds(in: traps.journal.visitors(of: "a")[0].tries) == [.bait(id: bait.id, place: "Laptop"), .network("home")])
    }

    @Test func guestsDoNotHoldEachOther() {
        var planner = TrapAlertPlanner()
        _ = planner.note("g", level: .login, port: 22, at: now)
        #expect(planner.note("h", level: .touch, port: 22, at: now.addingTimeInterval(10)).due == now.addingTimeInterval(12))
    }

    // MARK: ntfy

    private let ntfyState = "2E 05 04 AD01 3D000000 03 08 687474703A2F2F61 02 7431"

    @Test func theStateOfNtfyIsRead() throws {
        let whole = data(ntfyState)
        let state = try #require(TrapNtfy(whole, at: now))
        #expect(state == TrapNtfy(isOn: true, hasToken: true, result: .refused(http: 429), lastSent: now.addingTimeInterval(-61), waiting: 3, server: "http://a", topic: "t1"))
        for length in 0..<whole.count { #expect(TrapNtfy(whole.prefix(length)) == nil) }
        #expect(TrapNtfy(data("2E 00 00 0000 FFFFFFFF 00 00 00"), at: now) == TrapNtfy())
    }

    @Test func theSettingsOfNtfyAreWritten() throws {
        var setup = TrapNtfy.Setup(TrapNtfy(isOn: true, isAlways: true, hasToken: true, server: "http://a", topic: "t1"))
        // The sensor keeps its token.
        #expect(setup.command == data("19 07 08 687474703A2F2F61 02 7431 00"))
        setup.token = "tk"
        #expect(setup.command == data("19 03 08 687474703A2F2F61 02 7431 02 746B"))
        setup.token = String(repeating: "a", count: 65)
        #expect(setup.command == nil)
        let fresh = TrapNtfy.Setup(TrapNtfy())
        #expect(fresh.server == "https://ntfy.sh")
        #expect(fresh.topic.count == 32 && fresh.topic != TrapNtfy.Setup(TrapNtfy()).topic)
        #expect(fresh.topic.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
    }

    @Test func anAddressOfAServerIsTidied() {
        #expect(TrapNtfy.server(" ntfy.example.com/ ") == "https://ntfy.example.com")
        #expect(TrapNtfy.server("http://192.168.1.5:8080") == "http://192.168.1.5:8080")
        for wrong in ["", "https://", "ftp://a", "https://a?b", "https://u:p@a", "https://a b", "https://" + String(repeating: "a", count: 60)] {
            #expect(TrapNtfy.server(wrong) == nil, "\(wrong)")
        }
    }

    @Test func wordsAndQuietDevicesAreWritten() {
        #expect(TrapNtfy.words(["a", "я"]) == data("1A 01 61 02 D18F"))
        #expect(TrapNtfy.words([String(repeating: "я", count: 60)]).count == 82)
        #expect(TrapNtfy.quiet(["3C:22:FB:11:22:33", "10.0.0.9", "?"]) == data("1B 02 00 0A000009 0000 01 3C22FB112233"))
        #expect(TrapNtfy.quiet(Set((0..<40).map { "10.0.0.\($0)" })).count == 2 + 32 * 7)
        // In any language they fit: the sensor takes 80 bytes of each.
        for catalog in ["en", "ru"] {
            let bundle = Bundle.main.path(forResource: catalog, ofType: "lproj").flatMap(Bundle.init(path:))
            for key in ["Knocked at a port", "Talked to a service", "Scans the ports", "Tries to sign in", "Test: notices get here", "This was a while ago"] {
                #expect((bundle?.localizedString(forKey: key, value: nil, table: nil) ?? key).utf8.count <= 80)
            }
        }
    }

    @Test func theSensorIsToldWordsAndQuietDevicesOncePerLink() throws {
        let traps = try standingGuard()
        var written: [UInt8] = []
        traps.onWrite = { data, _ in written.append(data[data.startIndex]) }
        traps.receive(data("2E 00 00 0000 FFFFFFFF 00 00 00"), from: "a")
        #expect(written.isEmpty)
        var setup = TrapNtfy.Setup(try #require(traps.ntfy["a"]))
        setup.isOn = true
        traps.setNtfy("a", setup)
        #expect(traps.ntfy["a"]?.isOn == true)
        traps.receive(data(ntfyState), from: "a")
        traps.receive(data(ntfyState), from: "a")
        #expect(written == [0x19, 0x1A, 0x1B])
        traps.mute("10.0.0.9", true)
        #expect(traps.journal.isMuted("10.0.0.9"))
        #expect(written == [0x19, 0x1A, 0x1B, 0x1B])
    }

    @Test func namesTriedAreSplit() {
        #expect(TrapTexts.names(in: "admin, root,,  pi") == ["admin", "root", "pi"])
        #expect(TrapTexts.names(in: "").isEmpty)
    }
}
