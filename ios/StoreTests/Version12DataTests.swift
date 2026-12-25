import Foundation
import LocalChatKit
import Testing
@testable import Spectra

/// What version 1.2 (build 3, then called Probe Lab) leaves on a phone, and proof that a build still reads it.
///
/// The fixtures in `Fixtures/v1.2/` were written by the 1.2 code itself and are frozen since 1.2 shipped: every later
/// version must read them unchanged. When a format changes, add a migration and keep these tests green. The code that
/// wrote them stayed in the Probe Lab repository: here it would write the files with today's encoders.
/// `Fixtures/v1.2/README.md` lists every file and key. Version 1.0 had no users besides its author, and 1.1 was never
/// released, so 1.2 is the first format kept.
struct Version12DataTests {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/v1.2")

    static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: fixtures.appendingPathComponent(name))
    }

    // MARK: - Reading 1.2 data

    @Test func readsTheHistoryFile() throws {
        let entries = try JSONDecoder().decode([HistoryEntry].self, from: Self.fixture("probelab-history.json"))
        Self.checkHistory(entries, imported: true)
    }

    @Test func importsAnExportedFile() throws {
        let (from, entries) = try #require(HistoryDocument.decode(Self.fixture("history-export.json")))
        #expect(from == "Alex's iPhone")
        Self.checkHistory(entries, imported: false)
    }

    @Test func readsTheSettings() throws {
        let defaults = try Self.savedDefaults()
        defer { defaults.removePersistentDomain(forName: Self.suite) }

        #expect(defaults.bool(forKey: "autosaveHistory") == true)
        #expect(defaults.bool(forKey: "notifyNewDevices") == false)
        #expect(defaults.bool(forKey: "hideTrusted") == true)
        #expect(defaults.bool(forKey: "bleShowOutOfRange") == true)
        #expect(defaults.bool(forKey: "useWiFiName") == true)
        #expect(defaults.string(forKey: "bleSort") == "recent")
        #expect(defaults.bool(forKey: "bleNamedOnly") == true)
        #expect(defaults.bool(forKey: "bleConnectableOnly") == false)
        #expect(defaults.string(forKey: "traceTarget") == "ya.ru")
        #expect(SpeedServerChoice(raw: defaults.string(forKey: "speedServer") ?? "") == .mlab(machine: "mlab1-ams09.mlab-oti.measurement-lab.org"))

        // The route: the mobile network, with the VPN switch off.
        #expect(ProbeRoute.current(defaults) == .cellular)

        // The user's own sites: the defaults minus one, plus one added.
        let sites = ResourceWatch(defaults: defaults)
        #expect(sites.hosts.first == "telegram.org")
        #expect(sites.hosts.last == "example.org")
        #expect(!sites.hosts.contains("youtube.com"))

        let known = KnownHosts(defaults: defaults)
        #expect(known.knows(network: Self.homeKey))
        #expect(known.firstSeen(Self.fryer(), network: Self.homeKey) == Self.t0.addingTimeInterval(3_600))
        #expect(known.firstSeen(Self.router(), network: Self.homeKey) == Self.t0)

        let labels = DeviceLabels(defaults: defaults)
        let routerLabel = try #require(labels.label(for: Self.router()))
        #expect(routerLabel.name == "Роутер")
        #expect(routerLabel.trust == .trusted)

        #expect(WatchList(defaults: defaults).isWatched(Self.tagID.uuidString))
    }

    /// What the assistant and its lock keep. The search keys are in the Keychain, not here.
    @MainActor @Test func readsTheAssistantSettings() throws {
        let defaults = try Self.savedDefaults()
        defer { defaults.removePersistentDomain(forName: Self.suite) }

        #expect(AssistantEngineChoice(rawValue: defaults.string(forKey: AssistantEngineChoice.key) ?? "") == .apple)
        #expect(defaults.string(forKey: AssistantModel.selectedModelKey) == "ministral-3-3b")
        #expect(defaults.object(forKey: "assistant.wifiOnly") as? Bool == false)
        #expect(defaults.string(forKey: "assistant.summariesFolder") == Self.homeID.uuidString)
        #expect(defaults.string(forKey: "assistant.recordingFolder") == Self.mobileID.uuidString)

        let lock = AppLock(defaults: defaults)
        #expect(lock.isEnabled)
        #expect(lock.gracePeriod == .fiveMinutes)
        #expect(lock.hideInSwitcher == false)

        let web = WebAccess(defaults: defaults, secrets: MemorySecretStore())
        #expect(web.isEnabled)
        #expect(web.provider == .brave)
        #expect(web.searchLanguage == "ru")
        #expect(web.searxngAddress == "https://search.example.org")
        #expect(web.resultCount == 5)
        #expect(web.confirmEachSearch == false)
        #expect(web.readPages == false)
        #expect(web.pagesToRead == 2)
        #expect(web.useMeaning == false)
    }

    /// Each tab of 1.2 finds its part of the saved sessions.
    @Test func eachTabFindsItsRecords() throws {
        let entries = try JSONDecoder().decode([HistoryEntry].self, from: Self.fixture("probelab-history.json"))
        #expect(Set(entries.forArea(.lan).map(\.id)) == [Self.homeID, Self.importedID])
        #expect(Set(entries.forArea(.internet).map(\.id)) == [Self.homeID, Self.mobileID])
        #expect(entries.forArea(.bluetooth).map(\.id) == [Self.bleID])
    }

    static func checkHistory(_ entries: [HistoryEntry], imported: Bool) {
        #expect(entries.count == (imported ? 4 : 3))

        let home = entries.first { $0.id == homeID }
        #expect(home?.kind == .lan)
        #expect(home?.placeKey == homeKey)
        #expect(home?.placeLabel == "Home")
        #expect(home?.lan.count == 2)
        let router = home?.lan.first { $0.isGateway }
        #expect(router?.macAddress?.description == "A4:2B:B0:12:34:56")
        #expect(router?.openPorts.map(\.number) == [53, 80, 443])
        #expect(router?.profile.portForwarding?.mappings.first?.externalPort == 8080)
        let fryer = home?.lan.first { $0.ipAddress == "192.168.1.95" }
        #expect(fryer?.isNew == true)
        #expect(fryer?.openPorts.map(\.number) == [Miio.port])
        #expect(fryer?.services.first?.type == Miio.serviceType)
        #expect(fryer?.services.first?.model == "careli.fryer.maf02")

        // A Wi-Fi check with the full report and the access verdict.
        let check = home?.connections.first
        #expect(check?.viaVpn == false)
        #expect(check?.viaCellular == false)
        let snapshot = check?.snapshot
        #expect(snapshot?.status == .online)
        #expect(snapshot?.external?.ip == "203.0.113.7")
        #expect(snapshot?.speed?.server == "speed.cloudflare.com")
        #expect(snapshot?.localTrace?.hops.count == 3)
        #expect(snapshot?.tls?.intercepted == false)
        #expect(snapshot?.access?.verdict == .filtered)
        #expect(snapshot?.access?.unreachable == ["www.youtube.com", "www.instagram.com"])
        #expect(snapshot?.access?.listed.count == 2)

        // A check over the mobile network, fenced in by an allow-list.
        let mobile = entries.first { $0.id == mobileID }
        let cellular = mobile?.connections.first
        #expect(cellular?.viaCellular == true)
        #expect(cellular?.snapshot.access?.verdict == .whitelistOnly)
        #expect(mobile?.lan.isEmpty == true)

        let ble = entries.first { $0.id == bleID }
        #expect(ble?.kind == .bluetooth)
        #expect(ble?.bluetooth.count == 2)
        let tag = ble?.bluetooth.first { $0.id == tagID }
        #expect(tag?.services.map(\.uuid) == ["FEED"])
        #expect(tag?.serviceData.first?.data == Data([0x02, 0x00, 0x7F]))
        #expect(tag?.samples.count == 3)
        let buds = ble?.bluetooth.first { $0.id == budsID }
        #expect(buds?.localName == "AirPods Pro")

        if imported {
            let shared = entries.first { $0.id == importedID }
            #expect(shared?.importedFrom == "Other iPhone")
            #expect(shared?.lan.first?.ipAddress == "10.0.0.2")
        }
    }

    // MARK: - The 1.2 data set

    static let t0 = Date(timeIntervalSince1970: 1_795_000_000)  // 2026-11-17
    static let homeKey = "lan:ssid:Home"
    static let suite = "probelab.saved.v1.2"
    static let homeID = UUID(uuidString: "0B110000-0000-4000-8000-000000000001")!
    static let mobileID = UUID(uuidString: "0B110000-0000-4000-8000-000000000002")!
    static let bleID = UUID(uuidString: "0B110000-0000-4000-8000-000000000003")!
    static let importedID = UUID(uuidString: "0B110000-0000-4000-8000-000000000004")!
    static let budsID = UUID(uuidString: "B1E10000-0000-4000-8000-000000000001")!
    static let tagID = UUID(uuidString: "B1E10000-0000-4000-8000-000000000002")!

    static func router() -> LANDevice {
        LANDevice(
            ipAddress: "192.168.1.1",
            macAddress: MACAddress(bytes: [0xA4, 0x2B, 0xB0, 0x12, 0x34, 0x56]),
            hostnames: ["router.lan"],
            openPorts: [.init(number: 53, service: "DNS"), .init(number: 80, service: "HTTP"), .init(number: 443, service: "HTTPS")],
            portsScanned: true,
            isGateway: true,
            profile: LANProfile(
                portForwarding: PortForwarding(
                    checkedAt: t0, supported: true, externalIP: "203.0.113.7",
                    mappings: [PortMapping(externalPort: 8080, internalPort: 80, internalClient: "192.168.1.50", proto: "TCP",
                                           description: "camera", enabled: true, leaseSeconds: 0, remoteHost: nil)]
                )
            ),
            firstSeen: t0,
            lastSeen: t0.addingTimeInterval(7_200)
        )
    }

    /// A Mi Home air fryer: no TCP port, only the miIO hello and its Bonjour name.
    static func fryer() -> LANDevice {
        LANDevice(
            ipAddress: "192.168.1.95",
            macAddress: MACAddress(bytes: [0x64, 0x90, 0xC1, 0x01, 0x02, 0x03]),
            openPorts: [Miio.discoveredPort],
            services: [ServiceAdvertisement(type: Miio.serviceType, name: "Mi Home", model: "careli.fryer.maf02")],
            portsScanned: true,
            isNew: true,
            firstSeen: t0.addingTimeInterval(3_600),
            lastSeen: t0.addingTimeInterval(7_200)
        )
    }

    static func access(open: Bool) -> AccessReport {
        AccessReport(
            open: AccessCheck.openHosts.prefix(3).map { ResourceReach(host: $0, ok: open, millis: open ? 40 : nil) },
            listed: AccessCheck.listedHosts.prefix(2).map { ResourceReach(host: $0, ok: true, millis: 20) },
            blocked: ["www.youtube.com", "www.instagram.com", "discord.com"].map {
                ResourceReach(host: $0, ok: $0 == "discord.com", millis: $0 == "discord.com" ? 60 : nil)
            }
        )
    }

    static func wifiCheck() -> LinkSnapshot {
        var s = LinkSnapshot()
        s.checkedAt = t0.addingTimeInterval(1_800)
        s.status = .online
        s.gateway = ProbeResult(name: "192.168.1.1", ok: true, millis: 3)
        s.dns = ProbeResult(name: "example.com", ok: true, millis: 18)
        s.web = ProbeResult(name: "captive.apple.com", ok: true, millis: 41)
        s.external = ExternalAddress(ip: "203.0.113.7", countryCode: "NL", city: "Amsterdam", isp: "Example ISP",
                                     asn: "AS64500", colo: "AMS", warp: false)
        var speed = SpeedSample()
        speed.latencyMs = 12
        speed.downBps = 94_000_000
        speed.upBps = 38_000_000
        speed.server = "speed.cloudflare.com"
        s.speed = speed
        s.localTrace = LocalTrace(target: "1.1.1.1", hops: [
            TraceHop(address: "192.168.1.1", millis: 2),
            TraceHop(address: nil, millis: nil),
            TraceHop(address: "1.1.1.1", millis: 14, name: "one.one.one.one"),
        ], unavailable: false)
        s.tls = TLSCheck(observations: [
            TLSObservation(host: "www.google.com", issuer: "WR2", trusted: true, expected: true, error: nil),
        ])
        s.access = access(open: true)
        return s
    }

    static func ble(_ id: UUID, _ fields: BLEFields, rssi: [Int]) -> SavedBLE {
        let device = BLEDevice(id: id, rssi: rssi[0], seen: t0)
        for (i, value) in rssi.enumerated() {
            device.absorb(BLEAdvertisement.parse(fields), peripheralName: nil, rssi: value, at: t0.addingTimeInterval(Double(i) * 30))
        }
        return SavedBLE(device)
    }

    static func entry(_ id: UUID, kind: HistoryEntry.Kind, savedAt: Date, source: String, placeKey: String? = nil,
                      placeLabel: String? = nil, lan: [SavedLAN] = [], bluetooth: [SavedBLE] = [],
                      connections: [SavedConnection] = []) -> HistoryEntry {
        var entry = HistoryEntry(kind: kind, savedAt: savedAt, source: source, placeKey: placeKey, placeLabel: placeLabel,
                                 lan: lan, bluetooth: bluetooth, connections: connections)
        entry.id = id
        return entry
    }

    static func entries() -> [HistoryEntry] {
        var mobile = LinkSnapshot()
        mobile.checkedAt = t0.addingTimeInterval(-86_400)
        mobile.status = .online
        mobile.external = ExternalAddress(ip: "198.51.100.20", countryCode: "RU", warp: false)
        mobile.access = access(open: false)

        let buds = BLEFields(localName: "AirPods Pro",
                             manufacturerData: Data([0x4C, 0x00, 0x07, 0x05, 0x01, 0x20, 0x14, 0x55, 0x88]),
                             isConnectable: true)
        let tag = BLEFields(serviceUUIDs: ["FEED"], serviceData: ["FEED": Data([0x02, 0x00, 0x7F])], txPower: -12, isConnectable: true)

        return [
            entry(homeID, kind: .lan, savedAt: t0.addingTimeInterval(7_200), source: "This iPhone",
                  placeKey: homeKey, placeLabel: "Home",
                  lan: [router(), fryer()].map { SavedLAN($0) },
                  connections: [SavedConnection(viaVpn: false, viaCellular: false, snapshot: wifiCheck())]),
            entry(bleID, kind: .bluetooth, savedAt: t0.addingTimeInterval(3_000), source: "This iPhone", placeKey: "",
                  bluetooth: [ble(budsID, buds, rssi: [-48, -50]), ble(tagID, tag, rssi: [-60, -62, -58])]),
            entry(mobileID, kind: .lan, savedAt: t0.addingTimeInterval(-86_400), source: "This iPhone",
                  placeKey: "lan:net:10.0.0.0/24", placeLabel: "10.0.0.0/24",
                  connections: [SavedConnection(viaVpn: false, viaCellular: true, snapshot: mobile)]),
        ]
    }

    static func importedEntry() -> HistoryEntry {
        var shared = entry(importedID, kind: .lan, savedAt: t0.addingTimeInterval(-3_600), source: "Other iPhone",
                           placeKey: "lan:net:10.0.0.0/24", placeLabel: "10.0.0.0/24",
                           lan: [SavedLAN(LANDevice(ipAddress: "10.0.0.2", firstSeen: t0, lastSeen: t0))])
        shared.importedFrom = "Other iPhone"
        return shared
    }

    /// The 1.2 settings, in a scratch suite loaded from `defaults.plist`.
    static func savedDefaults() throws -> UserDefaults {
        let data = try fixture("defaults.plist")
        let values = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.setPersistentDomain(values, forName: suite)
        return defaults
    }
}

extension HistoryStoreTests {
    /// The real load path: 1.2's `probelab-history.json` in Application Support, opened by a fresh store. In this
    /// serialized suite because it swaps the file the other store tests write.
    @Test func opensTheVersion12HistoryFile() throws {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let file = base.appendingPathComponent("probelab-history.json")
        let previous = try? Data(contentsOf: file)
        defer {
            if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) }
        }
        try Version12DataTests.fixture("probelab-history.json").write(to: file)

        let store = HistoryStore()
        Version12DataTests.checkHistory(store.entries, imported: true)
    }

    /// Deleting one tab's part of a saved session: the home network's checks go from the Internet tab, its
    /// devices stay on the Network tab, and the file still opens.
    @Test func deletesOneTabOfASavedSession() throws {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let file = base.appendingPathComponent("probelab-history.json")
        let previous = try? Data(contentsOf: file)
        defer {
            if let previous { try? previous.write(to: file) } else { try? FileManager.default.removeItem(at: file) }
        }
        try Version12DataTests.fixture("probelab-history.json").write(to: file)

        let store = HistoryStore()
        store.delete(Version12DataTests.homeID, area: .internet)
        // The mobile session held only a check: it goes.
        store.delete(Version12DataTests.mobileID, area: .internet)
        let reopened = HistoryStore()
        let home = try #require(reopened.entries.first { $0.id == Version12DataTests.homeID })
        #expect(home.connections.isEmpty)
        #expect(home.lan.count == 2)
        #expect(home.placeLabel == "Home")
        #expect(!reopened.entries.contains { $0.id == Version12DataTests.mobileID })
        #expect(reopened.entries.forArea(.internet).isEmpty)
        #expect(reopened.entries.count == 3)
    }
}
