import Foundation

/// A host of the network, as the rules see it.
nonisolated struct CheckupHost: Equatable, Sendable {
    var ip: String
    /// Nil when the host is known by its address alone.
    var name: String?
    var kind: DeviceArt = .unknown
    var prints: [String]
    var trust: DeviceTrust = .unknown
    var isRouter = false
    var isPhone = false
    /// What the port scan says, with the ports behind it.
    var risks: [RiskCode: [Int]] = [:]
    var openPorts: Set<Int> = []
    var portsScanned = false
    /// It answered as a video camera.
    var hasRTSP = false
    /// Ports a web page was found on.
    var webPorts: Set<Int> = []
    var port5000: Port5000 = .web
    /// The router's rules that are on and lead here.
    var inbound: [PortMapping] = []
    /// It shares folders, but the talk about guests broke off: what is known of them is not of this look.
    var guestsUnknown = false
}

/// A Bluetooth tag nearby.
nonisolated struct CheckupTag: Equatable, Sendable {
    /// `findMy`, `findMyDevice`, `tile`, `smartTag`, `chipolo`, `pebblebee` or `other`.
    var kind: String
    /// In English: the file is the same in every language.
    var name: String
    var level: TrackerAssessment.Level
    var separated: Bool?
    var minutes: Int

    /// Its address changes, so the kind is all it can be recognised by.
    var fingerprint: String { kind == "other" ? "kind:other:\(name.lowercased())" : "kind:\(kind)" }
}

/// Everything one run has learned. Only what a finished block found counts.
nonisolated struct CheckupFacts: Equatable, Sendable {
    var place: CheckupPlace = .own
    var network: CheckupNetwork?
    var blocks: [CheckupBlock: CheckupBlockState] = [:]
    var security: WiFiInfo.Security?
    var hosts: [CheckupHost] = []
    /// The router's forwardings that are on, wherever they lead.
    var forwardings: [PortMapping] = []
    var intercepted = false
    /// DNS gave someone else's public address for a site.
    var substitutesOutside = false
    /// DNS gave an address of a local network for a site.
    var substitutesLocally = false
    var inventsNames = false
    var tags: [CheckupTag] = []
    var hasScreenLock = true

    func isDone(_ block: CheckupBlock) -> Bool { blocks[block]?.isDone == true }
}

/// What the checkup says, from what the checks found: actions, their order, the verdict, what changed. Pure, and in step
/// with CheckupRules.kt: the same facts give the same codes on both platforms.
nonisolated enum CheckupRules {
    // MARK: Actions

    /// What a port finding becomes in the checkup.
    enum PortOutcome: Equatable {
        case action(CheckupRule)
        /// Judged by the forwardings themselves.
        case forwarding
        /// Stays in the device's card.
        case nothing
    }

    static func outcome(of code: RiskCode) -> PortOutcome {
        switch code {
        case .telnet: .action(.telnet)
        case .adb: .action(.adb)
        case .redis: .action(.redis)
        case .guestShares: .action(.guestShares)
        case .rdp, .vnc, .appleRemote, .webmin: .action(.remoteAccess)
        case .smb, .nfs, .mqtt, .database: .action(.dataServices)
        case .rtsp: .action(.camera)
        case .ftp: .action(.ftp)
        case .tr069: .action(.tr069)
        case .routerWebPage: .action(.routerHttp)
        case .inbound, .forwardingOn, .upnpControl: .forwarding
        case .rpc, .upnp, .mail, .webPage, .devServer, .print, .ssh: .nothing
        }
    }

    /// The rules whose text names a device. "Trusted" makes these milder; the router's own settings it does not touch.
    static let aboutDevices: Set<CheckupRule> = [
        .internetDanger, .adb, .telnet, .guestShares, .redis, .suspiciousDevice, .newDevice, .internetOpen, .remoteAccess,
        .dataServices, .camera, .ftp,
    ]

    /// Every action, sorted, before anything is hidden. `known` is the network as it was before this run.
    static func actions(_ facts: CheckupFacts, known: CheckupKnownNetwork?) -> [CheckupAction] {
        var found: [CheckupAction] = []
        func add(_ rule: CheckupRule, value: String? = nil) {
            guard !found.contains(where: { $0.rule == rule.rawValue }) else { return }
            found.append(CheckupAction(rule: rule.rawValue, weight: rule.weight.rawValue, subjects: [], value: value))
        }

        if facts.isDone(.wifi) {
            switch (facts.security, facts.place) {
            case (.open, .own): add(.wifiOpen)
            case (.wep, .own): add(.wifiWep)
            case (.open, .foreign), (.wep, .foreign): add(.wifiOpenForeign)
            default: break
            }
        }

        var hosts: [CheckupRule: [CheckupHost]] = [:]
        var ports: [String: Set<Int>] = [:]
        if facts.isDone(.devices) {
            let newcomers = newcomers(facts.hosts, on: known)
            for (index, host) in facts.hosts.enumerated() {
                for code in RiskCode.allCases {
                    guard let found = host.risks[code], case .action(let rule) = outcome(of: code) else { continue }
                    if rule == .remoteAccess || rule == .dataServices { ports[rule.rawValue + host.ip, default: []].formUnion(found) }
                    if aboutDevices.contains(rule) {
                        if hosts[rule]?.contains(where: { $0.ip == host.ip }) != true { hosts[rule, default: []].append(host) }
                    } else {
                        add(rule)
                    }
                }
                guard !host.isRouter, !host.isPhone else { continue }
                if host.trust == .suspicious { hosts[.suspiciousDevice, default: []].append(host) }
                if host.trust == .unknown, newcomers.contains(index) { hosts[.newDevice, default: []].append(host) }
            }
            if known?.baselineAt == nil { add(.reviewDevices) }
        }

        if facts.isDone(.forwarding) {
            add(.routerUpnp)
            let reached = facts.hosts.filter { !$0.inbound.isEmpty }
            for host in reached {
                if let rule = reach(host) { hosts[rule, default: []].append(host) }
            }
            if reached.isEmpty, !facts.forwardings.isEmpty { add(.portForwards) }
        }

        for (rule, hosts) in hosts {
            if let action = grouped(rule, hosts, ports: { ports[rule.rawValue + $0.ip] }) { found.append(action) }
        }

        if facts.isDone(.connection), facts.intercepted { add(.httpsIntercepted) }
        if facts.isDone(.dns) {
            if facts.substitutesOutside { add(.dnsSubstituted) }
            if facts.substitutesLocally { add(.dnsLocal) }
            if facts.inventsNames { add(.dnsInvents) }
        }
        if facts.isDone(.phone), !facts.hasScreenLock { add(.screenLockOff) }
        if facts.isDone(.trackers) { found += tagActions(facts.tags) }

        return found.sorted(by: goesFirst)
    }

    private static func grouped(_ rule: CheckupRule, _ hosts: [CheckupHost], ports: (CheckupHost) -> Set<Int>?) -> CheckupAction? {
        let subjects = hosts.compactMap { host -> (host: CheckupHost, weight: CheckupWeight)? in
            let weight = host.trust == .trusted ? rule.weight.lowered : rule.weight
            return weight.map { (host, $0) }
        }.map { host, weight in
            CheckupSubject(name: host.name, ip: host.ip, kind: host.kind == .unknown ? nil : host.kind.rawValue.lowercased(),
                           ports: ports(host)?.sorted(), prints: host.prints, weight: weight.rawValue)
        }
        let sorted = ordered(subjects)
        return sorted.first.map { CheckupAction(rule: rule.rawValue, weight: $0.weight, subjects: sorted) }
    }

    /// The devices of one action: the most urgent first, then by name.
    static func ordered(_ subjects: [CheckupSubject]) -> [CheckupSubject] {
        subjects.sorted { a, b in
            let (urgent, other) = (CheckupWeight(rawValue: a.weight) ?? .tip, CheckupWeight(rawValue: b.weight) ?? .tip)
            if urgent != other { return urgent > other }
            let (left, right) = (a.title.lowercased(), b.title.lowercased())
            if left != right { return left < right }
            return (a.ip.flatMap(parseIP) ?? 0) < (b.ip.flatMap(parseIP) ?? 0)
        }
    }

    private static func tagActions(_ tags: [CheckupTag]) -> [CheckupAction] {
        func action(_ rule: CheckupRule, _ tags: [CheckupTag], value: (CheckupTag) -> String? = { _ in nil }) -> CheckupAction? {
            guard let first = tags.first else { return nil }
            var seen: Set<String> = []
            let subjects = tags.filter { seen.insert($0.fingerprint).inserted }.map { tag in
                CheckupSubject(name: tag.name, kind: DeviceArt.tag.rawValue, prints: [tag.fingerprint], weight: rule.weight.rawValue)
            }
            return CheckupAction(rule: rule.rawValue, weight: rule.weight.rawValue, subjects: subjects, value: value(first))
        }
        let following = tags.filter { $0.level == .alert }.sorted { $0.minutes > $1.minutes }
        let watched = tags.filter { $0.level == .watch }
        return [
            action(.trackerFollows, following) { String($0.minutes) },
            action(.trackerLost, watched.filter { $0.separated == true }),
            action(.trackerNearby, watched.filter { $0.separated == nil }) { $0.kind },
        ].compactMap { $0 }
    }

    static func goesFirst(_ a: CheckupAction, _ b: CheckupAction) -> Bool {
        let (left, right) = (a.knownWeight ?? .tip, b.knownWeight ?? .tip)
        if left != right { return left > right }
        return (a.knownRule?.order ?? .max) < (b.knownRule?.order ?? .max)
    }

    /// Which of `hosts` were not there when this network was first looked at. Without a baseline nothing is new.
    private static func newcomers(_ hosts: [CheckupHost], on known: CheckupKnownNetwork?) -> Set<Int> {
        guard let known, let baseline = known.baselineAt else { return [] }
        let found = match(hosts.map(\.prints), to: known.devices.map(\.prints))
        return Set(hosts.indices.filter { index in found[index].map { known.devices[$0].firstSeen > baseline } ?? true })
    }

    // MARK: Forwardings

    /// Ports that must not be reachable from the internet. 5000 counts only when it is a web page.
    static let dangerousPorts: Set<Int> = [
        22, 23, 3283, 3389, 5555, 5900, 7547, 10000,
        21, 139, 445, 548, 2049,
        1883, 3306, 5432, 6379,
        554, 8554,
        80, 81, 443, 3000, 5000, 5001, 8000, 8001, 8008, 8080, 8081, 8123, 8443, 8888, 9000, 9090,
    ]
    /// The other ports `PortRisk` knows: open to the internet they are worth a question, not an alarm.
    static let ordinaryPorts: Set<Int> = [25, 110, 143, 111, 135, 1900, 49152, 515, 9100]
    /// Plex is made to be reached from outside.
    static let plexPort = 32400

    /// The worse of what the rules leading to this host mean; nil when none does.
    static func reach(_ host: CheckupHost) -> CheckupRule? {
        let outcomes = host.inbound.map { judge($0, to: host) }
        return outcomes.contains(.internetDanger) ? .internetDanger : outcomes.first
    }

    /// The first row of the table that fits. What the port inside is for says more than its number outside.
    static func judge(_ rule: PortMapping, to host: CheckupHost) -> CheckupRule {
        let inside = rule.internalPort
        func isDangerous(_ port: Int) -> Bool {
            port == 5000 ? host.port5000 == .web : dangerousPorts.contains(port)
        }
        if let only = rule.remoteHost, !["", "*", "0.0.0.0"].contains(only) { return .internetOpen }
        if host.kind == .camera || host.hasRTSP { return .internetDanger }
        if rule.proto.uppercased() != "TCP" { return .internetOpen }
        if inside == plexPort { return .internetOpen }
        let isUsuallyChecked = DiscoveredPort.commonPorts.contains { $0.port == inside }
        if isUsuallyChecked, host.portsScanned, !host.openPorts.contains(inside) { return .internetOpen }
        if isDangerous(inside) { return .internetDanger }
        if host.webPorts.contains(inside), inside != 5000 || host.port5000 == .web { return .internetDanger }
        if isDangerous(rule.externalPort) { return .internetDanger }
        return .internetOpen
    }

    // MARK: Verdict and list

    /// What is judged and shown: known rules that are not hidden, in order.
    static func visible(_ checkup: Checkup) -> [CheckupAction] {
        checkup.actions.filter { !$0.isHidden && $0.knownRule != nil && $0.knownWeight != nil }.sorted(by: goesFirst)
    }

    static func hidden(_ checkup: Checkup) -> [CheckupAction] {
        checkup.actions.filter { $0.isHidden && $0.knownRule != nil && $0.knownWeight != nil }.sorted(by: goesFirst)
    }

    /// What there is to fix: tips are not counted.
    static func fixes(_ checkup: Checkup) -> [CheckupAction] {
        visible(checkup).filter { $0.knownWeight != .tip }
    }

    static func verdict(_ checkup: Checkup) -> CheckupVerdict {
        let weights = visible(checkup).compactMap(\.knownWeight)
        if weights.contains(.now) { return .act }
        if weights.contains(.soon) { return .improve }
        let missed = CheckupBlock.essential.contains { block in
            !checkup.isDone(block) && !(block == .wifi && checkup.state(block)?.why == .wired)
        }
        return missed ? .incomplete : .clear
    }

    static let listLimit = 5
    /// Tips only keep a short list company.
    static let tipLimit = 3

    /// What the list shows at once and what waits under "N more". `actions` are the visible ones, in order.
    static func pick(_ actions: [CheckupAction]) -> (shown: [CheckupAction], more: [CheckupAction]) {
        var shown: [CheckupAction] = [], more: [CheckupAction] = []
        for action in actions {
            let limit = action.knownWeight == .tip ? tipLimit : listLimit
            if shown.count < limit { shown.append(action) } else { more.append(action) }
        }
        return (shown, more)
    }

    // MARK: Recognising

    /// What two sets of prints have in common, the surest last.
    private enum Likeness: Int, CaseIterable, Comparable {
        case address, name, nameAndAddress, hardware, hardwareAndName, hardwareAndAddress

        static func < (a: Likeness, b: Likeness) -> Bool { a.rawValue < b.rawValue }
    }

    /// Nil when they are of different devices. Two hardware addresses that differ tell devices of one name apart: cameras
    /// of one model share the maker's name. The IP address is enough only when one of the two has nothing else.
    private static func likeness(_ a: [String], _ b: [String]) -> Likeness? {
        let common = a.filter(b.contains)
        let isAddressCommon = common.contains { !isStrong($0) }
        let isNameCommon = common.contains { isStrong($0) && !isHardware($0) }
        if common.contains(where: isHardware) {
            return isAddressCommon ? .hardwareAndAddress : isNameCommon ? .hardwareAndName : .hardware
        }
        if a.contains(where: isHardware), b.contains(where: isHardware) { return nil }
        if isNameCommon { return isAddressCommon ? .nameAndAddress : .name }
        return isAddressCommon && !(a.contains(where: isStrong) && b.contains(where: isStrong)) ? .address : nil
    }

    /// Whether two sets of prints may be of one device. Two devices can share a name: where there are several on each
    /// side, `match` tells them apart.
    static func isSameDevice(_ a: [String], _ b: [String]) -> Bool { likeness(a, b) != nil }

    static func isStrong(_ print: String) -> Bool { !print.hasPrefix("ip:") }

    static func isHardware(_ print: String) -> Bool { print.hasPrefix("mac:") }

    /// The one of `all` that is this device: the surest match wins.
    static func index(of prints: [String], in all: [[String]]) -> Int? {
        var best: (index: Int, likeness: Likeness)?
        for (index, other) in all.enumerated() {
            if let likeness = likeness(prints, other), best.map({ $0.likeness < likeness }) ?? true { best = (index, likeness) }
        }
        return best?.index
    }

    /// When a name alone is enough to be the known device.
    enum Namesakes {
        /// Always: the first one is it, the others are not.
        case first
        /// When there are known ones for all that have it, whichever is which.
        case enough
        /// When only one device has it and only one is known.
        case single
    }

    /// For each device `found` on the network at one time, which of `known` it is. A known one is only one of them, so of
    /// two with the same name the second is another device; the surest matches go first. Only one hardware address may
    /// stand for several: behind a repeater devices share it.
    static func match(_ found: [[String]], to known: [[String]], namesakes: Namesakes = .first) -> [Int?] {
        var having: [String: [Int]] = [:]
        for (index, prints) in known.enumerated() { for print in prints { having[print, default: []].append(index) } }
        // By the known ones in their order.
        let options = found.map { prints in
            Set(prints.flatMap { having[$0] ?? [] }).sorted().compactMap { index in likeness(prints, known[index]).map { (index: index, likeness: $0) } }
        }
        var result = [Int?](repeating: nil, count: found.count)
        var takers: [Int: Int] = [:]
        func isFree(_ index: Int, for device: Int) -> Bool {
            guard let taker = takers[index] else { return true }
            return found[device].contains { isHardware($0) && found[taker].contains($0) }
        }
        for level in Likeness.allCases.reversed() {
            for device in found.indices where result[device] == nil {
                let free = options[device].filter { $0.likeness == level && isFree($0.index, for: device) }
                guard let first = free.first else { continue }
                if namesakes != .first, level == .name {
                    let rivals = found.indices.count { other in
                        result[other] == nil && options[other].contains { $0.index == first.index && $0.likeness == level }
                    }
                    if rivals > free.count || namesakes == .single && free.count > 1 { continue }
                }
                result[device] = first.index
                takers[first.index] = takers[first.index] ?? device
            }
        }
        return result
    }

    /// Whether the device was on the network at `time` or later. One that left does not hide behind another of its name
    /// that stayed; one with nothing but an address is whoever has the address now.
    static func isSeen(_ prints: [String], among devices: [CheckupKnownDevice], since time: Int) -> Bool {
        let alike = devices.compactMap { device in likeness(prints, device.prints).map { (likeness: $0, isSeen: device.lastSeen >= time) } }
        guard let best = alike.map(\.likeness).max() else { return false }
        return alike.contains { $0.likeness == best && $0.isSeen }
    }

    /// What a device is known by once it was met as `found`. Names add up; of the addresses, the hardware one too, only
    /// the last one is the device's.
    static func prints(_ known: [String], adding found: [String]) -> [String] {
        let hasHardware = found.contains(where: isHardware)
        let kept = known.filter { isStrong($0) && !found.contains($0) && !(hasHardware && isHardware($0)) }
        return found.filter(isStrong) + kept + found.filter { !isStrong($0) }
    }

    /// The network's devices after a run that saw `hosts`.
    static func devices(_ known: [CheckupKnownDevice], seeing hosts: [CheckupHost], at now: Int) -> [CheckupKnownDevice] {
        let found = match(hosts.map(\.prints), to: known.map(\.prints))
        var known = known
        for (host, index) in zip(hosts, found) {
            if let index {
                known[index].prints = prints(known[index].prints, adding: host.prints)
                known[index].lastSeen = now
            } else {
                known.append(CheckupKnownDevice(prints: host.prints, firstSeen: now, lastSeen: now))
            }
        }
        guard known.count > deviceLimit else { return known }
        return Array(known.sorted { $0.lastSeen > $1.lastSeen }.prefix(deviceLimit))
    }

    static let deviceLimit = 500

    // MARK: Hiding

    /// Whether what the person hid covers this action: no worse than it was, and about no device that was not there.
    /// Devices hidden on different days add up. `hosts` are all the devices on the network now, with the problem or not:
    /// they tell the hidden one from another of its name. When that cannot be told, the action is shown.
    static func isCovered(_ action: CheckupAction, on network: CheckupNetwork?, by hidden: [CheckupHidden],
                          among hosts: [CheckupHost] = []) -> Bool {
        guard let rule = action.knownRule else { return false }
        let entries = hidden.filter { $0.rule == action.rule && isInScope($0, rule, on: network) }
        func isEnough(_ entry: CheckupHidden, _ weight: String) -> Bool {
            guard let kept = CheckupWeight(rawValue: entry.weight), let weight = CheckupWeight(rawValue: weight) else { return false }
            return weight <= kept
        }
        if action.subjects.isEmpty { return entries.contains { isEnough($0, action.weight) } }
        var present = hosts.map(\.prints)
        present += action.subjects.map(\.prints).filter { !present.contains($0) }
        // Tags are told by their kind alone: any number of them is one.
        let covered = entries.map { entry -> (entry: CheckupHidden, prints: [[String]]) in
            let devices = devices(in: entry)
            let found = match(present, to: devices, namesakes: .enough)
            return (entry, present.indices.filter { index in
                found[index] != nil || present[index].contains(where: isTag) && devices.contains { isSameDevice(present[index], $0) }
            }.map { present[$0] })
        }
        return action.subjects.allSatisfy { subject in
            covered.contains { isEnough($0.entry, subject.weight) && $0.prints.contains(subject.prints) }
        }
    }

    /// The prints of an entry, device by device: each one's end with its address. Tags have none, and need no telling apart.
    static func devices(in entry: CheckupHidden) -> [[String]] {
        var devices: [[String]] = [], current: [String] = []
        for print in entry.prints {
            current.append(print)
            if !isStrong(print) {
                devices.append(current)
                current = []
            }
        }
        return current.isEmpty ? devices : devices + [current]
    }

    static func isInScope(_ entry: CheckupHidden, _ rule: CheckupRule, on network: CheckupNetwork?) -> Bool {
        if isHiddenEverywhere(rule) { return true }
        guard let network, let theirs = entry.network else { return false }
        return network.isSame(as: theirs)
    }

    /// The phone and the tags around it do not depend on the network.
    static func isHiddenEverywhere(_ rule: CheckupRule) -> Bool { rule.block == .phone || rule.block == .trackers }

    // MARK: Comparison

    /// What changed since the checkups before `current`. For every block it is the last one of this network where the
    /// block was checked. `isSeen` tells whether a device was on the network during `current`.
    static func compare(_ current: Checkup, with all: [Checkup], isSeen: ([String]) -> Bool) -> CheckupComparison {
        let earlier = Self.earlier(than: current, in: all)
        var result = CheckupComparison()
        for block in CheckupBlock.allCases where block != .trackers && current.isDone(block) {
            let base = earlier.first { old in
                guard old.isDone(block) else { return false }
                return block == .phone || isSameNetwork(current, old)
            }
            guard let base else { continue }
            if block != .phone { result.since = max(result.since ?? 0, base.finishedAt) }
            compare(block, current, with: base, isSeen: isSeen, into: &result)
        }
        for list in [\CheckupComparison.fixed, \.new, \.gone] { result[keyPath: list].sort { $0.rule.order < $1.rule.order } }
        return result
    }

    /// Newest first.
    private static func earlier(than current: Checkup, in all: [Checkup]) -> [Checkup] {
        all.filter { $0.id != current.id && $0.startedAt < current.startedAt }.sorted { $0.startedAt > $1.startedAt }
    }

    private static func isSameNetwork(_ a: Checkup, _ b: Checkup) -> Bool {
        guard let a = a.network, let b = b.network else { return false }
        return a.isSame(as: b)
    }

    /// The devices from the actions of every checkup of this network before `current` that `isSeen` does not know. Of
    /// every one, not only of the last: when that is deleted, an earlier one is compared with.
    static func unseen(in current: Checkup, after all: [Checkup], isSeen: ([String]) -> Bool) -> [[String]] {
        var met: Set<[String]> = [], unseen: [[String]] = []
        for subject in earlier(than: current, in: all).filter({ isSameNetwork(current, $0) }).flatMap(\.actions).flatMap(\.subjects)
        where !subject.prints.contains(where: isTag) && met.insert(subject.prints).inserted && !isSeen(subject.prints) {
            unseen.append(subject.prints)
        }
        return unseen
    }

    static func isTag(_ print: String) -> Bool { print.hasPrefix("kind:") }

    private static func compare(_ block: CheckupBlock, _ current: Checkup, with base: Checkup, isSeen: ([String]) -> Bool,
                                into result: inout CheckupComparison) {
        // Hidden ones still exist: a pair hidden on one side is neither fixed nor new.
        // All their devices take part, whatever the problem: a camera that still has another one is not its neighbour.
        let before = devices(of: base), after = devices(of: current)
        let same = Dictionary(uniqueKeysWithValues: zip(after, match(after, to: before)))
        let now = pairs(block, current) { prints in same[prints]?.map { before[$0] } ?? prints }, then = pairs(block, base) { $0 }
        for pair in then where !pair.isHidden && !now.contains(where: pair.isSame) {
            if let subject = pair.subject, !isSeen(subject.prints) {
                result.gone.append(pair.change)
            } else if now.contains(where: pair.isMilder) {
                continue // It got worse: only new.
            } else {
                result.fixed.append(pair.change)
            }
        }
        for pair in now where !pair.isHidden && pair.rule.since <= base.rules && !then.contains(where: pair.isSame) {
            // A dangerous port gave way to an ordinary one: only fixed.
            if then.contains(where: pair.isMilder) { continue }
            result.new.append(pair.change)
        }
    }

    /// What a finding becomes when it gets worse: the milder one is then not named beside it. A folder open to guests
    /// hides the question about the password of the same port, and of no other.
    static func worse(_ rule: CheckupRule, _ subject: CheckupSubject?) -> CheckupRule? {
        switch rule {
        case .internetOpen: .internetDanger
        case .dataServices where (subject?.ports ?? []).allSatisfy([139, 445].contains): .guestShares
        default: nil
        }
    }

    private static func devices(of checkup: Checkup) -> [[String]] {
        var met: Set<[String]> = []
        return checkup.actions.flatMap(\.subjects).map(\.prints).filter { !$0.contains(where: isTag) && met.insert($0).inserted }
    }

    private struct Pair {
        var rule: CheckupRule
        var subject: CheckupSubject?
        /// The device's prints in the older of the two checkups, or its own when it was not there.
        var device: [String]?
        var isHidden: Bool
        var change: CheckupChange { CheckupChange(rule: rule, subject: subject) }

        func isSameDevice(as other: Pair) -> Bool { device == other.device }

        func isSame(_ other: Pair) -> Bool { rule == other.rule && isSameDevice(as: other) }

        /// Than the other one, which hides it.
        func isMilder(than other: Pair) -> Bool { CheckupRules.worse(rule, subject) == other.rule && isSameDevice(as: other) }
    }

    private static func pairs(_ block: CheckupBlock, _ checkup: Checkup, then: ([String]) -> [String]) -> [Pair] {
        checkup.actions.flatMap { action -> [Pair] in
            guard let rule = action.knownRule, rule.block == block, rule != .reviewDevices else { return [] }
            if action.subjects.isEmpty { return [Pair(rule: rule, subject: nil, isHidden: action.isHidden)] }
            return action.subjects.map { Pair(rule: rule, subject: $0, device: then($0.prints), isHidden: action.isHidden) }
        }
    }
}

/// One thing that was there and is not, or the other way round.
nonisolated struct CheckupChange: Equatable, Sendable {
    var rule: CheckupRule
    var subject: CheckupSubject?
}

nonisolated struct CheckupComparison: Equatable, Sendable {
    /// When the network was last compared with; nil on its first checkup.
    var since: Int?
    var fixed: [CheckupChange] = []
    var new: [CheckupChange] = []
    /// Devices with a problem that are not on the network any more: not fixed, just away.
    var gone: [CheckupChange] = []

    var hasNoChanges: Bool { fixed.isEmpty && new.isEmpty && gone.isEmpty }
    /// The first checkup of a network has nothing to be compared with, and says nothing about it.
    var isWorthShowing: Bool { since != nil || !hasNoChanges }
}
