import SwiftUI

struct NetworksView: View {
    var openSensor: () -> Void

    @Environment(Edition.self) private var edition
    @Environment(NetworkStore.self) private var store
    @Environment(SensorLink.self) private var link
    @Environment(WatchList.self) private var watchList
    @Environment(CurrentWiFi.self) private var wifi
    @Environment(LANScanner.self) private var scanner
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var search = ""
    @State private var showChannels = false
    @State private var showHistory = false
    @State private var infoPage: Edition.InfoPage?
    @State private var showSaved = false
    @State private var expandedThreats: Set<String> = []
    @State private var pickingPcap = false
    @State private var pcapURL: URL?
    @AppStorage("networkSort") private var sort: Sort = .signal
    @AppStorage("showOutOfRange") private var showOutOfRange = false
    @AppStorage("wifiOpenOnly") private var openOnly = false
    @AppStorage("wifiKnownOnly") private var knownOnly = false
    @State private var band: Band?
    /// The network tapped in the picture of the air.
    @State private var opened: OpenedNetwork?

    private struct OpenedNetwork: Hashable {
        var id: BSSID
    }

    enum Sort: String, CaseIterable, Identifiable {
        case signal, name, channel
        var id: Self { self }

        var label: LocalizedStringKey {
            switch self {
            case .signal: "Signal"
            case .name: "Name"
            case .channel: "Channel"
            }
        }
    }

    private var threats: [Threats.Finding] {
        Threats.assess(networks: Array(store.networks.values), deauths: store.deauthEvents, senders: store.steadySenders, lanName: scanner.name(of:))
    }

    private func isCurrent(_ network: TrackedNetwork) -> Bool {
        wifi.isCurrent(network)
    }

    private var watching: [TrackedNetwork] {
        WatchList.present(watchList.ids, in: Array(store.networks.values))
    }

    /// One press both searches and opens the screen that shows what was found.
    private func findSensor() {
        if link.state == .idle { link.startSearching() }
        openSensor()
    }

    /// Networks a password is stored for, among the ones heard.
    private var hasKnown: Bool {
        let known = link.knownSSIDs
        return !known.isEmpty && store.networks.values.contains { $0.hasStoredPassword(in: known) }
    }

    /// Bands heard so far. The band chips appear only when there is a choice.
    private var bands: [Band] {
        let heard = Set(store.networks.values.map(\.latest.band))
        return [Band.twoPointFourGHz, .fiveGHz].filter(heard.contains)
    }

    private var filter: WiFiFilter {
        WiFiFilter(
            showOutOfRange: showOutOfRange,
            openOnly: openOnly,
            knownOnly: knownOnly && hasKnown,
            band: bands.count > 1 ? band : nil,
            query: search,
            knownSSIDs: link.knownSSIDs
        )
    }

    private var visibleProbes: [ProbingDevice] {
        let filter = filter
        return store.probingDevices.filter(filter.passes)
    }

    /// Frames too few to be a threat. The rest stand under Threats, and one event is shown once.
    private var quietDeauths: [DeauthEvent] {
        store.deauthEvents.filter { $0.severity < Threats.leastDeauth }
    }

    private var visible: [TrackedNetwork] {
        let filter = filter
        let filtered = store.networks.values.filter(filter.passes)
        return filtered.sorted { a, b in
            if a.isInRange != b.isInRange { return a.isInRange }
            switch sort {
            case .signal:
                return a.latest.rssi > b.latest.rssi
            case .name:
                return a.latest.displayName.localizedStandardCompare(b.latest.displayName) == .orderedAscending
            case .channel:
                return (a.latest.channel, -a.latest.rssi) < (b.latest.channel, -b.latest.rssi)
            }
        }
    }

    /// Open and Known, as on the Android list. A chip narrows the networks; probing devices stay only when the
    /// filter can apply to them. The bands are chosen over the picture of the air.
    private var filterChips: some View {
        FilterChipRow {
            FilterChip(title: "Open", systemImage: "lock.open", isOn: openOnly) { openOnly.toggle() }
            if hasKnown {
                FilterChip(title: "Known", systemImage: "key", isOn: knownOnly) { knownOnly.toggle() }
            }
        }
    }

    /// The band in the picture: the chosen one, else the first one heard.
    private var shownBand: Band {
        if let band, bands.contains(band) { return band }
        return bands.first ?? .twoPointFourGHz
    }

    private var air: some View {
        let band = shownBand
        let heard = store.networks.values.filter { $0.isInRange && $0.latest.band == band }
        let readings = heard.map(\.latest)
        let quietest = band == .fiveGHz ? ChannelAdvisor.recommendationFiveGHz(from: readings) : ChannelAdvisor.recommendation(from: readings)
        return VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    bandChips
                    Spacer(minLength: 8)
                    airCaption(quietest)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { bandChips }
                    airCaption(quietest)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            AirSpectrumView(
                networks: heard.map { network in
                    let reading = network.latest
                    return AirSpectrumLayout.Network(
                        id: reading.bssid, name: network.revealedSSID ?? reading.displayName, rssi: reading.rssi,
                        channel: reading.channel, span: reading.occupiedChannels, isCurrent: isCurrent(network)
                    )
                },
                band: band, quietest: quietest
            ) { opened = OpenedNetwork(id: $0) }
        }
    }

    /// A tap narrows the list and the picture to one band; a second tap brings the whole list back.
    @ViewBuilder private var bandChips: some View {
        if bands.count > 1 {
            ForEach(bands, id: \.self) { shown in
                // With no band chosen the list has both, and the picture the first: its chip says which.
                let isPictured = band == nil && shown == shownBand
                FilterChip(title: LocalizedStringKey(shown.rawValue), systemImage: isPictured ? "dot.radiowaves.left.and.right" : nil, isOn: band == shown) {
                    band = band == shown ? nil : shown
                }
                .accessibilityValue(isPictured ? Text("In the picture") : Text(verbatim: ""))
                .fixedSize()
            }
        } else {
            Text(Units.gigahertz(shownBand.gigahertz))
                .font(.subheadline.weight(.semibold))
        }
    }

    private func airCaption(_ quietest: Int) -> some View {
        Text("quietest: channel \(quietest)")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(SpectraStyle.secondaryText)
    }

    /// Stands in the list where the results would be, so that it never covers the picture.
    @ViewBuilder private var nothingFound: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if filter.isNarrowing {
            ContentUnavailableView {
                Label("Nothing in this filter", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Nothing in this filter is nearby.")
                    .footerText()
            } actions: {
                Button("Show all") {
                    openOnly = false
                    knownOnly = false
                    band = nil
                }
            }
        }
    }

    var body: some View {
        ListAndPage {
            List {
                if search.isEmpty, !store.networks.isEmpty {
                    Section {
                        air
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    .listSectionSpacing(6)
                }
                Group {
                    if store.networks.isEmpty, !link.isConnected {
                        // The only sensor may be a trap: then the list is empty for that reason, not for want of a board.
                        if let guarding = edition.guardSummary {
                            Section {
                                ContentUnavailableView {
                                    Label("No sensor scans now", systemImage: guarding.symbol)
                                } description: {
                                    Text(guarding.note)
                                } actions: {
                                    Button("Find sensor", action: findSensor)
                                        .buttonStyle(.spectraPill)
                                }
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                            }
                        } else {
                            NoSensorGuide(findSensor: findSensor)
                        }
                    }
                    // A search is for its results only.
                    if search.isEmpty, !threats.isEmpty {
                        Section {
                            ForEach(threats) { finding in
                                let open = expandedThreats.contains(finding.id)
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        if open { expandedThreats.remove(finding.id) } else { expandedThreats.insert(finding.id) }
                                    }
                                } label: {
                                    ThreatRow(finding: finding, isExpanded: open)
                                }
                                .buttonStyle(.plain)
                                if open {
                                    if let event = finding.deauth {
                                        DeauthRow(event: event, severity: finding.severity)
                                    }
                                    if let sender = finding.sender {
                                        let client = WiFiClient(mac: sender.mac, apBSSID: sender.bssid, rssi: sender.rssi, isAssociated: true)
                                        NavigationLink {
                                            ClientDetailView(client: client)
                                        } label: {
                                            ClientRow(client: client)
                                        }
                                    }
                                    ForEach(finding.networks.compactMap { store.networks[$0] }) { network in
                                        NavigationLink(value: network.id) {
                                            NetworkRow(network: network, isCurrent: isCurrent(network))
                                        }
                                    }
                                }
                            }
                        } header: {
                            Text("Threats")
                        }
                    }
                    if search.isEmpty, !watching.isEmpty {
                        Section {
                            ForEach(watching) { network in
                                NavigationLink(value: network.id) {
                                    NetworkRow(network: network, isCurrent: isCurrent(network))
                                }
                            }
                        } header: {
                            Text("Watching")
                        }
                    }
                    if search.isEmpty, !quietDeauths.isEmpty {
                        Section {
                            ForEach(quietDeauths) { event in
                                DeauthRow(event: event)
                            }
                        } header: {
                            Text("Disconnect commands heard")
                        } footer: {
                            Text("Such a command (deauth) makes a device leave Wi‑Fi. A few are normal as devices come and go. Many at once, or one sent to everyone, look like an attack.")
                                .footerText()
                        }
                    }
                    if !store.networks.isEmpty {
                        Section { filterChips }
                            .listSectionSpacing(.compact)
                    }
                    if !visible.isEmpty {
                        Section {
                            ForEach(visible) { network in
                                NavigationLink(value: network.id) {
                                    NetworkRow(network: network, isCurrent: isCurrent(network))
                                }
                            }
                        } header: {
                            Text("\(store.networks.values.filter(\.wasInLastScan).count) in last scan")
                        }
                    }
                    if !store.networks.isEmpty, visible.isEmpty, visibleProbes.isEmpty, !search.isEmpty || filter.isNarrowing {
                        Section {
                            nothingFound
                                .frame(maxWidth: .infinity)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }
                    if !visibleProbes.isEmpty {
                        Section {
                            ForEach(visibleProbes) { device in
                                ProbeDeviceRow(device: device)
                            }
                        } header: {
                            Text("\(visibleProbes.count) looking for a network")
                        } footer: {
                            Text("Devices nearby that call out for networks they were on before, and so give away the names.")
                                .footerText()
                        }
                    }
                }
                .listRowBackground(SpectraStyle.card)
            }
            // The system tint is too pale for text on a white card.
            .tint(SpectraStyle.accentText)
            .scrollContentBackground(.hidden)
            .background { SpectraBackground() }
            .overlay {
                if store.networks.isEmpty, link.isConnected {
                    ContentUnavailableView(
                        "Listening",
                        systemImage: "wifi",
                        description: Text("Networks appear here after the first scan.").foregroundStyle(SpectraStyle.secondaryText)
                    )
                }
            }
            .sensoryFeedback(.warning, trigger: store.deauthEvents.filter { $0.severity == .critical }.count) { old, new in
                new > old
            }
            .searchable(text: $search, prompt: Text("Name, BSSID or maker"))
            .refreshable { link.scanNow() }
            .onAppear { edition.askForPlace() }
            .task(id: store.scanCount) { await wifi.refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await wifi.refresh() } }
            }
            .navigationTitle("Wi‑Fi")
            .navigationDestination(for: BSSID.self) { id in
                NetworkDetailView(id: id)
            }
            .navigationDestination(item: $opened) { network in
                NetworkDetailView(id: network.id)
            }
            .navigationDestination(isPresented: $showChannels) {
                ChannelsView()
            }
            .navigationDestination(isPresented: $showHistory) {
                HistoryView(area: .wifi)
            }
            .navigationDestination(isPresented: $showSaved) {
                Edition.SavedNetworks()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SensorBar(openSensor: openSensor)
                }
                if #available(iOS 26, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Channels", systemImage: "chart.bar.xaxis") {
                        showChannels = true
                    }
                }
                if #available(iOS 26, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                // With large text there is no room for a third button beside the title.
                if !textSize.needsRoom {
                    HistoryButton(area: .wifi, isPresented: $showHistory)
                    if #available(iOS 26, *) {
                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if textSize.needsRoom {
                            Button("History", systemImage: "clock.arrow.circlepath") { showHistory = true }
                        }
                        Button("Decode pcap…", systemImage: "doc.text.magnifyingglass") { pickingPcap = true }
                        if Edition.keepsNetworks {
                            Button("Saved networks…", systemImage: "key") { showSaved = true }
                        }
                        Divider()
                        Picker("Sort by", selection: $sort) {
                            ForEach(Sort.allCases) { Text($0.label).tag($0) }
                        }
                        Toggle("Show out of range", isOn: $showOutOfRange)
                        Divider()
                        Button("Clear list", systemImage: "trash", role: .destructive) {
                            store.clear()
                        }
                        Edition.InfoButtons(page: $infoPage)
                    } label: {
                        Label("Options", systemImage: "line.3.horizontal.decrease")
                    }
                }
            }
            .fileImporter(
                isPresented: $pickingPcap,
                allowedContentTypes: PcapView.captureFileTypes,
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first { pcapURL = url }
            }
            .infoSheet($infoPage)
            .navigationDestination(item: $pcapURL) { url in
                PcapView(fileURL: url)
            }
        } empty: {
            EmptyPage(text: "Choose a network", symbol: "wifi", isSilent: store.networks.isEmpty)
        }
    }
}

/// Sensor name, battery and time since the last sweep, in its own glass
/// capsule, like the LAN and Bluetooth status. Tapping scans, or opens the
/// Sensor screen when there is nothing to scan with.
struct SensorBar: View {
    var openSensor: () -> Void

    @Environment(Edition.self) private var edition
    @Environment(NetworkStore.self) private var store
    @Environment(SensorLink.self) private var link
    @State private var scanStarted: Date?
    @State private var taps = 0

    var body: some View {
        Button(action: tap) {
            StatusPill(width: StatusPillSize.sensor, symbol: symbol, isBusy: store.isScanning, title: title) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 4) {
                        Text(detail(at: context.date))
                        if link.isCharging == true, link.batteryLevel != nil {
                            Circle()
                                .fill(.green)
                                .frame(width: 6, height: 6)
                                .accessibilityLabel("Charging")
                        }
                    }
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(title)
        .accessibilityValue(spokenDetail)
        .accessibilityHint(Text("Opens the Sensor screen"))
        .onChange(of: store.isScanning, initial: true) { _, scanning in
            scanStarted = scanning ? .now : nil
        }
    }

    private func tap() {
        taps += 1
        openSensor()
    }

    /// Nobody scans, but a sensor stands guard: the capsule tells about that one.
    private var guarding: GuardSummary? {
        switch link.state {
        case .idle, .bluetoothUnavailable(.starting): edition.guardSummary
        default: nil
        }
    }

    private var symbol: String {
        if let guarding { return guarding.symbol }
        return link.isConnected
            ? "antenna.radiowaves.left.and.right"
            : "antenna.radiowaves.left.and.right.slash"
    }

    private var title: String {
        switch link.state {
        case .connected(let name), .connecting(let name): name
        case .demo: demoTitle
        case .searching: String(localized: "Searching")
        case .bluetoothUnavailable(.poweredOff): String(localized: "Bluetooth")
        case .bluetoothUnavailable(.unauthorized): String(localized: "No access")
        case .bluetoothUnavailable(.unsupported): String(localized: "No Bluetooth")
        case .idle, .bluetoothUnavailable(.starting): guarding?.title ?? String(localized: "No sensor")
        }
    }

    private var demoTitle: String {
        #if DEBUG && targetEnvironment(simulator)
        if ScreenshotDemo.isOn { return ScreenshotDemo.sensorName }
        #endif
        return String(localized: "Demo sensor")
    }

    private var battery: String? {
        guard let level = link.batteryLevel else { return nil }
        // Charging is shown as a small green dot in the row, not spelled out.
        return "\(level)%"
    }

    /// Battery, then the sweep clock: time through a running scan, or since the last one.
    private func detail(at now: Date) -> String {
        guard link.isConnected else {
            switch link.state {
            case .connecting: return String(localized: "Connecting…")
            case .searching: return String(localized: "for a sensor")
            case .bluetoothUnavailable(.poweredOff): return String(localized: "Switched off")
            case .bluetoothUnavailable(.unauthorized): return String(localized: "Bluetooth")
            default: return guarding?.detail ?? String(localized: "Tap to connect")
            }
        }
        var parts: [String] = []
        if store.isScanning {
            parts.append(String(localized: "Scan \(Self.clock(now.timeIntervalSince(scanStarted ?? now)))"))
        } else if let finished = store.lastScanFinished {
            parts.append("↻ \(Self.clock(now.timeIntervalSince(finished)))")
        }
        if let battery { parts.append(battery) }
        return parts.isEmpty ? String(localized: "Tap to scan") : parts.joined(separator: " · ")
    }

    private var spokenDetail: String {
        if let guarding { return guarding.detail }
        var parts: [String] = []
        if let anchor = store.isScanning ? scanStarted : store.lastScanFinished {
            let span = Duration.seconds(max(0, Int(Date.now.timeIntervalSince(anchor))))
                .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
            parts.append(store.isScanning ? String(localized: "Scanning for \(span)") : String(localized: "Updated \(span) ago"))
        }
        if let battery { parts.append(battery) }
        return parts.joined(separator: ", ")
    }

    private static func clock(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        if seconds < 3600 {
            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        }
        return String(format: "%dh %02dm", seconds / 3600, (seconds % 3600) / 60)
    }
}

/// One live security finding with the sign of its level. Expanded, it says what the
/// finding means; the rows under it list what raised it.
struct ThreatRow: View {
    var finding: Threats.Finding
    var isExpanded = false

    /// What the finding is about: the device that sends, or the access point.
    private var art: DeviceArt? {
        switch finding.kind {
        case .deauthAttack: nil
        case .evilTwin: .router
        case .streaming: finding.sender == nil ? .router : .camera
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            if let art {
                DeviceArtView(art: art)
            } else {
                FindingMark(finding.weight)
                    .font(.title2)
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    // Without a drawing the sign stands in its place.
                    if art != nil { FindingMark(finding.weight).font(.subheadline) }
                    Text(finding.title)
                        .font(.body.weight(.semibold))
                }
                Text(finding.detail)
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.secondaryText)
                if isExpanded {
                    Text(explanation)
                        .font(.footnote)
                        .padding(.top, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isExpanded ? Text("Hides the details") : Text("Shows the details"))
    }

    private var explanation: LocalizedStringKey {
        switch finding.kind {
        case .deauthAttack:
            "Someone is sending commands that make devices leave Wi‑Fi. This is done to record how a device logs in and then guess the password, or to push devices toward a fake access point. The commands are listed below."
        case .evilTwin:
            "Copies of one network that differ in security or maker can be an impostor waiting for devices that join by name. Compare the access points below and avoid the one you do not recognise."
        case .streaming where finding.sender != nil:
            "The sensor heard this device send far more than it receives, in sweep after sweep, the way a camera or a microphone does. A backup or a live broadcast looks the same. The device and its network are below."
        case .streaming:
            "A network that moves data the whole time may be carrying a camera or microphone feed. Open it below to see which devices are connected."
        }
    }
}

struct NetworkRow: View {
    var network: TrackedNetwork
    /// The phone is on this access point.
    var isCurrent = false
    @Environment(WatchList.self) private var watchList
    @Environment(CheckupStore.self) private var checkups

    private var isWatched: Bool { watchList.isWatched(network.latest.bssid.description) }
    /// How urgent the protection of the network is; nil when there is nothing against it.
    private var weight: CheckupWeight? {
        DangerScale.wifi(network.latest.auth, isOwn: checkups.isOwn(ssid: network.revealedSSID ?? network.latest.ssid))
    }

    var body: some View {
        let reading = network.latest
        HStack(spacing: 12) {
            SignalHump(rssi: reading.rssi, channel: reading.channel, inRange: network.isInRange)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text("\(nameText(reading)) \(lockText(reading))")
                        .font(.body.weight(.semibold))
                        // The line below names the protection; VoiceOver would read it twice, or the lock as a verb.
                        .accessibilityLabel(([effectiveName, weight?.label] + (network.wasInLastScan ? [] : [reading.auth.name])).compactMap { $0 }.joined(separator: ", "))
                    if isRevealed {
                        Image(systemName: "eye.fill")
                            .font(.caption2)
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                    if isWatched {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(SpectraStyle.accentText)
                    }
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(SpectraStyle.accentText)
                            .accessibilityLabel("Connected")
                    }
                }
                Group {
                    if network.wasInLastScan {
                        Text("Ch \(reading.channel) · \(reading.auth.name) · \(reading.capabilities.generation)")
                        if !network.clients.isEmpty || network.traffic != nil {
                            HStack(spacing: 8) {
                                if !network.clients.isEmpty {
                                    HStack(spacing: 2) {
                                        Image(systemName: "person.fill")
                                            .imageScale(.small)
                                        Text("\(network.clients.count)")
                                    }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("\(network.clients.count) clients")
                                }
                                if let traffic = network.traffic {
                                    HStack(spacing: 2) {
                                        Image(systemName: "arrow.up.arrow.down")
                                            .imageScale(.small)
                                        Text(traffic.formattedBytes)
                                    }
                                    .accessibilityElement(children: .ignore)
                                    // Not as a value: the row would read it last, after the signal.
                                    .accessibilityLabel(Text(verbatim: "\(String(localized: "Traffic")) \(traffic.formattedBytes)"))
                                }
                            }
                        }
                    } else if network.isInRange {
                        Text("Missed \(network.missedScans) \(network.missedScans == 1 ? "scan" : "scans")")
                    } else {
                        Text("Out of range · \(network.lastSeen, style: .relative)")
                    }
                }
                .font(.footnote)
                .foregroundStyle(SpectraStyle.secondaryText)
                .monospacedDigit()
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

            // Level over its recent trend, in one narrow column, so the name
            // keeps most of the row.
            VStack(alignment: .trailing, spacing: 4) {
                SignalLevel(rssi: reading.rssi, font: .body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(network.isInRange ? .primary : .tertiary)
                if network.isInRange {
                    Sparkline(values: network.samples.suffix(24).map(\.rssi), color: SpectraStyle.secondaryText)
                        .frame(width: 40, height: 14)
                        .accessibilityHidden(true)
                }
            }
        }
        .opacity(network.wasInLastScan ? 1 : network.isInRange ? 0.8 : 0.6)
        .contentTransition(.numericText())
        .animation(.default, value: reading.rssi)
        .contextMenu {
            if let ssid = reading.ssid {
                Button("Copy name", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = ssid
                }
            }
            Button("Copy BSSID", systemImage: "number") {
                UIPasteboard.general.string = reading.bssid.description
            }
            Button(isWatched ? "Stop watching" : "Watch network", systemImage: isWatched ? "star.slash" : "star") {
                watchList.toggle(reading.bssid.description)
            }
        }
    }

    private var effectiveName: String {
        network.revealedSSID ?? network.latest.displayName
    }

    private var isRevealed: Bool {
        network.revealedSSID != nil
    }

    private func nameText(_ reading: AccessPointReading) -> Text {
        if let revealed = network.revealedSSID {
            return Text(revealed)
        }
        return Text(reading.displayName)
            .italic(reading.ssid == nil)
            .foregroundStyle(reading.ssid == nil ? SpectraStyle.secondaryText : Color.primary)
    }

    /// A lock, or the sign of the level when the protection asks for something; the line below names the protection.
    /// Red only for the person's own network: a neighbour's cannot be fixed.
    private func lockText(_ reading: AccessPointReading) -> Text {
        let level = weight.flatMap { $0 >= .soon ? $0 : nil }
        return Text(Image(systemName: level?.sign.symbol ?? reading.securitySymbol))
            .font(.caption)
            .foregroundStyle((level ?? .tip).color)
    }
}

/// A list's filters as one scrolling row: the first chip stands at the edge of the cards below, and the row
/// scrolls out to the edge of the screen. Goes straight into a `Section`.
struct FilterChipRow<Chips: View>: View {
    @ViewBuilder var chips: Chips

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { chips }
                .padding(.vertical, 2)
        }
        .scrollClipDisabled()
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

/// One toggle in the row of list filters.
struct FilterChip: View {
    var title: LocalizedStringKey
    var systemImage: String?
    /// How many rows the chip leaves, when the list says.
    var count: Int?
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { action() }
        } label: {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption.weight(.semibold))
                }
                Text(title)
                    .font(.subheadline.weight(.medium))
                if let count {
                    Text(verbatim: "\(count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isOn ? SpectraStyle.accentText : Color.primary)
            .background(isOn ? SpectraStyle.accentText.opacity(0.16) : SpectraStyle.card, in: .capsule)
            .overlay { Capsule().strokeBorder(isOn ? SpectraStyle.accentText.opacity(0.45) : Color.primary.opacity(0.1)) }
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
