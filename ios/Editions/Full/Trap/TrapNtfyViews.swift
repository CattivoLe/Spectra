import SwiftUI

/// The way to the notices through ntfy, on the page of a trap.
struct TrapNtfySection: View {
    var id: String
    @Environment(TrapGuard.self) private var traps

    var body: some View {
        if let ntfy = traps.ntfy[id] {
            Section {
                NavigationLink {
                    TrapNtfyView(id: id)
                } label: {
                    LabeledContent {
                        Text(ntfy.isOn ? "On" : "Off")
                    } label: {
                        Label("Notices away from home", systemImage: "bell.badge")
                    }
                }
            } footer: {
                if ntfy.isOn, let problem = TrapNtfyResult.problem(ntfy.result) { Text(problem) }
            }
        } else if traps.tooOldForNtfy.contains(id) {
            Section {
                Label("Notices away from home", systemImage: "bell.badge").foregroundStyle(.secondary)
            } footer: {
                Text("Needs firmware 1.16.0 or newer on the sensor.")
            }
        }
    }
}

enum TrapNtfyResult {
    static func problem(_ result: TrapNtfy.Result) -> String? {
        switch result {
        case .never, .sending, .sent: nil
        case .noServer: String(localized: "The sensor got no answer from the ntfy server. Is there internet on the trap's network?")
        case .refused(http: 401), .refused(http: 403): String(localized: "The ntfy server asks for an access token or does not accept this one.")
        case .refused(http: 429): String(localized: "The ntfy server takes no more messages for now: its limit is used up. The sensor will try again.")
        case .refused(let http): String(localized: "The ntfy server refused the message: HTTP \(String(http)).")
        }
    }
}

/// Notices through ntfy: how they are set, and what to do on the phone that should hear them.
struct TrapNtfyView: View {
    var id: String
    @Environment(TrapGuard.self) private var traps
    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var token = ""
    @State private var isCopied = false
    @State private var confirmTopic = false

    private static let app = URL(string: "https://apps.apple.com/app/ntfy/id1625396347")!

    var body: some View {
        SpectraForm {
            // Out of range there is nobody to change it at.
            if let ntfy = traps.ntfy[id] {
                Section {
                    Toggle("Notices through ntfy", isOn: Binding(get: { ntfy.isOn }, set: { isOn in set { $0.isOn = isOn } }))
                } footer: {
                    Text("ntfy is a free open service. When somebody comes to the trap and no phone of yours is near, the sensor sends a message through the internet, and the ntfy app shows it.")
                }
                if ntfy.isOn {
                    subscription(ntfy)
                    test(ntfy)
                    Section {
                        Toggle("Also when a phone is near", isOn: Binding(get: { ntfy.isAlways }, set: { isAlways in set { $0.isAlways = isAlways } }))
                    } footer: {
                        Text("For two phones: one stays at home and hears the sensor, the other is away. At home you will hear about a guest twice.")
                    }
                    serverSection(ntfy)
                }
                Section {
                    Text("The server sees the trap's name on the network, what the guest did, its address on your network and the port. It gets no passwords, no names tried and not the name of your Wi‑Fi.").whatGoesOut()
                    Text("ntfy does not encrypt messages end to end: its server can read them.").whatGoesOut()
                } header: {
                    Text("What goes out")
                }
            }
        }
        .navigationTitle("Notices away from home")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { server = traps.ntfy[id]?.server ?? "" }
        .onChange(of: traps.ntfy[id] == nil) { _, isGone in if isGone { dismiss() } }
        .onChange(of: traps.ntfy[id]?.server) { _, now in server = now ?? "" }
        .confirmationDialog("Take a new topic?", isPresented: $confirmTopic, titleVisibility: .visible) {
            Button("New topic") { set { $0.topic = TrapNtfy.newTopic() } }
        } message: {
            Text("The old one hears nothing more. Subscribe to the new one in ntfy on every phone.")
        }
    }

    private func subscription(_ ntfy: TrapNtfy) -> some View {
        Section {
            // ntfy for iPhone has no link scheme, so nobody can tell whether it is there. Its page in the store can.
            Link(destination: Self.app) { Label("ntfy in the App Store", systemImage: "arrow.up.forward.app") }
            InfoRow("Topic") { Text(verbatim: ntfy.topic).font(.footnote.monospaced()).textSelection(.enabled) }
            if ntfy.server != TrapNtfy.publicServer { InfoRow("Server", value: ntfy.server) }
            Button(isCopied ? "Copied" : "Copy the topic", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = ntfy.topic
                isCopied = true
            }
            Button("New topic…", systemImage: "arrow.triangle.2.circlepath") { confirmTopic = true }
        } header: {
            Text("On the phone that should hear")
        } footer: {
            Text("Allow ntfy notifications and subscribe to this topic. The name works like a password: whoever knows it can read the messages and send their own.")
        }
        .onChange(of: ntfy.topic) { isCopied = false }
    }

    private func test(_ ntfy: TrapNtfy) -> some View {
        Section {
            Button("Send a test message", systemImage: "paperplane") { traps.testNtfy(id) }
                .disabled(ntfy.result == .sending)
            if ntfy.result == .sending {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Sending…").foregroundStyle(.secondary)
                }
            } else if let problem = TrapNtfyResult.problem(ntfy.result) {
                Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SpectraStyle.caution) }
            } else if ntfy.result == .sent, let sent = ntfy.lastSent {
                Label {
                    Text("The server took the last message at \(sent.formatted(.dateTime.day().month().hour().minute())).")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(SpectraStyle.accentText)
                }
            }
        } footer: {
            if ntfy.waiting > 0 { Text("Guests waiting to be told about: \(ntfy.waiting).") }
        }
    }

    private func serverSection(_ ntfy: TrapNtfy) -> some View {
        let address = TrapNtfy.server(server)
        let isNew = address != nil && (address != ntfy.server || !token.isEmpty)
        return Section {
            TextField("Server", text: $server, prompt: Text(verbatim: TrapNtfy.publicServer))
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            PasswordField(title: "Access token", text: $token,
                          prompt: ntfy.hasToken && address == ntfy.server ? Text("Access token: unchanged") : Text("Access token, not needed on ntfy.sh"))
            Button("Save") {
                guard let address else { return }
                set {
                    $0.server = address
                    if !token.isEmpty { $0.token = token }
                }
                token = ""
            }
            .disabled(!isNew)
        } header: {
            Text("Server")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your own ntfy server fits too. For an iPhone it needs the upstream-base-url setting, or notices come hours late. The sensor keeps the topic and the token in its memory, not encrypted.")
                if address?.hasPrefix("http://") == true { Text("Without https anyone on the way can read the messages and the token.").foregroundStyle(SpectraStyle.caution) }
            }
        }
    }

    private func set(_ edit: (inout TrapNtfy.Setup) -> Void) {
        guard let ntfy = traps.ntfy[id] else { return }
        var setup = TrapNtfy.Setup(ntfy)
        edit(&setup)
        traps.setNtfy(id, setup)
    }
}

private extension Text {
    /// On the rows and not on the section, or its heading gets small too.
    func whatGoesOut() -> some View { font(.subheadline).foregroundStyle(.secondary) }
}
