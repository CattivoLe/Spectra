import Foundation

/// A stand-in for the Cardputer: produces the same wire messages from a fixed
/// set of made-up networks whose signal drifts, so the app can be tried and
/// developed without the hardware (and in the simulator, which has no
/// Bluetooth).
final class DemoSensor {
    var interval = 30 {
        didSet { schedule() }
    }

    private let emit: (Data) -> Void
    private var timer: Timer?
    private var scanID: UInt16 = 0
    private var networks = DemoSensor.makeNetworks()
    private let demoClients = DemoSensor.makeClients()
    private let demoProbes = DemoSensor.makeProbes()
    private let demoDeauths = DemoSensor.makeDeauths()
    private var demoBattery = 72

    init(emit: @escaping (Data) -> Void) {
        self.emit = emit
    }

    func scan() {
        scanID &+= 1
        emit(SensorProtocol.encode(.scanStarted(scanID: scanID)))
        var apSent = 0
        for index in networks.indices {
            networks[index].drift()
            guard let reading = networks[index].reading else { continue }
            emit(SensorProtocol.encode(.accessPoint(scanID: scanID, reading: reading)))
            apSent += 1
        }
        var staSent = 0
        for client in demoClients {
            guard Double.random(in: 0...1) > 0.15 else { continue }
            var drifted = client
            drifted.rssi += Int.random(in: -4...4)
            emit(SensorProtocol.encode(.station(scanID: scanID, client: drifted)))
            staSent += 1
        }
        var probeSent = 0
        for probe in demoProbes {
            guard Double.random(in: 0...1) > 0.3 else { continue }
            var drifted = probe
            drifted.rssi += Int.random(in: -4...4)
            emit(SensorProtocol.encode(.probeReq(scanID: scanID, probe: drifted)))
            probeSent += 1
        }
        #if DEBUG && targetEnvironment(simulator)
        // The pictures show the list of networks, not an attack that comes and goes at random.
        let quiet = ScreenshotDemo.isOn
        #else
        let quiet = false
        #endif
        for event in demoDeauths where !quiet {
            guard Double.random(in: 0...1) > 0.7 else { continue }
            emit(SensorProtocol.encode(.deauth(scanID: scanID, event: event)))
        }
        // Reveal the hidden network's SSID ~80% of the time.
        if Double.random(in: 0...1) > 0.2 {
            let hiddenBSSID = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x77, 0xA7])
            emit(SensorProtocol.encode(.ssidReveal(
                scanID: scanID, bssid: hiddenBSSID, rssi: -76, ssid: "HiddenCam_Stream"
            )))
        }
        // Traffic volume per active AP.
        for (index, network) in networks.enumerated() {
            guard network.reading != nil else { continue }
            let isHotspot = network.base.ssid?.hasPrefix("iPhone") == true
                || network.base.ssid?.hasPrefix("DIRECT") == true
            let bssid = BSSID(bytes: [
                isHotspot ? 0x7A : 0x50, 0xC7, 0xBF, 0x1E,
                UInt8(index * 17), UInt8(0xA0 + index),
            ])
            let base: UInt32 = switch index {
            case 0: 185_000  // Home — active
            case 7: 42_000  // Hidden cam
            default: UInt32.random(in: 200...6_000)
            }
            let jitter = Int32.random(in: -Int32(base / 5)...Int32(base / 5))
            let bytes = UInt32(clamping: Int64(base) + Int64(jitter))
            let packets = Int(bytes / UInt32.random(in: 400...1200))
            emit(SensorProtocol.encode(.traffic(
                scanID: scanID, bssid: bssid, bytes: bytes, packets: packets
            )))
        }
        // What each client sends. Two keep a feed going: the camera of the LAN demo, and one on the hidden network.
        let senders = DemoSensor.makeSenders()
        for sender in senders {
            emit(SensorProtocol.encode(.clientTraffic(scanID: scanID, traffic: sender)))
        }
        emitVendorInfo()
        demoBattery = min(100, max(8, demoBattery + Int.random(in: -1...1)))
        emit(SensorProtocol.encode(.battery(scanID: scanID, level: demoBattery, isCharging: demoBattery < 25)))
        emit(SensorProtocol.encode(.scanFinished(
            scanID: scanID, count: apSent,
            duration: .milliseconds(4800),
            stationCount: staSent,
            probeCount: probeSent,
            clientCount: senders.count
        )))
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func schedule() {
        stop()
        guard interval > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
    }

    private struct DemoNetwork {
        var base: AccessPointReading
        var centre: Int
        var current: Double
        /// Chance of being missed in a scan, as weak networks often are.
        var flakiness: Double

        var reading: AccessPointReading? {
            guard Double.random(in: 0...1) >= flakiness else { return nil }
            var reading = base
            reading.rssi = Int(current.rounded())
            return reading
        }

        mutating func drift() {
            current += Double.random(in: -3...3)
            current += (Double(centre) - current) * 0.3
        }
    }

    /// WPS names for a couple of the made-up access points.
    private func emitVendorInfo() {
        let entries: [(Int, String, String)] = [
            (2, "Keenetic Extra", "Keenetic"),
            (3, "Archer C6", "TP-Link"),
        ]
        for (index, name, maker) in entries {
            let bssid = BSSID(bytes: [
                0x50, 0xC7, 0xBF, 0x1E, UInt8(index * 17), UInt8(0xA0 + index),
            ])
            emit(SensorProtocol.encode(.vendorIE(
                scanID: scanID, bssid: bssid, deviceName: name, manufacturer: maker
            )))
        }
    }

    private static func makeNetworks() -> [DemoNetwork] {
        let specs: [(String, Int, SecondaryChannel, AuthMode, Capabilities, Int)] = [
            ("Home", 6, .none, .wpa2WPA3PSK, [.b, .g, .n, .ax], -42),
            ("Home-Guest", 6, .none, .wpa2PSK, [.b, .g, .n, .ax], -44),
            ("Keenetic-4120", 1, .above, .wpa2PSK, [.b, .g, .n], -61),
            ("TP-Link_2.4GHz_7F21", 11, .none, .wpaWPA2PSK, [.b, .g, .n, .wps], -67),
            ("MGTS_GPON_8812", 3, .none, .wpa2PSK, [.b, .g, .n], -72),
            ("Coffee Corner", 9, .below, .open, [.b, .g, .n], -76),
            ("DIRECT-5B-HP OfficeJet", 6, .none, .wpa2PSK, [.g, .n], -79),
            ("", 11, .none, .wpa2PSK, [.b, .g, .n], -81),
            ("iPhone 15", 1, .none, .wpa3PSK, [.b, .g, .n, .ax], -83),
            ("Rostelecom_A2", 13, .none, .wep, [.b, .g], -88),
            // What an ESP32-C5 adds: the 5 GHz band.
            ("Home-5G", 36, .above, .wpa2WPA3PSK, [.n, .ax], -55),
            ("Keenetic-4120-5G", 44, .none, .wpa2PSK, [.n], -66),
            ("Office_5G", 149, .above, .wpa2PSK, [.n, .ax], -74),
        ]
        return specs.enumerated().map { index, spec in
            let (ssid, channel, secondary, auth, caps, rssi) = spec
            let isHotspot = ssid.hasPrefix("iPhone") || ssid.hasPrefix("DIRECT")
            let bssid = BSSID(bytes: [
                isHotspot ? 0x7A : 0x50, 0xC7, 0xBF, 0x1E, UInt8(index * 17), UInt8(0xA0 + index),
            ])
            let cipher: Cipher = auth == .open ? .none : auth == .wep ? Cipher(rawValue: 2) : .ccmp
            let base = AccessPointReading(
                bssid: bssid,
                rssi: rssi,
                channel: channel,
                secondaryChannel: secondary,
                auth: auth,
                pairwiseCipher: cipher,
                groupCipher: auth == .wpaWPA2PSK ? .tkip : cipher,
                capabilities: caps,
                countryCode: isHotspot ? nil : "RU",
                ssidBytes: Data(ssid.utf8)
            )
            let flakiness = rssi < -80 ? 0.35 : rssi < -70 ? 0.1 : 0
            return DemoNetwork(base: base, centre: rssi, current: Double(rssi), flakiness: flakiness)
        }
    }

    private static func makeDeauths() -> [DeauthEvent] {
        let apBSSID = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x00, 0xA0])
        let broadcast = BSSID(bytes: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        let attacker = BSSID(bytes: [0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x01])
        let victim = BSSID(bytes: [0xF0, 0x18, 0x98, 0x01, 0x02, 0x03])
        return [
            DeauthEvent(source: attacker, target: broadcast, bssid: apBSSID,
                        reason: 7, rssi: -45, channel: 6, count: 24),
            DeauthEvent(source: attacker, target: victim, bssid: apBSSID,
                        reason: 1, rssi: -47, channel: 6, count: 8),
        ]
    }

    private static func makeSenders() -> [ClientTraffic] {
        let home = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x00, 0xA0])
        let hidden = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x77, 0xA7])
        func sender(_ mac: [UInt8], _ bssid: BSSID, channel: Int, rssi: Int, up: ClosedRange<UInt32>, frame: UInt32, down: UInt32, busy: Int) -> ClientTraffic {
            let bytes = UInt32.random(in: up)
            return ClientTraffic(mac: BSSID(bytes: mac), bssid: bssid, channel: channel, rssi: rssi + Int.random(in: -3...3),
                                 listenMs: 1250, upBytes: bytes, upFrames: Int(bytes / frame), downBytes: down,
                                 downFrames: Int(down / 120), busySlots: busy)
        }
        return [
            sender([0x44, 0x19, 0xB6, 0x10, 0x20, 0x30], home, channel: 6, rssi: -57, up: 180_000...260_000, frame: 1300, down: 9_000, busy: 13),
            sender([0x30, 0xAE, 0xA4, 0x66, 0x01, 0x7C], hidden, channel: 11, rssi: -71, up: 60_000...90_000, frame: 1300, down: 4_000, busy: 12),
            // A phone loading pages: acknowledgements up, the pages down.
            sender([0xF0, 0x18, 0x98, 0x01, 0x02, 0x03], home, channel: 6, rssi: -38, up: 6_000...12_000, frame: 100, down: 140_000, busy: 8),
        ]
    }

    private static func makeProbes() -> [ProbeRequest] {
        let mac1 = BSSID(bytes: [0x7A, 0x55, 0x66, 0x1F, 0x20, 0x21])
        let mac2 = BSSID(bytes: [0x7E, 0x77, 0x88, 0x22, 0x23, 0x24])
        let mac3 = BSSID(bytes: [0xF0, 0x18, 0x98, 0x01, 0x02, 0x03])
        let mac4 = BSSID(bytes: [0x08, 0x08, 0xC2, 0x0A, 0x0B, 0x0C])
        let mac5 = BSSID(bytes: [0x7A, 0xAA, 0xBB, 0x30, 0x31, 0x32])
        return [
            ProbeRequest(mac: mac1, rssi: -72, ssid: "Sheraton_WiFi", channel: 1),
            ProbeRequest(mac: mac1, rssi: -72, ssid: "Home-5G", channel: 6),
            ProbeRequest(mac: mac1, rssi: -74, ssid: nil, channel: 11),
            ProbeRequest(mac: mac2, rssi: -80, ssid: "FreeWiFi_Airport", channel: 1),
            ProbeRequest(mac: mac2, rssi: -80, ssid: "AndroidAP", channel: 6),
            ProbeRequest(mac: mac3, rssi: -36, ssid: "Home", channel: 6),
            ProbeRequest(mac: mac4, rssi: -53, ssid: "Home", channel: 6),
            ProbeRequest(mac: mac4, rssi: -54, ssid: "Office_Corp", channel: 1),
            ProbeRequest(mac: mac4, rssi: -55, ssid: "Starbucks", channel: 11),
            ProbeRequest(mac: mac5, rssi: -68, ssid: "Airbnb_Guest", channel: 1),
            ProbeRequest(mac: mac5, rssi: -69, ssid: "Holiday_Inn", channel: 6),
            ProbeRequest(mac: mac5, rssi: -70, ssid: "eduroam", channel: 11),
        ]
    }

    /// Made-up client devices associated with the demo APs, plus a few probing ones.
    private static func makeClients() -> [WiFiClient] {
        // BSSIDs of the demo APs, for reference.
        let homeBSSID = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x00, 0xA0])
        let guestBSSID = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x11, 0xA1])
        let keeneticBSSID = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x22, 0xA2])
        let tplinkBSSID = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x33, 0xA3])
        let coffeeBSSID = BSSID(bytes: [0x50, 0xC7, 0xBF, 0x1E, 0x55, 0xA5])

        return [
            // Connected to Home
            WiFiClient(mac: BSSID(bytes: [0xF0, 0x18, 0x98, 0x01, 0x02, 0x03]), apBSSID: homeBSSID, rssi: -38, isAssociated: true),  // Apple device
            WiFiClient(mac: BSSID(bytes: [0x3C, 0x22, 0xFB, 0x04, 0x05, 0x06]), apBSSID: homeBSSID, rssi: -51, isAssociated: true),  // Apple device
            WiFiClient(mac: BSSID(bytes: [0x48, 0xD6, 0xD5, 0x07, 0x08, 0x09]), apBSSID: homeBSSID, rssi: -62, isAssociated: true),  // Google
            WiFiClient(mac: BSSID(bytes: [0x08, 0x08, 0xC2, 0x0A, 0x0B, 0x0C]), apBSSID: homeBSSID, rssi: -55, isAssociated: true),  // Samsung
            WiFiClient(mac: BSSID(bytes: [0x44, 0x19, 0xB6, 0x10, 0x20, 0x30]), apBSSID: homeBSSID, rssi: -57, isAssociated: true),  // Hikvision camera
            // Connected to Home-Guest
            WiFiClient(mac: BSSID(bytes: [0x7A, 0x12, 0x34, 0x0D, 0x0E, 0x0F]), apBSSID: guestBSSID, rssi: -48, isAssociated: true),  // randomised
            // Connected to Keenetic
            WiFiClient(mac: BSSID(bytes: [0x30, 0xAE, 0xA4, 0x10, 0x11, 0x12]), apBSSID: keeneticBSSID, rssi: -65, isAssociated: true),  // Espressif
            WiFiClient(mac: BSSID(bytes: [0xB8, 0x27, 0xEB, 0x13, 0x14, 0x15]), apBSSID: keeneticBSSID, rssi: -71, isAssociated: true),  // Raspberry Pi
            // Connected to TP-Link
            WiFiClient(mac: BSSID(bytes: [0x68, 0x54, 0xFD, 0x16, 0x17, 0x18]), apBSSID: tplinkBSSID, rssi: -70, isAssociated: true),  // Amazon
            // Connected to Coffee Corner
            WiFiClient(mac: BSSID(bytes: [0x7E, 0xAA, 0xBB, 0x19, 0x1A, 0x1B]), apBSSID: coffeeBSSID, rssi: -78, isAssociated: true),  // randomised
            WiFiClient(mac: BSSID(bytes: [0x7E, 0xCC, 0xDD, 0x1C, 0x1D, 0x1E]), apBSSID: coffeeBSSID, rssi: -80, isAssociated: true),  // randomised
            // Probing (not associated with any AP)
            WiFiClient(mac: BSSID(bytes: [0x7A, 0x55, 0x66, 0x1F, 0x20, 0x21]), apBSSID: nil, rssi: -74, isAssociated: false),
            WiFiClient(mac: BSSID(bytes: [0x7E, 0x77, 0x88, 0x22, 0x23, 0x24]), apBSSID: nil, rssi: -82, isAssociated: false),
        ]
    }
}
