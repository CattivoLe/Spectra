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

    let traffic = RecordedTraffic()
    @ObservationIgnored private let location = LocationService()
    @ObservationIgnored private let joiner: WiFiJoiner
    @ObservationIgnored private let sniffer = TrafficSniffer()

    init(wifi: CurrentWiFi) {
        joiner = WiFiJoiner(wifi: wifi)
    }

    /// Hands the edition's own services to its screens.
    func provide(to content: some View) -> some View {
        content
            .environment(self)
            .environment(location)
            .environment(joiner)
            .environment(sniffer)
    }

    /// Connects them to the shared app. Called once, as the first window appears.
    func start(history: HistoryStore, link: SensorLink) {
        joiner.onJoined = { [weak link] ssid, password in
            link?.saved.rememberJoined(ssid: ssid, password: password)
        }
        history.locationProvider = { [weak location] in
            location?.coordinate.map { ($0.latitude, $0.longitude) }
        }
        location.start()
        traffic.held = { [weak sniffer] in sniffer?.assistantRecording }
        traffic.library = sniffer.library
    }

    // MARK: Screens

    /// The edition's rows in the tools of the Internet tab.
    struct InternetTools: View {
        var body: some View {
            NavigationLink { SnifferView() } label: {
                ToolRow(title: "Traffic", detail: "Where this phone connects", systemImage: "waveform.path.ecg")
            }
        }
    }

    typealias SavedNetworks = SavedNetworksView

    /// A sniffer screen a card's step opens, filled in with the recorded request.
    enum StepScreen: Hashable {
        case repeatRequest(RepeatRequest)
        case mapLocal(MapRule)
        case tlsHosts

        @ViewBuilder var destination: some View {
            switch self {
            case .repeatRequest(let draft): RepeatView(draft: draft)
            case .mapLocal(let rule): MapRuleView(rule: rule, isNew: true)
            case .tlsHosts: TLSHostsView()
            }
        }
    }

    /// Nil when the recorded request is no longer there.
    func screen(for name: AssistantActions.Name, _ step: CardStep) -> StepScreen? {
        if name == .openTLSHosts { return .tlsHosts }
        guard let ref = step.text.flatMap(TrafficRef.init), let index = ref.index, let (session, flow) = traffic.library.find(ref),
              flow.exchanges.indices.contains(index) else { return nil }
        if name == .openMapLocal { return .mapLocal(sniffer.localRule(flow, index, sessionID: session)) }
        let exchange = flow.exchanges[index]
        let body = exchange.requestBodyStored ? sniffer.body(sessionID: session, flowID: flow.id, index: index, request: true) : nil
        return .repeatRequest(RepeatRequest.from(flow, exchange, body: body))
    }
}
