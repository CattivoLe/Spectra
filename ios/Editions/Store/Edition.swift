import SwiftUI

/// What the App Store edition adds to the shared app. For now nothing: every member is here because the shared code
/// uses it, and Editions/Full says what each one is for.
@MainActor
@Observable
final class Edition {
    static let keepsNetworks = false
    static let showsPlaces = false

    let traffic = RecordedTraffic()

    init(wifi: CurrentWiFi) {}

    func provide(to content: some View) -> some View { content.environment(self) }

    func start(history: HistoryStore, link: SensorLink) {}

    // MARK: Screens

    struct InternetTools: View { var body: some View { EmptyView() } }
    struct SavedNetworks: View { var body: some View { EmptyView() } }
    struct SensorModules: View { var body: some View { EmptyView() } }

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
