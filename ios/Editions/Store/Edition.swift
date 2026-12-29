import SwiftUI

/// The App Store edition: the shared app plus Spectra Pro, the About screen and its policy. What only the Full
/// edition has (the traffic recorder, saved networks, places) is empty here; Editions/Full says what each member is for.
@MainActor
@Observable
final class Edition {
    static let keepsNetworks = false
    static let showsPlaces = false
    static let showsWiFiWithoutSensor = false

    /// The app was published as Probe Lab, and an update finds its data by these names. Never change them.
    nonisolated static let storage = StorageNames(
        history: "probelab-history.json",
        checkups: "spectra-checkups.json",
        stays: "spectra-stays.json",
        assistant: "Assistant",
        webSecrets: "cattivole.probelab.assistant.web",
        modelDownloads: "cattivole.probelab.assistant.models",
        cardPrefix: "probelab-card:",
        localNetworkProbe: "_probelab._tcp",
        appGroup: "group.cattivole.probelab"
    )

    /// No more than the list holds without Pro.
    nonisolated static let standardSites = ["youtube.com", "telegram.org", "whatsapp.com"]
    /// This app never lost a site by mistake: one that is gone was removed.
    nonisolated static let bringsBackStandardSites = false

    /// They come with the traffic recorder.
    nonisolated static let absentComponents: Set<String> = ["SwiftNIO", "SwiftNIO SSL (with BoringSSL)", "swift-atomics", "swift-system"]
    /// No firmware images inside: an update for the sensor comes from the flasher's site.
    nonisolated static let absentLicenseGroups: Set<ThirdPartyLicenses.Group> = [.firmware]

    let traffic = RecordedTraffic()
    /// No sensor stands guard here, so nobody comes to one.
    let guests = GuestSource()
    nonisolated static let guestBrief = "", guestsBrief = ""
    @ObservationIgnored let pro = ProAccess()

    init(wifi: CurrentWiFi) {}

    func provide(to content: some View) -> some View {
        content
            .environment(self)
            .environment(pro)
    }

    func start(history: HistoryStore, link: SensorLink) {
        pro.start()
    }

    /// Saved scans carry no place here.
    func askForPlace() {}

    // MARK: Access

    func allows(_ feature: Feature) -> Bool { pro.isPro }
    var knowsAccess: Bool { pro.isKnown }
    var siteLimit: Int? { pro.isPro ? nil : ProAccess.freeSiteLimit }
    var historyCutoff: Date? { pro.isPro ? nil : ProAccess.historyCutoff() }

    typealias LockBadge = ProBadge

    struct UnlockScreen: View {
        var feature: Feature
        var body: some View { PaywallView(feature: feature) }
    }

    /// Under the checkup on the Checkup tab without Pro: what the assistant does and the way to it.
    struct AssistantIntro: View {
        @State private var locked: Feature?

        var body: some View {
            Section {
                ContentUnavailableView {
                    Label("Assistant", systemImage: "sparkles")
                } description: {
                    Group {
                        VStack(spacing: 10) {
                            Text("Tap ✨ on the network list, a device, a Bluetooth device, an internet check or a link: the findings show at once, and a language model on this iPhone explains them in plain words. Nothing you check leaves the phone.")
                            AssistantDeviceNote(font: .body)
                        }
                    }
                    .footerText()
                } actions: {
                    Button { locked = .assistant } label: {
                        // The unavailable view lays a label out as a narrow column with the icon alone.
                        Label("Part of Spectra Pro", systemImage: "lock.open").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.spectraPill)
                }
                .unlockSheet($locked)
            }
        }
    }

    // MARK: About the app

    enum InfoPage: String, Identifiable {
        case pro, about, licenses
        var id: String { rawValue }

        @ViewBuilder var screen: some View {
            switch self {
            case .pro: PaywallView()
            case .about: AboutView()
            case .licenses: LicensesSheet()
            }
        }
    }

    /// At the end of every tab's menu and in the history settings. A menu cannot present a sheet itself, so it sets
    /// `page` and the screen shows it with `infoSheet`.
    struct InfoButtons: View {
        @Binding var page: InfoPage?

        var body: some View {
            Section {
                Button("Spectra Pro", systemImage: "sparkles") { page = .pro }
                Button("About Spectra", systemImage: "info.circle") { page = .about }
                Button("Licenses", systemImage: "doc.text") { page = .licenses }
            }
        }
    }

    // MARK: Screens of the Full edition

    struct InternetTools: View { var body: some View { EmptyView() } }
    struct SavedNetworks: View { var body: some View { EmptyView() } }

    struct SensorPassword: View {
        var ssid: String
        var saved: () -> Void
        var body: some View { EmptyView() }
    }

    struct SensorModules: View { var body: some View { EmptyView() } }

    /// No sensor is a trap here: that takes the network's password.
    var guardSummary: GuardSummary? { nil }
    struct TrapRow: View {
        var id: String
        var body: some View { EmptyView() }
    }
    struct TrapOffer: View {
        var setUp: (String) -> Void
        var body: some View { EmptyView() }
    }
    struct TrapSetupSheet: View {
        var id: String
        var body: some View { EmptyView() }
    }

    struct NetworkConnection: View {
        var ssid: String
        var hidden: Bool
        var method: AuthMode.JoinMethod
        var body: some View { EmptyView() }
    }

    struct HistoryMap: View {
        var entries: [HistoryEntry]
        @Binding var opened: UUID?
        var body: some View { EmptyView() }
    }

    struct HistoryPlace: View {
        var entry: HistoryEntry
        var body: some View { EmptyView() }
    }

    nonisolated static func handshakeLines(from file: CaptureFile) -> [String] { [] }

    struct HandshakeExport: View {
        var lines: [String]
        var name: String
        static var footer: Text { Text(verbatim: "") }
        var body: some View { EmptyView() }
    }

    /// No step opens a screen of its own here.
    enum StepScreen: Hashable {
        var destination: some View { EmptyView() }
    }

    func screen(for name: AssistantActions.Name, _ step: CardStep) -> StepScreen? { nil }
}

private struct LicensesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LicensesView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
