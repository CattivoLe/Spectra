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

    @Test func aNetworkIsOwnOnlyAfterThePersonSaidSo() {
        let store = CheckupStore(file: file)
        #expect(!store.isOwn(ssid: "Example Home"))
        store.answer(own: true, for: CheckupNetwork(ssid: "Example Home", gateway: "AA:BB:CC:00:00:01"))
        store.answer(own: false, for: CheckupNetwork(ssid: "Example Cafe", gateway: "AA:BB:CC:00:00:02"))
        #expect(store.isOwn(ssid: "Example Home"))
        #expect(!store.isOwn(ssid: "Example Cafe") && !store.isOwn(ssid: "Example") && !store.isOwn(ssid: nil))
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

    @Test func hidingIsOfTheCheckupThatWasAskedAbout() throws {
        let store = CheckupStore(file: file)
        let first = store.record(telnetFacts(), startedAt: date(100), finishedAt: date(160))
        let question = CheckupHideQuestion(action: try #require(first.actions.first { $0.knownRule == .telnet }), checkup: first.id)
        #expect(question.isOpen(in: store))
        // Another one ends while the question is open: it closes, and a late "Hide" does not reach the new one.
        let second = store.record(telnetFacts(), startedAt: date(200), finishedAt: date(260))
        #expect(!question.isOpen(in: store))
        store.hide(question.action, in: question.checkup)
        #expect(store.checkups == [second, first])
        #expect(store.hidden == [])
    }

    @Test func theAnswerIsOfTheNetworkThatWasAskedAbout() throws {
        let store = CheckupStore(file: file)
        let asked = try #require(store.record(Sample.facts(), startedAt: date(100), finishedAt: date(160)).network)
        // The next one ends in another network while the question is open.
        var office = Sample.facts()
        office.network = CheckupNetwork(ssid: "Example Office", gateway: "AA:BB:CC:00:00:09", subnet: "198.51.100.0/24")
        store.record(office, startedAt: date(200), finishedAt: date(260))
        store.answer(own: false, for: asked)
        #expect(store.known(asked)?.own == false)
        #expect(store.known(office.network)?.own == true)
    }

    @Test func aFileThatCannotBeReadCanBeDeleted() async throws {
        #expect(!CheckupStore(file: file).hasSomethingToDelete)
        try seal()
        let store = CheckupStore(file: file)
        #expect(store.latest == nil)
        #expect(store.hasSomethingToDelete)
        store.deleteAll()
        await store.flush()
        try unseal(Self.example)
        store.loadIfNeeded()
        #expect(store.latest == nil)
        #expect(!store.hasSomethingToDelete)
    }

    /// The file made no sense and only its copy is left, also after the app was started anew.
    @Test func aCopySetAsideCanBeDeleted() async throws {
        try write("not json")
        #expect(CheckupStore(file: file).hasSomethingToDelete)
        let store = CheckupStore(file: file)
        #expect(store.latest == nil && store.networks == [])
        #expect(store.hasSomethingToDelete)
        store.deleteAll()
        #expect(!store.hasSomethingToDelete)
        await store.flush()
        #expect(try backups == [])
        #expect(!CheckupStore(file: file).hasSomethingToDelete)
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

    // MARK: Past checkups

    private func telnetFacts() -> CheckupFacts { Sample.facts([Sample.host(trust: .unknown, risks: [.telnet: [23]])]) }

    @Test func olderCheckupKeepsItsVerdictWhenAnActionIsHiddenLater() async throws {
        let store = CheckupStore(file: file)
        let first = store.record(telnetFacts(), startedAt: date(100), finishedAt: date(160))
        let second = store.record(telnetFacts(), startedAt: date(200), finishedAt: date(260))
        let telnet = try #require(second.actions.first { $0.knownRule == .telnet })
        store.hide(telnet, in: second.id)
        #expect(store.checkups.map(CheckupRules.verdict) == [.clear, .act])
        #expect(store.isCurrent(store.checkups[0]))
        #expect(!store.isCurrent(store.checkups[1]))

        // An old one is only read.
        store.hide(telnet, in: first.id)
        store.unhide(telnet, in: first.id)
        #expect(store.checkups.map(CheckupRules.verdict) == [.clear, .act])
        #expect(store.hidden.count == 1)
        await store.flush()
        #expect(CheckupStore(file: file).checkups.map(CheckupRules.verdict) == [.clear, .act])
    }

    /// The first one was made while the clock was ahead.
    @Test func aClockSetBackKeepsTheLastCheckupCurrent() async throws {
        let store = CheckupStore(file: file)
        let ahead = store.record(telnetFacts(), startedAt: date(900_000), finishedAt: date(900_060))
        let last = store.record(telnetFacts(), startedAt: date(100), finishedAt: date(160))
        await store.flush()
        for store in [store, CheckupStore(file: file)] {
            #expect(store.checkups.map(\.id) == [last.id, ahead.id])
            #expect(store.latest?.id == last.id)
            #expect(store.isCurrent(last))
            #expect(!store.isCurrent(ahead))
        }
    }

    /// The list opens the newest of those that were kept while the card shows one that was not.
    @Test func newestKeptIsCurrentNextToOneThatWasNotKept() throws {
        let store = CheckupStore(file: file)
        let kept = store.record(telnetFacts(), startedAt: date(100), finishedAt: date(160))
        let nothing = Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.filter { $0 != .phone }.map { ($0, CheckupReason.noWifi) })
        let phone = store.record(Sample.facts(except: nothing), startedAt: date(200), finishedAt: date(201))
        #expect(store.latest?.id == phone.id)
        #expect(store.isCurrent(kept))
        store.hide(try #require(kept.actions.first { $0.knownRule == .telnet }), in: kept.id)
        #expect(store.checkup(kept.id).map(CheckupRules.verdict) == .clear)
        #expect(store.unsaved == phone)
        #expect(!CheckupHistory(store.checkups, cutoff: nil).days.flatMap(\.checkups).contains { $0.id == phone.id })
    }

    @Test func deletingOneErasesOnlyItsRecord() async throws {
        try write(Self.example)
        let store = CheckupStore(file: file)
        let (networks, hidden, checklist, all) = (store.networks, store.hidden, store.checklist, store.checkups)
        store.delete(all[1].id)
        await store.flush()
        let again = CheckupStore(file: file)
        #expect(again.checkups == [all[0], all[2], all[3]])
        #expect(again.networks == networks)
        #expect(again.hidden == hidden)
        #expect(again.checklist == checklist)
        #expect(try object()["version"] as? Int == 1)
    }

    @Test func deletingTheNewestShowsTheNextOne() async throws {
        let store = CheckupStore(file: file)
        let first = store.record(Sample.facts([Sample.host(trust: .unknown)]), startedAt: date(100), finishedAt: date(160))
        let second = store.record(telnetFacts(), startedAt: date(200), finishedAt: date(260))
        store.delete(second.id)
        #expect(store.latest == first)
        #expect(store.isCurrent(first))
        store.delete(first.id)
        #expect(store.latest == nil)
        // The answers about networks are still there to be deleted.
        #expect(store.hasSomethingToDelete)
        await store.flush()
        #expect(CheckupStore(file: file).latest == nil)
        #expect(CheckupStore(file: file).networks.count == 1)

        // Its devices are known ones still.
        let third = store.record(Sample.facts([Sample.host(trust: .unknown)]), startedAt: date(300), finishedAt: date(360))
        #expect(!third.actions.contains { $0.knownRule == .newDevice || $0.knownRule == .reviewDevices })
        store.deleteAll()
        #expect(!store.hasSomethingToDelete)
    }

    @Test func deletingOneReachesTheSealedFile() async throws {
        try seal()
        let store = CheckupStore(file: file)
        let made = [100.0, 200.0].map { store.record(Sample.facts(), startedAt: Date(milliseconds: 1_798_000_000_000 + Int($0)), finishedAt: Date(milliseconds: 1_798_000_060_000 + Int($0))) }
        store.delete(made[0].id)
        #expect(store.checkups.map(\.id) == [made[1].id])
        await store.flush()

        try unseal(Self.example)
        let kept = try JSONDecoder().decode(Example.self, from: Data(Self.example.utf8)).checkups.map(\.id)
        store.loadIfNeeded()
        #expect(store.checkups.map(\.id) == [made[1].id] + kept)
        await store.flush()
        #expect(CheckupStore(file: file).checkups.map(\.id) == [made[1].id] + kept)
    }

    @Test func comparisonAfterDeletingUsesWhatIsLeft() throws {
        let store = CheckupStore(file: file)
        store.record(telnetFacts(), startedAt: date(100), finishedAt: date(160))
        let clean = store.record(Sample.facts([Sample.host(trust: .unknown)]), startedAt: date(200), finishedAt: date(260))
        let last = store.record(telnetFacts(), startedAt: date(300), finishedAt: date(360))
        #expect(store.comparison(of: last)?.new.map(\.rule) == [.telnet])
        #expect(store.comparison(of: last)?.since == 260_000)
        store.delete(clean.id)
        #expect(store.comparison(of: last)?.new == [])
        #expect(store.comparison(of: last)?.since == 160_000)
    }

    @Test func rowAndResultCountTheSame() throws {
        try write(Self.example)
        let store = CheckupStore(file: file)
        let newest = store.checkups[0], result = try #require(store.comparison(of: newest))
        #expect((result.fixed.count, result.new.count) == (1, 2))
        let checked = String(localized: "Checked \(6) of \(7)")
        #expect(CheckupTexts.summary(newest, result) == "\(checked) · \(String(localized: "fixed \(1)")) · \(String(localized: "new \(2)"))")
        // Nothing to compare with, and nothing that changed: no numbers.
        #expect(CheckupTexts.summary(newest, nil) == checked)
        #expect(CheckupTexts.summary(newest, CheckupComparison(since: 1)) == checked)
        #expect(store.comparison(of: store.checkups[3]) == nil)
        // An old one is compared with the one before it, not with today's.
        #expect(store.comparison(of: store.checkups[2])?.since == nil)
    }

    @Test func rowSaysWhereItWasMade() throws {
        try write(Self.example)
        var checkup = CheckupStore(file: file).checkups[0]
        #expect(CheckupTexts.network(checkup) == "Example Home")
        checkup.network?.ssid = nil
        #expect(CheckupTexts.network(checkup) == String(localized: "Home network"))
        checkup.place = CheckupPlace.foreign.rawValue
        #expect(CheckupTexts.network(checkup) == String(localized: "Someone else's network"))
        (checkup.place, checkup.network) = (CheckupPlace.none.rawValue, nil)
        #expect(CheckupTexts.network(checkup) == String(localized: "No network"))
    }

    private var moscow: Calendar {
        get throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: "Europe/Moscow"))
            return calendar
        }
    }

    /// Finished `minutes` after midnight of a day of December 2026; the runs are a minute long.
    private func checkup(_ day: Int, _ minutes: Int = 600, in calendar: Calendar) throws -> Checkup {
        let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: day)))
        return Sample.checkup(Sample.facts(), id: "\(day)-\(minutes)", at: midnight.addingTimeInterval(Double(minutes) * 60).milliseconds - 100)
    }

    @Test func listIsCutByWholeDays() throws {
        let calendar = try moscow
        let cutoff = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20)))
        // The run at the edge began the day before and ended right at midnight: what counts is when it ended.
        let all = try [checkup(26, in: calendar), checkup(20, 0, in: calendar), checkup(19, 24 * 60 - 1, in: calendar), checkup(1, in: calendar)]
        let free = CheckupHistory(all, cutoff: cutoff, calendar: calendar)
        #expect(free.days.flatMap(\.checkups).map(\.id) == ["26-600", "20-0"])
        #expect(free.older == 2)
        let full = CheckupHistory(all, cutoff: nil, calendar: calendar)
        #expect(full.days.flatMap(\.checkups) == all)
        #expect(full.older == 0)
        // Everything is older: the list has no days, but it is not empty.
        let old = CheckupHistory(Array(all.suffix(2)), cutoff: cutoff, calendar: calendar)
        #expect(old.days.isEmpty)
        #expect(old.older == 2)
    }

    @Test func listGroupsByDayNewestFirst() throws {
        let calendar = try moscow
        let all = try [checkup(26, 1200, in: calendar), checkup(26, 1, in: calendar), checkup(25, 1439, in: calendar), checkup(12, in: calendar)]
        let days = CheckupHistory(all, cutoff: nil, calendar: calendar).days
        #expect(days.map { $0.checkups.map(\.id) } == [["26-1200", "26-1"], ["25-1439"], ["12-600"]])
        #expect(days.map { calendar.component(.day, from: $0.id) } == [26, 25, 12])
        #expect(CheckupHistory([], cutoff: nil, calendar: calendar) == CheckupHistory([], cutoff: .now, calendar: calendar))
    }

    /// Made before the list appeared: the format is the same, so they are in it.
    @Test func checkupsMadeBeforeTheListAreInIt() throws {
        try write(Self.example)
        let store = CheckupStore(file: file)
        #expect(CheckupHistory(store.checkups, cutoff: nil).days.flatMap(\.checkups).map(\.id) == store.checkups.map(\.id))
    }

    // MARK: Who was not seen

    /// Three checkups of the home: the device with telnet is there, away, back again without it.
    private func threeCheckups(_ store: CheckupStore) -> [Checkup] {
        let camera = Sample.host(21, trust: .unknown)
        return [
            store.record(Sample.facts([camera, Sample.host(trust: .unknown, risks: [.telnet: [23]])]), startedAt: date(100), finishedAt: date(160)),
            store.record(Sample.facts([camera]), startedAt: date(200), finishedAt: date(260)),
            store.record(Sample.facts([camera, Sample.host(trust: .unknown)]), startedAt: date(300), finishedAt: date(360)),
        ]
    }

    @Test func aDeviceThatCameBackDoesNotTurnGoneIntoFixed() async throws {
        let store = CheckupStore(file: file)
        let made = threeCheckups(store)
        #expect(made.map { $0.unseen?.count } == [0, 1, 0])
        let telnet = try #require(made[0].actions.first { $0.knownRule == .telnet })
        #expect(made[1].unseen == [telnet.subjects[0].prints])
        await store.flush()
        for store in [store, CheckupStore(file: file)] {
            let away = try #require(store.comparison(of: made[1]))
            #expect(away.gone.map(\.rule) == [.telnet])
            #expect(away.fixed == [])
        }
    }

    @Test func aDeviceThatCameBackStaysGoneAfterTheCheckupBetweenIsDeleted() throws {
        let store = CheckupStore(file: file)
        let telnet = Sample.facts([Sample.host(trust: .unknown, risks: [.telnet: [23]])])
        store.record(telnet, startedAt: date(100), finishedAt: date(160))
        let empty = Sample.facts([Sample.host(21, trust: .unknown)])
        let between = store.record(empty, startedAt: date(200), finishedAt: date(260))
        let away = store.record(empty, startedAt: date(300), finishedAt: date(360))
        store.record(Sample.facts([Sample.host(trust: .unknown)]), startedAt: date(400), finishedAt: date(460))
        // The nearest one has no such device; the one before it does.
        #expect(store.comparison(of: away)?.gone == [])
        store.delete(between.id)
        #expect(store.comparison(of: away)?.since == 160_000)
        #expect(store.comparison(of: away)?.gone.map(\.rule) == [.telnet])
        #expect(store.comparison(of: away)?.fixed == [])
    }

    @Test func aRecordWithoutUnseenIsComparedByLastSeen() throws {
        let store = CheckupStore(file: file)
        store.record(telnetFacts(), startedAt: date(100), finishedAt: date(160))
        var away = store.record(Sample.facts([Sample.host(21, trust: .unknown)]), startedAt: date(200), finishedAt: date(260))
        away.unseen = nil
        #expect(store.comparison(of: away)?.gone.map(\.rule) == [.telnet])
        store.record(Sample.facts([Sample.host(trust: .unknown)]), startedAt: date(300), finishedAt: date(360))
        // Nothing in the record says otherwise.
        #expect(store.comparison(of: away)?.gone == [])
        #expect(store.comparison(of: away)?.fixed.map(\.rule) == [.telnet])
    }

    /// All that is known of the device is its address, and somebody was there.
    @Test func anAddressTakenByAnotherDeviceCountsAsSeen() throws {
        let store = CheckupStore(file: file)
        func at31(_ name: String?, risks: [RiskCode: [Int]] = [:]) -> CheckupFacts {
            var host = Sample.host(31, risks: risks)
            host.name = name
            host.prints = [name.map { "name:\($0.lowercased())" }, "ip:192.0.2.31"].compactMap(\.self)
            return Sample.facts([host])
        }
        store.record(at31("Example TV"), startedAt: date(100), finishedAt: date(160))
        let nameless = store.record(at31(nil, risks: [.telnet: [23]]), startedAt: date(200), finishedAt: date(260))
        #expect(nameless.actions.flatMap(\.subjects).map(\.prints) == [["ip:192.0.2.31"]])
        #expect(store.known(Sample.home)?.devices.map(\.prints) == [["name:example tv", "ip:192.0.2.31"]])

        let taken = store.record(at31("Example Lamp"), startedAt: date(300), finishedAt: date(360))
        #expect(taken.unseen == [])
        #expect(store.comparison(of: taken)?.fixed.map(\.rule) == [.telnet])
        #expect(store.comparison(of: taken)?.gone == [])
    }

    @Test func anEmptyUnseenIsWrittenAndRead() async throws {
        let store = CheckupStore(file: file)
        store.record(Sample.facts(), startedAt: date(100), finishedAt: date(160))
        var nameless = Sample.facts()
        nameless.network = CheckupNetwork(subnet: "192.0.2.0/24")
        store.record(nameless, startedAt: date(200), finishedAt: date(260))
        await store.flush()
        let written = try #require(try object()["checkups"] as? [NSDictionary])
        // One network cannot be told from another: nothing to say. On the other everyone was there.
        #expect(written[0]["unseen"] == nil)
        #expect((written[1]["unseen"] as? [Any])?.isEmpty == true)
        #expect(CheckupStore(file: file).checkups.map(\.unseen) == [nil, []])
        #expect(try object()["version"] as? Int == 1)
    }

    /// What was not seen is settled again over what the file holds.
    @Test func unseenIsCountedOverTheFileThatWasSealed() async throws {
        try seal()
        let store = CheckupStore(file: file)
        let start = Date(milliseconds: 1_798_000_000_000)
        #expect(store.record(Sample.facts(), startedAt: start, finishedAt: start.addingTimeInterval(60)).unseen == [])
        try unseal(Self.example)
        store.loadIfNeeded()
        // Every device of its two checkups at home, each once, and no tag.
        let prints = [["mac:AA:BB:CC:00:00:02", "name:камера у двери", "ip:192.0.2.20"], ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
                      ["mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.30"], ["ip:192.0.2.31"]]
        #expect(store.checkups[0].unseen == prints)
        await store.flush()
        #expect(CheckupStore(file: file).checkups[0].unseen == prints)
    }

    /// Nobody was looked for, so nobody was seen; it stays so when they are.
    @Test func whoWasNotLookedForIsNotFixed() throws {
        let store = CheckupStore(file: file)
        var reached = Sample.host(trust: .unknown)
        reached.inbound = [Sample.forward(23, to: 23)]
        store.record(Sample.facts([reached]), startedAt: date(100), finishedAt: date(160))
        let unchecked = store.record(Sample.facts(except: [.devices: .timedOut]), startedAt: date(200), finishedAt: date(260))
        let before = try #require(store.comparison(of: unchecked))
        #expect(before.gone.map(\.rule) == [.internetDanger])
        store.record(Sample.facts([Sample.host(trust: .unknown)]), startedAt: date(300), finishedAt: date(360))
        #expect(store.comparison(of: unchecked) == before)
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
          "unseen": [],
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
          "unseen": [
            ["mac:AA:BB:CC:00:00:05", "name:example printer", "ip:192.0.2.50"]
          ],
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
