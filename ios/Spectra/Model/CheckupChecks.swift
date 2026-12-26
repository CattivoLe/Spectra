import CoreBluetooth
import Foundation
import LocalChatKit
import Network
import UIKit

/// The network the phone is on, as the checkup asks about it.
struct CheckupLink: Equatable {
    enum Kind: Equatable { case wifi, wired, mobile, none }

    var kind: Kind
    var ssid: String?
    var subnet: String?
    /// How the Wi‑Fi is protected, or why that is not known.
    var security: WiFiInfo.Security?
    var trouble: CheckupReason?

    /// Whether there is a network of someone's to speak of.
    var isJoined: Bool { kind == .wifi || kind == .wired }
    var network: CheckupNetwork? { isJoined ? CheckupNetwork(ssid: ssid, subnet: subnet) : nil }

    /// The name and the subnet count only when known both times: the system may stop telling them at any moment.
    func isSame(as other: CheckupLink) -> Bool {
        func agrees(_ a: String?, _ b: String?) -> Bool { a == nil || b == nil || a == b }
        return kind == other.kind && agrees(ssid, other.ssid) && agrees(subnet, other.subnet)
    }
}

enum CheckupAccess: Equatable {
    case allowed, denied, notAsked
}

/// What a scan of the network came to.
struct CheckupScan {
    var hosts: [CheckupHost] = []
    /// The router's hardware address, when it is known.
    var gateway: String?
    /// The router's forwardings that are on; nil when it does not report them.
    var forwardings: [PortMapping]?
    /// Which scan of the app it was.
    var number = 0
    /// Why it did not get to the end.
    var trouble: CheckupReason?
}

struct CheckupDNS {
    /// Names that could be compared.
    var compared: Int
    var substitutesOutside = false
    var substitutesLocally = false
    var inventsNames = false
}

/// Everything the checkup asks of the app and the phone. The tests put in their own.
struct CheckupChecks {
    var link: () async -> CheckupLink
    var isVPNOn: () async -> Bool
    var hasScreenLock: () -> Bool
    /// Turns the radio on for the checkup and waits until it hears. Says what is in the way, if anything.
    var listen: () async -> CheckupReason?
    /// Nil while it still hears.
    var listeningTrouble: () -> CheckupReason?
    var tags: () -> [CheckupTag]
    var endListening: () -> Void
    /// Whether the page of 1.1.1.1 opened.
    var internet: (CheckupLink) async -> Bool
    /// How many sites showed a certificate, and whether something re-signs them.
    var certificates: (CheckupLink) async -> (received: Int, intercepted: Bool)
    var dns: (CheckupLink) async -> CheckupDNS
    var scan: () async -> CheckupScan
    var cancelScan: () -> Void
    /// 0...1, and whether the router is being asked.
    var scanProgress: () -> (fraction: Double, router: Bool)
    var keepAwake: (Bool) -> Void

    var location: () -> CheckupAccess
    var askLocation: () async -> Void
    var localNetwork: () -> CheckupAccess
    var askLocalNetwork: () async -> Void
    var bluetooth: () -> CheckupAccess
    var askBluetooth: () async -> Void
}

// MARK: - The app's own checks

extension CheckupChecks {
    /// None of these touches the report of the Internet tab, its route setting or what the user did with Bluetooth.
    static func app(lan: LANScanner, ble: BLEScanner, networks: NetworkStore, sensor: SensorLink, defaults: UserDefaults = .standard) -> CheckupChecks {
        let wifi = lan.wifi
        let scan = OwnScan()
        return CheckupChecks(
            link: { await link(wifi, networks: networks, sensor: sensor) },
            isVPNOn: { await LinkHTTP.vpnIsOn() },
            hasScreenLock: { SystemAuthenticator().isAvailable() },
            listen: {
                ble.listenForCheckup()
                // Until the radio says it is on, or why it is not.
                while ble.state == .unavailable(.starting), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                return trouble(ble)
            },
            listeningTrouble: { trouble(ble) },
            tags: {
                TrackerDetector.trackers(in: Array(ble.devices.values), now: .now).map { CheckupTag($0.assessment) }
            },
            endListening: { ble.endCheckupListening() },
            internet: { link in
                let page = try? await LinkHTTP.send(host: "1.1.1.1", path: "/cdn-cgi/trace", timeout: 8, maxBytes: 16_000, interfaceType: link.interface)
                guard let page, page.status == 200 else { return false }
                // A sign-in page may answer with a page of its own.
                return LinkParse.external(fromTrace: String(decoding: page.body, as: UTF8.self)) != nil
            },
            certificates: { link in
                let check = await TLSInspector.check(interface: link.interface)
                return (check.reachable, check.intercepted)
            },
            dns: { link in
                async let answers = DNSInspector.compare(interface: link.interface)
                async let invents = DNSInspector.liesAboutMissingNames()
                let found = await answers
                return CheckupDNS(compared: found?.compared ?? 0,
                                  substitutesOutside: found?.substituted.contains { !$0.local } ?? false,
                                  substitutesLocally: found?.substituted.contains(where: \.local) ?? false,
                                  inventsNames: await invents == true)
            },
            scan: {
                scan.isOurs = !lan.isScanning
                let finished = await lan.finishedScan()
                scan.isOurs = false
                // The scan knows better than what was answered once: the switch in Settings may have been flipped since.
                if finished { defaults.set("allowed", forKey: localNetworkKey) }
                if lan.state == .localNetworkDenied { defaults.set("denied", forKey: localNetworkKey) }
                guard finished else {
                    let trouble: CheckupReason = switch lan.state {
                    case .noNetwork: .noWifi
                    case .ipv6Only: .ipv6Only
                    case .localNetworkDenied: .noPermission
                    default: .stopped
                    }
                    return CheckupScan(trouble: trouble)
                }
                let table = lan.gateway?.profile.portForwarding
                return CheckupScan(hosts: lan.sortedDevices.map(CheckupHost.init), gateway: lan.gateway?.macAddress?.description,
                                   forwardings: table?.supported == true ? table?.mappings.filter(\.enabled) : nil, number: lan.scanCount)
            },
            // One the user started goes on without the checkup.
            cancelScan: {
                if scan.isOurs, lan.isScanning { lan.stop() }
                scan.isOurs = false
            },
            scanProgress: {
                guard case .scanning(let fraction, _) = lan.state else { return (0, false) }
                return (fraction, lan.checkingForwarding)
            },
            keepAwake: { UIApplication.shared.isIdleTimerDisabled = $0 },
            // A name turned off in the LAN tab's menu is asked about again: only the person can turn it back on.
            location: { !wifi.isDecided || (wifi.isAuthorized && !wifi.enabled) ? .notAsked : wifi.isAuthorized ? .allowed : .denied },
            askLocation: {
                wifi.enable()
                while !wifi.isDecided, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                await wifi.refresh()
            },
            localNetwork: {
                if lan.state == .localNetworkDenied { return .denied }
                if let kept = defaults.string(forKey: localNetworkKey) { return kept == "denied" ? .denied : .allowed }
                return lan.scanCount > 0 || !lan.knownHosts.networks.isEmpty ? .allowed : .notAsked
            },
            askLocalNetwork: {
                let answer = await LocalNetworkAccess.check()
                guard !Task.isCancelled else { return }
                // No answer is no refusal: the scan goes ahead, as it does on the LAN tab.
                defaults.set(answer == .denied ? "denied" : "allowed", forKey: localNetworkKey)
            },
            bluetooth: {
                switch CBManager.authorization {
                case .notDetermined: .notAsked
                case .allowedAlways: .allowed
                default: .denied
                }
            },
            askBluetooth: {
                ble.listenForCheckup()
                while CBManager.authorization == .notDetermined, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                if Task.isCancelled { ble.endCheckupListening() }
            })
    }

    /// iOS does not say whether local network access was asked for, so the answer is kept.
    private static let localNetworkKey = "checkupLocalNetwork"

    private final class OwnScan { var isOurs = false }

    private static func trouble(_ ble: BLEScanner) -> CheckupReason? {
        switch ble.state {
        case .scanning: nil
        case .idle: .stopped
        case .unavailable(.poweredOff): .bluetoothOff
        case .unavailable(.unauthorized): .noPermission
        case .unavailable(.unsupported): .unsupported
        case .unavailable(.starting): .noAnswer
        }
    }

    private static func link(_ wifi: WiFiInfo, networks: NetworkStore, sensor: SensorLink) async -> CheckupLink {
        let kind: CheckupLink.Kind = switch await LinkHTTP.joinedInterface() {
        case .wifi: .wifi
        case .wiredEthernet: .wired
        case .cellular: .mobile
        default: .none
        }
        guard kind == .wifi || kind == .wired else { return CheckupLink(kind: kind) }
        let subnet = SubnetInfo.current()?.networkLabel
        guard kind == .wifi else { return CheckupLink(kind: kind, subnet: subnet) }
        await wifi.refresh()
        guard let current = wifi.current else {
            return CheckupLink(kind: kind, subnet: subnet, trouble: wifi.isAuthorized && wifi.enabled ? .nameHidden : .noPermission)
        }
        var security = current.security
        // The phone's own password for it, or the sensor hearing it protected, outweighs what iOS says.
        if security == .open, !current.isOpen(networks: networks, sensor: sensor) { security = .personal }
        return CheckupLink(kind: kind, ssid: current.ssid, subnet: subnet, security: security)
    }
}

private extension CheckupLink {
    var interface: NWInterface.InterfaceType { kind == .wired ? .wiredEthernet : .wifi }
}

extension CheckupHost {
    init(_ device: LANDevice) {
        let name = device.displayName
        self.init(
            ip: device.ipAddress, name: name == device.ipAddress ? nil : name, kind: device.art, prints: device.fingerprints,
            trust: device.trust, isRouter: device.isGateway, isPhone: device.isLocalDevice,
            risks: Dictionary(device.riskFindings.map { ($0.code, $0.ports) }, uniquingKeysWith: +),
            openPorts: Set(device.openPorts.map(\.number)), portsScanned: device.portsScanned,
            hasRTSP: !device.profile.rtsp.isEmpty, webPorts: Set(device.profile.banners.map(\.port)), port5000: device.port5000,
            inbound: device.profile.inbound.filter(\.enabled))
    }
}

extension CheckupTag {
    init(_ tag: TrackerAssessment) {
        let (kind, name) = switch tag.kind {
        case .findMy: ("findMy", "Find My tag")
        case .findMyDevice: ("findMyDevice", "Find My Device tag")
        case .tile: ("tile", "Tile")
        case .smartTag: ("smartTag", "Samsung SmartTag")
        case .chipolo: ("chipolo", "Chipolo")
        case .other("Pebblebee"): ("pebblebee", "Pebblebee")
        case .other(let name): ("other", name)
        }
        self.init(kind: kind, name: name, level: tag.level, separated: tag.separated, minutes: Int(tag.presentFor / 60))
    }
}
