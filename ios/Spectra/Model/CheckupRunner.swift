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
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var preparing: Task<Void, Never>?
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
        guard !isRunning, task == nil else { return true }
        let link = await checks.link()
        guard !isRunning, task == nil else { return true }
        self.link = link
        guard !needsAccess(link), !needsAnswer(link) else { return false }
        start(answer: nil)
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

    /// "Back": no checkup.
    func leavePreparation() {
        preparing?.cancel()
        preparing = nil
        preparation = nil
    }

    // MARK: The run

    /// `answer` is what was said about the network of `link` just now; one that is remembered needs none.
    func start(answer: (own: Bool, link: CheckupLink)?) {
        guard !isRunning else { return }
        preparation = nil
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
        for block in CheckupBlock.allCases where facts.blocks[block] == nil { facts.blocks[block] = .unchecked(reason) }
        finish()
    }

    private func finish() {
        checks.endListening()
        checks.keepAwake(false)
        store.record(facts, startedAt: startedAt, finishedAt: clock.date())
        task = nil
        isRunning = false
    }

    private func run(answer: (own: Bool, link: CheckupLink)?) async {
        // Step 0: what the phone knows, and the radio goes on until the end.
        facts.hasScreenLock = checks.hasScreenLock()
        facts.blocks[.phone] = .done
        let radio = Radio()
        let listening = Task { await listen(radio) }
        defer { listening.cancel() }

        let found = await limited(Limits.phone) { await self.checks.link() }
        guard !Task.isCancelled else { return }
        let link = found ?? CheckupLink(kind: .none)
        facts.network = link.network
        look(at: link)

        var hasChanged = false
        if link.isJoined {
            let home = home(link, answer: answer)
            facts.place = home == nil ? .foreign : .own
            if home == nil { set([.devices, .forwarding], .foreignNetwork) }

            await checkConnection(link)
            guard !Task.isCancelled else { return }
            hasChanged = if let home { await lookForDevices(at: home) } else { await likeness(to: link) == .other }
            guard !Task.isCancelled else { return }
            if hasChanged { void(.networkChanged) }
        } else {
            facts.place = .none
            set([.devices, .forwarding, .connection, .dns], link.kind == .mobile ? .mobileOnly : .noWifi)
        }

        // Step 4: hear the air for as long as it takes to notice a tag.
        stage = .bluetooth
        await hearOut(radio)
        guard !Task.isCancelled, link.isJoined, !hasChanged else { return }
        await checkNetworkIsStill(link)
    }

    /// The network the answer "it is mine" is about; nil when there is no such answer.
    private func home(_ link: CheckupLink, answer: (own: Bool, link: CheckupLink)?) -> CheckupLink? {
        if let known = store.known(link.network) { return known.own ? link : nil }
        guard let answer, answer.own else { return nil }
        return switch link.likeness(to: answer.link) {
        case .same: link
        case .other: nil
        // A name that has gone silent may be back before the scan. One that has come is of a network nobody spoke about.
        case .unclear: link.ssid == nil ? answer.link : nil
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
        let found = await limited(Limits.dns) { await self.checks.dns(link) }
        guard !Task.isCancelled else { return }
        guard let found else { return set([.dns], .timedOut) }
        facts.substitutesOutside = found.substitutesOutside
        facts.substitutesLocally = found.substitutesLocally
        facts.inventsNames = found.inventsNames
        facts.blocks[.dns] = found.compared >= 1 ? .done : .unchecked(.noAnswer)
    }

    /// Step 3. After the short checks, not beside them: a scan opens hundreds of connections at once. Says whether the
    /// phone is on another network by now.
    private func lookForDevices(at home: CheckupLink) async -> Bool {
        // Twice at most: a scan that was running already may turn out to be of the network the phone was on before.
        for _ in 0..<2 {
            let now = await limited(Limits.phone) { await self.checks.link() }
            guard !Task.isCancelled else { return false }
            // Only a network that is surely the person's own is scanned.
            guard let now, now.likeness(to: home) != .unclear else { break }
            if now.likeness(to: home) == .other { return true }
            stage = .devices
            let found = await limited(Limits.scan) { await self.checks.scan() }
            guard !Task.isCancelled else { return false }
            guard let found else {
                checks.cancelScan()
                set([.devices, .forwarding], .timedOut)
                return false
            }
            if let trouble = found.trouble {
                // The scanner knows Wi‑Fi only: on a cable its answer would be about something else.
                set([.devices, .forwarding], trouble == .noWifi && now.kind == .wired ? .noAnswer : trouble)
                return false
            }
            if found.isOf(now) {
                keep(found)
                return false
            }
        }
        set([.devices, .forwarding], .noAnswer)
        return false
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
    private func checkNetworkIsStill(_ link: CheckupLink) async {
        let now = await limited(Limits.phone, by: deadline + Limits.phone) { await self.checks.link() }
        guard !Task.isCancelled else { return }
        guard let now else { return void(.noAnswer) }
        switch now.likeness(to: link) {
        case .same: break
        case .other: void(.networkChanged)
        case .unclear:
            // A name that has gone silent since is not a change while the subnet is the same.
            if now.subnet != link.subnet || (now.subnet == nil && now.ssid != link.ssid) { void(.noAnswer) }
        }
    }

    private func void(_ reason: CheckupReason) { set(Array(CheckupBlock.ofNetwork), reason) }

    // MARK: Bluetooth

    private final class Radio {
        /// When it began to hear.
        var since: Duration?
        var trouble: CheckupReason?
        var isSettled: Bool { since != nil || trouble != nil }
    }

    private func listen(_ radio: Radio) async {
        let trouble = await checks.listen()
        if let trouble { radio.trouble = trouble } else { radio.since = clock.now() }
    }

    private func hearOut(_ radio: Radio) async {
        let start = clock.now()
        while !Task.isCancelled {
            if let trouble = radio.trouble ?? (radio.since == nil ? nil : checks.listeningTrouble()) { return set([.trackers], trouble) }
            let now = clock.now()
            if let since = radio.since, now - since >= Limits.listening {
                facts.tags = checks.tags()
                facts.blocks[.trackers] = .done
                return
            }
            // The radio may take a moment to say it is on.
            if now >= deadline || (radio.since == nil && now - start >= Limits.listening) { return set([.trackers], .timedOut) }
            await clock.sleep(.milliseconds(500))
        }
    }

    // MARK: Limits

    private func set(_ blocks: [CheckupBlock], _ reason: CheckupReason) {
        for block in blocks { facts.blocks[block] = .unchecked(reason) }
    }

    /// The answer, or nil when it did not come in time. The work is not waited for after that: some of the system's
    /// calls cannot be cancelled and would hold the checkup for as long as they please.
    private func limited<T>(_ limit: Duration, by end: Duration? = nil, _ work: @escaping () async -> T) async -> T? {
        let left = min(limit, (end ?? deadline) - clock.now())
        guard left > .zero else { return nil }
        let (answers, answer) = AsyncStream.makeStream(of: Answer<T>.self)
        let job = Task { answer.yield(Answer(value: await work())) }
        let timer = Task {
            await clock.sleep(left)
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
