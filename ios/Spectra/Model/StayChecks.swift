import Foundation

/// The sensor, as the hotel check uses it.
struct StaySensor {
    var isConnected: () -> Bool
    /// Asks for a scan now.
    var ask: () -> Void
    var isScanning: () -> Bool
    /// The last whole scan.
    var sweep: () -> NetworkStore.Sweep?
    /// It has said which bands it hears, and 5 GHz is not among them.
    var hearsOnly24: () -> Bool
}

/// Everything the hotel check asks of the app and the phone. The tests put in their own.
struct StayChecks {
    /// What the phone itself knows of its network: no packet goes out for it.
    var link: () async -> CheckupLink
    var hasIPv6: () -> Bool
    var isVPNOn: () async -> Bool
    /// Whether the page of 1.1.1.1 opened.
    var internet: (CheckupLink) async -> Bool
    /// The person's own scan of the LAN tab is on its way.
    var isLANScanning: () -> Bool
    /// Has iOS ask about the local network when it has not yet, and waits for the answer. A failure may be tried again.
    var localNetwork: () async -> LocalNetworkAccess
    /// Who is on this network. `found` is told what is known so far.
    var scan: (_ link: CheckupLink, _ progress: @escaping (Double) -> Void, _ found: @escaping (StayNeighbours) -> Void) async -> StayNeighbours

    /// Turns the radio on and waits until it hears or says why it cannot.
    var listen: () async -> Void
    /// What is in the way now; nil while it hears.
    var listeningTrouble: () -> CheckupReason?
    /// The tags heard since then, by the device: that tells them apart here and goes no further. The signal is the strongest
    /// of the last seconds at least.
    var tags: (_ since: Date) -> [UUID: StayTag]
    var endListening: () -> Void
    var isBluetoothAsked: () -> Bool
    var askBluetooth: () async -> Void
    var sensor: StaySensor
    var keepAwake: (Bool) -> Void
}

extension StayChecks {
    static func app(_ checkup: CheckupChecks, lan: LANScanner, ble: BLEScanner, networks: NetworkStore, sensor: SensorLink) -> StayChecks {
        var checks = StayChecks(
            link: checkup.link,
            hasIPv6: { SubnetInfo.hasRoutableIPv6() },
            isVPNOn: checkup.isVPNOn,
            internet: checkup.internet,
            isLANScanning: { lan.isUnderway },
            localNetwork: { await LocalNetworkAccess.attempt(timeout: StayRunner.Limits.scan) },
            scan: { link, progress, found in
                guard let subnet = SubnetInfo.current() else { return StayNeighbours(trouble: .noAnswer) }
                guard subnet.networkLabel == link.subnet else { return StayNeighbours(trouble: .networkChanged) }
                return await StayScan(subnet: subnet).run(progress: progress, found: found)
            },
            listen: checkup.listen,
            listeningTrouble: checkup.listeningTrouble,
            tags: { since in tags(in: Array(ble.heard.values), since: since, now: .now) },
            endListening: checkup.endListening,
            isBluetoothAsked: { checkup.bluetooth() != .notAsked },
            askBluetooth: checkup.askBluetooth,
            sensor: StaySensor(
                isConnected: { sensor.isConnected },
                ask: { sensor.scanNow() },
                isScanning: { networks.isScanning },
                sweep: { networks.lastSweep },
                hearsOnly24: { hearsOnly24(bands: sensor.info?.bands) }),
            keepAwake: checkup.keepAwake)
        #if targetEnvironment(simulator)
        checks.pretend()
        #endif
        return checks
    }

    /// One that does not say which bands it hears is not spoken of.
    static func hearsOnly24(bands: [String]?) -> Bool { bands.map { !$0.isEmpty && !$0.contains("5") } ?? false }

    static func tags(in heard: [BLEDevice], since: Date, now: Date) -> [UUID: StayTag] {
        var tags: [UUID: StayTag] = [:]
        // The list still holds what was heard a while ago, maybe on the way here.
        for device in heard where device.lastSeen >= since {
            guard let tag = TrackerDetector.assess(device, now: now) else { continue }
            let known = CheckupTag(tag), signal = device.samples.filter { $0.date >= since }.map(\.rssi).max() ?? device.rssi
            tags[device.id] = StayTag(kind: known.kind, name: known.name, separated: tag.separated, rssi: signal)
        }
        return tags
    }

    #if targetEnvironment(simulator)
    /// The simulator has the Mac's network, which is not to be scanned: a made-up hotel stands in.
    private mutating func pretend() {
        let guest = CheckupLink(kind: .wifi, ssid: "Guest Example", subnet: "192.0.2.0/24")
        link = { guest }
        isVPNOn = { false }
        internet = { _ in true }
        localNetwork = { .granted }
        scan = { _, progress, found in
            var known = StayNeighbours(total: 254)
            for step in 1...10 {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return known }
                known.swept = 254 * step / 10
                progress(Double(step) / 10)
                found(known)
            }
            known.isSwept = true
            known.hosts = [
                StayHost(ip: "192.0.2.1", name: "Router", kind: .router, isRouter: true),
                StayHost(ip: "192.0.2.20", name: "IPCAM Example", words: ["IPCAM Example"], hasRTSP: true),
                StayHost(ip: "192.0.2.31", name: "Living Room TV", kind: .tv, hasRTSP: true),
                StayHost(ip: "192.0.2.42", kind: .phone),
            ]
            return known
        }
    }
    #endif
}
