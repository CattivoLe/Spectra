import Foundation

/// The sensor, as the hotel check uses it.
struct StaySensor {
    var isConnected: () -> Bool
    /// Asks for a scan now.
    var ask: () -> Void
    var isScanning: () -> Bool
    /// The last whole scan.
    var sweep: () -> NetworkStore.Sweep?
    /// It has no 5 GHz.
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
    /// Has iOS ask about the local network when it has not yet, and waits for the answer.
    var localNetwork: () async -> LocalNetworkAccess
    /// Who is on this network. `found` is told what is known so far.
    var scan: (_ link: CheckupLink, _ progress: @escaping (Double) -> Void, _ found: @escaping (StayNeighbours) -> Void) async -> StayNeighbours

    /// Turns the radio on and waits until it hears or says why it cannot.
    var listen: () async -> Void
    /// What is in the way now; nil while it hears.
    var listeningTrouble: () -> CheckupReason?
    /// The tags heard since then, each with its strongest signal.
    var tags: (_ since: Date) -> [StayTag]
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
            localNetwork: { await LocalNetworkAccess.check(timeout: StayRunner.Limits.scan) },
            scan: { link, progress, found in
                guard let subnet = SubnetInfo.current() else { return StayNeighbours(trouble: .noAnswer) }
                guard subnet.networkLabel == link.subnet else { return StayNeighbours(trouble: .networkChanged) }
                return await StayScan(subnet: subnet).run(progress: progress, found: found)
            },
            listen: checkup.listen,
            listeningTrouble: checkup.listeningTrouble,
            tags: { since in
                ble.heard.values.filter { $0.lastSeen >= since }.compactMap { device in
                    TrackerDetector.assess(device, now: .now).map { tag in
                        let known = CheckupTag(tag)
                        let signal = device.samples.filter { $0.date >= since }.map(\.rssi).max() ?? device.rssi
                        return StayTag(kind: known.kind, name: known.name, separated: tag.separated, rssi: signal)
                    }
                }
            },
            endListening: checkup.endListening,
            isBluetoothAsked: { checkup.bluetooth() != .notAsked },
            askBluetooth: checkup.askBluetooth,
            sensor: StaySensor(
                isConnected: { sensor.isConnected },
                ask: { sensor.scanNow() },
                isScanning: { networks.isScanning },
                sweep: { networks.lastSweep },
                hearsOnly24: { sensor.info.map { !$0.bands.contains("5") } ?? false }),
            keepAwake: checkup.keepAwake)
        #if targetEnvironment(simulator)
        checks.pretend()
        #endif
        return checks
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
