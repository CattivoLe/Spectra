import SwiftUI

/// What the Full edition adds to the shared app: the traffic recorder, saved networks and joining them, places on the
/// map, the hashcat export and the Cap LoRa-1262. Shared code never asks which edition it is in: it uses `Edition`,
/// `SavedNetworkList` and `RecordedTraffic`, and Editions/Store has its own types of the same names. A member missing
/// there does not compile.
@MainActor
@Observable
final class Edition {
    /// Networks are kept with their passwords, and the phone can join them.
    static let keepsNetworks = true
    /// Saved scans carry a place, and the history can be grouped by it.
    static let showsPlaces = true
    /// The Wi‑Fi tab is there before any sensor was connected. Otherwise the first connection brings it.
    static let showsWiFiWithoutSensor = true

    nonisolated static let storage = StorageNames(
        history: "spectra-history.json",
        checkups: "spectra-checkups.json",
        stays: "spectra-stays.json",
        assistant: "Spectra",
        webSecrets: "cattivole.Spectra.assistant.web",
        modelDownloads: "cattivole.Spectra.assistant.models",
        cardPrefix: "spectra-card:",
        localNetworkProbe: "_spectra._tcp",
        appGroup: "group.cattivole.Spectra"
    )

    /// "My sites" before the person changes them.
    nonisolated static let standardSites = ["youtube.com", "telegram.org", "whatsapp.com", "instagram.com", "chatgpt.com", "github.com"]
    /// Standard sites missing from a list saved by an early version come back once.
    nonisolated static let bringsBackStandardSites = true

    /// Components of licenses.json for iOS that this edition is built without.
    nonisolated static let absentComponents: Set<String> = []
    nonisolated static let absentLicenseGroups: Set<ThirdPartyLicenses.Group> = []

    let traffic = RecordedTraffic()
    @ObservationIgnored private let location = LocationService()
    @ObservationIgnored private let joiner: WiFiJoiner
    @ObservationIgnored private let sniffer = TrafficSniffer()
    /// Here from the launch: iOS starts the app in the background when a trap has something to tell.
    @ObservationIgnored private let traps = TrapGuard()

    init(wifi: CurrentWiFi) {
        joiner = WiFiJoiner(wifi: wifi)
    }

    /// What the assistant is told about a guest of a trap.
    nonisolated static let guestBrief = TrapCards.brief, guestsBrief = TrapCards.overviewBrief
    var guests: GuestSource { traps.cards }
    var guardSummary: GuardSummary? { TrapState.summary(traps) }

    /// Hands the edition's own services to its screens.
    func provide(to content: some View) -> some View {
        content
            .environment(self)
            .environment(location)
            .environment(joiner)
            .environment(sniffer)
            .environment(traps)
    }

    /// Connects them to the shared app. Called once, as the first window appears.
    func start(history: HistoryStore, link: SensorLink) {
        joiner.onJoined = { [weak link] ssid, password in
            link?.saved.rememberJoined(ssid: ssid, password: password)
        }
        history.locationProvider = { [weak location] in
            location?.coordinate.map { ($0.latitude, $0.longitude) }
        }
        link.onTrap = { [weak traps] in traps?.take($0) }
        traps.onScanner = { [weak link] id in
            // One sensor scans at a time: the one that does already goes on.
            if let link, link.sensorID == nil { link.connect(to: id) }
        }
        location.start()
        traffic.held = { [weak sniffer] in sniffer?.assistantRecording }
        traffic.library = sniffer.library
    }

    /// The Wi‑Fi tab has opened: its saved scans carry a place. The checkup asks on its own, after saying why.
    func askForPlace() { location.ask() }

    // MARK: Access

    /// Nothing is for sale here: every feature is open, and the screens about unlocking are never shown.
    func allows(_ feature: Feature) -> Bool { true }
    /// "Not allowed" is a real answer, not the lack of one.
    var knowsAccess: Bool { true }
    /// How many sites "My sites" holds, or nil for any number.
    var siteLimit: Int? { nil }
    /// History older than this is hidden, not deleted; nil shows all of it.
    var historyCutoff: Date? { nil }

    struct LockBadge: View { var body: some View { EmptyView() } }
    struct AssistantIntro: View { var body: some View { EmptyView() } }

    struct UnlockScreen: View {
        var feature: Feature
        var body: some View { EmptyView() }
    }

    /// The edition's pages about the app. None here: the licenses open from the Sensor screen.
    enum InfoPage: Identifiable {
        var id: String { "" }
        var screen: some View { EmptyView() }
    }

    /// This edition is not in the App Store: there is nothing to rate.
    struct RatingRequest: ViewModifier {
        var read: String?
        var isResultInSight: Bool
        func body(content: Content) -> some View { content }
    }

    struct InfoButtons: View {
        @Binding var page: InfoPage?
        var body: some View { EmptyView() }
    }

    // MARK: Screens

    /// The edition's rows in the tools of the Internet tab.
    struct InternetTools: View {
        var body: some View {
            NavigationLink { SnifferView() } label: {
                ToolRow(title: "Traffic", detail: "Where this phone connects", systemImage: "waveform.path.ecg")
            }
            NavigationLink { DecodeTextView() } label: {
                ToolRow(title: "Value decoder", detail: "JWT, Base64 or URL encoding", systemImage: "curlybraces")
            }
        }
    }

    typealias SavedNetworks = SavedNetworksView
    typealias SensorPassword = SensorPasswordButton
    typealias TrapRow = TrapSensorRow
    typealias TrapOffer = TrapOfferSection
    typealias TrapSetupSheet = TrapSetupView

    /// A screen a card's step opens: the sniffer's filled in with the recorded request, or a guest of a trap.
    enum StepScreen: Hashable {
        case repeatRequest(RepeatRequest)
        case mapLocal(MapRule)
        case tlsHosts
        case guest(sensor: String, visitor: String)

        @ViewBuilder var destination: some View {
            switch self {
            case .repeatRequest(let draft): RepeatView(draft: draft)
            case .mapLocal(let rule): MapRuleView(rule: rule, isNew: true)
            case .tlsHosts: TLSHostsView()
            case .guest(let sensor, let visitor): TrapVisitorView(sensor: sensor, visitor: visitor)
            }
        }
    }

    /// Nil when the recorded request or the guest is no longer there.
    func screen(for name: AssistantActions.Name, _ step: CardStep) -> StepScreen? {
        if name == .openTLSHosts { return .tlsHosts }
        if name == .openGuest {
            guard case .guest(let sensor, let visitor)? = step.text.flatMap(CardSubjects.decode),
                  traps.journal.visitors(of: sensor).contains(where: { $0.id == visitor }) else { return nil }
            return .guest(sensor: sensor, visitor: visitor)
        }
        guard let ref = step.text.flatMap(TrafficRef.init), let index = ref.index, let (session, flow) = traffic.library.find(ref),
              flow.exchanges.indices.contains(index) else { return nil }
        if name == .openMapLocal { return .mapLocal(sniffer.localRule(flow, index, sessionID: session)) }
        let exchange = flow.exchanges[index]
        let body = exchange.requestBodyStored ? sniffer.body(sessionID: session, flowID: flow.id, index: index, request: true) : nil
        return .repeatRequest(RepeatRequest.from(flow, exchange, body: body))
    }
}
