import Foundation
import Testing
@testable import Spectra

struct CheckupStoreTests {
    private typealias Sample = CheckupSample

    private let folder: URL
    private var file: URL { folder.appending(path: "spectra-checkups.json") }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "checkups-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func write(_ text: String) throws { try Data(text.utf8).write(to: file) }
    private func object() throws -> NSDictionary {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary)
    }
    private var backups: [String] {
        get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".bak") } }
    }
    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    // MARK: The example both platforms share

    @Test func sharedExampleReadsAsExpected() throws {
        try write(Self.example)
        let store = CheckupStore(file: file)
        #expect(store.checkups.map(\.knownPlace) == [.own, .foreign, .own, .none])
        #expect(store.checkups.map(CheckupRules.verdict) == [.act, .act, .act, .incomplete])
        #expect(store.checkups.map(\.checkedCount) == [6, 5, 7, 2])
        let fixes = store.checkups.map { CheckupRules.visible($0).count { $0.knownWeight != .tip } }
        #expect(fixes == [3, 2, 2, 0])
        #expect(store.networks.count == 2)
        #expect(store.networks[0].devices.count == 5)
        #expect(store.hidden.map(\.rule) == ["internetOpen", "trackerNearby"])
        #expect(store.hidden[1].network == nil)
        #expect(store.checklist["router.password"]?.known == .done)
        #expect(store.checklist["ios.stolenDevice"]?.known == .skip)
        let data = store.checkups[0].actions.first { $0.knownRule == .dataServices }
        #expect(data?.subjects.map(\.ports) == [[445], [1883]])
        #expect(data?.subjects[1].name == nil)
        #expect(data?.subjects[1].kind == nil)

        let result = try #require(store.comparison(of: store.checkups[0]))
        #expect(result.fixed.map(\.rule) == [.telnet])
        #expect(result.new.map(\.rule) == [.internetDanger, .newDevice])
        #expect(result.gone == [])
        #expect(result.since == 1_795_201_580_000)
    }

    @Test func sharedExampleIsWrittenBackTheSame() async throws {
        try write(Self.example)
        let before = try object()
        let store = CheckupStore(file: file)
        // Any change writes the file; this one leaves it as it was.
        store.mark("router.password", .done, at: Date(milliseconds: 1_795_202_000_000))
        await store.flush()
        #expect(try object() == before)
        #expect(try backups == [])
    }

    // MARK: Reading

    @Test func brokenRecordIsSkipped() throws {
        try write("""
        {"format": "spectra-checkups", "version": 1,
         "checkups": [{"id": 5}, {"id": "A", "startedAt": 1, "finishedAt": 2, "rules": 1, "place": "none", "blocks": {}, "actions": []}],
         "networks": ["?", {"ssid": "Example Home", "own": true, "devices": []}],
         "hidden": [null, {"rule": "ftp", "weight": "soon", "prints": [], "at": 1}],
         "checklist": {"ios.findMy": 7, "router.password": {"state": "done", "at": 1}}}
        """)
        let store = CheckupStore(file: file)
        #expect(store.checkups.map(\.id) == ["A"])
        #expect(store.networks.map(\.ssid) == ["Example Home"])
        #expect(store.hidden.map(\.rule) == ["ftp"])
        #expect(Array(store.checklist.keys) == ["router.password"])
        #expect(try backups == [])
    }

    @Test func unknownCodesAreSkippedOnScreenAndKeptInTheFile() async throws {
        try write("""
        {"format": "spectra-checkups", "version": 1, "networks": [], "hidden": [],
         "checkups": [{"id": "A", "startedAt": 1, "finishedAt": 2, "rules": 9, "place": "hotel",
           "blocks": {"wifi": {"state": "done"}, "smell": {"state": "done"}, "dns": {"state": "unchecked", "reason": "mood"}},
           "actions": [{"rule": "alien", "weight": "now", "subjects": []}, {"rule": "ftp", "weight": "huge", "subjects": []}]}],
         "checklist": {"later.item": {"state": "maybe", "at": 1}}}
        """)
        let before = try object()
        let store = CheckupStore(file: file)
        let checkup = try #require(store.latest)
        #expect(CheckupRules.visible(checkup).isEmpty)
        #expect(checkup.checkedCount == 1)
        #expect(checkup.state(.dns)?.why == nil)
        #expect(CheckupRules.verdict(checkup) == .incomplete)
        store.mark("ios.findMy", .done)
        store.mark("ios.findMy", nil)
        await store.flush()
        #expect(try object() == before)
    }

    @Test(arguments: [#"{"format": "spectra-checkups", "version": 2, "checkups": []}"#, "not json", #"{"format": "other", "version": 1}"#,
                      #"{"format": "spectra-checkups", "version": 1, "checkups": {}}"#, #"{"format": "spectra-checkups", "version": 1, "networks": "none"}"#,
                      #"{"format": "spectra-checkups", "version": 1, "hidden": null}"#, #"{"format": "spectra-checkups", "version": 1, "checklist": []}"#])
    func newerOrUnreadableFileIsSetAside(text: String) async throws {
        try write(text)
        let store = CheckupStore(file: file)
        #expect(store.latest == nil)
        store.mark("ios.findMy", .done)
        await store.flush()
        let names = try backups
        #expect(names.count == 1)
        #expect(names.first?.hasPrefix("spectra-checkups.") == true)
        let backup = folder.appending(path: try #require(names.first))
        #expect(try String(contentsOf: backup, encoding: .utf8) == text)
        #expect(CheckupStore(file: file).checklist["ios.findMy"]?.known == .done)
    }

    /// Before the first unlock the file is there, but sealed. A folder in its place cannot be read either.
    @Test func sealedFileIsLeftAloneAndReadLater() async throws {
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let store = CheckupStore(file: file)
        store.mark("ios.findMy", .done)
        await store.flush()
        #expect(try backups == [])
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) && isFolder.boolValue)

        try FileManager.default.removeItem(at: file)
        try write(Self.example)
        store.loadIfNeeded()
        #expect(store.checkups == CheckupStore(file: file).checkups)
        #expect(!store.checkups.isEmpty)
        // Once read, it is not read again over what has changed since.
        store.deleteAll()
        store.loadIfNeeded()
        #expect(store.checkups.isEmpty)
    }

    private func seal() throws { try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false) }
    private func unseal(_ text: String) throws {
        try FileManager.default.removeItem(at: file)
        try write(text)
    }
    private var eraseMark: String { folder.appending(path: "spectra-checkups.erase").path }

    @Test func whatWasDoneWhileTheFileWasSealedIsLaidOverIt() async throws {
        try seal()
        let store = CheckupStore(file: file)
        store.answer(own: true, for: CheckupNetwork(ssid: "Example Office"))
        let facts = Sample.facts([Sample.host(trust: .unknown, risks: [.telnet: [23]])])
        let start = Date(milliseconds: 1_798_000_000_000)
        let made = store.record(facts, startedAt: start, finishedAt: start.addingTimeInterval(60))
        store.hide(try #require(made.actions.first { $0.knownRule == .telnet }))
        store.mark("ios.findMy", .done)
        store.mark("router.password", nil)
        await store.flush()

        try unseal(Self.example)
        let example = try JSONDecoder().decode(Example.self, from: Data(Self.example.utf8))
        store.loadIfNeeded()
        #expect(store.checkups.map(\.id) == [made.id] + example.checkups.map(\.id))
        #expect(store.networks.map(\.ssid).contains("Example Office"))
        #expect(store.networks.count == 3)
        #expect(store.hidden.map(\.rule) == ["internetOpen", "trackerNearby", "telnet"])
        #expect(Set(store.checklist.keys) == ["ios.stolenDevice", "ios.findMy"])
        // Judged by what the file knows: this network has been looked at before.
        let actions = store.checkups[0].actions
        #expect(actions.first { $0.knownRule == .telnet }?.isHidden == true)
        #expect(!actions.contains { $0.knownRule == .reviewDevices })

        await store.flush()
        let again = CheckupStore(file: file)
        #expect(again.checkups == store.checkups)
        #expect(again.networks == store.networks)
        #expect(again.hidden == store.hidden)
        #expect(again.checklist == store.checklist)
    }

    private struct Example: Decodable {
        struct Entry: Decodable { var id: String }
        var checkups: [Entry]
    }

    @Test(arguments: [false, true])
    func deletingAllReachesTheSealedFile(afterRestart: Bool) async throws {
        try seal()
        var store = CheckupStore(file: file)
        store.deleteAll()
        await store.flush()
        try unseal(Self.example)
        if afterRestart { store = CheckupStore(file: file) } else { store.loadIfNeeded() }
        #expect(store.latest == nil)
        #expect(store.networks == [])
        #expect(store.hidden.count == 2)
        #expect(store.checklist.count == 2)
        await store.flush()
        #expect(!FileManager.default.fileExists(atPath: eraseMark))

        // It is done once: what comes later stays.
        store.record(Sample.facts(), startedAt: date(100), finishedAt: date(160))
        await store.flush()
        let again = CheckupStore(file: file)
        #expect(again.checkups.count == 1)
        #expect(again.hidden.count == 2)
    }

    @Test func deletingAllLeavesNoCopyOfAFileThatMakesNoSense() async throws {
        try seal()
        let store = CheckupStore(file: file)
        store.deleteAll()
        await store.flush()
        try unseal("not json")
        #expect(CheckupStore(file: file).latest == nil)
        #expect(try backups == [])
        #expect(try !FileManager.default.contentsOfDirectory(atPath: folder.path).contains("spectra-checkups.json")
            || (try? String(contentsOf: file, encoding: .utf8)) != "not json")
    }

    /// Without room for the copy the file would be the only one there is.
    @Test func fileThatCouldNotBeSetAsideIsNotOverwritten() async throws {
        try write("not json")
        func allowChanges(_ allowed: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: allowed ? 0o755 : 0o555], ofItemAtPath: folder.path)
        }
        try allowChanges(false)
        let store = CheckupStore(file: file)
        try allowChanges(true)
        store.mark("ios.findMy", .done)
        await store.flush()
        #expect(try String(contentsOf: file, encoding: .utf8) == "not json")

        store.loadIfNeeded()
        await store.flush()
        #expect(try backups.count == 1)
        #expect(CheckupStore(file: file).checklist["ios.findMy"]?.known == .done)
    }

    // MARK: Recording

    @Test func recordSurvivesARestart() async throws {
        let store = CheckupStore(file: file)
        #expect(store.latest == nil)
        var facts = Sample.facts([Sample.host(trust: .unknown, risks: [.telnet: [23]])])
        facts.tags = [CheckupTag(kind: "tile", name: "Tile", level: .watch, separated: nil, minutes: 1)]
        store.answer(own: true, for: Sample.home)
        let checkup = store.record(facts, startedAt: date(100), finishedAt: date(160))
        store.hide(try #require(checkup.actions.first { $0.knownRule == .telnet }), at: date(170))
        store.mark("ios.updates", .skip, at: date(180))
        await store.flush()

        let again = CheckupStore(file: file)
        #expect(again.checkups == store.checkups)
        #expect(again.networks == store.networks)
        #expect(again.hidden == store.hidden)
        #expect(again.checklist == store.checklist)
        #expect(again.latest?.actions.first?.hidden == true)
    }

    @Test func secondCheckupTellsNewDevicesFromKnownOnes() {
        let store = CheckupStore(file: file)
        store.answer(own: true, for: CheckupNetwork(ssid: "Example Home"))
        let first = store.record(Sample.facts([Sample.host(20, trust: .unknown)]), startedAt: date(100), finishedAt: date(160))
        #expect(first.actions.compactMap(\.knownRule) == [.routerUpnp, .reviewDevices])
        #expect(store.networks.count == 1)
        #expect(store.networks[0].network == Sample.home)
        #expect(store.networks[0].baselineAt == 160_000)

        let hosts = [Sample.host(20, trust: .unknown), Sample.host(21, trust: .unknown)]
        for start in [200.0, 300.0] {
            let next = store.record(Sample.facts(hosts), startedAt: date(start), finishedAt: date(start + 60))
            #expect(next.actions.first { $0.knownRule == .newDevice }?.subjects.map(\.ip) == ["192.0.2.21"])
        }
        #expect(store.networks[0].baselineAt == 160_000)
        #expect(store.networks[0].devices.map(\.firstSeen) == [160_000, 260_000])
        #expect(store.networks[0].devices.map(\.lastSeen) == [360_000, 360_000])
    }

    /// Two entries with one router: it was met without its name first.
    @Test func networkIsFoundByItsNameFirst() {
        let store = CheckupStore(file: file)
        let router = "AA:BB:CC:00:00:01"
        store.answer(own: false, for: CheckupNetwork(gateway: router))
        store.answer(own: true, for: CheckupNetwork(ssid: "Example Home"))
        #expect(store.known(CheckupNetwork(ssid: "Example Home", gateway: router))?.own == true)
        #expect(store.known(CheckupNetwork(ssid: "Example Guest", gateway: router))?.own == false)
    }

    @Test func networkKnownBySubnetAloneIsNotRemembered() {
        let store = CheckupStore(file: file)
        var facts = Sample.facts([Sample.host(trust: .unknown)])
        facts.network = CheckupNetwork(subnet: "192.0.2.0/24")
        store.answer(own: true, for: facts.network!)
        for start in [100.0, 200.0] {
            let checkup = store.record(facts, startedAt: date(start), finishedAt: date(start + 60))
            #expect(!checkup.actions.contains { $0.knownRule == .newDevice })
            #expect(store.comparison(of: checkup) == nil)
        }
        #expect(store.networks == [])
        #expect(store.checkups.count == 2)
    }

    @Test func checkupOfThePhoneAloneIsShownButNotKept() async throws {
        let store = CheckupStore(file: file)
        let kept = store.record(Sample.facts(), startedAt: date(100), finishedAt: date(160))
        var facts = Sample.facts(except: Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.filter { $0 != .phone }.map { ($0, .noWifi) }))
        facts.hasScreenLock = false
        let phone = store.record(facts, startedAt: date(200), finishedAt: date(201))
        #expect(store.latest == phone)
        #expect(store.unsaved == phone)
        #expect(store.checkups == [kept])
        store.hide(phone.actions[0])
        #expect(store.latest?.actions[0].isHidden == true)
        await store.flush()
        #expect(CheckupStore(file: file).latest == kept)
    }

    @Test func limits() {
        let store = CheckupStore(file: file)
        for number in 0..<105 { store.record(Sample.facts(), startedAt: date(Double(number) * 100), finishedAt: date(Double(number) * 100 + 60)) }
        #expect(store.checkups.count == 100)
        #expect(store.checkups.first?.startedAt == 10_400_000)

        let old = (0..<500).map { CheckupKnownDevice(prints: ["name:old-\($0)"], firstSeen: 1, lastSeen: 1 + $0) }
        let kept = CheckupRules.devices(old, seeing: [Sample.host(20)], at: 9_000)
        #expect(kept.count == 500)
        #expect(kept.contains { $0.lastSeen == 9_000 })
        #expect(!kept.contains { $0.prints == ["name:old-0"] })
    }

    @Test func knownDeviceKeepsItsNamesAndTheLastAddress() {
        let known = [CheckupKnownDevice(prints: ["name:camera", "ip:192.0.2.7"], firstSeen: 1, lastSeen: 1)]
        var host = Sample.host()
        host.prints = ["mac:AA:BB:CC:00:00:02", "name:camera", "ip:192.0.2.8"]
        let after = CheckupRules.devices(known, seeing: [host], at: 5)
        #expect(after == [CheckupKnownDevice(prints: ["mac:AA:BB:CC:00:00:02", "name:camera", "ip:192.0.2.8"], firstSeen: 1, lastSeen: 5)])
    }

    // MARK: Hiding and deleting

    @Test func hiddenActionStaysHiddenUntilShownAgain() throws {
        let store = CheckupStore(file: file)
        let facts = Sample.facts([Sample.host(trust: .unknown, risks: [.telnet: [23]])])
        store.answer(own: true, for: Sample.home)
        let first = store.record(facts, startedAt: date(100), finishedAt: date(160))
        #expect(CheckupRules.verdict(first) == .act)
        store.hide(try #require(first.actions.first { $0.knownRule == .telnet }))
        #expect(store.latest.map(CheckupRules.verdict) == .clear)

        let second = store.record(facts, startedAt: date(200), finishedAt: date(260))
        let telnet = try #require(CheckupRules.hidden(second).first)
        #expect(telnet.knownRule == .telnet)
        store.unhide(telnet)
        #expect(store.hidden == [])
        #expect(store.latest.map(CheckupRules.verdict) == .act)
        // The older checkup keeps the verdict it had.
        #expect(CheckupRules.verdict(store.checkups[1]) == .clear)
    }

    @Test func deletingAllKeepsTheChecklistAndTheHidden() async throws {
        try write(Self.example)
        let store = CheckupStore(file: file)
        store.deleteAll()
        await store.flush()
        let again = CheckupStore(file: file)
        #expect(again.latest == nil)
        #expect(again.networks == [])
        #expect(again.hidden.count == 2)
        #expect(again.checklist.count == 2)
    }

    @Test func deletingAllErasesTheFilesSetAside() async throws {
        try write("not json")
        let store = CheckupStore(file: file)
        #expect(try backups.count == 1)
        let other = folder.appending(path: "another.1.bak")
        try Data().write(to: other)
        store.deleteAll()
        await store.flush()
        #expect(try backups == ["another.1.bak"])
    }

    // MARK: -

    /// From the spec, word for word; CheckupStoreTest.kt has the same text.
    static let example = #"""
    {
      "format": "spectra-checkups",
      "version": 1,
      "checkups": [
        {
          "id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
          "startedAt": 1797793500000,
          "finishedAt": 1797793572000,
          "rules": 1,
          "place": "own",
          "network": {
            "ssid": "Example Home",
            "gateway": "AA:BB:CC:00:00:01",
            "subnet": "192.0.2.0/24"
          },
          "blocks": {
            "wifi": { "state": "done" },
            "devices": { "state": "done" },
            "forwarding": { "state": "done" },
            "connection": { "state": "done" },
            "dns": { "state": "done" },
            "trackers": { "state": "unchecked", "reason": "bluetoothOff" },
            "phone": { "state": "done" }
          },
          "actions": [
            {
              "rule": "internetDanger",
              "weight": "now",
              "subjects": [
                {
                  "name": "Камера у двери",
                  "ip": "192.0.2.20",
                  "kind": "camera",
                  "prints": ["mac:AA:BB:CC:00:00:02", "name:камера у двери", "ip:192.0.2.20"],
                  "weight": "now"
                }
              ]
            },
            {
              "rule": "newDevice",
              "weight": "soon",
              "subjects": [
                {
                  "name": "Example Console",
                  "ip": "192.0.2.40",
                  "kind": "console",
                  "prints": ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
                  "weight": "soon"
                }
              ]
            },
            {
              "rule": "internetOpen",
              "weight": "soon",
              "subjects": [
                {
                  "name": "Example Console",
                  "ip": "192.0.2.40",
                  "kind": "console",
                  "prints": ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
                  "weight": "soon"
                }
              ],
              "hidden": true
            },
            {
              "rule": "dataServices",
              "weight": "soon",
              "subjects": [
                {
                  "name": "Example NAS",
                  "ip": "192.0.2.30",
                  "kind": "storage",
                  "ports": [445],
                  "prints": ["mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.30"],
                  "weight": "soon"
                },
                {
                  "ip": "192.0.2.31",
                  "ports": [1883],
                  "prints": ["ip:192.0.2.31"],
                  "weight": "tip"
                }
              ]
            }
          ]
        },
        {
          "id": "3F2504E0-4F89-41D3-9A0C-0305E82C3302",
          "startedAt": 1796410800000,
          "finishedAt": 1796410835000,
          "rules": 1,
          "place": "foreign",
          "network": {
            "ssid": "Example Cafe"
          },
          "blocks": {
            "wifi": { "state": "done" },
            "devices": { "state": "unchecked", "reason": "foreignNetwork" },
            "forwarding": { "state": "unchecked", "reason": "foreignNetwork" },
            "connection": { "state": "done" },
            "dns": { "state": "done" },
            "trackers": { "state": "done" },
            "phone": { "state": "done" }
          },
          "actions": [
            {
              "rule": "trackerFollows",
              "weight": "now",
              "subjects": [
                {
                  "name": "Tile",
                  "kind": "tag",
                  "prints": ["kind:tile"],
                  "weight": "now"
                }
              ],
              "value": "14"
            },
            {
              "rule": "wifiOpenForeign",
              "weight": "soon",
              "subjects": []
            }
          ]
        },
        {
          "id": "3F2504E0-4F89-41D3-9A0C-0305E82C3303",
          "startedAt": 1795201500000,
          "finishedAt": 1795201580000,
          "rules": 1,
          "place": "own",
          "network": {
            "ssid": "Example Home",
            "gateway": "AA:BB:CC:00:00:01",
            "subnet": "192.0.2.0/24"
          },
          "blocks": {
            "wifi": { "state": "done" },
            "devices": { "state": "done" },
            "forwarding": { "state": "done" },
            "connection": { "state": "done" },
            "dns": { "state": "done" },
            "trackers": { "state": "done" },
            "phone": { "state": "done" }
          },
          "actions": [
            {
              "rule": "telnet",
              "weight": "now",
              "subjects": [
                {
                  "name": "Камера у двери",
                  "ip": "192.0.2.20",
                  "kind": "camera",
                  "prints": ["mac:AA:BB:CC:00:00:02", "name:камера у двери", "ip:192.0.2.20"],
                  "weight": "now"
                }
              ]
            },
            {
              "rule": "dataServices",
              "weight": "soon",
              "subjects": [
                {
                  "name": "Example NAS",
                  "ip": "192.0.2.30",
                  "kind": "storage",
                  "ports": [445],
                  "prints": ["mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.30"],
                  "weight": "soon"
                },
                {
                  "ip": "192.0.2.31",
                  "ports": [1883],
                  "prints": ["ip:192.0.2.31"],
                  "weight": "tip"
                }
              ]
            },
            {
              "rule": "trackerNearby",
              "weight": "tip",
              "subjects": [
                {
                  "name": "Tile",
                  "kind": "tag",
                  "prints": ["kind:tile"],
                  "weight": "tip"
                }
              ],
              "hidden": true,
              "value": "tile"
            },
            {
              "rule": "reviewDevices",
              "weight": "tip",
              "subjects": []
            }
          ]
        },
        {
          "id": "3F2504E0-4F89-41D3-9A0C-0305E82C3304",
          "startedAt": 1795115100000,
          "finishedAt": 1795115131000,
          "rules": 1,
          "place": "none",
          "blocks": {
            "wifi": { "state": "unchecked", "reason": "noWifi" },
            "devices": { "state": "unchecked", "reason": "noWifi" },
            "forwarding": { "state": "unchecked", "reason": "noWifi" },
            "connection": { "state": "unchecked", "reason": "noWifi" },
            "dns": { "state": "unchecked", "reason": "noWifi" },
            "trackers": { "state": "done" },
            "phone": { "state": "done" }
          },
          "actions": []
        }
      ],
      "networks": [
        {
          "ssid": "Example Home",
          "gateway": "AA:BB:CC:00:00:01",
          "subnet": "192.0.2.0/24",
          "own": true,
          "baselineAt": 1795201580000,
          "devices": [
            {
              "prints": ["mac:AA:BB:CC:00:00:01", "name:example-router", "ip:192.0.2.1"],
              "firstSeen": 1795201580000,
              "lastSeen": 1797793572000
            },
            {
              "prints": ["mac:AA:BB:CC:00:00:02", "name:камера у двери", "ip:192.0.2.20"],
              "firstSeen": 1795201580000,
              "lastSeen": 1797793572000
            },
            {
              "prints": ["mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.30"],
              "firstSeen": 1795201580000,
              "lastSeen": 1797793572000
            },
            {
              "prints": ["ip:192.0.2.31"],
              "firstSeen": 1795201580000,
              "lastSeen": 1797793572000
            },
            {
              "prints": ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
              "firstSeen": 1797793572000,
              "lastSeen": 1797793572000
            }
          ]
        },
        {
          "ssid": "Example Cafe",
          "own": false,
          "devices": []
        }
      ],
      "hidden": [
        {
          "rule": "internetOpen",
          "weight": "soon",
          "network": {
            "ssid": "Example Home",
            "gateway": "AA:BB:CC:00:00:01",
            "subnet": "192.0.2.0/24"
          },
          "prints": ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
          "at": 1797793800000
        },
        {
          "rule": "trackerNearby",
          "weight": "tip",
          "prints": ["kind:tile"],
          "at": 1795201700000
        }
      ],
      "checklist": {
        "router.password": { "state": "done", "at": 1795202000000 },
        "ios.stolenDevice": { "state": "skip", "at": 1795202060000 }
      }
    }
    """#
}
