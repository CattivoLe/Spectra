import SwiftUI

/// The Internet tab: checks of the way out of whatever network the phone is on. The connection check, a link,
/// the speed, the route, and the phone's own traffic. The LAN tab keeps the devices of the local network.
struct InternetView: View {
    @Environment(LinkProbe.self) private var probe

    var body: some View {
        ListAndPage {
            ChecksView()
        } empty: {
            if probe.report == nil {
                EmptyPage(text: "The details of the connection will be here", symbol: "globe", title: "Connection")
            } else {
                LinkView()
            }
        }
    }
}

/// The tools that check something on demand: a link, the connection, the speed, the route and the traffic.
struct ChecksView: View {
    @Environment(LinkProbe.self) private var probe
    @Environment(SpeedTester.self) private var tester
    @AppStorage("probeViaVpn") private var viaVpn = false
    @State private var showConnection = false
    @State private var showHistory = false
    @State private var typedLink = ""
    @State private var inspection: LinkInspection?
    @State private var noLink = false
    @State private var scanning = false
    /// A code read by the scanner, handled once its sheet is gone: an alert
    /// presented while the sheet is still closing is dropped by iOS.
    @State private var scanned: String?
    /// A scanned Wi-Fi join code, explained instead of inspected as a link.
    @State private var wifiCode: (ssid: String, security: String?, hidden: Bool)?
    @FocusState private var editingLink: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    @Environment(LANScanner.self) private var lanScanner
    @AppStorage(ProbeRoute.cellularKey) private var cellular = false

    private var path: InternetPath {
        let chosen = ProbeRoute(viaVpn: viaVpn, cellular: cellular)
        return InternetPath(report: probe.report, running: probe.running, route: probe.report == nil ? chosen : probe.route ?? chosen)
    }

    /// The router's name from the LAN tab, unless its scan is of another network or knew only the address.
    private var routerName: String? {
        guard let router = lanScanner.gateway, router.displayName != router.ipAddress else { return nil }
        if let asked = probe.report?.gateway?.name, asked != router.ipAddress { return nil }
        return router.displayName
    }

    /// The speed of the last full test, or of the connection check.
    private var speed: (down: Double?, up: Double?)? {
        let down = tester.result?.downBps ?? probe.report?.speed?.downBps
        let up = tester.result?.upBps ?? probe.report?.speed?.upBps
        return down == nil && up == nil ? nil : (down, up)
    }

    var body: some View {
        Group {
            List {
                Section {
                    InternetPathView(path: path, routerName: routerName)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listSectionSpacing(6)
                Group {
                    connectionSection
                    linkSection
                    ResourcesSection()
                    toolsSection
                }
                .listRowBackground(SpectraStyle.card)
            }
            .scrollDismissesKeyboard(.interactively)
            // The system tint is too pale for text on a white card.
            .tint(SpectraStyle.accentText)
            .scrollContentBackground(.hidden)
            .background { SpectraBackground() }
            .toolbar {
                if editingLink {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { editingLink = false }
                            .fontWeight(.semibold)
                    }
                } else {
                    HistoryButton(area: .internet, isPresented: $showHistory)
                }
            }
            .navigationTitle("Internet")
            .navigationDestination(isPresented: $showHistory) {
                HistoryView(area: .internet)
            }
            .summaryButton(placement: .topBarLeading, subject: { .internet })
            .navigationDestination(isPresented: $showConnection) {
                LinkView()
            }
            .navigationDestination(item: $inspection) { inspection in
                LinkInspectionView(inspection: inspection)
            }
            .sheet(isPresented: $scanning, onDismiss: {
                guard let payload = scanned else { return }
                scanned = nil
                handleScanned(payload)
            }) {
                QRScanView { payload in
                    scanned = payload
                }
            }
            .alert(
                "Wi-Fi network code",
                isPresented: Binding(get: { wifiCode != nil }, set: { if !$0 { wifiCode = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                if let code = wifiCode {
                    Text(wifiDescription(code))
                }
            }
        }
    }

    // MARK: Connection

    private var connectionSection: some View {
        Section {
            let row = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            row {
                HStack(spacing: 12) {
                    FindingMark(path.access?.sign ?? .unknown).font(.title)
                    verdict
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                checkButton
            }
            .padding(.vertical, 4)
            // The line under the row starts at the sign, not at the text after it.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            if probe.running {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: probe.fraction)
                        .tint(SpectraStyle.accentText)
                    Text(linkText(probe.phase.isEmpty ? "Checking…" : probe.phase))
                        .font(.caption)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
                .padding(.vertical, 4)
            } else if let speed {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        if let down = speed.down {
                            SpeedNumber(title: "Download", bps: down)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if speed.down != nil, speed.up != nil { Divider() }
                        if let up = speed.up {
                            SpeedNumber(title: "Upload", bps: up)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        if let down = speed.down { SpeedNumber(title: "Download", bps: down) }
                        if let up = speed.up { SpeedNumber(title: "Upload", bps: up) }
                    }
                }
            }
            VpnToggle(viaVpn: $viaVpn, showsText: false)
                .disabled(probe.running)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(VpnToggle.text(viaVpn: viaVpn, cellular: cellular))
                Text("The check contacts Cloudflare, ipwho.is and check-host.net. They see your public IP address.")
            }
            .footerText()
        }
    }

    /// What the last check found. Opens the whole report.
    @ViewBuilder private var verdict: some View {
        if probe.report != nil {
            Button { showConnection = true } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(probe.report?.access?.verdict.title ?? connectionTitle(probe))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                    if !probe.running {
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            Text(verdictDetail)
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(SpectraStyle.secondaryText)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.borderless)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Not checked yet")
                    .font(.body.weight(.semibold))
                Text("Internet, speed, countries and the path out of this network.")
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.secondaryText)
            }
        }
    }

    private var verdictDetail: String {
        guard let report = probe.report else { return "" }
        if let ip = report.external?.ip {
            let time = report.checkedAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
            // Breaks between the two, not inside the time.
            return ip + " · " + time.replacingOccurrences(of: " ", with: "\u{A0}")
        }
        if let detail = report.detail { return linkText(detail) }
        return checked(report.checkedAt)
    }

    private var checkButton: some View {
        Button {
            if probe.running { probe.stop() } else { probe.check() }
        } label: {
            Group {
                if probe.running || probe.report == nil {
                    Text(probe.running ? "Stop" : "Check")
                        .padding(.horizontal, 16)
                } else {
                    // An arrow leaves the verdict its room: "Check again" is long in Russian.
                    Image(systemName: "arrow.clockwise")
                        .frame(minWidth: 44)
                        .accessibilityLabel(Text("Check again"))
                }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .spectraCapsule(isMain: !probe.running && probe.report == nil && !hasLink)
        }
        // Borderless: in a List row any other style fires together with the verdict next to it.
        .buttonStyle(.borderless)
        .fixedSize()
    }

    // MARK: Link

    /// Something is typed: its check is the main one then, and the check of the connection steps back.
    private var hasLink: Bool { !typedLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var linkSection: some View {
        Section {
            HStack(alignment: .top, spacing: 8) {
                // Multi-line, so Return adds a line instead of closing the
                // keyboard: Done in the navigation bar and scrolling close it.
                HStack(spacing: 6) {
                    TextField("A link or a message", text: $typedLink, axis: .vertical)
                        .lineLimit(1...5)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($editingLink)
                        .onChange(of: typedLink) { _, _ in noLink = false }
                    if typedLink.isEmpty {
                        PasteButton(payloadType: String.self) { strings in
                            Task { @MainActor in
                                typedLink = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .tint(.gray)
                    } else {
                        Button("Clear", systemImage: "xmark.circle.fill") {
                            typedLink = ""
                            noLink = false
                        }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .frame(minHeight: 44)
                .background(.fill.tertiary, in: .rect(cornerRadius: 14))
                Button {
                    editingLink = false
                    scanning = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.title3)
                        .foregroundStyle(Color.primary)
                        .frame(width: 44, height: 44)
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator) }
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Scan QR code"))
            }
            .padding(.vertical, 2)
            .listRowSeparator(.hidden)
            if hasLink {
                Button(action: checkLink) {
                    Text("Check")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .spectraCapsule(isMain: true)
                }
                .buttonStyle(.borderless)
                .listRowSeparator(.hidden)
            }
            if noLink {
                Text("No link found in that text.")
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.alertText)
            }
        } header: {
            Text("Link check")
        } footer: {
            Text("Checked on this iPhone: the link is not sent anywhere. A QR code is read, never opened.")
                .footerText()
        }
    }

    // MARK: Tools

    private var toolsSection: some View {
        Section {
            NavigationLink { SpeedTestView() } label: {
                ToolRow(title: "Speed test", detail: tester.running ? "Measuring…" : "With latency under load", systemImage: "speedometer")
            }
            NavigationLink { TraceRouteView() } label: {
                ToolRow(title: "Traceroute", detail: "The path to a site, hop by hop, on a map", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            }
            Edition.InternetTools()
        }
    }

    /// A scanned code: links go to the inspector, Wi-Fi codes are explained,
    /// anything else lands in the field so the person can see it.
    private func handleScanned(_ payload: String) {
        switch QRPayload.classify(payload) {
        case .link(let text):
            typedLink = text
            checkLink()
        case .wifi(let ssid, let security, let hidden):
            wifiCode = (ssid, security, hidden)
        case .text(let text):
            typedLink = text
            noLink = true
        }
    }

    private func wifiDescription(_ code: (ssid: String, security: String?, hidden: Bool)) -> String {
        var lines: [String] = []
        lines.append(String(localized: "This code joins a Wi-Fi network named “\(code.ssid)”."))
        if let security = code.security {
            lines.append(String(localized: "Security: \(security)."))
        } else {
            lines.append(String(localized: "The network has no password: traffic on it can be read by anyone nearby."))
        }
        if code.hidden {
            lines.append(String(localized: "The network is hidden, which is unusual for a public one."))
        }
        lines.append(String(localized: "Spectra did not join it. Join only networks you expected to find here."))
        return lines.joined(separator: " ")
    }

    private func checkLink() {
        editingLink = false
        guard let found = LinkInspector.inspect(typedLink) else {
            noLink = !typedLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return
        }
        noLink = false
        inspection = found
    }
}

/// One direction of the line's speed: a large number with its unit.
private struct SpeedNumber: View {
    var title: LocalizedStringKey
    var bps: Double

    var body: some View {
        // "312.4 Mbit/s": the unit is set smaller than the number.
        let parts = rate(bps).split(separator: " ", maxSplits: 1).map(String.init)
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption)
                .foregroundStyle(SpectraStyle.secondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(parts[0])
                    .font(.title2.weight(.semibold).monospacedDigit())
                if parts.count > 1 {
                    Text(parts[1])
                        .font(.caption.weight(.medium))
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct ToolRow: View {
    var title: LocalizedStringKey
    var detail: LocalizedStringKey
    var systemImage: String
    @ScaledMetric(relativeTo: .body) private var iconWidth = 24

    var body: some View {
        // Not a Label: at a large text size it wraps the second line under the icon.
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .imageScale(.large)
                .foregroundStyle(SpectraStyle.secondaryText)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.secondaryText)
            }
        }
        .padding(.vertical, 3)
    }
}
