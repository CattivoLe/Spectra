import Foundation
import Network
import Synchronization

/// Which addresses of the network are tried.
nonisolated struct StayScope: Equatable, Sendable {
    /// A subnet of this size is tried whole; of a larger one, the block of this size around the phone.
    static let prefix = 22
    static let most = 1 << (32 - prefix) - 2

    var addresses: [String]
    /// All the subnet has.
    var total: Int
    /// The first and the last address of the subnet, where routers stand.
    var edges: Set<String>

    init(ip: String, netmask: String) {
        guard let address = parseIP(ip), let mask = parseIP(netmask), mask.nonzeroBitCount <= 30 else {
            // A subnet of one or two addresses has no neighbours.
            (addresses, total, edges) = ([], 0, [])
            return
        }
        let widest = ~UInt32(0) << (32 - UInt32(Self.prefix))
        let first = address & max(mask, widest), last = first | ~max(mask, widest)
        addresses = ((first + 1)..<last).map(formatIP)
        total = Int(~mask) - 1
        edges = [formatIP(address & mask + 1), formatIP(address | ~mask - 1)]
    }
}

/// What the scan of someone else's network connects to, and nothing else.
nonisolated enum StayPorts {
    /// Tried on every address: an answer of any kind says that somebody is there.
    static let sweep: [UInt16] = [80, 443, 554, 7000, 8000, 8080, 8554, 62078]
    /// Asked for `OPTIONS` when open.
    static let rtsp: Set<Int> = [554, 8554]
    /// Asked for the start page when open, for its title.
    static let web: Set<Int> = [80, 443, 8000, 8080]
    /// Never, even when the device itself sends there for its description.
    static let closed: Set<Int> = [23, 137, 445, 5555]

    /// Whether the description of itself that a device names may be read: on that device, from a port that is one.
    static func mayRead(_ location: String, of ip: String) -> Bool {
        guard LANIdentity.locationIsOnHost(location, ip: ip), let port = URL(string: location).flatMap(LANIdentity.port) else { return false }
        return !closed.contains(Int(port))
    }

    /// Where the network answers for everybody, an open video port still says something while it is open at no more
    /// addresses than this.
    static let mostStreams = 16
}

/// What the scan has met so far.
nonisolated struct StayNeighbours: Equatable, Sendable {
    /// Those that answered, the router and the phone included.
    var hosts: [StayHost] = []
    /// Addresses tried, the phone's own included.
    var swept = 0
    var total = 0
    /// Every address had its turns, so what is known of who is there is final.
    var isSwept = false
    /// Why it did not get to the end.
    var trouble: StayReason?
    /// The router's address is a guess, and nobody answers there: somebody else is the router then.
    var hasUnknownRouter = false
    /// The first and the last address of the subnet.
    var edges: Set<String> = []

    /// How many answered besides the phone and the router. The only one there is may be the router too, under its second
    /// address, unless something speaks for a camera.
    var seen: Int {
        let others = hosts.filter { !$0.isPhone && !$0.isRouter }
        if others.count == 1, hasUnknownRouter || edges.contains(others[0].ip), StayRules.signs(of: others[0]).isEmpty { return 0 }
        return others.count
    }

    /// Without neighbours there is nobody to answer for.
    var answersForAll: Bool { seen > 0 && StayRules.answersForAll(tried: max(swept - 1, 0), answered: hosts.count { !$0.isPhone }) }
}

/// How the scan reaches the network. The tests put in their own.
struct StayProbes {
    var tcp: (_ targets: [(ip: String, port: UInt16)], _ progress: @escaping @MainActor (Double) -> Void) async -> [TCPProbe]
    var bonjour: () async -> BonjourFindings
    var rtsp: (_ ip: String, _ port: Int) async -> RTSPService?
    /// The answers of one address to the UPnP search.
    var search: (_ ip: String) async -> [LANIdentity.SSDPReply]
    /// The description at the address one of them names.
    var description: (_ ip: String, _ location: String) async -> UPnPIdentity?
    var page: (_ ip: String, _ port: Int) async -> HTTPBanner?
    /// The subnet the phone is on at the moment.
    var subnet: () -> SubnetInfo?
    /// Watches from now on; the answer is whether the Wi‑Fi has been away since, even for a moment, or something could not be
    /// sent.
    var watch: () -> () -> Bool

    static func live(_ route: LANRoute) -> StayProbes {
        StayProbes(
            tcp: { await probeTCP($0, timeout: .milliseconds(1500), through: route, progress: $1) },
            bonjour: { await discoverBonjourHosts(timeout: 5, discreet: true) },
            rtsp: { ip, port in await runInBackground { LANProbes.rtspService(ip, port: port, through: route) } },
            search: { ip in await runInBackground { LANProbes.searchUPnP(ip, through: route) } },
            description: { ip, location in await runInBackground { LANProbes.describeUPnP(location, ip: ip, through: route) } },
            page: { ip, port in await runInBackground { LANProbes.httpBanners(ip, ports: [port], through: route).first } },
            subnet: { SubnetInfo.current() },
            watch: {
                let watch = WiFiWatch()
                return { watch.wasAway || route.hasFailed }
            })
    }
}

/// Notices that the Wi‑Fi went away, also between two looks at it. Watches for as long as it is kept.
nonisolated final class WiFiWatch: Sendable {
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private let seen = Mutex((here: false, away: false))

    var wasAway: Bool { seen.withLock { $0.away } }

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            // Only what was there can go away: a network without the internet may never count as usable.
            self?.seen.withLock { seen in
                if path.status == .satisfied { seen.here = true } else if seen.here { seen.away = true }
            }
        }
        monitor.start(queue: DispatchQueue(label: "cattivole.stay-wifi"))
    }

    deinit { monitor.cancel() }
}

/// The network the person has agreed about, and whether the phone is still on it.
private final class StayPlace {
    private let subnet: SubnetInfo
    private let probes: StayProbes
    private let wasAway: () -> Bool
    /// Why nothing more may be sent. It stays, even if the phone comes back.
    private(set) var trouble: StayReason?

    init(_ subnet: SubnetInfo, _ probes: StayProbes) {
        self.subnet = subnet
        self.probes = probes
        wasAway = probes.watch()
    }

    /// Asked before everything that goes out: the addresses of another network are nobody's to try.
    func isSame() -> Bool {
        if trouble != .networkChanged, let found = look() { trouble = found }
        return trouble == nil
    }

    private func look() -> StayReason? {
        // Wi‑Fi is gone for now; whether for good is seen at the end.
        guard let now = probes.subnet() else { return .noAnswer }
        guard now.networkLabel == subnet.networkLabel else { return .networkChanged }
        // Many networks have the same range. A new address of the phone, or a Wi‑Fi that came back, may mean another one: the
        // last look at the network tells. On the same one those asked meanwhile could not have been heard.
        return now.localIP == subnet.localIP && !wasAway() ? nil : .noAnswer
    }
}

/// Looks at who is on someone else's network, gently: the ports of `StayPorts`, no shares, no passwords, no video, and
/// nothing it learns goes to the list of the LAN tab.
struct StayScan {
    var subnet: SubnetInfo
    var probes: StayProbes

    /// How many devices are asked who they are at a time.
    private static let together = 8
    /// How many descriptions of one device are read.
    private static let descriptions = 4

    init(subnet: SubnetInfo, probes: StayProbes? = nil) {
        self.subnet = subnet
        self.probes = probes ?? .live(LANRoute(address: subnet.localIP))
    }

    /// `found` is told each time more is known: whatever ends the scan early, that stays.
    func run(progress: @escaping (Double) -> Void = { _ in }, found: @escaping (StayNeighbours) -> Void = { _ in }) async -> StayNeighbours {
        let scope = StayScope(ip: subnet.localIP, netmask: subnet.netmask)
        var known = StayNeighbours(total: scope.total, edges: scope.edges)
        guard !scope.addresses.isEmpty else {
            known.isSwept = true
            return known
        }
        let others = scope.addresses.filter { $0 != subnet.localIP }
        let hasOwn = others.count < scope.addresses.count
        var open: [String: Set<Int>] = [:]
        let place = StayPlace(subnet, probes)

        func isHere() -> Bool {
            defer { known.trouble = place.trouble }
            return place.isSame()
        }

        /// The ports that kept silent the first time.
        var silent: [String: [UInt16]] = [:]

        /// Adds who has answered; false when the phone is not where it was, and nothing more may be sent.
        func sweep(_ addresses: [String], from start: Double, to end: Double, isFirst: Bool) async -> Bool {
            // A few at a time, to notice in between that the phone has moved to another network.
            let step = 64
            for first in stride(from: 0, to: addresses.count, by: step) {
                guard !Task.isCancelled, isHere() else { return false }
                let part = addresses[first..<min(first + step, addresses.count)]
                let targets = part.flatMap { ip in (isFirst ? StayPorts.sweep : silent[ip] ?? []).map { (ip: ip, port: $0) } }
                let answers = await probes.tcp(targets) { _ in }
                guard !Task.isCancelled else { return false }
                for (target, answer) in zip(targets, answers) {
                    if answer != .silent {
                        open[target.ip, default: []].formUnion(answer == .open ? [Int(target.port)] : [])
                    } else if isFirst {
                        silent[target.ip, default: []].append(target.port)
                    }
                }
                if isFirst { known.swept = first + part.count + (hasOwn ? 1 : 0) }
                for ip in part where open[ip] != nil {
                    let host = host(ip, open: open[ip])
                    if let index = known.hosts.firstIndex(where: { $0.ip == ip }) { known.hosts[index] = host } else { known.hosts.append(host) }
                }
                found(known)
                progress(start + (end - start) * Double(first + part.count) / Double(addresses.count))
            }
            return true
        }

        guard !Task.isCancelled, isHere() else { return known }
        async let names = probes.bonjour()
        guard await sweep(others, from: 0, to: 0.4, isFirst: true) else { return known }
        // The first connection to a device waits for its hardware address, which one asleep may not give in time.
        // The same goes for a slow port of one that has answered on another.
        guard await sweep(others.filter { silent[$0] != nil }, from: 0.4, to: 0.75, isFirst: false) else { return known }
        var bonjour = await names
        guard !Task.isCancelled else { return known }
        bonjour.names = bonjour.names.filter { subnet.contains($0.key) }
        bonjour.services = bonjour.services.filter { subnet.contains($0.key) }

        // Everybody who accepted or refused a connection, or announced themselves. The phone's memory of hardware addresses
        // does not count: a network may answer that for others.
        let named = Set(bonjour.names.keys).union(bonjour.services.keys), answered = named.union(open.keys)
        known.hosts = answered.sorted { (parseIP($0) ?? 0) < (parseIP($1) ?? 0) }.map { host($0, open: open[$0], bonjour) }
        known.isSwept = true
        known.hasUnknownRouter = subnet.gatewayIsGuess && !known.hosts.contains(where: \.isRouter)
        found(known)

        // Those that may stream video first: the time may run out.
        let neighbours = known.hosts.filter { !$0.isPhone }.map(\.ip)
        func mayStream(_ ip: String) -> Bool { !StayPorts.rtsp.isDisjoint(with: open[ip] ?? []) }
        let streams = neighbours.filter(mayStream)
        // Hundreds of made-up devices are not asked who they are: only those that spoke for themselves are, and a few with an
        // open video port whether they stream.
        let isCrowd = known.answersForAll
        let queue = isCrowd
            ? (streams.count <= StayPorts.mostStreams ? streams : streams.filter(named.contains)) + neighbours.filter { named.contains($0) && !mayStream($0) }
            : streams + neighbours.filter { !mayStream($0) }
        var next = 0, asked = 0
        let isDone = await withTaskGroup(of: (ip: String, answers: Answers).self) { group in
            func ask() {
                guard next < queue.count else { return }
                let ip = queue[next], ports = open[queue[next]] ?? []
                next += 1
                let onlyStream = isCrowd && !named.contains(ip)
                group.addTask { await (ip, answers(of: ip, open: ports, onlyStream: onlyStream, in: place)) }
            }
            for _ in 0..<Self.together { ask() }
            for await (ip, answers) in group {
                // What it has said counts, whatever has happened to the network since.
                if let index = known.hosts.firstIndex(where: { $0.ip == ip }) {
                    known.hosts[index] = host(ip, open: open[ip], bonjour, answers)
                }
                guard !Task.isCancelled, isHere() else {
                    group.cancelAll()
                    return false
                }
                asked += 1
                found(known)
                progress(0.75 + 0.25 * Double(asked) / Double(queue.count))
                ask()
            }
            return true
        }
        if isDone, !Task.isCancelled { _ = isHere() }
        return known
    }

    /// What one device has said for itself.
    private struct Answers: Sendable {
        var profile = LANProfile()
        /// The type of the camera it has answered the UPnP search as, whatever its description says.
        var cameraType: String?
    }

    /// One question at a time: after Stop, or on another network, the next one is not asked.
    private func answers(of ip: String, open: Set<Int>, onlyStream: Bool, in place: StayPlace) async -> Answers {
        func mayAsk() -> Bool { !Task.isCancelled && place.isSame() }
        var answers = Answers()
        for port in open.intersection(StayPorts.rtsp).sorted() where mayAsk() {
            if let service = await probes.rtsp(ip, port) { answers.profile.rtsp.append(service) }
        }
        if onlyStream { return answers }
        if mayAsk() { (answers.profile.upnp, answers.cameraType) = await upnp(of: ip, while: mayAsk) }
        for port in open.intersection(StayPorts.web).sorted() where mayAsk() {
            if let page = await probes.page(ip, port) { answers.profile.banners.append(page) }
        }
        return answers
    }

    /// What a device says of itself over UPnP. It may stand for several, each with a description of its own: the camera among
    /// them matters most.
    private func upnp(of ip: String, while mayAsk: () -> Bool) async -> (UPnPIdentity?, cameraType: String?) {
        let replies = await probes.search(ip)
        guard !replies.isEmpty else { return (nil, nil) }
        var locations: [String] = []
        for case let location? in replies.map(\.location) where !locations.contains(location) && StayPorts.mayRead(location, of: ip) {
            locations.append(location)
        }
        var found = UPnPIdentity()
        for location in locations.prefix(Self.descriptions) where mayAsk() {
            guard let described = await probes.description(ip, location) else { continue }
            let isCamera = NotableDevice.isCameraType(described.deviceType)
            if isCamera || found == UPnPIdentity() { found = described }
            if isCamera { break }
        }
        let types = replies.compactMap(LANIdentity.deviceType)
        // Without a description the answer itself still says what answers.
        if found == UPnPIdentity() { found.deviceType = types.first { !NotableDevice.isCameraType($0) } }
        found.server = replies.lazy.compactMap(\.server).first
        // A camera may be inside another device, whose description tells of that one alone.
        return (found, types.first(where: NotableDevice.isCameraType))
    }

    private func host(_ ip: String, open: Set<Int>?, _ bonjour: BonjourFindings = BonjourFindings(), _ answers: Answers = Answers()) -> StayHost {
        StayHost(ip: ip, names: bonjour.names[ip] ?? [], services: bonjour.services[ip] ?? [], ports: open ?? [], profile: answers.profile, cameraType: answers.cameraType,
                 isRouter: ip == subnet.gateway, isPhone: ip == subnet.localIP)
    }
}

extension StayHost {
    /// iOS tells no hardware addresses of others, so there is no maker.
    init(ip: String, names: [String], services: [ServiceAdvertisement], ports: Set<Int>, profile: LANProfile, cameraType: String?, isRouter: Bool, isPhone: Bool) {
        let upnp = profile.upnp, pages = profile.banners
        let written = pages.flatMap { [$0.title, $0.realm].compactMap(\.self) }
        let words = names + services.flatMap { [$0.name, $0.model].compactMap(\.self) }
            + [upnp?.friendlyName, upnp?.model, upnp?.manufacturer].compactMap(\.self) + written
        func device(_ profile: LANProfile, _ names: [String], _ services: [ServiceAdvertisement]) -> LANDevice {
            LANDevice(ipAddress: ip, hostnames: names, openPorts: ports.sorted().map { DiscoveredPort(number: $0, service: DiscoveredPort.serviceName(for: $0)) },
                      services: services, isGateway: isRouter, isLocalDevice: isPhone, profile: profile)
        }
        let shown = device(profile, names, services).displayName
        // Of a page only what is the sign itself, and a router's is none.
        let sign = isRouter ? nil : written.first(where: StayRules.isCameraName)
        // Only the words go: what kind of service it is still tells the kind of device.
        let plainServices = services.map { service in
            var service = service
            if !Self.isPlain(service.name) { service.name = "" }
            if !Self.isPlain(service.model) { service.model = nil }
            return service
        }
        self.init(
            ip: ip, name: shown != ip ? shown : sign, words: words,
            kind: device(Self.plain(profile), names.filter(Self.isPlain), plainServices).art,
            upnpType: cameraType ?? upnp?.deviceType, hasRTSP: !profile.rtsp.isEmpty, isRouter: isRouter, isPhone: isPhone)
    }

    /// Without what speaks for a camera: the kind has to say what else it may be.
    private static func plain(_ profile: LANProfile) -> LANProfile {
        guard var upnp = profile.upnp else { return LANProfile() }
        if !isPlain(upnp.friendlyName) { upnp.friendlyName = nil }
        if !isPlain(upnp.model) { upnp.model = nil }
        if !isPlain(upnp.manufacturer) { upnp.manufacturer = nil }
        if NotableDevice.isCameraType(upnp.deviceType) { upnp.deviceType = nil }
        return LANProfile(upnp: upnp)
    }

    /// "CCTV" has a TV in it.
    private static func isPlain(_ text: String?) -> Bool { !(text.map(StayRules.isCameraName) ?? false) }
}
