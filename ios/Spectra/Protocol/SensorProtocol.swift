import CoreBluetooth
import Foundation

/// The BLE contract with the Cardputer firmware. docs/protocol.md is the
/// source of truth; keep the two in step.
nonisolated enum SensorProtocol {
    static let version = 15
    /// The first version that finds hardware addresses and wakes computers. 11 is not released.
    static let lanHelpVersion = 12
    /// The first version with roles: a sensor scans, or it is a trap on one network. The trap itself is the Full
    /// edition's (Editions/Full/Trap); messages 0x29, 0x2A and 0x2E are decoded there.
    /// 13 had them too and was never released: it obeyed any phone nearby.
    static let roleVersion = 14
    /// The first version whose trap sends notices through ntfy.
    static let ntfyVersion = 15
    /// The write that ends the watch and gives the radio back to the scans (v13).
    static let backToScanning = Data([0x12, 0x00])

    static let service = CBUUID(string: "53500001-8F2D-4B6A-9C1E-737065637472")
    static let info = CBUUID(string: "53500002-8F2D-4B6A-9C1E-737065637472")
    static let control = CBUUID(string: "53500003-8F2D-4B6A-9C1E-737065637472")
    static let results = CBUUID(string: "53500004-8F2D-4B6A-9C1E-737065637472")
    static let firmware = CBUUID(string: "53500005-8F2D-4B6A-9C1E-737065637472")

    enum Command {
        case scanOnce
        case setInterval(seconds: Int)
        case ackSaved(captureID: UInt32)
        case scanLoRa
        /// Store a network the phone already trusts. The sensor also stores one after its own join succeeds.
        case rememberWifi(ssid: String, password: String)
        case forgetWifi(ssid: String)
        /// This phone's system name, shown on the sensor while the link is up.
        case setPeer(name: String)
        /// The sensor's uploaded batch is stored. The sensor deletes that batch.
        case ackKnown
        /// The next rememberWifi commands replace the list on the sensor.
        case resetKnown
        /// Pin the radio to one channel and stream raw frames (`0x24`). A BSSID
        /// filter is optional; without it the sensor sends everything on the channel.
        case startRawCapture(channel: Int, bssid: BSSID?)
        /// Stop the raw-frame stream.
        case stopRawCapture
        /// How the sensor announces findings on its own (v9). Both off is the silent mode.
        case setAlerts(sound: Bool, light: Bool)
        /// Addresses the sensor flags in its own Wi-Fi and Bluetooth scans (v9).
        /// Replaces the list; the sensor keeps the first 32.
        case setWatch(addresses: [BSSID])
        /// Which hardware addresses answer at these IPs (v12); the answer is `0x27`. `ssid` is the network to join
        /// when the sensor is on none, "" for "do not join".
        case findAddresses(id: UInt8, ssid: String, ips: [String])
        /// Send the Wake-on-LAN packet (v12); the answer is `0x28`.
        case wake(id: UInt8, ssid: String, address: MACAddress, last: String)

        var data: Data {
            switch self {
            case .scanOnce:
                return Data([0x01])
            case .setInterval(let seconds):
                return Data([0x02, UInt8(clamping: seconds)])
            case .scanLoRa:
                return Data([0x04])
            case .ackSaved(let captureID):
                return Data([
                    0x03,
                    UInt8(captureID & 0xFF),
                    UInt8((captureID >> 8) & 0xFF),
                    UInt8((captureID >> 16) & 0xFF),
                    UInt8((captureID >> 24) & 0xFF),
                ])
            case .rememberWifi(let ssid, let password):
                return Self.wifiCreds(0x05, ssid: ssid, password: password)
            case .forgetWifi(let ssid):
                return Self.wifiCreds(0x06, ssid: ssid, password: nil)
            case .setPeer(let name):
                var data = Data([0x07])
                data.append(contentsOf: name.utf8.prefix(31))
                return data
            case .ackKnown:
                return Data([0x08])
            case .resetKnown:
                return Data([0x09])
            case .startRawCapture(let channel, let bssid):
                var data = Data([0x0A, UInt8(clamping: channel), bssid == nil ? 0 : 0x01])
                data.append(contentsOf: bssid?.bytes ?? [0, 0, 0, 0, 0, 0])
                return data
            case .stopRawCapture:
                return Data([0x0B])
            case .setAlerts(let sound, let light):
                return Data([0x0C, (sound ? 0x01 : 0) | (light ? 0x02 : 0)])
            case .setWatch(let addresses):
                let kept = addresses.filter { $0.bytes.count == 6 }.prefix(32)
                var data = Data([0x0D, UInt8(kept.count)])
                for address in kept {
                    data.append(contentsOf: address.bytes)
                }
                return data
            case .findAddresses(let id, let ssid, let ips):
                let asked = ips.compactMap(parseIP).prefix(LANHelp.atOnce)
                var data = Self.lanHelp(0x10, id: id, ssid: ssid)
                data.append(UInt8(asked.count))
                for ip in asked { data.append(contentsOf: Self.octets(ip)) }
                return data
            case .wake(let id, let ssid, let address, let last):
                var data = Self.lanHelp(0x11, id: id, ssid: ssid)
                data.append(contentsOf: address.bytes)
                data.append(contentsOf: Self.octets(parseIP(last) ?? 0))
                return data
            }
        }

        private static func lanHelp(_ command: UInt8, id: UInt8, ssid: String) -> Data {
            // A name that does not fit is no name: half of it is another network.
            let name = ssid.utf8.count <= 32 ? Data(ssid.utf8) : Data()
            return Data([command, id, UInt8(name.count)]) + name
        }

        private static func octets(_ ip: UInt32) -> [UInt8] {
            [UInt8(ip >> 24), UInt8(ip >> 16 & 0xFF), UInt8(ip >> 8 & 0xFF), UInt8(ip & 0xFF)]
        }

        /// A watch-list id the sensor can match: `AA:BB:CC:DD:EE:FF`. CoreBluetooth
        /// identifiers are not addresses, so those give nil.
        static func address(fromWatchID id: String) -> BSSID? {
            let parts = id.split(separator: ":")
            guard parts.count == 6 else { return nil }
            let bytes = parts.compactMap { $0.count == 2 ? UInt8($0, radix: 16) : nil }
            return bytes.count == 6 ? BSSID(bytes: bytes) : nil
        }

        private static func wifiCreds(_ command: UInt8, ssid: String, password: String?) -> Data {
            let name = Data(ssid.utf8.prefix(32))
            var data = Data([command, UInt8(name.count)])
            data.append(name)
            if let password {
                let secret = Data(password.utf8.prefix(64))
                data.append(UInt8(secret.count))
                data.append(secret)
            }
            return data
        }
    }

    /// One row of a capture the Cardputer stored and is uploading.
    struct SavedRecord: Equatable {
        enum Kind: UInt8 {
            case networks = 1
            case lan = 2
            case bluetooth = 3
            case lora = 4
        }

        var kind: Kind
        var captureID: UInt32
        var unix: UInt32
        var index: Int
        var total: Int
        var title: String
        var detail: String
        var trailing: String
    }

    enum Message: Equatable {
        case scanStarted(scanID: UInt16)
        case accessPoint(scanID: UInt16, reading: AccessPointReading)
        /// `clientCount`: how many `clientTraffic` records came with the scan, nil from a sensor that sends none.
        case scanFinished(scanID: UInt16, count: Int, duration: Duration, stationCount: Int, probeCount: Int, clientCount: Int? = nil)
        case station(scanID: UInt16, client: WiFiClient)
        case probeReq(scanID: UInt16, probe: ProbeRequest)
        case deauth(scanID: UInt16, event: DeauthEvent)
        case ssidReveal(scanID: UInt16, bssid: BSSID, rssi: Int, ssid: String)
        case traffic(scanID: UInt16, bssid: BSSID, bytes: UInt32, packets: Int)
        case vendorIE(scanID: UInt16, bssid: BSSID, deviceName: String, manufacturer: String)
        case battery(scanID: UInt16, level: Int, isCharging: Bool)
        case lora(scanID: UInt16, device: LoRaDevice)
        case loraScan(scanID: UInt16, started: Bool, count: Int, durationMs: Int)
        case loraProgress(scanID: UInt16, freqKHz: UInt32, spreadingFactor: Int, step: Int, total: Int)
        case savedPosition(captureID: UInt32, latitude: Double, longitude: Double)
        case gps(valid: Bool, latitude: Double, longitude: Double, satellites: Int)
        case saved(SavedRecord)
        case knownWifi(index: Int, total: Int, ssid: String, password: String)
        case rawFrame(RawFrameFragment)
        case clientTraffic(scanID: UInt16, traffic: ClientTraffic)
        case addresses(LANHelp.Addresses)
        case wakeAnswer(LANHelp.Answer)
    }

    /// One `0x24` notification: a whole captured frame, or a slice of one. The
    /// metadata (timestamp, channel, RSSI, original length) rides on fragment 0;
    /// later fragments carry only more bytes. `RawFrameAssembler` stitches them.
    struct RawFrameFragment: Equatable {
        var seq: UInt16
        var fragmentIndex: Int
        var fragmentCount: Int
        /// Microseconds since the sensor booted; only meaningful on fragment 0.
        var timestampMicros: UInt32
        var channel: Int
        var rssi: Int
        /// The frame's true length on the air, even when fewer bytes were captured.
        var originalLength: Int
        var payload: [UInt8]
    }

    struct LoRaDevice: Equatable {
        var freqKHz: UInt32
        var spreadingFactor: Int
        var rssi: Int
        var snr: Int
        var flags: UInt8
        var id: UInt32

        var lorawan: Bool { flags & 0x01 != 0 }
        var privateNetwork: Bool { flags & 0x02 != 0 }
        var join: Bool { flags & 0x04 != 0 }
        var downlink: Bool { flags & 0x08 != 0 }
        var confirmed: Bool { flags & 0x10 != 0 }

        var title: String {
            let hex = String(format: "%08X", id)
            if join { return "Join \(hex)" }
            if lorawan { return "\(downlink ? "↓" : "↑") DevAddr \(hex)" }
            return "Packet \(hex)"
        }

        var detail: String {
            var parts = [String(format: "%.3f MHz · SF%d · SNR %d dB", Double(freqKHz) / 1000, spreadingFactor, snr)]
            if lorawan && !join {
                parts.append(downlink ? String(localized: "downlink") : String(localized: "uplink"))
                if confirmed { parts.append(String(localized: "confirmed")) }
            }
            if privateNetwork { parts.append(String(localized: "private")) }
            return parts.joined(separator: " · ")
        }
    }

    enum MessageType: UInt8 {
        case scanStarted = 0x10
        case accessPoint = 0x11
        case scanFinished = 0x12
        case station = 0x13
        case probeReq = 0x14
        case deauth = 0x15
        case ssidReveal = 0x16
        case traffic = 0x17
        case vendorIE = 0x18
        case battery = 0x19
        case savedWifi = 0x1A
        case savedBle = 0x1B
        case savedLan = 0x1C
        case savedGps = 0x1D
        case loraDevice = 0x1E
        case loraScan = 0x1F
        case savedLora = 0x20
        case gps = 0x21
        case loraProgress = 0x22
        case knownWifi = 0x23
        case rawFrame = 0x24
        case clientTraffic = 0x25
        case addresses = 0x27
        case wakeAnswer = 0x28
    }

    /// Decodes one Results notification, or returns nil for anything malformed
    /// or from a newer protocol the app does not know.
    static func decode(_ data: Data) -> Message? {
        let bytes = [UInt8](data)
        guard let first = bytes.first else { return nil }
        if first == MessageType.savedWifi.rawValue
            || first == MessageType.savedBle.rawValue
            || first == MessageType.savedLan.rawValue
            || first == MessageType.savedLora.rawValue {
            return decodeSaved(bytes)
        }
        if first == MessageType.savedGps.rawValue {
            return decodeSavedGps(bytes)
        }
        if first == MessageType.gps.rawValue {
            return decodeGps(bytes)
        }
        if first == MessageType.knownWifi.rawValue {
            return decodeKnownWifi(bytes)
        }
        if first == MessageType.addresses.rawValue {
            return decodeAddresses(bytes)
        }
        if first == MessageType.wakeAnswer.rawValue {
            return decodeLANAnswer(bytes).map { .wakeAnswer($0) }
        }
        guard let type = MessageType(rawValue: first), bytes.count >= 3 else {
            return nil
        }
        let scanID = u16(bytes, 1)

        switch type {
        case .scanStarted:
            return .scanStarted(scanID: scanID)

        case .scanFinished:
            guard bytes.count >= 7 else { return nil }
            // v2 adds station count at offset 7; v3 adds probe count at offset 9; v10 client traffic count at 11.
            let staCount = bytes.count >= 9 ? Int(u16(bytes, 7)) : 0
            let probeCount = bytes.count >= 11 ? Int(u16(bytes, 9)) : 0
            return .scanFinished(
                scanID: scanID,
                count: Int(u16(bytes, 3)),
                duration: .milliseconds(Int(u16(bytes, 5))),
                stationCount: staCount,
                probeCount: probeCount,
                clientCount: bytes.count >= 13 ? Int(u16(bytes, 11)) : nil
            )

        case .accessPoint:
            guard bytes.count >= 19 else { return nil }
            let ssidLength = Int(bytes[18])
            guard ssidLength <= 32, bytes.count >= 19 + ssidLength else { return nil }

            let country: String? = if bytes[16] != 0, bytes[17] != 0 {
                String(bytes: bytes[16...17], encoding: .ascii)
            } else {
                nil
            }
            let reading = AccessPointReading(
                bssid: BSSID(bytes: Array(bytes[3..<9])),
                rssi: Int(Int8(bitPattern: bytes[9])),
                channel: Int(bytes[10]),
                secondaryChannel: SecondaryChannel(rawValue: bytes[11]) ?? .none,
                auth: AuthMode(rawValue: bytes[12]),
                pairwiseCipher: Cipher(rawValue: bytes[13]),
                groupCipher: Cipher(rawValue: bytes[14]),
                capabilities: Capabilities(rawValue: bytes[15]),
                countryCode: country,
                ssidBytes: Data(bytes[19..<(19 + ssidLength)])
            )
            return .accessPoint(scanID: scanID, reading: reading)

        case .station:
            guard bytes.count >= 17 else { return nil }
            let clientMAC = BSSID(bytes: Array(bytes[3..<9]))
            let apBSSID = BSSID(bytes: Array(bytes[9..<15]))
            let rssi = Int(Int8(bitPattern: bytes[15]))
            let associated = (bytes[16] & 0x01) != 0
            let zeroBSSID = apBSSID.bytes.allSatisfy { $0 == 0 }
            let client = WiFiClient(
                mac: clientMAC,
                apBSSID: zeroBSSID ? nil : apBSSID,
                rssi: rssi,
                isAssociated: associated
            )
            return .station(scanID: scanID, client: client)

        case .probeReq:
            guard bytes.count >= 12 else { return nil }
            let mac = BSSID(bytes: Array(bytes[3..<9]))
            let rssi = Int(Int8(bitPattern: bytes[9]))
            let channel = Int(bytes[10])
            let ssidLen = Int(bytes[11])
            guard ssidLen <= 32, bytes.count >= 12 + ssidLen else { return nil }
            let ssid: String? = ssidLen > 0
                ? String(bytes: bytes[12..<(12 + ssidLen)], encoding: .utf8)
                : nil
            let probe = ProbeRequest(mac: mac, rssi: rssi, ssid: ssid, channel: channel)
            return .probeReq(scanID: scanID, probe: probe)

        case .deauth:
            guard bytes.count >= 27 else { return nil }
            let event = DeauthEvent(
                source: BSSID(bytes: Array(bytes[3..<9])),
                target: BSSID(bytes: Array(bytes[9..<15])),
                bssid: BSSID(bytes: Array(bytes[15..<21])),
                reason: u16(bytes, 21),
                rssi: Int(Int8(bitPattern: bytes[23])),
                channel: Int(bytes[24]),
                count: Int(u16(bytes, 25))
            )
            return .deauth(scanID: scanID, event: event)

        case .ssidReveal:
            guard bytes.count >= 11 else { return nil }
            let bssid = BSSID(bytes: Array(bytes[3..<9]))
            let rssi = Int(Int8(bitPattern: bytes[9]))
            let ssidLen = Int(bytes[10])
            guard ssidLen > 0, ssidLen <= 32, bytes.count >= 11 + ssidLen else { return nil }
            let ssid = String(bytes: bytes[11..<(11 + ssidLen)], encoding: .utf8) ?? ""
            return .ssidReveal(scanID: scanID, bssid: bssid, rssi: rssi, ssid: ssid)

        case .traffic:
            guard bytes.count >= 15 else { return nil }
            let bssid = BSSID(bytes: Array(bytes[3..<9]))
            let totalBytes = UInt32(bytes[9])
                | UInt32(bytes[10]) << 8
                | UInt32(bytes[11]) << 16
                | UInt32(bytes[12]) << 24
            let packets = Int(u16(bytes, 13))
            return .traffic(scanID: scanID, bssid: bssid, bytes: totalBytes, packets: packets)

        case .vendorIE:
            guard bytes.count >= 11 else { return nil }
            let bssid = BSSID(bytes: Array(bytes[3..<9]))
            let dnLen = Int(bytes[9])
            guard dnLen <= 32, bytes.count >= 11 + dnLen else { return nil }
            let deviceName = dnLen > 0
                ? String(bytes: bytes[10..<(10 + dnLen)], encoding: .utf8) ?? ""
                : ""
            let mfOff = 10 + dnLen
            let mfLen = Int(bytes[mfOff])
            guard mfLen <= 32, bytes.count >= mfOff + 1 + mfLen else { return nil }
            let manufacturer = mfLen > 0
                ? String(bytes: bytes[(mfOff + 1)..<(mfOff + 1 + mfLen)], encoding: .utf8) ?? ""
                : ""
            guard !deviceName.isEmpty || !manufacturer.isEmpty else { return nil }
            return .vendorIE(scanID: scanID, bssid: bssid, deviceName: deviceName, manufacturer: manufacturer)

        case .battery:
            guard bytes.count >= 5 else { return nil }
            let level = Int(bytes[3])
            let charging = (bytes[4] & 0x01) != 0
            return .battery(scanID: scanID, level: min(level, 100), isCharging: charging)

        case .loraDevice:
            guard bytes.count >= 16 else { return nil }
            return .lora(scanID: scanID, device: LoRaDevice(
                freqKHz: u32(bytes, 3),
                spreadingFactor: Int(bytes[7]),
                rssi: i16(bytes, 8),
                snr: Int(Int8(bitPattern: bytes[10])),
                flags: bytes[11],
                id: u32(bytes, 12)
            ))

        case .loraScan:
            guard bytes.count >= 8 else { return nil }
            return .loraScan(
                scanID: scanID,
                started: bytes[3] == 1,
                count: Int(u16(bytes, 4)),
                durationMs: Int(u16(bytes, 6))
            )

        case .loraProgress:
            guard bytes.count >= 12 else { return nil }
            return .loraProgress(
                scanID: scanID,
                freqKHz: u32(bytes, 3),
                spreadingFactor: Int(bytes[7]),
                step: Int(u16(bytes, 8)),
                total: Int(u16(bytes, 10))
            )

        case .savedWifi, .savedBle, .savedLan, .savedLora:
            return decodeSaved(bytes)

        case .savedGps, .gps, .addresses, .wakeAnswer:
            return nil

        case .knownWifi:
            return decodeKnownWifi(bytes)

        case .rawFrame:
            return decodeRawFrame(bytes)

        case .clientTraffic:
            guard bytes.count >= 32 else { return nil }
            return .clientTraffic(scanID: scanID, traffic: ClientTraffic(
                mac: BSSID(bytes: Array(bytes[3..<9])),
                bssid: BSSID(bytes: Array(bytes[9..<15])),
                channel: Int(bytes[15]),
                rssi: Int(Int8(bitPattern: bytes[16])),
                listenMs: Int(u16(bytes, 17)),
                upBytes: u32(bytes, 19),
                upFrames: Int(u16(bytes, 23)),
                downBytes: u32(bytes, 25),
                downFrames: Int(u16(bytes, 29)),
                busySlots: Int(bytes[31])
            ))
        }
    }

    private static func decodeRawFrame(_ bytes: [UInt8]) -> Message? {
        guard bytes.count >= 5 else { return nil }
        let seq = u16(bytes, 1)
        let fragmentIndex = Int(bytes[3])
        let fragmentCount = Int(bytes[4])
        guard fragmentCount >= 1, fragmentIndex < fragmentCount else { return nil }
        if fragmentIndex == 0 {
            guard bytes.count >= 13 else { return nil }
            return .rawFrame(RawFrameFragment(
                seq: seq,
                fragmentIndex: 0,
                fragmentCount: fragmentCount,
                timestampMicros: u32(bytes, 5),
                channel: Int(bytes[9]),
                rssi: Int(Int8(bitPattern: bytes[10])),
                originalLength: Int(u16(bytes, 11)),
                payload: Array(bytes[13...])
            ))
        }
        return .rawFrame(RawFrameFragment(
            seq: seq,
            fragmentIndex: fragmentIndex,
            fragmentCount: fragmentCount,
            timestampMicros: 0,
            channel: 0,
            rssi: 0,
            originalLength: 0,
            payload: Array(bytes[5...])
        ))
    }

    private static func decodeKnownWifi(_ bytes: [UInt8]) -> Message? {
        guard bytes.count >= 5 else { return nil }
        let index = Int(bytes[1])
        let total = Int(bytes[2])
        let ssidLen = Int(bytes[3])
        guard ssidLen > 0, ssidLen <= 32, bytes.count >= 5 + ssidLen else { return nil }
        let ssid = String(bytes: bytes[4..<(4 + ssidLen)], encoding: .utf8) ?? ""
        let passLen = Int(bytes[4 + ssidLen])
        guard passLen <= 64, bytes.count >= 5 + ssidLen + passLen, total > 0, index < total, !ssid.isEmpty else {
            return nil
        }
        let password = passLen == 0
            ? ""
            : (String(bytes: bytes[(5 + ssidLen)..<(5 + ssidLen + passLen)], encoding: .utf8) ?? "")
        return .knownWifi(index: index, total: total, ssid: ssid, password: password)
    }

    private static func decodeSavedGps(_ bytes: [UInt8]) -> Message? {
        guard bytes.count >= 18 else { return nil }
        return .savedPosition(
            captureID: u32(bytes, 1),
            latitude: e7(bytes, 9),
            longitude: e7(bytes, 13)
        )
    }

    private static func decodeGps(_ bytes: [UInt8]) -> Message? {
        guard bytes.count >= 11 else { return nil }
        let valid = bytes[10] & 0x01 != 0
        return .gps(
            valid: valid,
            latitude: valid ? e7(bytes, 1) : 0,
            longitude: valid ? e7(bytes, 5) : 0,
            satellites: Int(bytes[9])
        )
    }

    private static func decodeLANAnswer(_ bytes: [UInt8]) -> LANHelp.Answer? {
        guard bytes.count >= 12 else { return nil }
        return LANHelp.Answer(
            id: bytes[1],
            status: LANHelp.Status(raw: bytes[2]),
            place: LANHelp.Place(ip: dotted(bytes, 3), prefix: Int(bytes[7]), gateway: dotted(bytes, 8))
        )
    }

    private static func decodeAddresses(_ bytes: [UInt8]) -> Message? {
        guard let answer = decodeLANAnswer(bytes), bytes.count >= 15 else { return nil }
        let part = Int(bytes[12]), parts = Int(bytes[13]), count = Int(bytes[14])
        guard part < parts, bytes.count >= 15 + count * 10 else { return nil }
        var found: [String: MACAddress] = [:]
        for row in 0..<count {
            let at = 15 + row * 10
            found[dotted(bytes, at)] = MACAddress(bytes: Array(bytes[(at + 4)..<(at + 10)]))
        }
        return .addresses(LANHelp.Addresses(answer: answer, part: part, parts: parts, found: found))
    }

    private static func dotted(_ bytes: [UInt8], _ offset: Int) -> String {
        bytes[offset..<(offset + 4)].map(String.init).joined(separator: ".")
    }

    /// The firmware's encoding, used by the demo sensor and the tests.
    static func encode(_ message: Message) -> Data {
        var bytes: [UInt8] = []
        func put16(_ value: UInt16) {
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8(value >> 8))
        }
        func put32(_ value: UInt32) {
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
            bytes.append(UInt8((value >> 16) & 0xFF))
            bytes.append(UInt8((value >> 24) & 0xFF))
        }

        switch message {
        case .scanStarted(let scanID):
            bytes.append(MessageType.scanStarted.rawValue)
            put16(scanID)

        case .scanFinished(let scanID, let count, let duration, let stationCount, let probeCount, let clientCount):
            bytes.append(MessageType.scanFinished.rawValue)
            put16(scanID)
            put16(UInt16(clamping: count))
            put16(UInt16(clamping: Int(duration / .milliseconds(1))))
            put16(UInt16(clamping: stationCount))
            put16(UInt16(clamping: probeCount))
            if let clientCount { put16(UInt16(clamping: clientCount)) }

        case .accessPoint(let scanID, let reading):
            bytes.append(MessageType.accessPoint.rawValue)
            put16(scanID)
            bytes.append(contentsOf: reading.bssid.bytes)
            bytes.append(UInt8(bitPattern: Int8(clamping: reading.rssi)))
            bytes.append(UInt8(clamping: reading.channel))
            bytes.append(reading.secondaryChannel.rawValue)
            bytes.append(reading.auth.rawValue)
            bytes.append(reading.pairwiseCipher.rawValue)
            bytes.append(reading.groupCipher.rawValue)
            bytes.append(reading.capabilities.rawValue)
            let country = Array((reading.countryCode ?? "").utf8.prefix(2))
            bytes.append(contentsOf: country.count == 2 ? country : [0, 0])
            let ssid = reading.ssidBytes.prefix(32)
            bytes.append(UInt8(ssid.count))
            bytes.append(contentsOf: ssid)

        case .station(let scanID, let client):
            bytes.append(MessageType.station.rawValue)
            put16(scanID)
            bytes.append(contentsOf: client.mac.bytes)
            bytes.append(contentsOf: (client.apBSSID ?? BSSID(bytes: [0, 0, 0, 0, 0, 0])).bytes)
            bytes.append(UInt8(bitPattern: Int8(clamping: client.rssi)))
            bytes.append(client.isAssociated ? 0x01 : 0x00)

        case .probeReq(let scanID, let probe):
            bytes.append(MessageType.probeReq.rawValue)
            put16(scanID)
            bytes.append(contentsOf: probe.mac.bytes)
            bytes.append(UInt8(bitPattern: Int8(clamping: probe.rssi)))
            bytes.append(UInt8(clamping: probe.channel))
            let ssidBytes = Array((probe.ssid ?? "").utf8.prefix(32))
            bytes.append(UInt8(ssidBytes.count))
            bytes.append(contentsOf: ssidBytes)

        case .deauth(let scanID, let event):
            bytes.append(MessageType.deauth.rawValue)
            put16(scanID)
            bytes.append(contentsOf: event.source.bytes)
            bytes.append(contentsOf: event.target.bytes)
            bytes.append(contentsOf: event.bssid.bytes)
            put16(event.reason)
            bytes.append(UInt8(bitPattern: Int8(clamping: event.rssi)))
            bytes.append(UInt8(clamping: event.channel))
            put16(UInt16(clamping: event.count))

        case .ssidReveal(let scanID, let bssid, let rssi, let ssid):
            bytes.append(MessageType.ssidReveal.rawValue)
            put16(scanID)
            bytes.append(contentsOf: bssid.bytes)
            bytes.append(UInt8(bitPattern: Int8(clamping: rssi)))
            let ssidBytes = Array(ssid.utf8.prefix(32))
            bytes.append(UInt8(ssidBytes.count))
            bytes.append(contentsOf: ssidBytes)

        case .traffic(let scanID, let bssid, let totalBytes, let packets):
            bytes.append(MessageType.traffic.rawValue)
            put16(scanID)
            bytes.append(contentsOf: bssid.bytes)
            bytes.append(UInt8(totalBytes & 0xFF))
            bytes.append(UInt8((totalBytes >> 8) & 0xFF))
            bytes.append(UInt8((totalBytes >> 16) & 0xFF))
            bytes.append(UInt8((totalBytes >> 24) & 0xFF))
            put16(UInt16(clamping: packets))

        case .clientTraffic(let scanID, let traffic):
            bytes.append(MessageType.clientTraffic.rawValue)
            put16(scanID)
            bytes.append(contentsOf: traffic.mac.bytes)
            bytes.append(contentsOf: traffic.bssid.bytes)
            bytes.append(UInt8(clamping: traffic.channel))
            bytes.append(UInt8(bitPattern: Int8(clamping: traffic.rssi)))
            put16(UInt16(clamping: traffic.listenMs))
            put32(traffic.upBytes)
            put16(UInt16(clamping: traffic.upFrames))
            put32(traffic.downBytes)
            put16(UInt16(clamping: traffic.downFrames))
            bytes.append(UInt8(clamping: traffic.busySlots))

        case .vendorIE(let scanID, let bssid, let deviceName, let manufacturer):
            bytes.append(MessageType.vendorIE.rawValue)
            put16(scanID)
            bytes.append(contentsOf: bssid.bytes)
            let dnBytes = Array(deviceName.utf8.prefix(32))
            bytes.append(UInt8(dnBytes.count))
            bytes.append(contentsOf: dnBytes)
            let mfBytes = Array(manufacturer.utf8.prefix(32))
            bytes.append(UInt8(mfBytes.count))
            bytes.append(contentsOf: mfBytes)

        case .battery(let scanID, let level, let isCharging):
            bytes.append(MessageType.battery.rawValue)
            put16(scanID)
            bytes.append(UInt8(clamping: level))
            bytes.append(isCharging ? 0x01 : 0x00)

        case .lora(let scanID, let device):
            bytes.append(MessageType.loraDevice.rawValue)
            put16(scanID)
            put32(device.freqKHz)
            bytes.append(UInt8(clamping: device.spreadingFactor))
            put16(UInt16(bitPattern: Int16(clamping: device.rssi)))
            bytes.append(UInt8(bitPattern: Int8(clamping: device.snr)))
            bytes.append(device.flags)
            put32(device.id)

        case .loraScan(let scanID, let started, let count, let durationMs):
            bytes.append(MessageType.loraScan.rawValue)
            put16(scanID)
            bytes.append(started ? 1 : 2)
            put16(UInt16(clamping: count))
            put16(UInt16(clamping: durationMs))

        case .loraProgress(let scanID, let freqKHz, let spreadingFactor, let step, let total):
            bytes.append(MessageType.loraProgress.rawValue)
            put16(scanID)
            put32(freqKHz)
            bytes.append(UInt8(clamping: spreadingFactor))
            put16(UInt16(clamping: step))
            put16(UInt16(clamping: total))

        case .savedPosition(let captureID, let latitude, let longitude):
            bytes.append(MessageType.savedGps.rawValue)
            put32(captureID)
            put32(0)
            put32(UInt32(bitPattern: Int32(clamping: Int(latitude * 1e7))))
            put32(UInt32(bitPattern: Int32(clamping: Int(longitude * 1e7))))
            bytes.append(0)

        case .gps(let valid, let latitude, let longitude, let satellites):
            bytes.append(MessageType.gps.rawValue)
            put32(valid ? UInt32(bitPattern: Int32(clamping: Int(latitude * 1e7))) : 0)
            put32(valid ? UInt32(bitPattern: Int32(clamping: Int(longitude * 1e7))) : 0)
            bytes.append(UInt8(clamping: satellites))
            bytes.append(valid ? 1 : 0)

        case .saved, .addresses, .wakeAnswer:
            // The phone never sends these. The arm exists so the
            // switch stays exhaustive.
            break

        case .knownWifi(let index, let total, let ssid, let password):
            bytes.append(MessageType.knownWifi.rawValue)
            bytes.append(UInt8(clamping: index))
            bytes.append(UInt8(clamping: total))
            let name = Data(ssid.utf8.prefix(32))
            let secret = Data(password.utf8.prefix(64))
            bytes.append(UInt8(name.count))
            bytes.append(contentsOf: name)
            bytes.append(UInt8(secret.count))
            bytes.append(contentsOf: secret)

        case .rawFrame(let fragment):
            bytes.append(MessageType.rawFrame.rawValue)
            put16(fragment.seq)
            bytes.append(UInt8(clamping: fragment.fragmentIndex))
            bytes.append(UInt8(clamping: fragment.fragmentCount))
            if fragment.fragmentIndex == 0 {
                put32(fragment.timestampMicros)
                bytes.append(UInt8(clamping: fragment.channel))
                bytes.append(UInt8(bitPattern: Int8(clamping: fragment.rssi)))
                put16(UInt16(clamping: fragment.originalLength))
            }
            bytes.append(contentsOf: fragment.payload)
        }
        return Data(bytes)
    }

    private static func decodeSaved(_ bytes: [UInt8]) -> Message? {
        guard bytes.count >= 13, let kind = SavedRecord.Kind(rawValue: kindOf(bytes[0])) else { return nil }
        let captureID = u32(bytes, 1)
        let unix = u32(bytes, 5)
        let index = Int(u16(bytes, 9))
        let total = Int(u16(bytes, 11))
        guard total > 0, index < total else { return nil }
        let title: String
        let detail: String
        let trailing: String
        switch bytes[0] {
        case MessageType.savedWifi.rawValue:
            guard bytes.count >= 23 else { return nil }
            let ssidLen = Int(bytes[22])
            guard ssidLen <= 32, bytes.count >= 23 + ssidLen else { return nil }
            let ssid = ssidLen > 0 ? String(bytes: bytes[23..<(23 + ssidLen)], encoding: .utf8) ?? "" : ""
            title = ssid.isEmpty ? "Hidden network" : ssid
            let mac = BSSID(bytes: Array(bytes[13..<19]))
            detail = "\(mac.description) · ch \(bytes[20]) · \(AuthMode(rawValue: bytes[21]).name)"
            trailing = "\(Int(Int8(bitPattern: bytes[19])))"
        case MessageType.savedBle.rawValue:
            guard bytes.count >= 22 else { return nil }
            let nameLen = Int(bytes[21])
            guard nameLen <= 20, bytes.count >= 22 + nameLen else { return nil }
            let name = nameLen > 0 ? String(bytes: bytes[22..<(22 + nameLen)], encoding: .utf8) ?? "" : ""
            title = name.isEmpty ? "Unknown device" : name
            detail = BSSID(bytes: Array(bytes[13..<19])).description
            trailing = "\(Int(Int8(bitPattern: bytes[20])))"
        case MessageType.savedLan.rawValue:
            guard bytes.count >= 18 else { return nil }
            let nameLen = Int(bytes[17])
            guard nameLen <= 24, bytes.count >= 18 + nameLen else { return nil }
            let ip = "\(bytes[13]).\(bytes[14]).\(bytes[15]).\(bytes[16])"
            let name = nameLen > 0 ? String(bytes: bytes[18..<(18 + nameLen)], encoding: .utf8) ?? "" : ""
            title = name.isEmpty ? ip : name
            detail = ip
            trailing = ""
        case MessageType.savedLora.rawValue:
            guard bytes.count >= 26 else { return nil }
            let device = LoRaDevice(
                freqKHz: u32(bytes, 13),
                spreadingFactor: Int(bytes[17]),
                rssi: i16(bytes, 18),
                snr: Int(Int8(bitPattern: bytes[20])),
                flags: bytes[21],
                id: u32(bytes, 22)
            )
            title = device.title
            detail = device.detail
            trailing = "\(device.rssi)"
        default:
            return nil
        }
        return .saved(SavedRecord(
            kind: kind, captureID: captureID, unix: unix, index: index, total: total,
            title: title, detail: detail, trailing: trailing
        ))
    }

    private static func kindOf(_ type: UInt8) -> UInt8 {
        switch type {
        case MessageType.savedWifi.rawValue: 1
        case MessageType.savedLan.rawValue: 2
        case MessageType.savedBle.rawValue: 3
        case MessageType.savedLora.rawValue: 4
        default: 0
        }
    }

    private static func i16(_ bytes: [UInt8], _ offset: Int) -> Int {
        let value = Int(u16(bytes, offset))
        return value >= 0x8000 ? value - 0x10000 : value
    }

    private static func e7(_ bytes: [UInt8], _ offset: Int) -> Double {
        Double(Int32(bitPattern: u32(bytes, offset))) / 1e7
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }
}

/// What the firmware reports in the Info characteristic.
/// `ota` is absent on firmware that cannot take an update from the app.
nonisolated struct SensorInfo: Equatable {
    var proto: Int
    var fw: String
    var chip: String
    var bands: [String]
    var interval: Int
    var ota: Bool
    var batteryLevel: Int?
    var isCharging: Bool?
    var lora: Bool
    var latitude: Double?
    var longitude: Double?
    var satellites: Int?
    /// Firmware's fixed name, such as M5Cardputer. Absent on older firmware.
    var name: String?
    /// SSIDs the sensor will rejoin. Passwords are not on this characteristic.
    var known: [String]
    /// Alert flags the sensor runs with (bit0 sound, bit1 LED). Absent before v9.
    var alerts: Int?
    /// How many addresses the sensor watches for. Absent before v9.
    var watchCount: Int?
    /// What the board can alert with, in the bits of `alerts` (bit0 sound, bit1 LED). Absent before firmware 0.10.1.
    var outputs: Int?
    /// 1: it stands guard on a network and does not scan (v13).
    var role: Int?
    /// Whose the sensor is, for the phone that reads it (v14): 0 nobody's, 1 another phone's, 2 another phone's that takes
    /// one more now, 3 this phone's.
    var own: Int?

    var isTrap: Bool { role == 1 }

    /// Which image fits it. Nil when the sensor does not say enough to tell.
    var board: SensorFirmware.Board? { SensorFirmware.Board(chip: chip, name: name) }

    init(proto: Int, fw: String, chip: String, bands: [String], interval: Int, ota: Bool = false,
         batteryLevel: Int? = nil, isCharging: Bool? = nil, lora: Bool = false,
         latitude: Double? = nil, longitude: Double? = nil, satellites: Int? = nil,
         name: String? = nil, known: [String] = [], alerts: Int? = nil, watchCount: Int? = nil, outputs: Int? = nil, role: Int? = nil) {
        self.proto = proto
        self.fw = fw
        self.chip = chip
        self.bands = bands
        self.interval = interval
        self.ota = ota
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
        self.lora = lora
        self.latitude = latitude
        self.longitude = longitude
        self.satellites = satellites
        self.name = name
        self.known = known
        self.alerts = alerts
        self.watchCount = watchCount
        self.outputs = outputs
        self.role = role
    }
}

extension SensorInfo: Decodable {
    private enum CodingKeys: String, CodingKey {
        case proto, fw, chip, bands, interval, ota, bat, chg, lora, lat, lon, sats, name, known, alerts, watch, outputs, role, own
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        proto = try container.decode(Int.self, forKey: .proto)
        fw = try container.decode(String.self, forKey: .fw)
        chip = try container.decode(String.self, forKey: .chip)
        bands = try container.decode([String].self, forKey: .bands)
        interval = try container.decode(Int.self, forKey: .interval)
        ota = try container.decodeIfPresent(Bool.self, forKey: .ota) ?? false
        batteryLevel = try container.decodeIfPresent(Int.self, forKey: .bat)
        isCharging = try container.decodeIfPresent(Bool.self, forKey: .chg)
        lora = try container.decodeIfPresent(Bool.self, forKey: .lora) ?? false
        if let lat = try container.decodeIfPresent(Int.self, forKey: .lat),
           let lon = try container.decodeIfPresent(Int.self, forKey: .lon) {
            latitude = Double(lat) / 1e7
            longitude = Double(lon) / 1e7
        } else {
            latitude = nil
            longitude = nil
        }
        satellites = try container.decodeIfPresent(Int.self, forKey: .sats)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        known = try container.decodeIfPresent([String].self, forKey: .known) ?? []
        alerts = try container.decodeIfPresent(Int.self, forKey: .alerts)
        watchCount = try container.decodeIfPresent(Int.self, forKey: .watch)
        outputs = try container.decodeIfPresent(Int.self, forKey: .outputs)
        role = try container.decodeIfPresent(Int.self, forKey: .role)
        own = try container.decodeIfPresent(Int.self, forKey: .own)
    }
}
