import Foundation
import Testing
@testable import Spectra

@MainActor
struct NewDevicesTests {
    private let network = "lan:ssid:Example Home"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let defaults = UserDefaults(suiteName: "new-devices-\(UUID().uuidString)")!

    private func hours(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }

    private func host(_ last: Int, _ name: String? = nil, trust: DeviceTrust = .unknown, gateway: Bool = false, local: Bool = false) -> LANDevice {
        let device = LANDevice(ipAddress: "192.0.2.\(last)", macAddress: nil, hostnames: name.map { [$0] } ?? [], isGateway: gateway, isLocalDevice: local)
        device.trust = trust
        return device
    }

    /// One scan: the hosts are remembered, then the log is brought up to date, as in the app.
    private func scan(_ hosts: [LANDevice], _ known: KnownHosts, at date: Date, before: NewDevicesLog? = nil, key: String? = nil) throws -> NewDevicesLog {
        let key = key ?? network
        let verdict = known.classify(hosts, network: key, now: date)
        return NewDevicesLog.after(hosts, key: key, network: "Example Home", checked: date, isFirst: verdict.isBaseline,
                                   known: try #require(known.networks[key]), before: before)
    }

    // MARK: The log

    @Test func theFirstScanOnlyRemembers() throws {
        let log = try scan([host(1, gateway: true), host(5, "laptop")], KnownHosts(defaults: defaults), at: start)
        #expect(log.isFirst)
        #expect(log.remembered == 2)
        #expect(log.entries.isEmpty)
    }

    @Test func aNewcomerIsNewForADay() throws {
        let known = KnownHosts(defaults: defaults)
        let old = [host(1, gateway: true), host(5, "laptop")]
        var log = try scan(old, known, at: start)
        log = try scan(old + [host(9, "camera")], known, at: hours(2), before: log)
        #expect(log.entries.map(\.name) == ["camera"])
        #expect(log.entries.first?.since == hours(2))
        #expect(!log.isFirst)
        // Another scan: it is no longer new to the scanner, and still is to the widget.
        log = try scan(old + [host(9, "camera")], known, at: hours(20), before: log)
        #expect(log.entries.map(\.since) == [hours(2)])
        log = try scan(old + [host(9, "camera")], known, at: hours(27), before: log)
        #expect(log.entries.isEmpty)
    }

    @Test func oneThatHasLeftStays() throws {
        let known = KnownHosts(defaults: defaults)
        var log = try scan([host(5, "laptop")], known, at: start)
        log = try scan([host(5, "laptop"), host(9, "guest-phone")], known, at: hours(1), before: log)
        log = try scan([host(5, "laptop")], known, at: hours(3), before: log)
        #expect(log.entries.map(\.name) == ["guest-phone"])
        // Back under another address: still one device.
        log = try scan([host(5, "laptop"), host(12, "guest-phone")], known, at: hours(4), before: log)
        #expect(log.entries.count == 1)
        log = try scan([host(5, "laptop")], known, at: hours(26), before: log)
        #expect(log.entries.isEmpty)
    }

    /// Two cameras of one model share the maker's name: the known one does not hide the new one that has left.
    @Test func aNamesakeDoesNotHideOneThatHasLeft() throws {
        let known = KnownHosts(defaults: defaults)
        var log = try scan([host(5, "camera")], known, at: start)
        log = try scan([host(5, "camera"), host(9, "camera")], known, at: hours(1), before: log)
        #expect(log.entries.count == 1)
        log = try scan([host(5, "camera")], known, at: hours(2), before: log)
        #expect(log.entries.map(\.prints.last) == ["ip:192.0.2.9"])
    }

    @Test func theTrustedAndOnesOwnAreNoNews() throws {
        let known = KnownHosts(defaults: defaults)
        let log = try scan([host(5, "laptop")], known, at: start)
        let hosts = [host(5, "laptop"), host(1, gateway: true), host(7, local: true), host(8, "tv", trust: .trusted), host(9, "camera", trust: .suspicious)]
        #expect(try scan(hosts, known, at: hours(1), before: log).entries.map(\.name) == ["camera"])
    }

    @Test func anotherNetworkStartsAnew() throws {
        let known = KnownHosts(defaults: defaults)
        var log = try scan([host(5, "laptop")], known, at: start)
        log = try scan([host(5, "laptop"), host(9, "camera")], known, at: hours(1), before: log)
        log = try scan([host(20, "tv")], known, at: hours(2), before: log, key: "lan:ssid:Example Cafe")
        #expect(log.isFirst)
        #expect(log.entries.isEmpty)
    }

    @Test func theLatestComeFirst() throws {
        let known = KnownHosts(defaults: defaults)
        var log = try scan([host(5, "laptop")], known, at: start)
        log = try scan([host(5, "laptop"), host(9, "camera")], known, at: hours(1), before: log)
        log = try scan([host(5, "laptop"), host(9, "camera"), host(11, "tv"), host(12, "speaker")], known, at: hours(2), before: log)
        #expect(log.entries.map(\.name) == ["tv", "speaker", "camera"])
    }

    // MARK: What the widget says

    private func shown(_ since: Date..., checked: Date, isFirst: Bool = false) -> NewDevices {
        NewDevices(network: "Example Home", checked: checked, remembered: 4, isFirst: isFirst,
                   devices: since.map { .init(name: "camera", symbol: "video", since: $0) })
    }

    @Test func theStateFollowsTheClock() {
        #expect(NewDevices.state(of: nil, at: start) == .never)
        #expect(NewDevices.state(of: shown(checked: start, isFirst: true), at: hours(1)) == .first(4))
        #expect(NewDevices.state(of: shown(checked: start), at: hours(1)) == .none)
        // Not a word about new devices once the scan is a day old, whatever it was.
        #expect(NewDevices.state(of: shown(checked: start), at: hours(24)) == .old)
        #expect(NewDevices.state(of: shown(checked: start, isFirst: true), at: hours(24)) == .old)
        let two = shown(hours(0), hours(-20), checked: start)
        #expect(NewDevices.state(of: two, at: hours(1)) == .some(two.devices))
        #expect(NewDevices.state(of: two, at: hours(5)) == .some([two.devices[0]]))
    }

    @Test func theWidgetIsDrawnAnewWhenTimeChangesIt() throws {
        let scan = shown(hours(0), hours(-20), checked: start)
        let midnight = Calendar.current.startOfDay(for: hours(24))
        #expect(scan.moments(after: start) == Set([hours(4), midnight, hours(24)]).sorted())
        #expect(scan.moments(after: hours(24)).isEmpty)
    }

    // MARK: Between the app and the widget

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "new-devices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func aLockedAppGivesAwayNoNames() throws {
        let folder = try folder()
        let scanner = LANScanner(knownHosts: KnownHosts(defaults: defaults), labels: DeviceLabels(defaults: defaults))
        var reloads = 0
        let publisher = NewDevicesPublisher(defaults: defaults, folder: folder) { reloads += 1 }
        publisher.scanned(scanner, hidesNames: false)
        #expect(NewDevices.read(from: folder) == nil)

        scanner.loadDemo()
        publisher.scanned(scanner, hidesNames: false)
        #expect(NewDevices.read(from: folder)?.isFirst == true)
        scanner.loadDemo()
        publisher.scanned(scanner, hidesNames: false)
        let open = try #require(NewDevices.read(from: folder))
        #expect(open.devices.count == 1)
        #expect(open.devices.first?.name != nil)
        #expect(reloads == 2)
        // The same again is not worth another drawing.
        publisher.show(hidesNames: false)
        #expect(reloads == 2)

        publisher.show(hidesNames: true)
        let locked = try #require(NewDevices.read(from: folder))
        #expect(locked.network == nil && locked.hidesNames)
        #expect(locked.devices.map(\.name) == [nil])
        #expect(locked.devices.map(\.symbol) == [nil])
        #expect(reloads == 3)

        // After a restart the app still knows what it has shown.
        let later = NewDevicesPublisher(defaults: defaults, folder: folder) {}
        later.show(hidesNames: false)
        #expect(NewDevices.read(from: folder) == open)

        scanner.forgetKnownHosts()
        later.scanned(scanner, hidesNames: false)
        #expect(NewDevices.read(from: folder) == nil)
    }

    @Test func theWidgetWearsTheSignOfTheTab() { #expect(NewDevices.symbol == LANView.symbol) }

    @Test func onlyTheWidgetsLinkOpensTheTab() throws {
        #expect(NewDevices.isLink(NewDevices.link))
        #expect(!NewDevices.isLink(try #require(URL(string: "https://example.com/lan"))))
    }

    /// The widget reads the group from its Info.plist: another one there, and it would stay empty for ever.
    @Test func theAppAndTheWidgetShareOneFolder() throws {
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        let widgets = try FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasSuffix("Widget.appex") }
        #expect(widgets.count == 1)
        let widget = try #require(widgets.first.flatMap(Bundle.init(url:)))
        #expect(widget.object(forInfoDictionaryKey: "SpectraAppGroup") as? String == Edition.storage.appGroup)
        #expect(widget.object(forInfoDictionaryKey: "CFBundleVersion") as? String == Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        #expect(NewDevices.folder(group: Edition.storage.appGroup) != nil)
    }
}
