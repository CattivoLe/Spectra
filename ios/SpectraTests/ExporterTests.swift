import Foundation
import Testing
@testable import Spectra

struct ExporterTests {
    private func ap(
        bssid: [UInt8], ssid: String, rssi: Int, channel: Int,
        auth: AuthMode, cipher: Cipher = .ccmp
    ) -> AccessPointReading {
        AccessPointReading(
            bssid: BSSID(bytes: bssid), rssi: rssi, channel: channel,
            secondaryChannel: .none, auth: auth, pairwiseCipher: cipher,
            groupCipher: cipher, capabilities: [.n], countryCode: nil,
            ssidBytes: Data(ssid.utf8)
        )
    }

    private func network(_ reading: AccessPointReading) -> TrackedNetwork {
        TrackedNetwork(latest: reading, firstSeen: .distantPast, lastSeen: .distantPast, samples: [])
    }

    private func locatedEntry() -> HistoryEntry {
        HistoryEntry(
            kind: .networks,
            savedAt: Date(timeIntervalSince1970: 1_700_000_000),
            source: "Sensor",
            networks: [
                network(ap(bssid: [0xAA, 0xBB, 0xCC, 0x11, 0x22, 0x33], ssid: "HomeNet", rssi: -55, channel: 6, auth: .wpa2PSK)),
                network(ap(bssid: [0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x01], ssid: "Open Café", rssi: -70, channel: 11, auth: .open)),
            ],
            latitude: 55.751244,
            longitude: 37.618423
        )
    }

    @Test func wigleHasHeaderAndWifiRows() {
        let csv = Exporter.wigle(from: [locatedEntry()])
        let lines = csv.split(separator: "\n").map(String.init)
        #expect(lines[0].hasPrefix("WigleWifi-1.6"))
        #expect(lines[1] == "MAC,SSID,AuthMode,FirstSeen,Channel,RSSI,CurrentLatitude,CurrentLongitude,AltitudeMeters,AccuracyMeters,Type")
        #expect(lines.contains { $0.contains("AA:BB:CC:11:22:33") && $0.contains("HomeNet") && $0.contains("[WPA2-PSK-CCMP][ESS]") && $0.contains("WIFI") })
        #expect(lines.contains { $0.contains("55.7512440,37.6184230") })
    }

    @Test func wigleSkipsUnlocatedEntries() {
        var entry = locatedEntry()
        entry.latitude = nil
        entry.longitude = nil
        let csv = Exporter.wigle(from: [entry])
        // Header + column line only, no data rows.
        #expect(csv.split(separator: "\n").count == 2)
    }

    @Test func csvEscapesCommasAndListsEveryKind() {
        let csv = Exporter.csv(from: [locatedEntry()])
        #expect(csv.contains("kind,saved_at,source,latitude,longitude"))
        #expect(csv.contains("wifi,"))
        #expect(csv.contains("AA:BB:CC:11:22:33"))
        // "Open Café" has no comma, but a quoted SSID with a comma must survive.
        let comma = network(ap(bssid: [1, 2, 3, 4, 5, 6], ssid: "a,b", rssi: -40, channel: 1, auth: .open))
        let entry = HistoryEntry(kind: .networks, savedAt: Date(), source: "s", networks: [comma])
        #expect(Exporter.csv(from: [entry]).contains("\"a,b\""))
    }

    @Test func kmlPlacemarksOnlyForLocated() {
        var unlocated = locatedEntry()
        unlocated.latitude = nil
        unlocated.longitude = nil
        let kml = Exporter.kml(from: [locatedEntry(), unlocated])
        #expect(kml.contains("<kml"))
        // One placemark for the located entry; coordinates are lon,lat.
        #expect(kml.components(separatedBy: "<Placemark>").count - 1 == 1)
        #expect(kml.contains("37.6184230,55.7512440,0"))
    }

    /// The columns of the Android app come first, and none that version 1.2 of the App Store edition wrote is gone.
    @Test func csvKeepsItsColumns() {
        let columns = Exporter.csv(from: []).split(separator: "\n")[0].split(separator: ",").map(String.init)
        #expect(columns.starts(with: ["kind", "saved_at", "source", "latitude", "longitude", "identifier", "name", "rssi", "channel", "security", "vendor", "notes"]))
        #expect(Set(columns).isSuperset(of: ["kind", "saved_at", "source", "identifier", "name", "rssi", "vendor", "notes", "services", "payload", "details"]))
    }

    @Test func csvNamesTheRouteAndTheAccessVerdict() {
        var snapshot = LinkSnapshot()
        snapshot.status = .online
        snapshot.access = AccessReport(
            open: [ResourceReach(host: "www.google.com", ok: true, millis: 40), ResourceReach(host: "github.com", ok: true, millis: 50)],
            listed: [],
            blocked: [ResourceReach(host: "www.youtube.com", ok: false, millis: nil), ResourceReach(host: "x.com", ok: false, millis: nil)]
        )
        let entry = HistoryEntry(kind: .lan, savedAt: .now, source: "iPhone",
                                 connections: [SavedConnection(viaVpn: false, viaCellular: true, snapshot: snapshot)])
        let row = Exporter.csv(from: [entry]).split(separator: "\n").map(String.init).first { $0.hasPrefix("connection,") }
        #expect(row?.contains("via cellular") == true)
        #expect(row?.contains("access filtered; not opening www.youtube.com/x.com") == true)
    }

    @Test func csvCarriesRawBytesAndProfiles() {
        let tag = BLEDevice(id: UUID(), rssi: -70, seen: .now)
        tag.companyID = 0x004C
        tag.manufacturerPayload = Data([0x12, 0x02, 0x00, 0x00])
        tag.serviceData = [BLEServiceData(uuid: "FD6F", name: nil, data: Data([0xAB, 0xCD]))]
        let camera = LANDevice(
            ipAddress: "192.168.1.60",
            openPorts: [.init(number: 554, service: "RTSP")],
            services: [ServiceAdvertisement(type: "_http._tcp", name: "Front door", model: nil)],
            portsScanned: true,
            profile: LANProfile(
                upnp: UPnPIdentity(friendlyName: "Front door", manufacturer: "Hikvision", model: "DS-2CD", deviceType: nil, server: nil),
                inbound: [PortMapping(externalPort: 8080, internalPort: 80, internalClient: "192.168.1.60", proto: "TCP", description: nil, enabled: true, leaseSeconds: 0, remoteHost: nil)]
            )
        )
        let entry = HistoryEntry(kind: .lan, savedAt: .now, source: "iPhone", lan: [SavedLAN(camera)], bluetooth: [SavedBLE(tag)])
        let csv = Exporter.csv(from: [entry])
        #expect(csv.contains(",4C0012020000,"), "company id then the manufacturer bytes")
        #expect(csv.contains("FD6F=ABCD"))
        #expect(csv.contains("upnp Front door / Hikvision / DS-2CD"))
        #expect(csv.contains("forwarded from internet TCP 8080->80"))
        #expect(csv.contains("_http._tcp Front door"))
    }
}
