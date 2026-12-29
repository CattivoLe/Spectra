import Foundation
import Observation

/// Time, replaced in tests.
struct CheckupClock {
    /// Since any fixed moment.
    var now: () -> Duration
    var sleep: (Duration) async -> Void
    var date: () -> Date

    static var system: CheckupClock {
        let start = ContinuousClock.now
        return CheckupClock(now: { ContinuousClock.now - start }, sleep: { try? await Task.sleep(for: $0) }, date: { .now })
    }

    /// The answer, or nil when it did not come in time. The work is not waited for after that: some of the system's
    /// calls cannot be cancelled and would hold the checkup for as long as they please.
    func limited<T>(_ time: Duration, _ work: @escaping () async -> T) async -> T? {
        guard time > .zero else { return nil }
        let (answers, answer) = AsyncStream.makeStream(of: Answer<T>.self)
        let job = Task { answer.yield(Answer(value: await work())) }
        let timer = Task {
            await sleep(time)
            if !Task.isCancelled { answer.yield(Answer(value: nil)) }
        }
        defer {
            job.cancel()
            timer.cancel()
        }
        // Stopping the checkup ends the wait too.
        for await first in answers { return first.value }
        return nil
    }

    private struct Answer<T> { var value: T? }
}

/// How long the air was really heard: the radio may be turned off and on again on the way.
final class CheckupRadio {
    /// It has been turned on, or has said why it cannot be.
    var isSettled = false
    private(set) var heard: Duration = .zero
    /// When it was last found hearing; nil while something is in the way.
    private var last: Duration?

    func hear(at now: Duration) {
        if let last { heard += now - last }
        last = now
    }

    func lose() { last = nil }
}

/// Goes through the app's own checks one after another and hands what they found to the store. In step with
/// CheckupRunner.kt: the same order, limits and reasons.
@Observable
final class CheckupRunner {
    enum Step: CaseIterable {
        case wifi, connection, dns, devices, router, bluetooth
    }

    enum Limits {
        static let total: Duration = .seconds(180)
        static let internet: Duration = .seconds(8)
        static let certificates: Duration = .seconds(10)
        static let dns: Duration = .seconds(15)
        static let scan: Duration = .seconds(150)
        static let listening: Duration = .seconds(30)
        /// The phone's own answers: they come at once or not at all.
        static let phone: Duration = .seconds(5)
    }

    /// What the preparation screen shows.
    enum Preparation: Equatable {
        /// What access is for, before the system asks.
        case access
        /// A system prompt is on the screen, or an answer is awaited.
        case asking
        /// Whose network this is.
        case question(CheckupNetwork)
    }

    private(set) var isRunning = false
    @ObservationIgnored private var runs = 0
    /// The number of the checkup that is on.
    var current: Int? { isRunning ? runs : nil }
    /// What is known so far; the scene is drawn from it.
    private(set) var facts = CheckupFacts()
    private(set) var preparation: Preparation?
    /// The network seen by the preparation.
    private(set) var link: CheckupLink?
    /// Bumped when an access may have changed, so the screen reads it again.
    private(set) var accessChecks = 0
    private var stage: Step = .wifi
    /// The scan whose newcomers the checkup shows itself.
    private var quietScan: Int?

    private let store: CheckupStore
    private let checks: CheckupChecks
    private let clock: CheckupClock
    /// Told at the very end, with the checkup already recorded.
    @ObservationIgnored var onFinished: (() -> Void)?
    /// Whether the check of a hotel room is on its way: only one of the two at a time.
    @ObservationIgnored var isOtherRunning: () -> Bool = { false }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var radio: CheckupRadio?
    @ObservationIgnored private var startedAt = Date.now
    /// Everything ends by then, except the last look at the network: it has `Limits.phone` more.
    @ObservationIgnored private var deadline: Duration = .zero

    init(store: CheckupStore, checks: CheckupChecks, clock: CheckupClock = .system) {
        self.store = store
        self.checks = checks
        self.clock = clock
    }

    /// The step on the screen.
    var step: Step { stage == .devices && checks.scanProgress().router ? .router : stage }

    /// 0...1.
    var progress: Double {
        switch stage {
        case .wifi: 0.02
        case .connection: 0.05
        case .dns: 0.15
        case .devices, .router: 0.3 + 0.6 * checks.scanProgress().fraction
        case .bluetooth: facts.place == .own ? 0.92 : 0.5
        }
    }

    /// The scan that has just ended belongs to the checkup: its new devices are in the result, not in a notification.
    /// On someone else's network the checkup looks for no devices, so a scan that ends meanwhile is the person's own.
    func keepsQuiet(aboutScan number: Int) -> Bool { (isRunning && facts.place != .foreign) || quietScan == number }

    // MARK: Preparation

    var access: (location: CheckupAccess, localNetwork: CheckupAccess, bluetooth: CheckupAccess) {
        _ = accessChecks
        return (checks.location(), checks.localNetwork(), checks.bluetooth())
    }

    /// Starts at once when everything is settled and the network is known. False: the preparation has to be shown.
    func startIfReady() async -> Bool {
        guard !isRunning, task == nil, !isOtherRunning() else { return true }
        let link = await checks.link()
        guard !isRunning, task == nil else { return true }
        self.link = link
        guard !needsAccess(link), !needsAnswer(link) else { return false }
        // The name may go silent before the run looks: what was said about this network still holds.
        start(answer: store.known(link.network).map { ($0.own, link) })
        return true
    }

    private func needsAccess(_ link: CheckupLink) -> Bool {
        let access = access
        // "Continue" turns the network's name on: only the person may do that.
        if access.location == .notAsked || access.location == .nameOff || access.bluetooth == .notAsked { return true }
        return access.localNetwork == .notAsked && store.known(link.network)?.own == true
    }

    private func needsAnswer(_ link: CheckupLink) -> Bool { link.isJoined && store.known(link.network) == nil }

    /// The preparation screen has opened.
    func prepare() async {
        guard !isRunning, preparation == nil else { return }
        let link = await checks.link()
        // Closed meanwhile: a question left behind would be about a network the phone may have left by the next time.
        guard !Task.isCancelled, !isRunning, preparation == nil else { return }
        self.link = link
        if !needsAccess(link), needsAnswer(link), let network = link.network {
            preparation = .question(network)
        } else {
            preparation = .access
        }
    }

    /// "Continue": the system asks for location, then the person is asked whose network it is.
    func proceed() {
        guard preparation == .access else { return }
        preparation = .asking
        preparing = Task {
            await checks.askLocation()
            accessChecks += 1
            let link = await checks.link()
            guard !Task.isCancelled else { return }
            self.link = link
            if needsAnswer(link), let network = link.network {
                preparation = .question(network)
            } else {
                await askTheRest(own: store.known(link.network)?.own ?? false, link)
            }
        }
    }

    func answer(own: Bool) {
        guard case .question(let network) = preparation, let link else { return }
        store.answer(own: own, for: network)
        preparation = .asking
        preparing = Task { await askTheRest(own: own, link) }
    }

    private func askTheRest(own: Bool, _ link: CheckupLink) async {
        // Someone else's network is not scanned, so there is nothing to ask for.
        if own, link.isJoined, checks.localNetwork() == .notAsked { await checks.askLocalNetwork() }
        accessChecks += 1
        guard !Task.isCancelled else { return }
        if checks.bluetooth() == .notAsked { await checks.askBluetooth() }
        accessChecks += 1
        guard !Task.isCancelled else { return }
        preparation = nil
        start(answer: (own, link))
    }

    /// Back from Settings, where an access may have been allowed: the network may have a name now.
    func recheckAccess() async {
        guard !isRunning, preparation != nil, preparation != .asking else { return }
        // Once refused, iOS answers at once and shows nothing.
        if checks.localNetwork() == .denied { await checks.askLocalNetwork() }
        accessChecks += 1
        let link = await checks.link()
        guard !Task.isCancelled, !isRunning, preparation != nil, preparation != .asking else { return }
        self.link = link
        guard case .question = preparation else { return }
        preparation = if needsAnswer(link), let network = link.network { .question(network) } else { .access }
    }

    /// "Back": no checkup.
    func leavePreparation() {
        preparing?.cancel()
        preparing = nil
        preparation = nil
    }

    // MARK: The run

    /// `answer` is what was said about the network of `link`, just now or before.
    func start(answer: (own: Bool, link: CheckupLink)?) {
        guard !isRunning, !isOtherRunning() else { return }
        preparation = nil
        runs += 1
        isRunning = true
        quietScan = nil
        facts = CheckupFacts()
        stage = .wifi
        startedAt = clock.date()
        deadline = clock.now() + Limits.total - Limits.phone
        checks.keepAwake(true)
        task = Task {
            await run(answer: answer)
            // Stopped: `end` has closed the record already.
            if !Task.isCancelled { finish() }
        }
    }

    func stop() { end(.stopped) }

    /// The app left the screen: scans do not work there.
    func interrupt() {
        // Otherwise the answers would start a run out of sight.
        if preparation == .asking {
            preparing?.cancel()
            preparing = nil
            preparation = .access
        }
        end(.interrupted)
    }

    private func end(_ reason: CheckupReason) {
        guard isRunning else { return }
        task?.cancel()
        checks.cancelScan()
        if let radio {
            hear(radio)
            if facts.blocks[.trackers] == nil, let trouble = trouble(of: radio) { set([.trackers], trouble) }
        }
        for block in CheckupBlock.allCases where facts.blocks[block] == nil { facts.blocks[block] = .unchecked(reason) }
        finish()
    }

    private func finish() {
        radio = nil
        checks.endListening()
        checks.keepAwake(false)
        store.record(facts, startedAt: startedAt, finishedAt: clock.date())
        task = nil
        isRunning = false
        onFinished?()
    }

    private func run(answer: (own: Bool, link: CheckupLink)?) async {
        // Step 0: what the phone knows, and the radio goes on until the end.
        facts.hasScreenLock = checks.hasScreenLock()
        facts.blocks[.phone] = .done
        let radio = CheckupRadio()
        self.radio = radio
        let listening = Task { await listen(radio) }
        defer { listening.cancel() }

        let found = await limited(Limits.phone) { await self.checks.link() }
        guard !Task.isCancelled else { return }
        facts.network = found?.network
        if let found { look(at: found) }

        /// What the last look has to find, while there is something to look for.
        var expected: (link: CheckupLink, wasConfirmed: Bool)?
        if let link = found, link.isJoined {
            let home = home(link, answer: answer)
            facts.place = home == nil ? .foreign : .own
            if home == nil { set([.devices, .forwarding], .foreignNetwork) }

            await checkConnection(link)
            guard !Task.isCancelled else { return }
            let look = if let home { await lookForDevices(at: home) } else { await likeness(to: link) }
            guard !Task.isCancelled else { return }
            // On a cable without Wi‑Fi the app sees no subnet, so there was nothing to confirm by.
            let isBlind = link.kind == .wired && link.subnet == nil
            if look == .other { void(.networkChanged) } else { expected = (home ?? link, look == .same || isBlind) }
        } else {
            facts.place = .none
            if let kind = found?.kind {
                set([.devices, .forwarding, .connection, .dns], kind == .mobile ? .mobileOnly : .noWifi)
            } else {
                // The system did not say in time. That is not the same as no Wi‑Fi.
                void(.noAnswer)
            }
        }

        // Step 4: hear the air for as long as it takes to notice a tag.
        stage = .bluetooth
        await hearOut(radio)
        guard !Task.isCancelled, let expected else { return }
        await checkNetworkIsStill(expected.link, wasConfirmed: expected.wasConfirmed)
    }

    /// The network the answer "it is mine" is about; nil when there is no such answer.
    private func home(_ link: CheckupLink, answer: (own: Bool, link: CheckupLink)?) -> CheckupLink? {
        if let known = store.known(link.network) { return known.own ? link : nil }
        guard let answer, answer.own else { return nil }
        return switch link.likeness(to: answer.link) {
        case .same: link
        case .other: nil
        // It stays one's own, but is scanned only if it proves to be the one that was meant.
        case .unclear: answer.link
        }
    }

    private func look(at link: CheckupLink) {
        switch link.kind {
        case .none: set([.wifi], .noWifi)
        case .mobile: set([.wifi], .mobileOnly)
        case .wired: set([.wifi], .wired)
        case .wifi:
            facts.security = link.security
            if let trouble = link.trouble {
                set([.wifi], trouble)
            } else {
                facts.blocks[.wifi] = link.security == nil || link.security == .unknown ? .unchecked(.nameHidden) : .done
            }
        }
    }

    /// Steps 1 and 2.
    private func checkConnection(_ link: CheckupLink) async {
        stage = .connection
        guard await limited(Limits.internet, { await self.checks.internet(link) }) == true else {
            // A sign-in page answers for every name, and rightly so: comparing DNS would say nothing.
            if !Task.isCancelled { set([.connection, .dns], .noInternet) }
            return
        }
        guard !Task.isCancelled else { return }
        stage = .dns
        async let certificates: Void = checkCertificates(link)
        async let dns: Void = checkDNS(link)
        _ = await (certificates, dns)
    }

    private func checkCertificates(_ link: CheckupLink) async {
        let found = await limited(Limits.certificates) { await self.checks.certificates(link) }
        guard !Task.isCancelled else { return }
        guard let found else { return set([.connection], .timedOut) }
        facts.intercepted = found.intercepted
        // Not one certificate is not "nobody re-signs them".
        facts.blocks[.connection] = found.received >= 2 ? .done : .unchecked(.noAnswer)
    }

    private func checkDNS(_ link: CheckupLink) async {
        // The system's resolver answers for the tunnel then, not for this network.
        if await limited(Limits.phone, { await self.checks.isVPNOn() }) == true {
            if !Task.isCancelled { set([.dns], .vpn) }
            return
        }
        guard !Task.isCancelled else { return }
        // Whatever was compared by the limit counts: a stand-in server that keeps silent must not hide the substitution.
        var found: CheckupDNS?
        let hasEnded = await limited(Limits.dns) { await self.checks.dns(link) { found = $0 } } != nil
        guard !Task.isCancelled else { return }
        if let found {
            facts.substitutesOutside = found.substitutesOutside
            facts.substitutesLocally = found.substitutesLocally
            facts.inventsNames = found.inventsNames
        }
        facts.blocks[.dns] = (found?.compared ?? 0) >= 1 ? .done : .unchecked(hasEnded ? .noAnswer : .timedOut)
    }

    /// Step 3. After the short checks, not beside them: a scan opens hundreds of connections at once. Says whether the
    /// phone was still at home by then.
    private func lookForDevices(at home: CheckupLink) async -> CheckupLink.Likeness {
        // Twice at most: a scan that was running already may turn out to be of the network the phone was on before.
        for _ in 0..<2 {
            let now = await limited(Limits.phone) { await self.checks.link() }
            guard !Task.isCancelled else { return .unclear }
            // Only a network that is surely the person's own is scanned.
            guard let now, now.likeness(to: home) == .same else {
                set([.devices, .forwarding], .noAnswer)
                return now?.likeness(to: home) ?? .unclear
            }
            // The name may have been silent when the run began, and the protection with it.
            facts.network = now.network
            if !facts.isDone(.wifi) { look(at: now) }
            stage = .devices
            let found = await limited(Limits.scan) { await self.checks.scan(now) }
            guard !Task.isCancelled else { return .unclear }
            guard let found else {
                checks.cancelScan()
                set([.devices, .forwarding], .timedOut)
                return .same
            }
            let likeness = found.isOf(now) ? found.networkAtStart : .other
            if likeness == .same {
                if let trouble = found.trouble {
                    // The scanner knows Wi‑Fi only: on a cable its answer would be about something else.
                    set([.devices, .forwarding], trouble == .noWifi && now.kind == .wired ? .noAnswer : trouble)
                } else {
                    keep(found)
                }
                return .same
            }
            if found.isOwn {
                set([.devices, .forwarding], .noAnswer)
                return likeness
            }
        }
        set([.devices, .forwarding], .noAnswer)
        return .same
    }

    private func keep(_ found: CheckupScan) {
        quietScan = found.number
        facts.hosts = found.hosts
        facts.network?.gateway = found.gateway
        facts.blocks[.devices] = .done
        if let forwardings = found.forwardings {
            facts.forwardings = forwardings
            facts.blocks[.forwarding] = .done
        } else {
            set([.forwarding], .routerSilent)
        }
    }

    private func likeness(to link: CheckupLink) async -> CheckupLink.Likeness {
        await limited(Limits.phone) { await self.checks.link() }?.likeness(to: link) ?? .unclear
    }

    /// At the end. If the phone is on another network by now, nothing found on the way describes one network, and without
    /// an answer that is not known.
    private func checkNetworkIsStill(_ link: CheckupLink, wasConfirmed: Bool) async {
        let now = await limited(Limits.phone, by: deadline + Limits.phone) { await self.checks.link() }
        guard !Task.isCancelled else { return }
        guard let now else { return void(.noAnswer) }
        switch now.likeness(to: link) {
        case .same: break
        case .other: void(.networkChanged)
        case .unclear:
            // A name that has gone silent since is not a change while the subnet is the same.
            if !wasConfirmed || now.subnet != link.subnet || (now.subnet == nil && now.ssid != link.ssid) { void(.noAnswer) }
        }
    }

    /// Someone else's network stays that for the devices, whether or not it could be recognised again.
    private func void(_ reason: CheckupReason) {
        let isKept = facts.place == .foreign && reason == .noAnswer
        set(CheckupBlock.allCases.filter { CheckupBlock.ofNetwork.contains($0) && !(isKept && ($0 == .devices || $0 == .forwarding)) }, reason)
    }

    // MARK: Bluetooth

    private func trouble(of radio: CheckupRadio) -> CheckupReason? { radio.isSettled ? checks.listeningTrouble() : nil }

    /// Goes on beside all the steps, to the end of the run.
    private func listen(_ radio: CheckupRadio) async {
        await checks.listen()
        radio.isSettled = true
        while self.radio === radio {
            hear(radio)
            await clock.sleep(.milliseconds(500))
        }
    }

    /// Once enough was heard the block is done, however the run ends. The tags are those of the last moment it heard.
    private func hear(_ radio: CheckupRadio) {
        guard radio.isSettled else { return }
        guard checks.listeningTrouble() == nil else { return radio.lose() }
        radio.hear(at: clock.now())
        guard radio.heard >= Limits.listening else { return }
        let tags = checks.tags()
        if facts.tags != tags { facts.tags = tags }
        if !facts.isDone(.trackers) { facts.blocks[.trackers] = .done }
    }

    private func hearOut(_ radio: CheckupRadio) async {
        let start = clock.now()
        while !Task.isCancelled {
            hear(radio)
            if facts.isDone(.trackers) { return }
            if let trouble = trouble(of: radio) { return set([.trackers], trouble) }
            let now = clock.now()
            // The radio may take a moment to say it is on.
            if now >= deadline || (!radio.isSettled && now - start >= Limits.listening) { return set([.trackers], .timedOut) }
            await clock.sleep(.milliseconds(500))
        }
    }

    // MARK: Limits

    private func set(_ blocks: [CheckupBlock], _ reason: CheckupReason) {
        for block in blocks { facts.blocks[block] = .unchecked(reason) }
    }

    /// The answer, or nil when it did not come in time.
    private func limited<T>(_ limit: Duration, by end: Duration? = nil, _ work: @escaping () async -> T) async -> T? {
        await clock.limited(min(limit, (end ?? deadline) - clock.now()), work)
    }
}
