import SwiftUI

struct LANView: View {
    /// Opens the Sensor screen: the way in for someone who has no Wi‑Fi tab. Nil when the tab is there.
    var openSensor: (() -> Void)?
    @Environment(LANScanner.self) private var scanner
    @Environment(WiFiInfo.self) private var wifi
    @Environment(SensorLink.self) private var link
    @Environment(NetworkStore.self) private var store
    @Environment(WebLinks.self) private var webLinks
    @Environment(CheckupStore.self) private var checkups
    @AppStorage("notifyNewDevices") private var notifyNewDevices = true
    @AppStorage("hideTrusted") private var hideTrusted = false
    @AppStorage("autosaveHistory") private var autosave = true
    @Environment(HistoryStore.self) private var history
    @State private var search = ""
    @State private var confirmForget = false
    @State private var showHistory = false
    @State private var infoPage: Edition.InfoPage?
    @State private var showWebLinks = false
    /// The host tapped in the scene.
    @State private var opened: OpenedHost?

    /// Scans asked for here. Not the state of the scanner: a checkup scans too.
    @State private var asked = 0

    static let symbol = HistoryArea.lan.systemImage

    private struct OpenedHost: Hashable { var ip: String }

    private var isOpenWiFi: Bool {
        wifi.current?.isOpen(networks: store, sensor: link) == true
    }

    private var visible: [LANDevice] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return scanner.sortedDevices.filter { device in
            query.isEmpty ? !(hideTrusted && device.trust == .trusted) : device.matches(query)
        }
    }

    var body: some View {
        NavigationStack {
            let visible = visible
            let atRisk = visible.filter(\.needsAttention)
            let others = visible.filter { !$0.needsAttention }
            List {
                if search.isEmpty, scanner.isScanning || !scanner.devices.isEmpty {
                    Section {
                        LANSceneView(devices: scanner.sortedDevices, scanning: scanner.isScanning) { opened = OpenedHost(ip: $0) }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .id(ScreenTop.id)
                    }
                    .listSectionSpacing(6)
                }

                if case .scanning(let progress, let phase) = scanner.state {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: progress)
                                .tint(SpectraStyle.accentText)
                            Text(phase)
                                .font(.caption)
                                .foregroundStyle(SpectraStyle.secondaryText)
                        }
                    }
                }

                if !webLinks.links.isEmpty, search.isEmpty {
                    Section { webLinksRow }
                        .listRowBackground(SpectraStyle.card)
                }

                if case .done = scanner.state, !scanner.devices.isEmpty, search.isEmpty {
                    Section {
                        if isOpenWiFi {
                            summaryRow(
                                "Open Wi-Fi",
                                detail: "This network has no password. Anyone nearby can join it and read traffic that is not encrypted.",
                                systemImage: "wifi.exclamationmark",
                                color: (DangerScale.wifi(.open, isOwn: checkups.isOwn(ssid: wifi.current?.ssid)) ?? .soon).color
                            )
                        }
                        if wifi.needsLocationAccess, let settings = URL(string: UIApplication.openSettingsURLString) {
                            Link(destination: settings) {
                                summaryRow(
                                    "Wi-Fi name unavailable",
                                    detail: "Allow location access in Settings so Spectra can read the network name.",
                                    systemImage: "location.slash", color: SpectraStyle.secondaryText
                                )
                            }
                        }
                        if !scanner.devices.values.contains(where: { $0.riskWeight.map { $0 >= .soon } ?? false }) {
                            summaryRow(
                                "No risky services found",
                                detail: "Open ports were checked against known weak services.",
                                systemImage: "checkmark.shield.fill", color: SpectraStyle.accentText
                            )
                        }
                    }
                }

                if !visible.isEmpty {
                    if !atRisk.isEmpty {
                        Section {
                            rows(atRisk)
                        } header: {
                            let fresh = atRisk.count(where: \.isNew)
                            HStack {
                                Text("Need attention")
                                Spacer()
                                if fresh > 0 { Text("\(fresh) new") }
                            }
                        }
                    }
                    if !others.isEmpty {
                        Section {
                            rows(others)
                        } header: {
                            if atRisk.isEmpty { Text("\(others.count) devices") } else { Text("Other devices") }
                        } footer: {
                            Group {
                                if scanner.lastVerdict?.isBaseline == true {
                                    Text("First scan of this network. Devices that show up in later scans will be marked New.")
                                }
                            }
                            .footerText()
                        }
                    }
                } else if scanner.devices.isEmpty, !scanner.isScanning, search.isEmpty {
                    Section {
                        if case .noNetwork = scanner.state {
                            ContentUnavailableView(
                                "No Wi-Fi",
                                systemImage: "wifi.slash",
                                description: Text("Connect to a Wi-Fi network to scan devices on it.").foregroundStyle(SpectraStyle.secondaryText)
                            )
                        } else if case .localNetworkDenied = scanner.state {
                            ContentUnavailableView {
                                Label("No local network access", systemImage: "lock.shield")
                            } description: {
                                Text("iOS does not let Spectra reach devices on this Wi-Fi. Turn on Spectra in Settings → Privacy & Security → Local Network, then scan again.")
                                    .footerText()
                            } actions: {
                                Button("Open Settings") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                }
                                .buttonStyle(.spectraMain)
                                Button("Scan again", action: scanner.scan)
                            }
                        } else if case .ipv6Only = scanner.state {
                            ContentUnavailableView {
                                Label("IPv6-only network", systemImage: "network.badge.shield.half.filled")
                            } description: {
                                Text("This Wi-Fi gives the iPhone no IPv4 address. The device scan walks an IPv4 subnet, so there is nothing to sweep here. Connection, speed and link checks on the Internet tab work as usual.")
                                    .footerText()
                            } actions: {
                                Button("Scan again", action: scanner.scan)
                            }
                        } else {
                            ContentUnavailableView {
                                Label("Local network", systemImage: Self.symbol)
                            } description: {
                                Text("Find devices, their MAC addresses and open ports on the network your iPhone is on.")
                                    .footerText()
                            } actions: {
                                Button("Scan", action: scanner.scan)
                                    .buttonStyle(.spectraMain)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            .overlay {
                if visible.isEmpty, !search.isEmpty, !scanner.devices.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            // The system tint is too pale for text on a white card.
            .tint(SpectraStyle.accentText)
            .scrollContentBackground(.hidden)
            .background { SpectraBackground() }
            .raisesTop(on: asked)
            .sensoryFeedback(trigger: scanner.scanCount) { old, new in new > old ? .success : nil }
            .searchable(text: $search, prompt: Text("IP, name or MAC"))
            .refreshable { await runScan() }
            .navigationTitle("LAN")
            .navigationDestination(for: String.self) { ip in
                DeviceDetailView(ip: ip)
            }
            .navigationDestination(item: $opened) { host in
                DeviceDetailView(ip: host.ip)
            }
            .navigationDestination(isPresented: $showHistory) {
                HistoryView(area: .lan)
            }
            .navigationDestination(isPresented: $showWebLinks) {
                WebLinksView()
            }
            .toolbar {
                if !autosave {
                    ToolbarItem(placement: .topBarLeading) {
                        SaveToHistoryButton(disabled: scanner.devices.isEmpty || scanner.isScanning) {
                            history.upsertLAN(scanner.sortedDevices, networkKey: scanner.networkKey,
                                              networkLabel: scanner.networkLabel, source: "This iPhone")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    LANStatusBar(scan: scan)
                }
                if #available(iOS 26, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        // Not in the bar: beside the network's name it left no room for the title.
                        Button("History", systemImage: "clock.arrow.circlepath") { showHistory = true }
                        Button("Web interfaces", systemImage: "bookmark") { showWebLinks = true }
                        Divider()
                        Toggle("Notify about new devices", systemImage: "bell.badge", isOn: $notifyNewDevices)
                        Toggle("Hide trusted devices", systemImage: "checkmark.seal", isOn: $hideTrusted)
                        Toggle("Use Wi-Fi name", systemImage: "wifi", isOn: Binding(get: { wifi.enabled }, set: { wifi.setEnabled($0) }))
                        if scanner.hasBaseline {
                            Button("Forget known devices", systemImage: "eraser") {
                                confirmForget = true
                            }
                            .disabled(scanner.isScanning)
                        }
                        Divider()
                        Button("Scan now", systemImage: "arrow.clockwise", action: scan)
                            .disabled(scanner.isScanning)
                        if !scanner.devices.isEmpty {
                            Button("Clear list", systemImage: "trash", role: .destructive) {
                                scanner.clear()
                            }
                        }
                        if let openSensor {
                            Divider()
                            Button("Wi‑Fi sensor…", systemImage: "antenna.radiowaves.left.and.right", action: openSensor)
                        }
                        Edition.InfoButtons(page: $infoPage)
                    } label: {
                        Label("Options", systemImage: "line.3.horizontal.decrease")
                    }
                }
            }
            .infoSheet($infoPage)
            .summaryButton(isShown: !scanner.devices.isEmpty, placement: .topBarLeading, subject: { .lan })
            .confirmationDialog("Forget known devices?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget", role: .destructive) { scanner.forgetKnownHosts() }
            } message: {
                Text("The next scan of this network becomes the baseline: nothing in it is marked New.")
            }
        }
    }

    private func summaryRow(_ title: LocalizedStringKey, detail: LocalizedStringKey, systemImage: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(SpectraStyle.secondaryText)
            }
            Spacer(minLength: 0)
        }
    }

    /// The way to the kept web pages; shown before any scan, since they need none.
    private var webLinksRow: some View {
        Button {
            showWebLinks = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bookmark.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Web interfaces")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(webLinks.titles.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(webLinks.links.count, format: .number)
                    .foregroundStyle(SpectraStyle.secondaryText)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rows(_ devices: [LANDevice]) -> some View {
        ForEach(devices) { device in
            NavigationLink(value: device.ipAddress) {
                DeviceRow(device: device)
            }
        }
        .listRowBackground(SpectraStyle.card)
    }

    private func scan() {
        asked += 1
        scanner.scan()
    }

    private func runScan() async {
        scanner.scan()
        while scanner.isScanning {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

}

/// Subnet and scan state, in its own glass capsule. Tapping starts or stops the scan.
struct LANStatusBar: View {
    var scan: () -> Void
    @Environment(LANScanner.self) private var scanner
    @State private var taps = 0

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: LANView.symbol)
                    .symbolEffect(.variableColor.iterative, isActive: scanner.isScanning)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 168, alignment: .leading)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityHint(scanner.isScanning ? Text("Stops the scan") : Text("Scans the network"))
    }

    private func toggle() {
        taps += 1
        if scanner.isScanning {
            scanner.stop()
        } else {
            scan()
        }
    }

    private var title: String {
        if scanner.isScanning { return String(localized: "Scanning…") }
        if case .noNetwork = scanner.state { return String(localized: "No Wi-Fi") }
        if case .ipv6Only = scanner.state { return scanner.wifi.current?.ssid ?? String(localized: "IPv6 only") }
        if case .localNetworkDenied = scanner.state { return String(localized: "No access") }
        if let ssid = scanner.wifi.current?.ssid { return ssid }
        if let ip = scanner.subnetInfo?.localIP { return ip }
        return String(localized: "LAN")
    }

    private var detail: String {
        if case .scanning(_, let phase) = scanner.state { return phase }
        if case .noNetwork = scanner.state { return String(localized: "Join a network") }
        if case .ipv6Only = scanner.state { return String(localized: "No IPv4 to scan") }
        if case .localNetworkDenied = scanner.state { return String(localized: "Local network access is off") }
        if let info = scanner.subnetInfo {
            var parts = ["/\(info.cidr)"]
            if let gateway = info.gateway { parts.append(gateway) }
            if let date = scanner.lastScanDate {
                parts.append(date.formatted(.relative(presentation: .named)))
            }
            return parts.joined(separator: " · ")
        }
        return String(localized: "Tap to scan")
    }
}

// MARK: - Device row

struct DeviceRow: View {
    var device: LANDevice
    @Environment(\.dynamicTypeSize) private var textSize

    /// One line each, unless the person reads at an accessibility size: there text wraps instead of being cut.
    private var lines: Int? { textSize.isAccessibilitySize ? nil : 1 }

    var body: some View {
        HStack(spacing: 14) {
            DeviceArtView(art: device.art)
            // The reason stands at the end of the row, or under the address when the two do not fit side by side.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title
                    Spacer(minLength: 8)
                    reason
                }
                VStack(alignment: .leading, spacing: 2) {
                    title
                    reason
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .contextMenu {
            Button("Copy IP", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = device.ipAddress
            }
            if let mac = device.macAddress {
                Button("Copy MAC", systemImage: "number") {
                    UIPasteboard.general.string = mac.description
                }
            }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            let heading = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 7))
            heading {
                Text(device.displayName)
                    .font(.body.weight(.semibold))
                    .lineLimit(lines)
                    .layoutPriority(1)
                if device.isLocalDevice { mark("This device") }
                if device.isNew { mark("New", device.trust == .unknown ? device.standing : nil) }
                if device.trust == .trusted {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .accessibilityLabel(Text("Trusted"))
                } else if device.trust == .suspicious {
                    mark("Suspicious", device.standing)
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .monospacedDigit()
                    .lineLimit(lines)
            }
        }
    }

    /// The worst thing the open ports say about the host.
    @ViewBuilder private var reason: some View {
        if let finding = device.riskFindings.first, finding.weight >= .soon {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Circle()
                    .fill(finding.weight.markColor)
                    .frame(width: 7, height: 7)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1.5 }
                    .accessibilityLabel(Text(finding.weight.label))
                Text(finding.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(finding.weight.color)
                    .lineLimit(lines)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func mark(_ text: LocalizedStringKey, _ weight: CheckupWeight? = nil) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(weight?.color ?? SpectraStyle.accentText)
            .lineLimit(1)
            .fixedSize()
            .accessibilityLabel(weight.map { Text("\($0.label): \(Text(text))") } ?? Text(text))
    }

    /// What it is and where. The hardware address and the ports are on the device's own screen.
    private var subtitle: String {
        var parts: [String] = []
        if device.isGateway {
            parts.append(String(localized: "Gateway"))
        } else if device.notable == .camera {
            parts.append(String(localized: "Camera"))
        } else if let maker = device.identity.manufacturer ?? device.manufacturer ?? device.identity.operatingSystem,
                  !device.displayName.localizedStandardContains(maker) {
            parts.append(maker)
        }
        if device.displayName != device.ipAddress { parts.append(device.ipAddress) }
        return parts.joined(separator: " · ")
    }
}
