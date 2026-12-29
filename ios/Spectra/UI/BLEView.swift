import SwiftUI

struct BLEView: View {
    @Environment(BLEScanner.self) private var scanner
    @Environment(\.scenePhase) private var scenePhase
    @State private var search = ""
    @State private var showHistory = false
    @State private var infoPage: Edition.InfoPage?
    @AppStorage("bleSort") private var sort: Sort = .signal
    @AppStorage("bleNamedOnly") private var namedOnly = false
    @AppStorage("bleConnectableOnly") private var connectableOnly = false
    @AppStorage("bleShowOutOfRange") private var showOutOfRange = false
    @AppStorage("autosaveHistory") private var autosave = true
    @Environment(HistoryStore.self) private var history

    enum Sort: String, CaseIterable, Identifiable {
        case signal, name, recent
        var id: Self { self }

        var label: LocalizedStringKey {
            switch self {
            case .signal: "Signal"
            case .name: "Name"
            case .recent: "Recently seen"
            }
        }
    }

    var body: some View {
        NavigationStack {
            BLEDeviceList(
                search: $search, namedOnly: $namedOnly, connectableOnly: $connectableOnly,
                sort: sort, showOutOfRange: showOutOfRange
            )
            .navigationTitle("Bluetooth")
            .navigationDestination(for: UUID.self) { id in
                BLEDeviceDetailView(id: id)
            }
            .navigationDestination(isPresented: $showHistory) {
                HistoryView(area: .bluetooth)
            }
            .toolbar {
                if !autosave {
                    ToolbarItem(placement: .topBarLeading) {
                        SaveToHistoryButton(disabled: !scanner.hasDevices) {
                            history.upsertBluetooth(Array(scanner.devices.values), source: "This iPhone")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    BLEStatusBar()
                }
                if #available(iOS 26, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                HistoryButton(area: .bluetooth, isPresented: $showHistory)
                if #available(iOS 26, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    BLEOptionsMenu(sort: $sort, showOutOfRange: $showOutOfRange, infoPage: $infoPage)
                }
            }
            .infoSheet($infoPage)
        }
        .onAppear { scanner.resumeUnlessPaused() }
        .onDisappear { scanner.leave() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                scanner.suspend()
            } else if phase == .active {
                scanner.resumeIfWanted()
            }
        }
    }

}

/// The device list. It is its own view so advertisement updates do not
/// rebuild the options menu, which was dismissing taps while a scan ran.
private struct BLEDeviceList: View {
    @Environment(BLEScanner.self) private var scanner
    @Environment(WatchList.self) private var watchList
    @Binding var search: String
    @Binding var namedOnly: Bool
    @Binding var connectableOnly: Bool
    var sort: BLEView.Sort
    var showOutOfRange: Bool
    /// The Trackers section, folded to the tags that need a look; open, it lists every tag heard.
    @State private var trackersOpen = false
    /// A device tapped in the scene.
    @State private var opened: OpenedDevice?

    /// Its own type: the rows of the list navigate by a bare `UUID`.
    private struct OpenedDevice: Hashable { var id: UUID }

    /// Everything within earshot, whatever the filters leave in the list.
    private var stage: [BLESceneLayout.Device] {
        let now = scanner.now
        return scanner.devices.values.filter { $0.isNearby(at: now) }.map { device in
            BLESceneLayout.Device(
                id: device.id, art: device.art, rssi: device.orderRSSI, hasName: device.hasOwnName,
                tracker: TrackerDetector.assess(device, now: now)?.weight
            )
        }
    }

    private var watching: [BLEDevice] {
        WatchList.present(watchList.ids, in: Array(scanner.devices.values), now: scanner.now)
    }

    /// Tags heard recently, most worrying first.
    private var trackers: [(device: BLEDevice, assessment: TrackerAssessment)] {
        let now = scanner.now
        return TrackerDetector.trackers(in: scanner.devices.values.filter { $0.isNearby(at: now) }, now: now)
    }

    private var visible: [BLEDevice] {
        let now = scanner.now
        let query = search.trimmingCharacters(in: .whitespaces)
        return scanner.devices.values.filter { device in
            (showOutOfRange || device.isNearby(at: now))
                && matches(device)
                && (query.isEmpty
                    || device.displayName.localizedStandardContains(query)
                    || device.subtitle.localizedStandardContains(query)
                    || device.id.uuidString.localizedStandardContains(query))
        }
        .sorted { a, b in
            let aNear = a.isNearby(at: now)
            let bNear = b.isNearby(at: now)
            if aNear != bNear { return aNear }
            switch sort {
            case .signal:
                if a.orderRSSI != b.orderRSSI { return a.orderRSSI > b.orderRSSI }
            case .name:
                let order = a.displayName.localizedStandardCompare(b.displayName)
                if order != .orderedSame { return order == .orderedAscending }
            case .recent:
                let aBucket = Int(a.lastSeen.timeIntervalSinceReferenceDate) / 10
                let bBucket = Int(b.lastSeen.timeIntervalSinceReferenceDate) / 10
                if aBucket != bBucket { return aBucket > bBucket }
            }
            return a.id.uuidString < b.id.uuidString
        }
    }

    var body: some View {
        SpectraList {
            if search.isEmpty, scanner.isScanning || !scanner.devices.isEmpty {
                Section {
                    BLESceneView(devices: stage, scanning: scanner.isScanning) { opened = OpenedDevice(id: $0) }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    if scanner.devices.isEmpty {
                        Text("Devices appear as their advertisements arrive.")
                            .font(.subheadline)
                            .foregroundStyle(SpectraStyle.secondaryText)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                .listSectionSpacing(6)
            }
            if !trackers.isEmpty, search.isEmpty {
                let alarming = trackers.contains { $0.assessment.level == .alert }
                let worst = trackers.map(\.assessment.weight).max() ?? .tip
                // Tags near their owners are everyday keys and bags: folded away unless asked for, the alarming ones stay.
                let shown = trackersOpen ? trackers : trackers.filter { $0.assessment.level != .info }
                Section {
                    ForEach(shown, id: \.device.id) { item in
                        NavigationLink(value: item.device.id) {
                            TrackerRow(device: item.device, assessment: item.assessment)
                        }
                    }
                } header: {
                    Button {
                        withAnimation { trackersOpen.toggle() }
                    } label: {
                        HStack {
                            Label {
                                if shown.isEmpty {
                                    Text("Trackers: \(trackers.count), all near their owners")
                                } else {
                                    Text("Trackers")
                                }
                            } icon: {
                                Image(systemName: "tag.fill")
                            }
                            .foregroundStyle(worst.color)
                            Spacer()
                            if trackersOpen || shown.count < trackers.count {
                                HStack(spacing: 4) {
                                    if trackersOpen {
                                        Text("Fold")
                                    } else {
                                        Text("All \(trackers.count)")
                                    }
                                    Image(systemName: trackersOpen ? "chevron.up" : "chevron.down")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(.tint)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } footer: {
                    Group {
                        if alarming {
                            Text("A tag away from its owner has stayed near you for a while. Move somewhere else and check whether it is still here.")
                        } else if trackersOpen {
                            Text("Tile, Samsung SmartTag, Chipolo and Find My Device tags report their position through other people's phones. One near its owner is just someone's keys.")
                        }
                    }
                    .footerText()
                }
            }
            if !watching.isEmpty {
                Section {
                    ForEach(watching) { device in
                        NavigationLink(value: device.id) {
                            BLEDeviceRow(device: device, now: scanner.now)
                        }
                    }
                } header: {
                    Label("Watching", systemImage: "star.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
            if !scanner.devices.isEmpty {
                Section {
                    FilterChipRow {
                        FilterChip(title: "With a name", systemImage: "character.cursor.ibeam", isOn: namedOnly) { namedOnly.toggle() }
                        FilterChip(title: "Connectable", systemImage: "link", isOn: connectableOnly) { connectableOnly.toggle() }
                    }
                }
                .listSectionSpacing(.compact)
            }
            if !visible.isEmpty {
                Section {
                    ForEach(visible) { device in
                        NavigationLink(value: device.id) {
                            BLEDeviceRow(device: device, now: scanner.now)
                        }
                    }
                } header: {
                    // With a filter on, the count is of what is listed.
                    if namedOnly || connectableOnly {
                        Text("\(visible.count) of \(scanner.nearbyCount) nearby")
                    } else {
                        Text("\(scanner.nearbyCount) nearby")
                    }
                } footer: {
                    Text("iOS hears Bluetooth Low Energy advertisements only and hides the hardware address. It also withholds Apple's own advertisement data from apps, so AirTags show up as unknown devices; iOS itself warns when an AirTag that is not yours travels with you.")
                        .footerText()
                }
            }
        }
        .navigationDestination(item: $opened) { BLEDeviceDetailView(id: $0.id) }
        .overlay {
            if scanner.devices.isEmpty, !scanner.isScanning {
                emptyState
            } else if visible.isEmpty, !search.isEmpty {
                ContentUnavailableView.search(text: search)
            } else if visible.isEmpty {
                ContentUnavailableView {
                    Label("Nothing in this filter", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Nothing in this filter is nearby.")
                        .footerText()
                } actions: {
                    if namedOnly || connectableOnly {
                        Button("Show all") {
                            namedOnly = false
                            connectableOnly = false
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: Text("Name, company or service"))
        .refreshable {
            scanner.start()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func matches(_ device: BLEDevice) -> Bool {
        (!namedOnly || device.hasOwnName) && (!connectableOnly || device.isConnectable == true)
    }

    @ViewBuilder private var emptyState: some View {
        switch scanner.state {
        case .unavailable(let reason):
            ContentUnavailableView {
                // Coming up is not a fault: it is only waited for.
                if reason == .starting {
                    ProgressView().controlSize(.large)
                } else {
                    Label(unavailableTitle(reason), systemImage: "wave.3.right.circle")
                }
            } description: {
                Text(unavailableText(reason))
                    .footerText()
            } actions: {
                if reason == .unauthorized, let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: url)
                        .buttonStyle(.spectraMain)
                }
            }
        case .scanning:
            // The scene says it.
            EmptyView()
        case .idle:
            ContentUnavailableView {
                Label("Bluetooth", systemImage: "wave.3.right")
            } description: {
                Text("Phones, headphones, sensors and other devices that are advertising nearby.")
                    .footerText()
            } actions: {
                Button("Scan", action: scanner.start)
                    .buttonStyle(.spectraMain)
            }
        }
    }

    private func unavailableTitle(_ reason: BLEScanner.Availability) -> LocalizedStringKey {
        switch reason {
        case .starting: "Bluetooth"
        case .poweredOff: "Bluetooth is off"
        case .unauthorized: "Bluetooth"
        case .unsupported: "No Bluetooth"
        }
    }

    private func unavailableText(_ reason: BLEScanner.Availability) -> String {
        switch reason {
        case .starting: String(localized: "Starting Bluetooth…")
        case .poweredOff: String(localized: "Bluetooth is off. Turn it on in Control Centre.")
        case .unauthorized: String(localized: "Spectra is not allowed to use Bluetooth.")
        case .unsupported: String(localized: "This device has no Bluetooth Low Energy.")
        }
    }
}

/// Sort order and scan controls; the filters are chips over the list. Reads only values that stay still during
/// a scan, so an open menu is not rebuilt on every advertisement.
private struct BLEOptionsMenu: View {
    @Environment(BLEScanner.self) private var scanner
    @Binding var sort: BLEView.Sort
    @Binding var showOutOfRange: Bool
    @Binding var infoPage: Edition.InfoPage?

    var body: some View {
        Menu {
            // Inline pickers keep a check column, so selecting a row does
            // not push its title sideways.
            Picker("Sort by", selection: $sort) {
                ForEach(BLEView.Sort.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
            Toggle("Show out of range", isOn: $showOutOfRange)
            Divider()
            Button(scanner.isScanning ? "Stop" : "Scan now", systemImage: scanner.isScanning ? "stop" : "arrow.clockwise") {
                if scanner.isScanning { scanner.stop() } else { scanner.start() }
            }
            .disabled(scannerUnavailable)
            if scanner.hasDevices {
                Button("Clear list", systemImage: "trash", role: .destructive) {
                    scanner.clear()
                }
            }
            Edition.InfoButtons(page: $infoPage)
        } label: {
            Label("Options", systemImage: "line.3.horizontal.decrease")
        }
    }

    private var scannerUnavailable: Bool {
        if case .unavailable = scanner.state { return true }
        return false
    }
}

/// Scan state in the Bluetooth navigation bar, the same glass capsule as the
/// sensor status on Networks. Tapping starts or stops the scan.
struct BLEStatusBar: View {
    @Environment(BLEScanner.self) private var scanner
    @State private var taps = 0

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "wave.3.right")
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
        .disabled(unavailable)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel("\(title), \(detail)")
    }

    private func toggle() {
        taps += 1
        if scanner.isScanning {
            scanner.stop()
        } else if !unavailable {
            scanner.start()
        }
    }

    private var unavailable: Bool {
        if case .unavailable = scanner.state { return true }
        return false
    }

    private var title: String {
        switch scanner.state {
        case .scanning: String(localized: "Scanning…")
        case .idle: String(localized: "Paused")
        case .unavailable(let reason):
            switch reason {
            case .starting: String(localized: "Starting Bluetooth…")
            case .poweredOff: String(localized: "Bluetooth is off")
            case .unauthorized, .unsupported: String(localized: "Bluetooth")
            }
        }
    }

    private var detail: String {
        if case .unavailable(let reason) = scanner.state, reason != .starting {
            switch reason {
            case .poweredOff: return String(localized: "Turn it on")
            case .unauthorized: return String(localized: "Permission is off")
            case .unsupported: return String(localized: "No radio")
            case .starting: break
            }
        }
        let nearby = scanner.nearbyCount
        let total = scanner.devices.count
        if nearby == total {
            return String(localized: "\(nearby) nearby")
        }
        return String(localized: "\(nearby) nearby · \(total) seen")
    }
}

struct BLEDeviceRow: View {
    var device: BLEDevice
    var now: Date
    @Environment(WatchList.self) private var watchList
    @Environment(\.dynamicTypeSize) private var textSize

    /// At the accessibility sizes the level and the badges go under the name, which then wraps between words.
    private var large: Bool { textSize.isAccessibilitySize }
    private var nearby: Bool { device.isNearby(at: now) }
    private var isWatched: Bool { watchList.isWatched(device.id.uuidString) }

    @ViewBuilder private var badges: some View {
        if device.isConnectable == true {
            Image(systemName: "link")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(SpectraStyle.secondaryText)
                .accessibilityLabel("Connectable")
                .fixedSize()
        }
        if !device.services.isEmpty {
            Image(systemName: "list.bullet.rectangle.portrait")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(SpectraStyle.secondaryText)
                .accessibilityLabel("Services listed")
                .fixedSize()
        }
        if device.isSpectraSensor {
            capsuleBadge("Sensor")
        }
        if isWatched {
            Image(systemName: "star.fill")
                .font(.caption2)
                .foregroundStyle(SpectraStyle.accentText)
                .fixedSize()
        }
    }

    @ViewBuilder private var signal: some View {
        SignalLevel(rssi: device.rssi, font: .callout.monospacedDigit().weight(.semibold))
            .foregroundStyle(nearby ? .primary : .tertiary)
        if nearby {
            Sparkline(values: device.samples.suffix(24).map(\.rssi), color: SpectraStyle.secondaryText)
                .frame(width: 40, height: 14)
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            BLEDeviceIcon(device: device)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(device.displayName)
                        .font(.body.weight(.medium))
                        .lineLimit(large ? nil : 1)
                        .layoutPriority(1)
                    if !large { badges }
                }
                Group {
                    if nearby {
                        Text(device.subtitle)
                    } else {
                        Text("Out of range · \(device.lastSeen, style: .relative)")
                    }
                }
                .font(.caption)
                .foregroundStyle(SpectraStyle.secondaryText)
                .monospacedDigit()
                .lineLimit(large ? nil : 2)
                if large {
                    HStack(spacing: 10) {
                        signal
                        badges
                    }
                }
            }

            Spacer(minLength: 8)

            if !large {
                VStack(alignment: .trailing, spacing: 4) { signal }
            }
        }
        .opacity(nearby ? 1 : 0.6)
        .contextMenu {
            Button("Copy name", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = device.displayName
            }
            Button("Copy identifier", systemImage: "number") {
                UIPasteboard.general.string = device.id.uuidString
            }
            Button(isWatched ? "Stop watching" : "Watch device", systemImage: isWatched ? "star.slash" : "star") {
                watchList.toggle(device.id.uuidString)
            }
        }
    }

}

/// A tag in the Trackers section: what it is, whether it has an owner nearby,
/// and how long it has been within earshot.
struct TrackerRow: View {
    var device: BLEDevice
    var assessment: TrackerAssessment
    @Environment(\.dynamicTypeSize) private var textSize

    private var large: Bool { textSize.isAccessibilitySize }

    var body: some View {
        HStack(spacing: 14) {
            DeviceArtView(art: .tag)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(device.displayName == assessment.kind.label ? device.displayName : "\(assessment.kind.label)")
                        .font(.body.weight(.medium))
                        .lineLimit(large ? nil : 1)
                    if device.displayName != assessment.kind.label, device.hasOwnName {
                        Text(device.displayName)
                            .font(.caption)
                            .foregroundStyle(SpectraStyle.secondaryText)
                            .lineLimit(1)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if assessment.weight >= .soon { FindingMark(assessment.weight) }
                    Text(detail)
                        .lineLimit(large ? nil : 2)
                }
                .font(.caption)
                .foregroundStyle(assessment.weight.color)
                if large { level }
            }
            Spacer(minLength: 8)
            if !large { level }
        }
    }

    private var level: some View {
        SignalLevel(rssi: device.rssi, font: .callout.monospacedDigit().weight(.semibold))
    }

    private var detail: String {
        var parts: [String] = []
        if let owner = assessment.ownerLabel { parts.append(owner) }
        let minutes = Int(assessment.presentFor / 60)
        if minutes >= 1 {
            parts.append(String(localized: "near you for \(minutes) min"))
        } else {
            parts.append(String(localized: "just appeared"))
        }
        if let battery = assessment.batteryLabel { parts.append(battery) }
        return parts.joined(separator: " · ")
    }
}

/// A drawing for a device whose kind is known, its symbol for any other.
private struct BLEDeviceIcon: View {
    var device: BLEDevice

    var body: some View {
        let art = device.art
        if art == .unknown {
            Image(systemName: device.systemImage)
                .font(.title3)
                .foregroundStyle(SpectraStyle.secondaryText)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        } else {
            DeviceArtView(art: art)
        }
    }
}

private func capsuleBadge(_ text: LocalizedStringKey) -> some View {
    Text(text)
        .font(.caption2.weight(.medium))
        .foregroundStyle(SpectraStyle.accentText)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(SpectraStyle.accentText.opacity(0.16), in: .capsule)
        .lineLimit(1)
        .fixedSize()
        .layoutPriority(-1)
}
