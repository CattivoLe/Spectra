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

    typealias Likeness = LANNetwork.Likeness

    var lan: LANNetwork { LANNetwork(ssid: ssid, subnet: subnet) }

    /// Whether this is the network of `earlier`.
    func likeness(to earlier: CheckupLink) -> Likeness { kind == earlier.kind ? lan.likeness(to: earlier.lan) : .other }
}

enum CheckupAccess: Equatable {
    case allowed, denied, notAsked
    /// Location is allowed, but the network's name is turned off in the LAN tab's menu.
    case nameOff

    /// An approximate location is as good as none: iOS keeps the network's name to itself then.
    static func location(isDecided: Bool, isAuthorized: Bool, isPrecise: Bool, isNameOn: Bool) -> CheckupAccess {
        if !isDecided { return .notAsked }
        guard isAuthorized, isPrecise else { return .denied }
        return isNameOn ? .allowed : .nameOff
    }

    /// Why iOS told no name, when this is the access to location.
    var whyNoName: CheckupReason { self == .allowed ? .nameHidden : .noPermission }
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
    /// The network it was of, as far as it is known. One that was running already may have begun on another.
    var ssid: String?
    var subnet: String?
    /// Why it did not get to the end.
    var trouble: CheckupReason?
    /// The checkup began it, and nobody has put another one in its place.
    var isOwn = false
    /// Whether the phone was still on the network it was to be of when the first packet was due; if not, none was sent.
    var networkAtStart = CheckupLink.Likeness.same

    func isOf(_ link: CheckupLink) -> Bool { LANNetwork(ssid: ssid, subnet: subnet).agrees(with: link.lan) }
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
    /// Turns the radio on for the checkup and waits until it hears or says why it cannot.
    var listen: () async -> Void
    /// What is in the way now; nil while it hears.
    var listeningTrouble: () -> CheckupReason?
    var tags: () -> [CheckupTag]
    var endListening: () -> Void
    /// Whether the page of 1.1.1.1 opened.
    var internet: (CheckupLink) async -> Bool
    /// How many sites showed a certificate, and whether something re-signs them.
    var certificates: (CheckupLink) async -> (received: Int, intercepted: Bool)
    /// Tells what is known each time another name has been compared.
    var dns: (CheckupLink, _ found: @escaping (CheckupDNS) -> Void) async -> Void
    /// Of this network only, unless a scan is running already.
    var scan: (CheckupLink) async -> CheckupScan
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

    // For another look at one finding of a checkup of that network.

    /// These devices alone, in their order; nil for one that does not answer, or whose address another device has now.
    var look: ([CheckupSubject], CheckupNetwork?) async -> [CheckupHost?] = { subjects, _ in subjects.map { _ in nil } }
    /// The router alone; nil when it does not answer.
    var router: (CheckupNetwork?) async -> CheckupHost? = { _ in nil }
    /// The router's forwardings that are on, and the devices of the network when they are listed. Nil: it does not tell.
    var forwardings: (CheckupNetwork?) async -> (mappings: [PortMapping], hosts: [CheckupHost]?)? = { _ in nil }
    /// What the person says of the device now.
    var trust: (CheckupSubject, CheckupNetwork?) -> DeviceTrust = { _, _ in .unknown }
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
            },
            listeningTrouble: { trouble(ble) },
            tags: {
                TrackerDetector.trackers(in: Array(ble.heard.values), now: .now).map { CheckupTag($0.assessment) }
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
            dns: { link, found in
                var known = CheckupDNS(compared: 0)
                async let invents = DNSInspector.liesAboutMissingNames()
                await DNSInspector.compare(interface: link.interface) { answer in
                    known.compared += 1
                    if let local = answer.substitution?.local {
                        if local { known.substitutesLocally = true } else { known.substitutesOutside = true }
                    }
                    found(known)
                }
                known.inventsNames = await invents == true
                found(known)
            },
            scan: { link in
                let own = lan.isUnderway ? nil : lan.scan(only: link.lan)
                scan.number = own
                let finished = await lan.finishedScan()
                // After Stop and Scan on the LAN tab it is the person's scan that has ended.
                let isOwn = own == lan.launches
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
                    return CheckupScan(trouble: trouble, isOwn: isOwn, networkAtStart: lan.networkAtStart)
                }
                // Cleared on the LAN tab meanwhile: what is in the list is not all there is.
                guard lan.lastFinish?.isWhole == true, !lan.devices.isEmpty else { return CheckupScan(trouble: .noAnswer, isOwn: isOwn) }
                let table = lan.gateway?.profile.portForwarding
                return CheckupScan(hosts: lan.sortedDevices.map(CheckupHost.init), gateway: lan.gateway?.macAddress?.description,
                                   forwardings: table?.supported == true ? table?.mappings.filter(\.enabled) : nil, number: lan.lastFinish?.number ?? 0,
                                   ssid: lan.lastFinish?.ssid, subnet: lan.lastFinish?.subnet, isOwn: isOwn)
            },
            // One the user started goes on without the checkup.
            cancelScan: {
                if let number = scan.number { lan.stop(launch: number) }
            },
            scanProgress: {
                guard case .scanning(let fraction, _) = lan.state else { return (0, false) }
                return (fraction, lan.checkingForwarding)
            },
            keepAwake: { UIApplication.shared.isIdleTimerDisabled = $0 },
            location: { location(wifi) },
            askLocation: {
                wifi.enable()
                while !wifi.isDecided, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                await wifi.refresh()
            },
            localNetwork: {
                if lan.state == .localNetworkDenied, scan.askedAfter != lan.launches { return .denied }
                if let kept = defaults.string(forKey: localNetworkKey) { return kept == "denied" ? .denied : .allowed }
                return lan.scanCount > 0 || !lan.knownHosts.networks.isEmpty ? .allowed : .notAsked
            },
            askLocalNetwork: {
                let answer = await LocalNetworkAccess.check()
                guard !Task.isCancelled else { return }
                scan.askedAfter = lan.launches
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
            },
            look: { subjects, network in
                let listed = subjects.map { lan.device(for: $0, on: network) }
                let ips = zip(subjects, listed).map { $1?.ipAddress ?? $0.ip }
                let found = await lan.look(at: Set(ips.compactMap(\.self)), isListed: lan.isStill(on: network))
                return subjects.indices.map { index in
                    let subject = subjects[index]
                    guard let device = ips[index].flatMap({ found[$0] }),
                          listed[index] != nil || CheckupRules.isSameDevice(subject.prints, device.fingerprints) else { return nil }
                    var host = CheckupHost(device)
                    host.trust = trust(of: subject, on: network, lan)
                    return host
                }
            },
            router: { network in
                let isListed = lan.isStill(on: network) && lan.gateway != nil
                guard let ip = isListed ? lan.gateway?.ipAddress : SubnetInfo.current()?.gateway else { return nil }
                return await lan.look(at: [ip], isListed: isListed)[ip].map { CheckupHost($0) }
            },
            forwardings: { network in
                let isListed = lan.isStill(on: network) && lan.gateway != nil
                guard let mappings = await lan.forwardingsNow(isListed: isListed) else { return nil }
                return (mappings, isListed ? lan.sortedDevices.map { CheckupHost($0) } : nil)
            },
            trust: { trust(of: $0, on: $1, lan) })
    }

    private static func trust(of subject: CheckupSubject, on network: CheckupNetwork?, _ lan: LANScanner) -> DeviceTrust {
        if let device = lan.device(for: subject, on: network) { return device.trust }
        // Not in the list: the mark is kept by what the device was recognised by.
        func prints(_ kind: String) -> [String] { subject.prints.filter { $0.hasPrefix(kind) }.map { String($0.dropFirst(kind.count)) } }
        let device = LANDevice(ipAddress: subject.ip ?? "", macAddress: prints("mac:").first.flatMap { MACAddress(string: $0) }, hostnames: prints("name:"))
        return lan.labels.label(for: device)?.trust ?? .unknown
    }

    /// iOS does not say whether local network access was asked for, so the answer is kept.
    private static let localNetworkKey = "checkupLocalNetwork"

    /// The last scan the checkup has started, by `LANScanner.launches`.
    private final class OwnScan {
        var number: Int?
        /// The last scan there had been when iOS was asked about the local network: its answer is newer than that scan.
        var askedAfter: Int?
    }

    private static func location(_ wifi: WiFiInfo) -> CheckupAccess {
        .location(isDecided: wifi.isDecided, isAuthorized: wifi.isAuthorized, isPrecise: wifi.isPrecise, isNameOn: wifi.enabled)
    }

    private static func trouble(_ ble: BLEScanner) -> CheckupReason? {
        switch ble.state {
        // At rest is only the tab: the checkup listens on its own.
        case .scanning, .idle: nil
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
            return CheckupLink(kind: kind, subnet: subnet, trouble: location(wifi).whyNoName)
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
    nonisolated init(_ device: LANDevice) {
        self.init(device, risks: Dictionary(device.riskFindings.map { ($0.code, $0.ports) }, uniquingKeysWith: +))
    }

    /// `PortRisk` judges the router's rules by the host itself, before it has any findings.
    nonisolated init(_ device: LANDevice, risks: [RiskCode: [Int]]) {
        let name = device.displayName
        self.init(
            ip: device.ipAddress, name: name == device.ipAddress ? nil : name, kind: device.art, prints: device.fingerprints,
            trust: device.trust, isRouter: device.isGateway, isPhone: device.isLocalDevice,
            risks: risks,
            openPorts: Set(device.openPorts.map(\.number)), portsScanned: device.portsScanned,
            hasRTSP: !device.profile.rtsp.isEmpty, webPorts: Set(device.profile.banners.map(\.port)), port5000: device.port5000,
            inbound: device.profile.inbound.filter(\.enabled),
            guestsUnknown: device.openPorts.contains { $0.number == 445 } && device.profile.windows?.isCertain != true)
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
