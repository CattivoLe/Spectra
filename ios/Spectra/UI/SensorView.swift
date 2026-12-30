import SwiftUI
import UniformTypeIdentifiers

struct SensorView: View {
    @Environment(SensorLink.self) private var link
    @Environment(NetworkStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pickingFirmware = false
    @State private var pendingFirmware: PendingFirmware?
    @State private var installTaps = 0
    @State private var showLicenses = false
    @State private var firmwareCheck = FirmwareCheck.idle
    @State private var confirmRemove = false
    @State private var renaming: RememberedSensor?
    @State private var newName = ""
    /// The sensor that is being set as a trap.
    @State private var trapSetup: String?

    /// Asking veilixlab.com for a newer firmware.
    private enum FirmwareCheck: Equatable {
        case idle, checking, upToDate
        case failed(String)
    }

    struct PendingFirmware: Identifiable {
        let id = UUID()
        var name: String
        var data: Data
        var version: String?
    }

    var body: some View {
        @Bindable var link = link

        NavigationStack {
            SpectraForm {
                Section {
                    status
                }

                if let refusal = link.refusal, link.state == .idle {
                    SensorRefusalSection(name: link.roster[refusal.id.uuidString].map { link.roster.name(of: $0.id) } ?? refusal.name, reason: refusal.reason,
                                         retry: { link.connect(to: refusal.id) }, pairAnew: { link.pairAnew(refusal.id) })
                }

                if let adding = link.adding { SensorAddingSection(until: adding.until) { link.stopAdding() } }

                if link.isConnected, link.info?.isTrap == true {
                    Section {
                        Label("This sensor is set as a trap: it guards a network and does not scan.", systemImage: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                        Button("Back to scanning", systemImage: "dot.radiowaves.left.and.right") { backToScanning() }
                    }
                }

                if link.hasSensor, link.state != .searching, link.state != .demo || showsList { sensors }

                if let update = link.firmwareUpdate {
                    Section {
                        firmwareStatus(update)
                    }
                }

                switch link.state {
                case .searching:
                    Section {
                        if link.discovered.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Looking for sensors nearby…")
                                    .foregroundStyle(SpectraStyle.secondaryText)
                            }
                        }
                        ForEach(link.discovered) { sensor in
                            Button {
                                link.connect(to: sensor.id)
                            } label: {
                                HStack {
                                    Image(systemName: "cpu")
                                    Text(sensor.name)
                                    Spacer()
                                    SignalGlyph(rssi: sensor.rssi + 20)
                                }
                            }
                        }
                    } header: {
                        Text("Nearby sensors")
                    }

                case .connected, .demo:
                    Section("Scanning") {
                        Picker("Automatic scan", selection: $link.liveInterval) {
                            ForEach(SensorLink.liveIntervals, id: \.self) { seconds in
                                Text(SensorLink.intervalLabel(seconds)).tag(seconds)
                            }
                        }
                        if let duration = store.lastScanDuration {
                            InfoRow("Last sweep", value: duration.formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))
                        }
                        InfoRow("Scans this session", value: "\(store.scanCount)")
                    }

                    // Older firmware does not say what the board has: every mode is offered, as before.
                    let outputs = link.info?.outputs ?? 0b11
                    if outputs != 0 {
                        Section {
                            switch outputs {
                            case 0b10:
                                // The ESP32-C5 board: an RGB LED and no speaker.
                                Toggle("Blink the LED on findings", isOn: alertBit(SensorLink.AlertMode.lightOnly.rawValue))
                            case 0b01:
                                Toggle("Beep on findings", isOn: alertBit(SensorLink.AlertMode.soundOnly.rawValue))
                            default:
                                Picker("Alerts on sensor", selection: $link.alertMode) {
                                    ForEach(SensorLink.AlertMode.allCases) { mode in
                                        Text(mode.label).tag(mode)
                                    }
                                }
                            }
                        } footer: {
                            Group {
                                if outputs & 0b10 != 0 {
                                    Text("The LED blinks red for a threat, yellow for a warning, orange for a tracker that keeps showing up, green for an open network, blue for a watched Bluetooth device and purple for a watched network.")
                                }
                            }
                            .footerText()
                        }
                    }

                    if let info = link.info {
                        Section {
                            InfoRow("Firmware") {
                                HStack(spacing: 6) {
                                    Text(info.fw)
                                    if firmwareUpToDate {
                                        Image(systemName: "checkmark.seal.fill")
                                            .foregroundStyle(SpectraStyle.accentText)
                                            .accessibilityLabel("Up to date")
                                    }
                                }
                            }
                            InfoRow("Reported interval", value: SensorLink.intervalLabel(info.interval))
                            InfoRow("Updates", value: info.ota ? String(localized: "From the app") : String(localized: "Not from the app"))
                            if let level = link.batteryLevel {
                                InfoRow("Battery", value: batteryText(level, charging: link.isCharging == true))
                            }
                            InfoRow("Chip", value: info.chip)
                            InfoRow("Bands", value: info.bands.compactMap(Double.init).map(Units.gigahertz).formatted(.list(type: .and)))
                            if info.proto != SensorProtocol.version {
                                Label("This firmware speaks protocol \(info.proto); the app expects \(SensorProtocol.version). Update the one that is older.", systemImage: "exclamationmark.triangle.fill")
                                    .symbolRenderingMode(.multicolor)
                            }
                            if case .connected = link.state, info.proto < SensorHandshake.version {
                                Label("Any phone nearby can connect to a sensor with this firmware. Newer firmware obeys only yours.", systemImage: "lock.open.fill")
                            }
                            if case .connected = link.state, info.ota, link.firmwareUpdate?.isRunning != true {
                                firmwareButtons(info)
                            }
                        } header: {
                            Text("Device")
                        } footer: {
                            Group {
                                firmwareNote(info)
                            }
                            .footerText()
                        }
                    }

                    if let phones = link.phones, link.firmwareUpdate?.isRunning != true {
                        SensorPhonesSection(phones: phones, addPhone: link.addPhone, forgetOthers: link.forgetOtherPhones, erase: link.eraseSensor)
                    }

                    Edition.TrapOffer { trapSetup = $0 }

                    Edition.SensorModules()

                default:
                    EmptyView()
                }

                if !link.isConnected {
                    SensorBoardsSection()
                    Section {
                        Link(destination: SensorFirmware.flasher) {
                            Label("Open the flasher page", systemImage: "safari")
                        }
                    } header: {
                        Text("First time")
                    } footer: {
                        Text("Connect the board to a computer over USB and open \(Self.flasherAddress) in Chrome or Edge: the page puts the firmware on it. Then come back and press Find sensor.")
                            .footerText()
                    }
                }

                Section("About the sensor") {
                    Text("iPhone apps cannot list nearby Wi-Fi networks, so Spectra uses a sensor board as its radio. It also hears what no phone does: the devices connected to a network, the networks that devices look for, hidden names, and attempts to force devices off Wi‑Fi.")
                        .font(.subheadline)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }

                if link.hasSensor, !showsList || link.sensorID != nil {
                    Section {
                        if let id = link.sensorID?.uuidString, let sensor = link.roster[id] {
                            Button("Rename sensor…", systemImage: "pencil") { rename(sensor) }
                        }
                        Button(role: .destructive) {
                            confirmRemove = true
                        } label: {
                            // The form's tint would leave the symbol blue beside the red title.
                            Label("Remove sensor", systemImage: "trash").foregroundStyle(.red)
                        }
                    } footer: {
                        Group {
                            if !Edition.showsWiFiWithoutSensor, !showsList {
                                Text("The Wi‑Fi tab goes away. Saved scans stay in History and come back with a sensor.")
                            }
                        }
                        .footerText()
                    }
                }
            }
            .navigationTitle("Sensor")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("Licenses…", systemImage: "doc.text") { showLicenses = true }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(isPresented: $showLicenses) {
                LicensesView()
            }
            .confirmationDialog("Remove this sensor?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove sensor", role: .destructive) {
                    let isLast = !showsList
                    link.removeSensor()
                    if isLast { dismiss() }
                }
            }
            .alert("Sensor name", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { sensor in
                TextField(sensor.board, text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    link.roster.rename(sensor.id, newName)
                    link.nameChanged()
                }
            } message: { _ in
                Text("Boards of a kind have the same name. Give this one its own, such as the place where it lies.")
            }
            .onDisappear { if link.isLookingForMore { link.stopSearching() } }
            .onChange(of: link.info?.fw) { firmwareCheck = .idle }
            .sensoryFeedback(trigger: link.firmwareUpdate?.stage) { _, stage in
                switch stage {
                case .succeeded: .success
                case .failed: .error
                default: nil
                }
            }
            .fileImporter(
                isPresented: $pickingFirmware,
                allowedContentTypes: firmwareFileTypes,
                allowsMultipleSelection: false
            ) { result in
                loadFirmware(result)
            }
            .sheet(item: $pendingFirmware) { pending in
                FirmwareInstallSheet(pending: pending, current: link.info?.fw) {
                    installTaps += 1
                    link.installFirmware(pending.data)
                    pendingFirmware = nil
                } cancel: {
                    pendingFirmware = nil
                }
                .presentationDetents([.height(400)])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: Binding(get: { trapSetup != nil }, set: { if !$0 { trapSetup = nil } })) {
                if let trapSetup { Edition.TrapSetupSheet(id: trapSetup) }
            }
            .sensoryFeedback(.selection, trigger: pendingFirmware?.id)
            .sensoryFeedback(.impact(weight: .medium), trigger: installTaps)
        }
    }

    // MARK: Several sensors

    /// A single scanner is what the rest of the screen is about.
    private var showsList: Bool { link.roster.sensors.count > 1 || !link.roster.traps.isEmpty }

    @ViewBuilder private var sensors: some View {
        Section {
            if showsList {
                ForEach(link.roster.sensors) { sensor in
                    Group {
                        if sensor.isTrap == true { Edition.TrapRow(id: sensor.id) } else { scannerRow(sensor) }
                    }
                    .contextMenu {
                        Button("Rename sensor…", systemImage: "pencil") { rename(sensor) }
                    }
                    .swipeActions {
                        // A trap has more to it than its place on the list: it is removed on its own page.
                        if sensor.isTrap != true, sensor.id != link.sensorID?.uuidString {
                            Button("Remove", role: .destructive) { link.forget(sensor.id) }
                        }
                        Button("Rename") { rename(sensor) }
                    }
                }
            }
            if link.isLookingForMore {
                let found = link.discovered.filter { link.roster[$0.id.uuidString] == nil }
                ForEach(found) { sensor in
                    Button {
                        link.connect(to: sensor.id)
                    } label: {
                        HStack {
                            Label(sensor.name, systemImage: "plus.circle")
                            Spacer()
                            SignalGlyph(rssi: sensor.rssi + 20)
                        }
                    }
                }
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for sensors nearby…").foregroundStyle(.secondary)
                    Spacer()
                    Button("Stop", role: .cancel) { link.stopSearching() }
                        .buttonStyle(.borderless)
                }
            } else {
                Button("Add another sensor", systemImage: "plus") { link.lookForMore() }
                    .disabled(link.firmwareUpdate?.isRunning == true || link.state == .demo)
            }
        } header: {
            if showsList { Text("My sensors") }
        } footer: {
            if link.roster.scanners.count > 1 {
                Text("One sensor scans at a time. Tap another one to scan with it.")
            }
        }
    }

    private func scannerRow(_ sensor: RememberedSensor) -> some View {
        let isCurrent = sensor.id == link.sensorID?.uuidString
        return Button {
            if !isCurrent, let id = UUID(uuidString: sensor.id) { link.connect(to: id) }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.roster.name(of: sensor.id)).foregroundStyle(.primary)
                    Text(isCurrent && link.isConnected ? "Scans" : isCurrent ? "Connecting…" : "Not connected")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isCurrent {
                    Image(systemName: "checkmark").foregroundStyle(SpectraStyle.accentText)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(link.firmwareUpdate?.isRunning == true)
    }

    private func rename(_ sensor: RememberedSensor) {
        newName = sensor.title ?? ""
        renaming = sensor
    }

    /// The sensor changes its role a moment after it is told to.
    private func backToScanning() {
        link.write(SensorProtocol.backToScanning)
        Task {
            try? await Task.sleep(for: .seconds(2))
            link.readInfo()
        }
    }

    /// One alert output on or off, keeping the other: a board without a speaker should not wipe the sound
    /// setting the Cardputer will use.
    private func alertBit(_ bit: Int) -> Binding<Bool> {
        Binding(
            get: { link.alertMode.rawValue & bit != 0 },
            set: { on in
                let raw = on ? link.alertMode.rawValue | bit : link.alertMode.rawValue & ~bit
                link.alertMode = SensorLink.AlertMode(rawValue: raw) ?? link.alertMode
            }
        )
    }

    /// Shown in the texts; the link itself is `SensorFirmware.flasher`.
    private static let flasherAddress = "veilixlab.com/flash"

    /// The connected sensor runs the firmware this build of the app carries, or the newest one on the site.
    private var firmwareUpToDate: Bool {
        guard case .connected = link.state, let info = link.info, info.ota, link.firmwareUpdate?.isRunning != true else { return false }
        return firmwareCheck == .upToDate || info.board.flatMap { SensorFirmware.bundled[$0] }?.version == info.fw
    }

    @ViewBuilder private func firmwareButtons(_ info: SensorInfo) -> some View {
        // The app may carry an image per board: only the one for this very board is offered.
        if let board = info.board, let bundled = SensorFirmware.offered(for: board, installed: info.fw) {
            if bundled.version == info.fw {
                Button("Reinstall \(bundled.version)", systemImage: "arrow.clockwise") { offer(bundled, for: board) }
            } else {
                Button("Install firmware \(bundled.version)", systemImage: "arrow.down.circle") { offer(bundled, for: board) }
            }
        } else {
            if let board = info.board {
                Button {
                    checkFirmware(board, installed: info.fw)
                } label: {
                    HStack {
                        Label("Check for new firmware", systemImage: "arrow.down.circle")
                        if firmwareCheck == .checking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(firmwareCheck == .checking)
            }
            Button("Choose a firmware file…", systemImage: "folder") { pickingFirmware = true }
        }
    }

    @ViewBuilder private func firmwareNote(_ info: SensorInfo) -> some View {
        if case .connected = link.state {
            if !info.ota {
                Text("This firmware cannot take updates from the app. Flash the sensor once over USB from \(Self.flasherAddress); after that, updates install from here.")
            } else if info.board == nil {
                Text("The sensor does not say which board it is, so no firmware is offered: a wrong one would not start. Pick its own firmware.bin from Files, or flash it over USB from \(Self.flasherAddress).")
            } else if case .failed(let message) = firmwareCheck {
                Text(message)
            } else if firmwareCheck == .upToDate {
                Text("The sensor runs the newest firmware.")
            } else if let bundled = info.board.flatMap({ SensorFirmware.bundled[$0] }), bundled.isOlder(than: info.fw) {
                Text("The sensor's firmware is newer than the one inside the app (\(bundled.version)), so that one is not offered.")
            }
        }
    }

    /// Asks for the newest firmware of this board and, when it is newer, offers to install it.
    private func checkFirmware(_ board: SensorFirmware.Board, installed: String) {
        firmwareCheck = .checking
        Task {
            do {
                let latest = try await SensorFirmware.latest(for: board)
                if latest.isNewer(than: installed) {
                    firmwareCheck = .idle
                    offer(latest, for: board)
                } else {
                    firmwareCheck = .upToDate
                }
            } catch {
                firmwareCheck = .failed((error as? SensorFirmware.Failure ?? .unreachable).message)
            }
        }
    }

    private func offer(_ firmware: SensorFirmware, for board: SensorFirmware.Board) {
        pendingFirmware = PendingFirmware(name: board.bundledFile, data: firmware.image, version: firmware.version)
    }

    private var firmwareFileTypes: [UTType] {
        if let bin = UTType(filenameExtension: "bin") {
            return [.data, bin]
        }
        return [.data]
    }

    private func loadFirmware(_ result: Result<[URL], Error>) {
        switch result {
        case .failure:
            link.failFirmwareUpdate(String(localized: "Could not read the firmware file."))
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                link.failFirmwareUpdate(String(localized: "Could not read the firmware file."))
                return
            }
            pendingFirmware = PendingFirmware(name: url.lastPathComponent, data: data, version: FirmwareUpdate.taggedVersion(data))
        }
    }

    @ViewBuilder private func firmwareStatus(_ update: FirmwareUpdateProgress) -> some View {
        switch update.stage {
        case .preparing:
            LabeledContent("Preparing the sensor…") { ProgressView() }
        case .uploading(let sent, let total):
            let fraction = total > 0 ? Double(sent) / Double(total) : 0
            ProgressView(value: fraction) {
                Text("Update firmware")
            } currentValueLabel: {
                Text(byteProgress(sent, total))
            }
        case .finishing:
            LabeledContent("Checking the image…") { ProgressView() }
        case .rebooting:
            LabeledContent("Waiting for the sensor to reboot…") { ProgressView() }
        case .succeeded(let version):
            Label("Firmware installed", systemImage: "checkmark.circle.fill")
                .foregroundStyle(SpectraStyle.accentText)
            if !version.isEmpty {
                InfoRow("Firmware", value: version)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
        }
        if update.isRunning, update.stage != .rebooting {
            Button("Cancel update", role: .cancel) {
                link.cancelFirmwareUpdate()
            }
        } else if !update.isRunning {
            Button("Dismiss") {
                link.dismissFirmwareUpdate()
            }
        }
    }

    private func batteryText(_ level: Int, charging: Bool) -> String {
        if charging {
            String(format: String(localized: "%lld%%, charging"), level)
        } else {
            "\(level)%"
        }
    }

    private func byteProgress(_ sent: Int, _ total: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return String(
            format: String(localized: "%@ of %@"),
            formatter.string(fromByteCount: Int64(sent)),
            formatter.string(fromByteCount: Int64(total))
        )
    }

    @ViewBuilder private var status: some View {
        switch link.state {
        // Coming up is not a fault: no warning sign for the second it takes.
        case .bluetoothUnavailable(.starting):
            HStack(spacing: 12) {
                Label("Starting Bluetooth…", systemImage: "antenna.radiowaves.left.and.right")
                Spacer()
                ProgressView()
            }

        case .bluetoothUnavailable(let reason):
            Label(unavailableText(reason), systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
            if reason == .unauthorized, let url = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: url) { Text("Open Settings").frame(maxWidth: .infinity) }
                    .buttonStyle(.spectraMain)
            }

        case .idle:
            Label(link.roster.scanners.isEmpty && showsList ? "No sensor scans now" : "Not connected", systemImage: "antenna.radiowaves.left.and.right.slash")
            Button { link.startSearching() } label: {
                Label("Find sensor", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
            }
            .buttonStyle(.spectraMain)

        case .searching:
            Label("Searching…", systemImage: "dot.radiowaves.left.and.right")
                .symbolEffect(.variableColor.iterative)
            Button("Stop", role: .cancel) {
                link.stopSearching()
            }

        case .connecting(let name):
            HStack(spacing: 12) {
                Label(name, systemImage: "antenna.radiowaves.left.and.right")
                Spacer()
                ProgressView()
                Button("Cancel", systemImage: "xmark.circle.fill", role: .cancel) {
                    link.disconnect()
                }
                .labelStyle(.iconOnly)
                .font(.title2)
                .foregroundStyle(SpectraStyle.secondaryText)
                .buttonStyle(.borderless)
            }
            if link.isPairing {
                Text("Agree when the phone asks to pair. If the sensor has a screen, type in the code it shows.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

        case .connected(let name):
            HStack(spacing: 12) {
                Label(name, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(SpectraStyle.accentText)
                Spacer()
                Button("Disconnect", systemImage: "xmark.circle.fill", role: .destructive) {
                    link.disconnect()
                }
                .labelStyle(.iconOnly)
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(SpectraStyle.alertText)
                .buttonStyle(.borderless)
            }

        case .demo:
            Label("Demo sensor", systemImage: "wand.and.stars")
        }
    }

    private func unavailableText(_ reason: SensorLink.Unavailability) -> LocalizedStringKey {
        switch reason {
        case .starting: "Starting Bluetooth…"
        case .poweredOff: "Bluetooth is off. Turn it on in Control Centre."
        case .unauthorized: "Spectra is not allowed to use Bluetooth."
        case .unsupported: "This device has no Bluetooth Low Energy."
        }
    }
}

/// Asks before sending an image: which version replaces which, how big it
/// is, and that the sensor has to stay on and near.
private struct FirmwareInstallSheet: View {
    var pending: SensorView.PendingFirmware
    var current: String?
    var install: () -> Void
    var cancel: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 52))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
                .padding(.top, 8)

            VStack(spacing: 6) {
                Text("Install this firmware?")
                    .font(.title3.weight(.semibold))
                versions
                Text(details)
                    .font(.subheadline)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .monospacedDigit()
            }
            .multilineTextAlignment(.center)

            Label("The sensor reboots when the transfer finishes. Keep it powered and nearby.", systemImage: "bolt.horizontal.circle")
                .font(.footnote)
                .foregroundStyle(SpectraStyle.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))

            VStack(spacing: 10) {
                Button(action: install) {
                    Text("Install firmware")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.spectraMain)
                .buttonBorderShape(.capsule)

                Button("Cancel", role: .cancel, action: cancel)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var versions: some View {
        if let new = pending.version {
            HStack(spacing: 8) {
                if let current, current != new {
                    Text(current).foregroundStyle(SpectraStyle.secondaryText)
                    Image(systemName: "arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(new).foregroundStyle(Color.accentColor)
            }
            .font(.system(.title2, design: .rounded, weight: .bold).monospacedDigit())
        }
    }

    private var details: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(pending.data.count), countStyle: .file)
        return "\(pending.name) · \(size)"
    }
}
