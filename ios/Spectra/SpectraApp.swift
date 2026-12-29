import LocalChatKit
import SwiftUI
import UserNotifications

@main
struct SpectraApp: App {
    @UIApplicationDelegateAdaptor(SpectraAppDelegate.self) private var appDelegate
    @State private var store: NetworkStore
    @State private var history: HistoryStore
    @State private var link: SensorLink
    @State private var lanScanner: LANScanner
    @State private var linkProbe = LinkProbe()
    @State private var bleScanner: BLEScanner
    @State private var watchList = WatchList()
    @State private var webLinks = WebLinks()
    @State private var wifi: CurrentWiFi
    /// What this edition adds: see Editions/.
    @State private var edition: Edition
    @State private var speedTester = SpeedTester()
    @State private var resourceWatch = ResourceWatch()
    @State private var routeTracer = RouteTracer()
    @State private var linkShelf = LinkShelf()
    @State private var vulnerabilities = VulnerabilityShelf()
    @State private var assistant: AssistantModel
    @State private var checkups: CheckupStore
    @State private var checkupRunner: CheckupRunner
    @State private var rechecker: CheckupRechecker
    @State private var stays: StayStore
    @State private var stayRunner: StayRunner
    @State private var reminders: CheckupReminders
    @State private var tabs: TabOpener
    /// The capture last decoded, for the assistant to talk about.
    @State private var captures = CaptureShelf()

    init() {
        // Before the others leave their first files.
        RootView.Tab.greetNewInstall()
        let store = NetworkStore()
        let history = HistoryStore()
        let lanScanner = LANScanner()
        let bleScanner = BLEScanner()
        let wifi = CurrentWiFi()
        // Here rather than in a view's task: the lists may start filling before any view appears.
        store.earlier = { [weak history] in history?.sightings.first($0) }
        bleScanner.earlier = { [weak history] in history?.sightings.first(bluetooth: $0) }
        lanScanner.earlier = { [weak history] in history?.sightings.first($0, networks: $1) }
        _lanScanner = State(initialValue: lanScanner)
        _bleScanner = State(initialValue: bleScanner)
        _wifi = State(initialValue: wifi)
        let edition = Edition(wifi: wifi)
        _edition = State(initialValue: edition)
        _store = State(initialValue: store)
        _history = State(initialValue: history)
        let link = SensorLink(store: store, history: history)
        lanScanner.helper = link
        _link = State(initialValue: link)
        _assistant = State(initialValue: AssistantModel())
        let stays = StayStore()
        _stays = State(initialValue: stays)
        let checkups = CheckupStore(stays: stays)
        _checkups = State(initialValue: checkups)
        let checks = CheckupChecks.app(lan: lanScanner, ble: bleScanner, networks: store, sensor: link)
        let runner = CheckupRunner(store: checkups, checks: checks)
        _checkupRunner = State(initialValue: runner)
        let stayRunner = StayRunner(store: stays, checks: .app(checks, lan: lanScanner, ble: bleScanner, networks: store, sensor: link))
        _stayRunner = State(initialValue: stayRunner)
        runner.isOtherRunning = { [weak stayRunner] in stayRunner?.isRunning == true }
        stayRunner.isOtherRunning = { [weak runner] in runner?.isRunning == true }
        let rechecker = CheckupRechecker(store: checkups, checks: checks)
        rechecker.isOtherRunning = { [weak runner, weak stayRunner] in runner?.isRunning == true || stayRunner?.isRunning == true }
        _rechecker = State(initialValue: rechecker)
        let reminders = CheckupReminders(access: { .init(edition) }, lastCheckup: { checkups.checkups.first?.finished })
        _reminders = State(initialValue: reminders)
        checkups.onChanged = { [weak reminders] in reminders?.refresh() }
        let tabs = TabOpener()
        _tabs = State(initialValue: tabs)
        NewDeviceNotifier.presenter.isCheckupRunning = { runner.isRunning || stayRunner.isRunning }
        NewDeviceNotifier.presenter.onReminder = { tabs.isAskedForCheckup = true }
        NewDeviceNotifier.presenter.onSensor = { tabs.isAskedForSensor = true }
        UNUserNotificationCenter.current().delegate = NewDeviceNotifier.presenter
    }

    var body: some Scene {
        WindowGroup {
            edition.provide(to: RootView(showsWiFi: RootView.showsWiFi(link)).assistantLock(assistant))
                .environment(assistant)
                .environment(captures)
                .environment(store)
                .environment(history)
                .environment(link)
                .environment(lanScanner)
                .environment(lanScanner.knownHosts)
                .environment(lanScanner.labels)
                .environment(lanScanner.wifi)
                .environment(linkProbe)
                .environment(speedTester)
                .environment(resourceWatch)
                .environment(routeTracer)
                .environment(linkShelf)
                .environment(\.linkScreen, linkShelf.screenHooks)
                .environment(vulnerabilities)
                .environment(bleScanner)
                .environment(watchList)
                .environment(webLinks)
                .environment(wifi)
                .environment(checkups)
                .environment(checkupRunner)
                .environment(rechecker)
                .environment(stays)
                .environment(stayRunner)
                .environment(reminders)
                .environment(tabs)
                .onChange(of: watchList.ids, initial: true) { _, ids in
                    link.setWatched(ids)
                }
                .task { await ProbeRoute.followNetwork() }
                .task {
                    edition.start(history: history, link: link)
                    let sources = AssistantSources(
                        store: store, lan: lanScanner, ble: bleScanner, history: history,
                        link: link, probe: linkProbe, wifi: wifi, speed: speedTester, captures: captures, traffic: edition.traffic, guests: edition.guests,
                        resources: resourceWatch, tracer: routeTracer, links: linkShelf, vulnerabilities: vulnerabilities, isOwn: { checkups.isOwn(ssid: $0) }
                    )
                    let actions = AssistantActions(sources: sources)
                    assistant.actions = actions
                    assistant.cards = AssistantCardRunner(assistant: assistant, sources: sources, actions: actions)
                }
        }
    }
}

/// Lets a screen inside one tab open another tab.
@Observable
final class TabOpener {
    var wanted: RootView.Tab?
    /// The one in front.
    fileprivate(set) var shown: RootView.Tab?
    /// A reminder was tapped. It waits until the app is on the screen, and after a cold start until it is unlocked. On the
    /// way back from the background the lock closes in the same step: the tab may turn then, but under the cover.
    var isAskedForCheckup = false
    /// A notice about a sensor was tapped: the Sensor screen opens over any tab.
    var isAskedForSensor = false
    /// The Checkup tab is in front because of it and has yet to show the last checkup.
    private(set) var owesCheckup = false

    func mayShowCheckup(isOnScreen: Bool, isLocked: Bool) -> Bool { isAskedForCheckup && isOnScreen && !isLocked }

    func showCheckup() {
        isAskedForCheckup = false
        owesCheckup = true
        wanted = .checkup
    }

    /// Once for each tap.
    func takeCheckup() -> Bool {
        defer { owesCheckup = false }
        return owesCheckup
    }
}

struct RootView: View {
    /// No shared History tab: each tab with saved scans opens its own history (the clock in its top bar).
    enum Tab: String, Hashable {
        /// Called the Assistant and the last one before it went first. Phones have the tab saved under that name.
        case checkup = "assistant"
        case networks, lan, internet, bluetooth

        private static let key = "lastTab"

        /// The tab the app was left on; the app opens on it again.
        static func last(showsWiFi: Bool, defaults: UserDefaults = .standard) -> Tab {
            let first: Tab = showsWiFi ? .networks : .lan
            let last = defaults.string(forKey: key).flatMap(Tab.init) ?? first
            return last == .networks ? first : last
        }

        func remember(in defaults: UserDefaults = .standard) { defaults.set(rawValue, forKey: Self.key) }

        /// A new installation opens on the checkup. The tab alone does not tell a new one: it is written only when
        /// somebody switches tabs, so an update may come without it. What the app has saved tells the rest.
        static func greetNewInstall(defaults: UserDefaults = .standard, support: URL = .applicationSupportDirectory) {
            let kept = [Edition.storage.history, Edition.storage.assistant].map { support.appending(path: $0).path }
            guard defaults.string(forKey: key) == nil, defaults.data(forKey: KnownHosts.storageKey) == nil,
                  !kept.contains(where: FileManager.default.fileExists) else { return }
            Tab.checkup.remember(in: defaults)
        }
    }

    /// iOS lists no networks by itself: without a sensor the tab has nothing to show.
    static func showsWiFi(_ link: SensorLink) -> Bool {
        Edition.showsWiFiWithoutSensor || link.hasSensor || link.isConnected
    }

    @Environment(HistoryStore.self) private var history
    @Environment(LinkProbe.self) private var linkProbe
    @Environment(SensorLink.self) private var link
    @Environment(NetworkStore.self) private var store
    @Environment(LANScanner.self) private var lanScanner
    @Environment(WebLinks.self) private var webLinks
    @Environment(BLEScanner.self) private var bleScanner
    @Environment(AssistantModel.self) private var assistant
    @Environment(CheckupRunner.self) private var checkupRunner
    @Environment(CheckupRechecker.self) private var rechecker
    @Environment(StayRunner.self) private var stayRunner
    @Environment(StayStore.self) private var stays
    @Environment(CheckupStore.self) private var checkups
    @Environment(CheckupReminders.self) private var reminders
    @Environment(Edition.self) private var edition
    @Environment(TabOpener.self) private var tabs
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("autosaveHistory") private var autosave = true
    @AppStorage("notifyNewDevices") private var notifyNewDevices = true
    @State private var tab: Tab
    @State private var showSensor = false
    @State private var notice: SaveNotice?
    @State private var widget = NewDevicesPublisher()

    init(showsWiFi: Bool) {
        _tab = State(initialValue: Tab.last(showsWiFi: showsWiFi))
    }

    private var showsWiFi: Bool { Self.showsWiFi(link) }

    /// Folds whatever each source has found into its History session. Each
    /// upsert is silent and no-ops when there is nothing to save, so it is safe
    /// to call often.
    private func autosaveNow() {
        guard autosave else { return }
        history.upsertNetworks(store, source: "This iPhone")
        history.upsertLAN(
            lanScanner.sortedDevices,
            networkKey: lanScanner.networkKey,
            networkLabel: lanScanner.networkLabel,
            source: "This iPhone"
        )
        history.upsertBluetooth(Array(bleScanner.devices.values), source: "This iPhone")
    }

    /// One notice per finished scan, for the hosts that scan marked new.
    private func announceNewDevices() {
        guard notifyNewDevices, !checkupRunner.keepsQuiet(aboutScan: lanScanner.lastFinish?.number ?? 0), let verdict = lanScanner.lastVerdict, !verdict.newIPs.isEmpty else { return }
        let found = verdict.newIPs.compactMap { lanScanner.devices[$0] }
        let label = lanScanner.networkLabel
        Task { await NewDeviceNotifier.notify(found, networkLabel: label) }
    }

    private func showOnWidget() { widget.scanned(lanScanner, hidesNames: assistant.lock.isEnabled) }

    private func followWebLinks() {
        webLinks.follow(lanScanner.sortedDevices, network: lanScanner.webLinkNetwork)
    }

    private func keepConnection(_ snapshot: LinkSnapshot, viaVpn: Bool) {
        guard autosave, snapshot.status != nil, snapshot.status != .noNetwork else { return }
        history.upsertConnection(
            SavedConnection(viaVpn: viaVpn, viaCellular: ProbeRoute.current() == .cellular, snapshot: snapshot),
            networkKey: lanScanner.networkKey,
            networkLabel: lanScanner.networkLabel,
            source: "This iPhone"
        )
    }

    var body: some View {
        TabView(selection: $tab) {
            AssistantView()
                .tabItem { Label("Checkup", systemImage: "checkmark.shield") }
                .tag(Tab.checkup)
            if showsWiFi {
                NetworksView(openSensor: { showSensor = true })
                    .tabItem { Label("Wi‑Fi", systemImage: "wifi") }
                    .tag(Tab.networks)
            }
            LANView(openSensor: showsWiFi ? nil : { showSensor = true })
                .tabItem { Label("LAN", systemImage: LANView.symbol) }
                .tag(Tab.lan)
            // Checks of the way out: connection, link, speed, route and the phone's own traffic.
            InternetView()
                .tabItem { Label("Internet", systemImage: "globe") }
                .tag(Tab.internet)
            BLEView()
                .tabItem { Label("Bluetooth", systemImage: "wave.3.right") }
                .tag(Tab.bluetooth)
        }
        .onChange(of: tab) { _, tab in tab.remember() }
        .onChange(of: tab, initial: true) { _, tab in tabs.shown = tab }
        .onChange(of: tabs.wanted) { _, wanted in
            guard let wanted else { return }
            tab = wanted
            tabs.wanted = nil
        }
        .onChange(of: tabs.mayShowCheckup(isOnScreen: scenePhase == .active, isLocked: assistant.lock.isLocked), initial: true) { _, mayShow in
            if mayShow { tabs.showCheckup() }
        }
        // Also when the App Store answers: at launch nothing is known about Pro.
        .onChange(of: CheckupReminders.Access(edition), initial: true) { _, _ in reminders.refresh() }
        .onChange(of: showsWiFi) { _, shown in
            // The first connection opens the new tab; removing the sensor leaves it.
            if shown { tab = .networks } else if tab == .networks { tab = .lan }
        }
        .onChange(of: tabs.isAskedForSensor && scenePhase == .active && !assistant.lock.isLocked, initial: true) { _, mayShow in
            guard mayShow else { return }
            tabs.isAskedForSensor = false
            showSensor = true
        }
        .sheet(isPresented: $showSensor) {
            SensorView()
        }
        .overlay(alignment: .top) {
            if let notice {
                SavedToast(notice: notice)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation { self.notice = nil } }
            }
        }
        .sensoryFeedback(.success, trigger: history.lastSave?.id)
        .sensoryFeedback(trigger: link.isConnected) { _, connected in
            connected ? .success : .impact(weight: .light)
        }
        .task {
            // Enrich the open sessions while scanning; a hard flush also happens
            // when the app leaves the foreground.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                autosaveNow()
            }
        }
        .onAppear { linkProbe.onFinished = keepConnection }
        // A checkup looks at everything anyway.
        .onChange(of: checkupRunner.isRunning || stayRunner.isRunning) { _, isRunning in
            if isRunning { rechecker.stop() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { autosaveNow() }
            // Scans do not work out of sight: what is half done would look like an answer.
            if phase == .background {
                checkupRunner.interrupt()
                stayRunner.interrupt()
                rechecker.stop()
            }
            if phase == .active {
                checkups.loadIfNeeded()
                stays.loadIfNeeded()
                Task { await reminders.appeared() }
            }
        }
        .onChange(of: store.scanCount) { _, _ in autosaveNow() }
        .onChange(of: lanScanner.scanCount) { _, _ in
            autosaveNow()
            announceNewDevices()
            followWebLinks()
            showOnWidget()
        }
        // Told to forget the network's devices, the app forgets them here too.
        .onChange(of: lanScanner.lastVerdict) { _, _ in showOnWidget() }
        .onChange(of: assistant.lock.isEnabled, initial: true) { _, isEnabled in widget.show(hidesNames: isEnabled) }
        .onOpenURL { url in
            if NewDevices.isLink(url) { tabs.wanted = .lan }
        }
        // A device the user renamed takes its links along.
        .onChange(of: lanScanner.labels.labels) { _, _ in
            followWebLinks()
            showOnWidget()
        }
        .onChange(of: history.lastSave) { _, saved in
            guard let saved else { return }
            withAnimation(.spring(duration: 0.35)) { notice = saved }
            Task {
                try? await Task.sleep(for: .seconds(2.2))
                withAnimation(.easeOut(duration: 0.25)) {
                    if notice?.id == saved.id { notice = nil }
                }
            }
        }
    }
}

/// A short "saved" capsule at the top of the window.
struct SavedToast: View {
    var notice: SaveNotice

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(SpectraStyle.accentText)
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.fromSensor ? "Sensor scan saved" : "Saved to History")
                    .font(.subheadline.weight(.semibold))
                Text("\(notice.kind.title) · \(notice.count)")
                    .font(.caption)
                    .foregroundStyle(SpectraStyle.secondaryText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .capsule)
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }
}
