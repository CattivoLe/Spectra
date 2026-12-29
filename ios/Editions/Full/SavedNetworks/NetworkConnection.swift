import SwiftUI

extension Edition {
    /// Joins the phone itself to the network of a card, from the card.
    struct NetworkConnection: View {
        var ssid: String
        var hidden: Bool
        var method: AuthMode.JoinMethod

        @Environment(SensorLink.self) private var link
        @Environment(WiFiJoiner.self) private var joiner
        @State private var pendingJoin: PendingJoin?
        @State private var passphrase = ""

        /// A secured network waiting for its password before the join is applied.
        private struct PendingJoin: Identifiable {
            let id = UUID()
            var ssid: String
            var isWEP: Bool
            var hidden: Bool
        }

        var body: some View {
            Section {
                if case .joining(let joining) = joiner.status, joining == ssid {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Connecting…").foregroundStyle(SpectraStyle.secondaryText)
                    }
                } else if joiner.isOn(ssid) {
                    Label("Connected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(SpectraStyle.accentText)
                    Button(role: .destructive) {
                        joiner.forget(ssid: ssid)
                    } label: {
                        Label("Forget this network", systemImage: "wifi.slash")
                    }
                } else {
                    if let message = joiner.failure(for: ssid) {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(SpectraStyle.caution)
                            .font(.subheadline)
                    }
                    connectButton
                }
            } header: {
                Text("Connection")
            } footer: {
                Group {
                    switch method {
                    case .open:
                        Text("This network is open. iOS will ask you to confirm before joining.")
                    case .unsupported:
                        Text("Enterprise and other 802.1X networks have to be joined from Settings.")
                    case .psk, .wep:
                        Text("Once the iPhone joins, Spectra keeps the password and hands it to the Cardputer too.")
                    }
                }
                .footerText()
            }
        }

        @ViewBuilder
        private var connectButton: some View {
            switch method {
            case .unsupported:
                EmptyView()
            case .open:
                Button {
                    Task { await joiner.join(ssid: ssid, passphrase: nil, isWEP: false, hidden: hidden) }
                } label: {
                    Label("Connect to this network", systemImage: "wifi")
                }
            case .psk, .wep:
                let saved = link.knownPassword(for: ssid)
                if let saved {
                    Button {
                        Task { await joiner.join(ssid: ssid, passphrase: saved, isWEP: method == .wep, hidden: hidden) }
                    } label: {
                        Label("Connect with the saved password", systemImage: "wifi")
                    }
                }
                Button {
                    passphrase = saved ?? ""
                    pendingJoin = PendingJoin(ssid: ssid, isWEP: method == .wep, hidden: hidden)
                } label: {
                    Label(saved == nil ? "Enter password & connect" : "Use another password", systemImage: saved == nil ? "wifi" : "key")
                }
                .sheet(item: $pendingJoin) { join in
                    JoinPasswordSheet(ssid: join.ssid, password: $passphrase) {
                        let password = passphrase
                        Task { await joiner.join(ssid: join.ssid, passphrase: password, isWEP: join.isWEP, hidden: join.hidden) }
                    }
                }
            }
        }
    }
}
