import Foundation
import Observation

/// Goes through the check of a hotel room: Bluetooth and the sensor beside everything else, and the network only when the
/// person has agreed to it. In step with StayRunner.kt: the same order, limits and reasons.
@Observable
final class StayRunner {
    enum Limits {
        static let total: Duration = .seconds(150)
        static let internet: Duration = .seconds(8)
        static let scan: Duration = .seconds(120)
        /// Of air, to notice a tag.
        static let listening: Duration = .seconds(30)
        /// A scan with 5 GHz takes half a minute, and one may be on already.
        static let sensor: Duration = .seconds(125)
        /// The phone's own answers: they come at once or not at all.
        static let phone: Duration = .seconds(5)
        /// Whole scans of the sensor that say who keeps sending, and how many it is asked for at most.
        static let sweeps = 3
        static let asks = 5
    }

    private(set) var isRunning = false
    @ObservationIgnored private var runs = 0
    /// The number of the check that is on.
    var current: Int? { isRunning ? runs : nil }
    /// The system is asking about Bluetooth, before the run.
    private(set) var isAsking = false
    /// The network seen by the preparation; the consent is about it.
    private(set) var link: CheckupLink?
    /// The step on the screen.
    private(set) var step = StayBlock.trackers
    /// 0...1.
    private(set) var progress = 0.0
    /// What is known so far.
    private(set) var facts = StayFacts()

    private let store: StayStore
    private let checks: StayChecks
    private let clock: CheckupClock
    /// Whether the usual checkup is on its way: only one of the two at a time.
    @ObservationIgnored var isOtherRunning: () -> Bool = { false }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var radio: CheckupRadio?
    @ObservationIgnored private var radioSince: Duration = .zero
    @ObservationIgnored private var startedAt = Date.now
    /// Everything heard in this run, each with its strongest signal.
    @ObservationIgnored private var tags: [UUID: StayTag] = [:]
    @ObservationIgnored private var shares: [StayBlock: Double] = [:]
    /// Everything ends by then, except the last look at the network: it has `Limits.phone` more.
    @ObservationIgnored private var deadline: Duration = .zero

    init(store: StayStore, checks: StayChecks, clock: CheckupClock = .system) {
        self.store = store
        self.checks = checks
        self.clock = clock
    }

    var hasSensor: Bool { checks.sensor.isConnected() }
    /// The sensor that is connected would not hear a camera on 5 GHz.
    var hearsOnly24: Bool { hasSensor && checks.sensor.hearsOnly24() }

    /// The preparation screen has opened: which network there is to ask about. Sends nothing.
    func prepare() async {
        guard !isRunning, !isAsking else { return }
        let link = await checks.link()
        guard !Task.isCancelled, !isRunning, !isAsking else { return }
        self.link = link
    }

    /// Whether there is a network to ask about.
    var hasNetwork: Bool { link?.kind == .wifi }

    // MARK: The run

    /// `withNetwork` is the consent, and it is about the network of `link`. Without it nothing goes out to the network.
    func start(withNetwork: Bool, inSamePlace: Bool) {
        guard !isRunning, !isAsking, !isOtherRunning() else { return }
        let agreed = withNetwork && hasNetwork ? link : nil
        let blocked: StayReason = switch link?.kind {
        case .mobile: .mobileOnly
        case .none?, .wired: .noWifi
        case .wifi: .notAgreed
        // The phone has not said which network it is on, so there was nothing to agree about.
        case nil: .noAnswer
        }
        guard !checks.isBluetoothAsked() else { return begin(agreed, blocked, inSamePlace: inSamePlace) }
        isAsking = true
        asking = Task {
            await checks.askBluetooth()
            guard !Task.isCancelled else { return }
            isAsking = false
            begin(agreed, blocked, inSamePlace: inSamePlace)
        }
    }

    private func begin(_ agreed: CheckupLink?, _ blocked: StayReason, inSamePlace: Bool) {
        guard !isRunning, !isOtherRunning() else { return }
        runs += 1
        isRunning = true
        facts = StayFacts()
        tags = [:]
        if let agreed {
            // It is named as the person was asked about it, even when the phone does not say its name again.
            facts.network = StayNetwork(ssid: agreed.ssid, subnet: agreed.subnet)
        } else {
            facts.blocks[.network] = .unchecked(stay: blocked)
        }
        step = agreed == nil ? .trackers : .network
        progress = 0
        shares = [.trackers: 0]
        if agreed != nil { shares[.network] = 0 }
        startedAt = clock.date()
        deadline = clock.now() + Limits.total - Limits.phone
        store.begin(inSamePlace: inSamePlace)
        checks.keepAwake(true)
        task = Task {
            await run(agreed)
            // Stopped: `end` has closed the record already.
            if !Task.isCancelled { finish() }
        }
    }

    func stop() { end(.stopped) }

    /// The app left the screen: scans do not work there.
    func interrupt() {
        // Otherwise the answer would start a run out of sight.
        if isAsking {
            asking?.cancel()
            asking = nil
            isAsking = false
        }
        end(.interrupted)
    }

    /// What was found stays: a camera must not be lost to impatience.
    private func end(_ reason: StayReason) {
        guard isRunning else { return }
        task?.cancel()
        if let radio {
            hear(radio)
            if facts.blocks[.trackers] == nil, let trouble = trouble(of: radio) { facts.blocks[.trackers] = .unchecked(stay: trouble) }
        }
        for block in StayBlock.allCases where facts.blocks[block] == nil { facts.blocks[block] = .unchecked(stay: reason) }
        finish()
    }

    private func finish() {
        radio = nil
        checks.endListening()
        checks.keepAwake(false)
        store.record(facts, startedAt: startedAt, finishedAt: clock.date())
        task = nil
        isRunning = false
    }

    private func run(_ agreed: CheckupLink?) async {
        // Step 0, to the end of the run.
        let radio = CheckupRadio()
        self.radio = radio
        radioSince = clock.now()
        let listening = Task { await listen(radio) }
        var isFollowing = true
        let following = Task {
            await followSensor()
            isFollowing = false
        }
        defer {
            listening.cancel()
            following.cancel()
        }

        if let agreed {
            await checkNetwork(agreed)
            guard !Task.isCancelled else { return }
        }

        // Step 3: hear the air for as long as it takes. The sensor goes on beyond the three scans too, while somebody may
        // still prove to keep sending. Bluetooth may come back meanwhile; for that alone nothing waits.
        while clock.now() < deadline {
            hear(radio)
            let isHeard = facts.isDone(.trackers)
            if !isFollowing, isHeard || trouble(of: radio) != nil { break }
            step = isHeard || facts.blocks[.air] == nil ? .air : .trackers
            await clock.sleep(.milliseconds(500))
            guard !Task.isCancelled else { return }
        }
        hear(radio)
        // What is in the way now, not what was at first.
        if !facts.isDone(.trackers) { facts.blocks[.trackers] = .unchecked(stay: trouble(of: radio) ?? .timedOut) }
        if facts.blocks[.air] == nil { facts.blocks[.air] = .unchecked(stay: .timedOut) }
        if let agreed { await checkNetworkIsStill(agreed) }
    }

    /// Of the whole run: each part counts alike, and it never goes back.
    private func advance(_ block: StayBlock, to share: Double) {
        shares[block] = max(shares[block] ?? 0, min(share, 1))
        progress = max(progress, shares.values.reduce(0, +) / Double(shares.count))
    }

    // MARK: The network

    /// Steps 1 and 2. Nothing goes out before the network has proved to be the one the person has agreed about.
    private func checkNetwork(_ agreed: CheckupLink) async {
        step = .network
        let (found, trouble) = await look(for: agreed)
        guard !Task.isCancelled else { return }
        guard let now = found, trouble == nil else { return setNetwork(trouble ?? .noAnswer) }

        async let vpn = limited(Limits.phone) { await self.checks.isVPNOn() }
        async let internet = limited(Limits.internet) { await self.checks.internet(now) }
        let (hadVPN, hasInternet) = await (vpn, internet == true)
        guard !Task.isCancelled else { return }

        (hasBegun, answersForAll, accessTrouble) = (false, false, nil)
        let end = min(clock.now() + Limits.scan, deadline)
        let looked = await clock.limited(end - clock.now()) { await self.lookAround(agreed) }
        guard !Task.isCancelled else { return }
        advance(.network, to: 1)
        if looked == .networkChanged { return dropNetwork() }
        // Nobody was asked, and that alone is why. The outer nil is the limit.
        guard hasBegun else { return setNetwork(looked.flatMap(\.self) ?? accessTrouble ?? .timedOut) }
        // Nothing is asked any more. What has come up in the middle may have kept devices out of sight.
        let lost = await troubleOfNetwork(agreed, within: min(Limits.phone, deadline - clock.now()))
        guard !Task.isCancelled else { return }
        let hasVPN = await limited(Limits.phone) { await self.checks.isVPNOn() }
        guard !Task.isCancelled else { return }
        if lost == .networkChanged { return dropNetwork() }
        // At either end: it may have kept devices out of sight, whoever else has answered.
        if hadVPN == true || hasVPN == true { return setNetwork(.vpn) }
        if let looked, let looked { return setNetwork(looked) }
        // Everybody answers: who else is there cannot be told, even when the time ran out after that.
        guard looked != nil else { return setNetwork(answersForAll ? .answersForAll : .timedOut) }
        if let lost { return setNetwork(lost) }
        if answersForAll { return setNetwork(.answersForAll) }
        // The phone did not say whether there was one.
        guard hadVPN != nil, hasVPN != nil else { return setNetwork(.noAnswer) }
        if (facts.seen ?? 0) > 0 {
            facts.blocks[.network] = .done
        } else {
            setNetwork(hasInternet ? .noNeighbours : .noInternet)
        }
    }

    /// The first question to the devices is about to go out.
    @ObservationIgnored private var hasBegun = false
    @ObservationIgnored private var answersForAll = false
    /// Why the local network may not be used yet: iOS has not said, or could not be asked.
    @ObservationIgnored private var accessTrouble: StayReason?

    /// Why this network cannot be scanned; nil when it is the one that was agreed about.
    private func trouble(of now: CheckupLink, against agreed: CheckupLink) -> StayReason? {
        guard now.kind == agreed.kind else { return .networkChanged }
        switch now.likeness(to: agreed) {
        case .other: return .networkChanged
        // Without IPv4 there is no subnet to know it by, and none to scan either.
        case _ where now.subnet == nil: return checks.hasIPv6() ? .ipv6Only : .noAnswer
        // A name missing on one side changes nothing while the subnet is the same.
        case .unclear: return now.subnet == agreed.subnet ? nil : .noAnswer
        case .same: return nil
        }
    }

    /// Which network the phone is on right now, and why that one may not be touched.
    private func look(for agreed: CheckupLink) async -> (now: CheckupLink?, trouble: StayReason?) {
        guard let now = await limited(Limits.phone, { await self.checks.link() }) else { return (nil, .noAnswer) }
        let trouble = trouble(of: now, against: agreed)
        if trouble == nil, !Task.isCancelled { facts.network = StayNetwork(ssid: agreed.ssid ?? now.ssid, subnet: now.subnet) }
        return (now, trouble)
    }

    /// The scan with what has to come before it. Nil: it has got to the end.
    private func lookAround(_ agreed: CheckupLink) async -> StayReason? {
        // Two scans at once would get in each other's way, and that one is the person's own.
        while checks.isLANScanning() {
            await clock.sleep(.milliseconds(500))
            guard !Task.isCancelled else { return .stopped }
        }
        // Without a clear yes iOS drops every packet, and the network would look empty. The phone may move while it asks, and
        // to ask, iOS announces a service on the network: that too is only for the one agreed about.
        var access = LocalNetworkAccess.failed
        while access == .failed {
            if accessTrouble != nil { await clock.sleep(.seconds(1)) }
            guard !Task.isCancelled else { return .stopped }
            if let trouble = await look(for: agreed).trouble { return trouble }
            accessTrouble = .noPermission
            access = await checks.localNetwork()
            guard !Task.isCancelled else { return .stopped }
            if access == .failed { accessTrouble = .noAnswer }
        }
        guard access == .granted else { return .noPermission }
        let (found, trouble) = await look(for: agreed)
        guard !Task.isCancelled else { return .stopped }
        guard let now = found, trouble == nil else { return trouble }
        hasBegun = true
        let all = await checks.scan(now, { share in
            if !Task.isCancelled { self.advance(.network, to: share) }
        }, { known in
            // Out of time or stopped: the record is closed.
            if !Task.isCancelled { self.keep(known) }
        })
        guard !Task.isCancelled else { return .stopped }
        keep(all)
        return all.trouble
    }

    private func keep(_ known: StayNeighbours) {
        facts.hosts = known.hosts
        facts.swept = known.swept
        facts.total = known.total
        facts.seen = known.seen
        answersForAll = known.isSwept && known.answersForAll
    }

    /// At the end. What was found on another network says nothing about this one.
    private func checkNetworkIsStill(_ agreed: CheckupLink) async {
        // Not one packet went out: there is nothing to take back.
        guard facts.swept != nil else { return }
        let trouble = await troubleOfNetwork(agreed, within: deadline + Limits.phone - clock.now())
        guard !Task.isCancelled else { return }
        if trouble == .networkChanged {
            dropNetwork()
        } else if let trouble, facts.isDone(.network) {
            setNetwork(trouble)
        }
    }

    /// Why what was found may be of another network; nil when the phone is where it was.
    private func troubleOfNetwork(_ agreed: CheckupLink, within limit: Duration) async -> StayReason? {
        guard let now = await clock.limited(limit, { await self.checks.link() }) else { return .noAnswer }
        switch now.kind == agreed.kind ? now.likeness(to: agreed) : .other {
        case .same: return nil
        case .other: return .networkChanged
        // A name that has gone silent since is not a change while the subnet is the same.
        case .unclear: return now.subnet != nil && now.subnet == agreed.subnet ? nil : .noAnswer
        }
    }

    private func setNetwork(_ reason: StayReason) {
        facts.blocks[.network] = .unchecked(stay: reason)
        // When something answers for every address, the number says nothing.
        if reason == .answersForAll { facts.seen = nil }
    }

    private func dropNetwork() {
        facts.hosts = []
        (facts.swept, facts.total, facts.seen) = (nil, nil, nil)
        setNetwork(.networkChanged)
    }

    // MARK: Bluetooth

    private func trouble(of radio: CheckupRadio) -> StayReason? {
        // The radio may take a moment to say it is on.
        guard radio.isSettled else { return clock.now() - radioSince >= Limits.phone ? .noAnswer : nil }
        return checks.listeningTrouble().flatMap { StayReason(rawValue: $0.rawValue) }
    }

    private func listen(_ radio: CheckupRadio) async {
        await checks.listen()
        radio.isSettled = true
        while self.radio === radio, !Task.isCancelled {
            hear(radio)
            await clock.sleep(.milliseconds(500))
        }
    }

    /// The tags are kept as they are heard, so whatever ends the run early leaves them.
    private func hear(_ radio: CheckupRadio) {
        guard radio.isSettled else { return }
        guard checks.listeningTrouble() == nil else { return radio.lose() }
        radio.hear(at: clock.now())
        for (id, tag) in checks.tags(startedAt) {
            var tag = tag
            tag.rssi = max(tag.rssi, tags[id]?.rssi ?? tag.rssi)
            tags[id] = tag
        }
        let known = tags.sorted { $0.key.uuidString < $1.key.uuidString }.map(\.value)
        if facts.tags != known { facts.tags = known }
        advance(.trackers, to: radio.heard / Limits.listening)
        if radio.heard >= Limits.listening, !facts.isDone(.trackers) { facts.blocks[.trackers] = .done }
    }

    // MARK: The sensor

    /// Counts whole scans from zero: the list of the Wi‑Fi tab remembers the place before this one.
    private func followSensor() async {
        let sensor = checks.sensor
        guard sensor.isConnected() else { return facts.blocks[.air] = .unchecked(stay: .noSensor) }
        shares[.air] = 0
        let end = min(clock.now() + Limits.sensor, deadline)
        var last = sensor.sweep()?.number
        // One that is on its way has begun before the run, maybe in another place.
        var skipsOne = sensor.isScanning(), wasScanning = skipsOne
        var asks = 0, counted = 0
        var senders: [BSSID: TrackedSender] = [:], steady: [BSSID: StaySender] = [:], strongest: [BSSID: Int] = [:]
        func ask() {
            guard asks < Limits.asks else { return }
            asks += 1
            sensor.ask()
        }
        /// Someone who is not named yet may still reach three scans in those that are left.
        func isWorthMore() -> Bool {
            senders.values.contains { steady[$0.id] == nil && $0.score + Limits.asks - asks >= Threats.streamingScans }
        }

        if !skipsOne { ask() }
        while !Task.isCancelled {
            if let sweep = sensor.sweep(), sweep.number != last {
                last = sweep.number
                guard sweep.countsClients else {
                    if facts.blocks[.air] == nil { facts.blocks[.air] = .unchecked(stay: .sensorOld) }
                    return
                }
                if skipsOne {
                    skipsOne = false
                } else {
                    counted += 1
                    senders = TrackedSender.next(senders, sweep: sweep.traffic)
                    for traffic in sweep.traffic { strongest[traffic.mac] = max(traffic.rssi, strongest[traffic.mac] ?? .min) }
                    for sender in senders.values where sender.isSteady {
                        // One that falls silent later has still been heard three times.
                        let traffic = sender.traffic
                        steady[sender.id] = StaySender(maker: traffic.maker, rate: traffic.upBytesPerSecond,
                                                       rssi: strongest[traffic.mac] ?? traffic.rssi)
                    }
                    facts.senders = steady.sorted { $0.key.description < $1.key.description }.map(\.value)
                    advance(.air, to: Double(counted) / Double(Limits.sweeps))
                    if counted >= Limits.sweeps { facts.blocks[.air] = .done }
                    if counted >= Limits.sweeps, !isWorthMore() { return }
                }
                ask()
            } else if wasScanning, !sensor.isScanning() {
                // Cut short: it does not count, and another is asked for instead.
                skipsOne = false
                if counted >= Limits.sweeps, !isWorthMore() { return }
                ask()
            }
            wasScanning = sensor.isScanning()
            if !sensor.isConnected() || clock.now() >= end {
                if facts.blocks[.air] == nil { facts.blocks[.air] = .unchecked(stay: sensor.isConnected() ? .timedOut : .noAnswer) }
                return
            }
            await clock.sleep(.milliseconds(500))
        }
    }

    // MARK: Limits

    private func limited<T>(_ limit: Duration, _ work: @escaping () async -> T) async -> T? {
        await clock.limited(min(limit, deadline - clock.now()), work)
    }
}
