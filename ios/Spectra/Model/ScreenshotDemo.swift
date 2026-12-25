#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Made-up results for the App Store screenshots (`Tools/screenshots.sh` launches the app with `-screenshotDemo YES`).
/// A real check or traceroute would publish the provider, city and public address of whoever takes them. Addresses are
/// from the documentation ranges. Debug builds in the simulator only, where the network list and the sensor are made up
/// anyway (`LANScanner.loadDemo`, `DemoSensor`).
enum ScreenshotDemo {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "screenshotDemo") }

    static let traceTarget = "example.org"
    /// The board the made-up sensor stands for.
    static let sensorName = "Spectra C5"

    static let trace = LocalTrace(target: "198.51.100.80", hops: [
        TraceHop(address: "192.168.1.1", millis: 2, name: "router.lan"),
        TraceHop(address: "203.0.113.1", millis: 6, name: "gw.ams.example.net"),
        TraceHop(address: "203.0.113.14", millis: 9, name: "core1.ams.example.net"),
        TraceHop(address: "203.0.113.42", millis: 14, name: "lon2.example.net"),
        TraceHop(address: nil, millis: nil),
        TraceHop(address: "198.51.100.6", millis: 82, name: "nyc1.example.net"),
        TraceHop(address: "198.51.100.80", millis: 84, name: "example.org"),
    ], unavailable: false)

    static let places: [String: HopPlace] = [
        "203.0.113.1": HopPlace(latitude: 52.37, longitude: 4.90, city: "Amsterdam", countryCode: "NL", isp: "Example Net"),
        "203.0.113.14": HopPlace(latitude: 52.37, longitude: 4.90, city: "Amsterdam", countryCode: "NL", isp: "Example Net"),
        "203.0.113.42": HopPlace(latitude: 51.51, longitude: -0.13, city: "London", countryCode: "GB", isp: "Example Net"),
        "198.51.100.6": HopPlace(latitude: 40.71, longitude: -74.01, city: "New York", countryCode: "US", isp: "Example Net"),
        "198.51.100.80": HopPlace(latitude: 40.71, longitude: -74.01, city: "New York", countryCode: "US", isp: "Example Net"),
    ]

    /// A finished connection check. The certificates are read for real: they belong to public sites.
    static func report() async -> LinkSnapshot {
        var s = LinkSnapshot()
        s.status = .online
        s.gateway = ProbeResult(name: "192.168.1.1", ok: true, millis: 2)
        s.dns = ProbeResult(name: "one.one.one.one", ok: true, millis: 14)
        s.web = ProbeResult(name: "1.1.1.1", ok: true, millis: 9)
        s.external = ExternalAddress(ip: "203.0.113.17", countryCode: "NL", city: "Amsterdam", isp: "Example Net", asn: "AS64500", colo: "AMS", warp: false)
        var speed = SpeedSample()
        speed.latencyMs = 9
        speed.downBps = 214_000_000
        speed.upBps = 96_000_000
        speed.server = "speed.cloudflare.com"
        s.speed = speed
        func reach(_ hosts: [String], from: Int) -> [ResourceReach] {
            hosts.enumerated().map { ResourceReach(host: $1, ok: true, millis: from + $0 * 7) }
        }
        s.access = AccessReport(open: reach(AccessCheck.openHosts, from: 18), listed: reach(AccessCheck.listedHosts, from: 41),
                                blocked: reach(AccessCheck.blockedHosts, from: 22))
        s.resolver = DNSReport(configured: ["192.168.1.1"], resolverIP: "203.0.113.53", resolverName: "Example Net", resolverCountry: "NL",
                               liesAboutMissingNames: false, dohReachable: true, dotReachable: true)
        let regions = [("US", "www.usa.gov", 92), ("DE", "www.denic.de", 15), ("NL", "www.ripe.net", 8), ("GB", "www.gov.uk", 14),
                       ("FR", "www.afnic.fr", 19), ("JP", "www.yahoo.co.jp", 231), ("KR", "www.naver.com", 246), ("BR", "registro.br", 204),
                       ("IN", "www.nic.in", 138), ("AU", "www.abc.net.au", 268), ("SG", "www.sgnic.sg", 172)]
        s.regions = regions.map { RegionReach(code: $0.0, host: $0.1, ok: true, millis: $0.2) }
        s.abroad = [("DE", "Frankfurt", 12), ("GB", "London", 16), ("US", "New York", 88), ("JP", "Tokyo", 229), ("BR", "Sao Paulo", 201)]
            .map { AbroadView(code: $0.0, city: $0.1, ok: true, millis: $0.2) }
        s.localTrace = LocalTrace(target: "1.1.1.1", hops: Array(trace.hops.prefix(3)) + [TraceHop(address: "1.1.1.1", millis: 9, name: "one.one.one.one")], unavailable: false)
        var seen: [TLSObservation] = []
        for reference in TLSInspector.references {
            seen.append(TLSInspector.observe(reference, report: await SiteProbe.certificate(host: reference.host)))
        }
        s.tls = TLSCheck(observations: seen)
        return s
    }

    /// Bluetooth advertisements, the same devices as in the Android app's `DemoMode`.
    static let bluetooth: [(id: UUID, rssi: Int, fields: BLEFields)] = [
        device(1, -61, name: "Galaxy Watch6 (3F2A)", maker: [0x75, 0x00, 0x01, 0x00, 0x02, 0x00, 0x01]),
        device(2, -74, name: "Polar H10 7A1B2C3D", maker: [0x6B, 0x00, 0x33, 0x1E, 0x00], service: "180D"),
        device(3, -79, name: "JBL Flip 6", maker: [0x57, 0x00, 0x00, 0x00, 0x01]),
        // A Tile tag.
        device(4, -67, data: ["FEED": Data([0x02, 0x00, 0x5A, 0x31, 0x7C, 0x09])]),
        device(5, -88, name: "Mi Smart Band 8", maker: [0x8F, 0x03, 0x00, 0x01]),
        device(6, -48, name: "WH-1000XM5", maker: [0x2D, 0x01, 0x04, 0x00]),
        device(7, -70, name: "LYWSD03MMC", service: "181A"),
    ]

    private static func device(_ number: Int, _ rssi: Int, name: String? = nil, maker: [UInt8]? = nil, service: String? = nil,
                               data: [String: Data] = [:]) -> (id: UUID, rssi: Int, fields: BLEFields) {
        let id = UUID(uuidString: String(format: "%02X4E7D21-0000-4000-8000-000000000000", 0x5A + number * 17))!
        return (id, rssi, BLEFields(localName: name, manufacturerData: maker.map { Data($0) }, serviceUUIDs: service.map { [$0] } ?? [],
                                    overflowServiceUUIDs: [], solicitedServiceUUIDs: [], serviceData: data, txPower: nil, isConnectable: true))
    }
}
#endif
