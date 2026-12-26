import Foundation
import Testing
@testable import Spectra

/// Made-up networks and devices for the checkup's tests. The cases have the same names in CheckupRulesTest.kt.
enum CheckupSample {
    static let home = CheckupNetwork(ssid: "Example Home", gateway: "AA:BB:CC:00:00:01", subnet: "192.0.2.0/24")

    static func done(except unchecked: [CheckupBlock: CheckupReason] = [:]) -> [CheckupBlock: CheckupBlockState] {
        Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.map { ($0, unchecked[$0].map(CheckupBlockState.unchecked) ?? .done) })
    }

    static func facts(_ hosts: [CheckupHost] = [], except unchecked: [CheckupBlock: CheckupReason] = [:]) -> CheckupFacts {
        CheckupFacts(place: .own, network: home, blocks: done(except: unchecked), security: .personal, hosts: hosts)
    }

    /// `last` is the end of the address, of the MAC and of the name.
    static func host(_ last: Int = 20, kind: DeviceArt = .laptop, trust: DeviceTrust = .trusted, risks: [RiskCode: [Int]] = [:]) -> CheckupHost {
        CheckupHost(ip: "192.0.2.\(last)", name: "Device \(last)", kind: kind,
                    prints: [String(format: "mac:AA:BB:CC:00:00:%02X", last), "name:device-\(last)", "ip:192.0.2.\(last)"],
                    trust: trust, risks: risks)
    }

    static func forward(_ outside: Int, to inside: Int, proto: String = "TCP", only remote: String? = nil) -> PortMapping {
        PortMapping(externalPort: outside, internalPort: inside, internalClient: "192.0.2.20", proto: proto, enabled: true, remoteHost: remote)
    }

    static func known(baseline: Int? = 1_000, devices: [CheckupKnownDevice] = []) -> CheckupKnownNetwork {
        var known = CheckupKnownNetwork(home, own: true)
        known.baselineAt = baseline
        known.devices = devices
        return known
    }

    static func checkup(_ facts: CheckupFacts, known: CheckupKnownNetwork? = CheckupSample.known(), id: String = "1", at time: Int = 10_000,
                        hidden: Set<CheckupRule> = []) -> Checkup {
        var actions = CheckupRules.actions(facts, known: known)
        for index in actions.indices where actions[index].knownRule.map(hidden.contains) == true { actions[index].hidden = true }
        return Checkup(id: id, startedAt: time, finishedAt: time + 100, rules: 1, place: facts.place.rawValue, network: facts.network,
                       blocks: Dictionary(uniqueKeysWithValues: facts.blocks.map { ($0.key.rawValue, $0.value) }), actions: actions)
    }

    static func codes(_ facts: CheckupFacts, known: CheckupKnownNetwork? = CheckupSample.known()) -> [CheckupRule] {
        CheckupRules.actions(facts, known: known).compactMap(\.knownRule)
    }
}

struct CheckupRulesTests {
    private typealias Sample = CheckupSample

    private func only(_ host: CheckupHost, known: CheckupKnownNetwork? = CheckupSample.known()) throws -> CheckupAction {
        let actions = CheckupRules.actions(Sample.facts([host]), known: known).filter { $0.knownRule != .routerUpnp }
        #expect(actions.count == 1)
        return try #require(actions.first)
    }

    // MARK: A case for every row of the table

    @Test(arguments: [
        (RiskCode.adb, 5555, CheckupRule.adb, CheckupWeight.now), (.telnet, 23, .telnet, .now), (.guestShares, 445, .guestShares, .now),
        (.redis, 6379, .redis, .now), (.rdp, 3389, .remoteAccess, .soon), (.vnc, 5900, .remoteAccess, .soon),
        (.appleRemote, 3283, .remoteAccess, .soon), (.webmin, 10000, .remoteAccess, .soon), (.smb, 445, .dataServices, .soon),
        (.nfs, 2049, .dataServices, .soon), (.mqtt, 1883, .dataServices, .soon), (.database, 5432, .dataServices, .soon),
        (.rtsp, 554, .camera, .soon), (.ftp, 21, .ftp, .soon),
    ])
    func portFindingBecomesAnAction(code: RiskCode, port: Int, rule: CheckupRule, weight: CheckupWeight) throws {
        // Nobody marked the device, but it was there from the start.
        let host = Sample.host(trust: .unknown, risks: [code: [port]])
        let known = Sample.known(devices: [CheckupKnownDevice(prints: host.prints, firstSeen: 1_000, lastSeen: 1_000)])
        let action = try only(host, known: known)
        #expect(action.knownRule == rule)
        #expect(action.knownWeight == weight)
        #expect(action.subjects.map(\.ip) == ["192.0.2.20"])
        // Only these two rules have different reasons for different ports.
        #expect(action.subjects.first?.ports == (rule == .remoteAccess || rule == .dataServices ? [port] : nil))
    }

    @Test func routerRulesNameNoDevice() {
        var router = Sample.host(1, kind: .router, trust: .trusted, risks: [.tr069: [7547], .routerWebPage: [80], .upnpControl: []])
        router.isRouter = true
        let actions = CheckupRules.actions(Sample.facts([router]), known: Sample.known())
        #expect(actions.compactMap(\.knownRule) == [.tr069, .routerUpnp, .routerHttp])
        #expect(actions.compactMap(\.knownWeight) == [.soon, .tip, .tip])
        #expect(actions.allSatisfy { $0.subjects.isEmpty })
    }

    @Test(arguments: [
        (WiFiInfo.Security.open, CheckupPlace.own, CheckupRule.wifiOpen as CheckupRule?), (.wep, .own, .wifiWep), (.open, .foreign, .wifiOpenForeign),
        (.wep, .foreign, .wifiOpenForeign), (.personal, .own, nil), (.enterprise, .foreign, nil),
    ])
    func wifiProtection(security: WiFiInfo.Security, place: CheckupPlace, rule: CheckupRule?) {
        var facts = Sample.facts()
        facts.security = security
        facts.place = place
        #expect(Sample.codes(facts).filter { $0.block == .wifi } == (rule.map { [$0] } ?? []))
    }

    @Test func connectionAndDNS() {
        var facts = Sample.facts(except: [.forwarding: .routerSilent])
        #expect(Sample.codes(facts) == [])
        facts.intercepted = true
        facts.substitutesOutside = true
        facts.substitutesLocally = true
        facts.inventsNames = true
        let actions = CheckupRules.actions(facts, known: Sample.known())
        #expect(actions.compactMap(\.knownRule) == [.httpsIntercepted, .dnsSubstituted, .dnsLocal, .dnsInvents])
        #expect(actions.compactMap(\.knownWeight) == [.now, .now, .soon, .tip])
    }

    @Test func phoneWithoutAPasscode() {
        var facts = Sample.facts()
        facts.hasScreenLock = false
        #expect(Sample.codes(facts).first == .screenLockOff)
    }

    @Test func tags() throws {
        var facts = Sample.facts(except: [.forwarding: .routerSilent])
        facts.tags = [
            CheckupTag(kind: "tile", name: "Tile", level: .alert, separated: nil, minutes: 14),
            CheckupTag(kind: "tile", name: "Tile", level: .alert, separated: nil, minutes: 25),
            CheckupTag(kind: "findMy", name: "Find My tag", level: .watch, separated: true, minutes: 1),
            CheckupTag(kind: "other", name: "Example Tag", level: .watch, separated: nil, minutes: 2),
            CheckupTag(kind: "smartTag", name: "Samsung SmartTag", level: .info, separated: nil, minutes: 0),
        ]
        let actions = CheckupRules.actions(facts, known: Sample.known())
        #expect(actions.compactMap(\.knownRule) == [.trackerFollows, .trackerLost, .trackerNearby])
        #expect(actions.compactMap(\.knownWeight) == [.now, .soon, .tip])
        #expect(actions.map(\.value) == ["25", nil, "other"])
        #expect(actions.map { $0.subjects.map(\.prints) } == [[["kind:tile"]], [["kind:findMy"]], [["kind:other:example tag"]]])
    }

    @Test func newDeviceIsOneThatCameAfterTheFirstCheckup() throws {
        let host = Sample.host(trust: .unknown)
        // First checkup of the network: nothing is new, the list is worth a look.
        #expect(Sample.codes(Sample.facts([host]), known: Sample.known(baseline: nil)) == [.routerUpnp, .reviewDevices])
        #expect(try only(host).knownRule == .newDevice)

        let old = Sample.known(devices: [CheckupKnownDevice(prints: host.prints, firstSeen: 1_000, lastSeen: 1_000)])
        #expect(Sample.codes(Sample.facts([host]), known: old) == [.routerUpnp])
        // It stays news until the person marks it.
        let later = Sample.known(devices: [CheckupKnownDevice(prints: host.prints, firstSeen: 2_000, lastSeen: 2_000)])
        #expect(try only(host, known: later).knownRule == .newDevice)
        #expect(Sample.codes(Sample.facts([Sample.host(trust: .trusted)]), known: later) == [.routerUpnp])
    }

    @Test func routerAndThePhoneAreNeverNew() {
        var router = Sample.host(1, trust: .unknown), phone = Sample.host(9, trust: .unknown)
        router.isRouter = true
        phone.isPhone = true
        #expect(Sample.codes(Sample.facts([router, phone])) == [.routerUpnp])
    }

    @Test func suspiciousDevice() throws {
        let action = try only(Sample.host(trust: .suspicious))
        #expect(action.knownRule == .suspiciousDevice)
        #expect(action.knownWeight == .now)
    }

    // MARK: Trust, groups, choice

    @Test func trustedDeviceIsOneStepMilder() throws {
        #expect(try only(Sample.host(risks: [.telnet: [23]])).knownWeight == .soon)
        #expect(try only(Sample.host(risks: [.ftp: [21]])).knownWeight == .tip)
        #expect(CheckupWeight.tip.lowered == nil)
    }

    @Test func groupHasTheWorstWeightAndTheWorstDeviceFirst() throws {
        let hosts = [Sample.host(20, trust: .trusted, risks: [.smb: [445]]), Sample.host(31, trust: .suspicious, risks: [.mqtt: [1883]])]
        let action = try #require(CheckupRules.actions(Sample.facts(hosts), known: Sample.known()).first { $0.knownRule == .dataServices })
        #expect(action.knownWeight == .soon)
        #expect(action.subjects.map(\.ip) == ["192.0.2.31", "192.0.2.20"])
        #expect(action.subjects.map(\.weight) == ["soon", "tip"])
    }

    @Test func severalPortsOfOneDeviceAreOneSubject() throws {
        let action = try only(Sample.host(risks: [.vnc: [5900], .appleRemote: [3283]]))
        #expect(action.subjects.count == 1)
        #expect(action.subjects.first?.ports == [3283, 5900])
    }

    @Test func orderIsWeightThenTable() {
        let hosts = [Sample.host(20, trust: .unknown, risks: [.telnet: [23], .adb: [5555], .ftp: [21]])]
        var facts = Sample.facts(hosts)
        facts.intercepted = true
        #expect(Sample.codes(facts) == [.adb, .telnet, .httpsIntercepted, .newDevice, .ftp, .routerUpnp])
    }

    private func actions(_ rules: [CheckupRule]) -> [CheckupAction] {
        rules.map { CheckupAction(rule: $0.rawValue, weight: $0.weight.rawValue, subjects: []) }
    }

    @Test func listHoldsFiveAndTipsOnlyFillAShortOne() {
        let many = CheckupRules.pick(actions([.adb, .telnet, .redis, .wifiOpen, .ftp, .tr069, .routerUpnp]))
        #expect(many.shown.compactMap(\.knownRule) == [.adb, .telnet, .redis, .wifiOpen, .ftp])
        #expect(many.more.compactMap(\.knownRule) == [.tr069, .routerUpnp])
        let few = CheckupRules.pick(actions([.adb, .ftp, .routerUpnp, .routerHttp]))
        #expect(few.shown.compactMap(\.knownRule) == [.adb, .ftp, .routerUpnp])
        #expect(few.more.compactMap(\.knownRule) == [.routerHttp])
        let three = CheckupRules.pick(actions([.adb, .telnet, .ftp, .routerUpnp]))
        #expect(three.shown.count == 3)
        #expect(CheckupRules.pick([]).shown.isEmpty)
    }

    @Test func everyPortRiskCodeHasAnActionOrNone() {
        let silent: Set<RiskCode> = [.rpc, .upnp, .mail, .webPage, .devServer, .print, .ssh]
        let forwarding: Set<RiskCode> = [.inbound, .forwardingOn, .upnpControl]
        for code in RiskCode.allCases {
            switch CheckupRules.outcome(of: code) {
            case .nothing: #expect(silent.contains(code))
            case .forwarding: #expect(forwarding.contains(code))
            case .action(let rule): #expect(rule.block == .devices)
            }
        }
    }

    // MARK: Forwardings

    @Test func everyPortRiskPortIsInOneOfTheGroups() {
        #expect(PortRisk.ports.subtracting(CheckupRules.dangerousPorts) == CheckupRules.ordinaryPorts)
        #expect(CheckupRules.dangerousPorts.isDisjoint(with: CheckupRules.ordinaryPorts))
        #expect(CheckupRules.dangerousPorts.subtracting(PortRisk.ports) == [548, 443, 5001, 8123, 8443])
    }

    /// One case for every row of the table, by its number.
    @Test func firstRowThatFitsDecides() {
        func judge(_ rule: PortMapping, _ change: (inout CheckupHost) -> Void = { _ in }) -> CheckupRule {
            var host = Sample.host()
            change(&host)
            return CheckupRules.judge(rule, to: host)
        }
        #expect(judge(Sample.forward(3389, to: 3389, only: "203.0.113.7")) == .internetOpen) // 1
        #expect(judge(Sample.forward(3389, to: 3389, only: "")) == .internetDanger) // An empty one is anyone.
        #expect(judge(Sample.forward(40000, to: 40000, proto: "UDP")) { $0.hasRTSP = true } == .internetDanger) // 2
        #expect(judge(Sample.forward(3389, to: 3389, proto: "UDP")) == .internetOpen) // 3
        #expect(judge(Sample.forward(443, to: 32400)) == .internetOpen) // 4
        #expect(judge(Sample.forward(22, to: 22)) { $0.portsScanned = true } == .internetOpen) // 5
        #expect(judge(Sample.forward(22, to: 22)) { ($0.portsScanned, $0.openPorts) = (true, [22]) } == .internetDanger) // 6
        #expect(judge(Sample.forward(50001, to: 50001)) { $0.webPorts = [50001] } == .internetDanger) // 7
        #expect(judge(Sample.forward(22, to: 50001)) == .internetDanger) // 8
        #expect(judge(Sample.forward(50001, to: 50001)) == .internetOpen) // 9
    }

    @Test func port5000CountsOnlyAsAWebPage() {
        var host = Sample.host()
        (host.portsScanned, host.openPorts, host.webPorts) = (true, [5000], [5000])
        #expect(CheckupRules.judge(Sample.forward(5000, to: 5000), to: host) == .internetDanger)
        host.port5000 = .airPlay
        #expect(CheckupRules.judge(Sample.forward(5000, to: 5000), to: host) == .internetOpen)
    }

    private func reach(_ rule: PortMapping, kind: DeviceArt, trust: DeviceTrust = .unknown, open: Set<Int>? = nil, web: Set<Int> = []) -> CheckupAction? {
        var host = Sample.host(kind: kind, trust: trust)
        host.inbound = [rule]
        host.webPorts = web
        if let open { (host.portsScanned, host.openPorts) = (true, open) }
        return CheckupRules.actions(Sample.facts([host]), known: Sample.known()).first { [.internetDanger, .internetOpen].contains($0.knownRule) }
    }

    @Test func examplesOfTheSpec() {
        let console = Sample.forward(3074, to: 3074, proto: "UDP")
        #expect(reach(console, kind: .console)?.knownRule == .internetOpen)
        #expect(reach(console, kind: .console)?.knownWeight == .soon)
        #expect(reach(console, kind: .console, trust: .trusted)?.knownWeight == .tip)
        #expect(reach(Sample.forward(51413, to: 51413), kind: .laptop)?.knownRule == .internetOpen)
        #expect(reach(Sample.forward(8080, to: 80), kind: .camera)?.knownRule == .internetDanger)
        #expect(reach(Sample.forward(40000, to: 40000, proto: "UDP"), kind: .camera)?.knownRule == .internetDanger)
        let nas = Sample.forward(443, to: 5001)
        #expect(reach(nas, kind: .storage, open: [5001], web: [5001])?.knownRule == .internetDanger)
        #expect(reach(nas, kind: .storage, trust: .trusted, open: [5001], web: [5001])?.knownWeight == .soon)
        #expect(reach(Sample.forward(3389, to: 3389), kind: .desktop, open: [3389])?.knownRule == .internetDanger)
        #expect(reach(Sample.forward(3389, to: 3389), kind: .desktop, open: [])?.knownRule == .internetOpen)
        #expect(reach(Sample.forward(33890, to: 33890), kind: .desktop)?.knownRule == .internetOpen)
        #expect(reach(Sample.forward(3389, to: 33890), kind: .desktop)?.knownRule == .internetDanger)
        #expect(reach(Sample.forward(32400, to: 32400), kind: .desktop, open: [32400])?.knownRule == .internetOpen)
    }

    @Test func forwardingToNobodyFound() {
        var facts = Sample.facts([Sample.host()])
        facts.forwardings = [Sample.forward(8080, to: 80)]
        #expect(Sample.codes(facts) == [.portForwards, .routerUpnp])
        // One that reaches a device found speaks for itself.
        facts.hosts[0].inbound = facts.forwardings
        #expect(Sample.codes(facts) == [.internetDanger, .routerUpnp])
    }

    @Test func deviceGetsTheWorstOfItsForwardings() throws {
        var host = Sample.host()
        host.inbound = [Sample.forward(3074, to: 3074, proto: "UDP"), Sample.forward(22, to: 22)]
        #expect(CheckupRules.reach(host) == .internetDanger)
        #expect(Sample.codes(Sample.facts([host])) == [.internetDanger, .routerUpnp])
        host.inbound = []
        #expect(CheckupRules.reach(host) == nil)
    }

    // MARK: Verdict

    private func verdict(_ facts: CheckupFacts) -> CheckupVerdict { CheckupRules.verdict(Sample.checkup(facts)) }

    @Test func verdictFollowsTheWorstAction() {
        #expect(verdict(Sample.facts([Sample.host(trust: .unknown, risks: [.telnet: [23]])])) == .act)
        #expect(verdict(Sample.facts([Sample.host(trust: .unknown)])) == .improve)
        // Tips change nothing.
        #expect(verdict(Sample.facts()) == .clear)
        #expect(Sample.codes(Sample.facts()) == [.routerUpnp])
    }

    @Test(arguments: CheckupBlock.allCases)
    func uncheckedBlock(block: CheckupBlock) {
        let facts = Sample.facts(except: [block: .timedOut])
        #expect(verdict(facts) == ([.wifi, .devices, .connection, .dns].contains(block) ? .incomplete : .clear))
        #expect(Sample.checkup(facts).unchecked == [block])
        #expect(Sample.checkup(facts).checkedCount == 6)
        #expect(Sample.checkup(facts).state(block)?.why == .timedOut)
    }

    @Test func uncheckedBlockGivesNoActions() {
        var facts = Sample.facts([Sample.host(trust: .unknown, risks: [.telnet: [23]])],
                                 except: Dictionary(uniqueKeysWithValues: CheckupBlock.allCases.map { ($0, .stopped) }))
        facts.security = .open
        (facts.intercepted, facts.substitutesOutside, facts.inventsNames, facts.hasScreenLock) = (true, true, true, false)
        facts.forwardings = [Sample.forward(80, to: 80)]
        facts.tags = [CheckupTag(kind: "tile", name: "Tile", level: .alert, separated: nil, minutes: 20)]
        #expect(Sample.codes(facts) == [])
    }

    @Test func cableDoesNotLowerTheVerdict() {
        #expect(verdict(Sample.facts(except: [.wifi: .wired])) == .clear)
        #expect(verdict(Sample.facts(except: [.wifi: .nameHidden])) == .incomplete)
    }

    @Test func someoneElsesNetworkIsNeverClear() {
        var facts = Sample.facts(except: [.devices: .foreignNetwork, .forwarding: .foreignNetwork])
        facts.place = .foreign
        #expect(verdict(facts) == .incomplete)
    }

    @Test func noSiteAnswered() {
        // Not intercepted, and not checked either.
        let facts = Sample.facts(except: [.connection: .noAnswer])
        #expect(!facts.intercepted)
        #expect(verdict(facts) == .incomplete)
    }

    @Test func hiddenActionDoesNotCount() {
        let facts = Sample.facts([Sample.host(trust: .unknown, risks: [.telnet: [23]])])
        let checkup = Sample.checkup(facts, hidden: [.telnet, .newDevice])
        #expect(CheckupRules.verdict(checkup) == .clear)
        #expect(CheckupRules.hidden(checkup).compactMap(\.knownRule) == [.telnet, .newDevice])
        #expect(CheckupRules.visible(checkup).compactMap(\.knownRule) == [.routerUpnp])
    }

    // MARK: Hiding

    private func action(_ rule: CheckupRule, _ weight: CheckupWeight, _ hosts: [CheckupHost]) -> CheckupAction {
        CheckupAction(rule: rule.rawValue, weight: weight.rawValue, subjects: hosts.map {
            CheckupSubject(name: $0.name, ip: $0.ip, prints: $0.prints, weight: weight.rawValue)
        })
    }

    private func action(_ rule: CheckupRule, _ hosts: [CheckupHost]) -> CheckupAction { action(rule, rule.weight, hosts) }

    private func entry(_ action: CheckupAction, on network: CheckupNetwork?) -> CheckupHidden {
        CheckupHidden(rule: action.rule, weight: action.weight, network: network, prints: action.subjects.flatMap(\.prints), at: 1)
    }

    @Test func hiddenActionReturnsWhenItGetsWorse() {
        let entries = [entry(action(.telnet, .soon, [Sample.host()]), on: Sample.home)]
        #expect(CheckupRules.isCovered(action(.telnet, .soon, [Sample.host()]), on: Sample.home, by: entries))
        #expect(CheckupRules.isCovered(action(.telnet, .tip, [Sample.host()]), on: Sample.home, by: entries))
        #expect(!CheckupRules.isCovered(action(.telnet, .now, [Sample.host()]), on: Sample.home, by: entries))
    }

    @Test func hiddenActionReturnsWithANewDevice() {
        let entries = [entry(action(.ftp, [Sample.host(20), Sample.host(21)]), on: Sample.home)]
        #expect(CheckupRules.isCovered(action(.ftp, [Sample.host(21)]), on: Sample.home, by: entries))
        #expect(!CheckupRules.isCovered(action(.ftp, [Sample.host(21), Sample.host(22)]), on: Sample.home, by: entries))
        #expect(CheckupRules.isCovered(action(.ftp, [Sample.host(21), Sample.host(22)]), on: Sample.home,
                                       by: entries + [entry(action(.ftp, [Sample.host(22)]), on: Sample.home)]))
    }

    /// A device known by its address alone was hidden together with another one. Now it has a hardware address too.
    @Test func hiddenDevicesAreMatchedOneByOne() {
        var bare = Sample.host(20)
        bare.prints = ["ip:192.0.2.20"]
        let entry = entry(action(.ftp, [bare, Sample.host(21)]), on: Sample.home)
        #expect(CheckupRules.devices(in: entry) == [bare.prints, Sample.host(21).prints])
        #expect(CheckupRules.isCovered(action(.ftp, [Sample.host(20)]), on: Sample.home, by: [entry]))
        // The address of one that has more to be known by is not enough.
        var other = Sample.host(30)
        other.prints = ["mac:AA:BB:CC:00:00:30", "ip:192.0.2.21"]
        #expect(!CheckupRules.isCovered(action(.ftp, [other]), on: Sample.home, by: [entry]))
    }

    @Test func hiddenActionStaysOnItsNetworkAndItsCode() {
        let open = action(.internetOpen, [Sample.host()])
        let entries = [entry(open, on: Sample.home)]
        #expect(!CheckupRules.isCovered(open, on: CheckupNetwork(ssid: "Example Office"), by: entries))
        #expect(!CheckupRules.isCovered(open, on: nil, by: entries))
        #expect(!CheckupRules.isCovered(action(.internetDanger, [Sample.host()]), on: Sample.home, by: entries))
    }

    @Test func tagsAndThePhoneAreHiddenEverywhere() {
        func tag(_ rule: CheckupRule, _ kind: String) -> CheckupAction {
            CheckupAction(rule: rule.rawValue, weight: rule.weight.rawValue, subjects: [CheckupSubject(name: kind, prints: ["kind:\(kind)"], weight: rule.weight.rawValue)])
        }
        let entries = [entry(tag(.trackerNearby, "tile"), on: nil), entry(action(.screenLockOff, []), on: nil)]
        #expect(CheckupRules.isCovered(tag(.trackerNearby, "tile"), on: CheckupNetwork(ssid: "Example Cafe"), by: entries))
        #expect(CheckupRules.isCovered(action(.screenLockOff, []), on: nil, by: entries))
        #expect(!CheckupRules.isCovered(tag(.trackerNearby, "chipolo"), on: nil, by: entries))
        #expect(!CheckupRules.isCovered(tag(.trackerLost, "tile"), on: nil, by: entries))
        #expect(!CheckupRules.isCovered(tag(.trackerFollows, "tile"), on: nil, by: entries))
    }
}
