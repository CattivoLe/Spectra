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

                    Edition.SensorModules()

                default:
                    EmptyView()
                }

                if !link.isConnected {
                    SensorBoardsSection()
                    Section {
                        ShareLink(item: SensorFirmware.flasher) {
                            Label("Send the flasher page to a computer", systemImage: "square.and.arrow.up")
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

                if link.hasSensor {
                    Section {
                        Button(role: .destructive) {
                            confirmRemove = true
                        } label: {
                            // The form's tint would leave the symbol blue beside the red title.
                            Label("Remove sensor", systemImage: "trash").foregroundStyle(.red)
                        }
                    } footer: {
                        Group {
                            if !Edition.showsWiFiWithoutSensor {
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
                    link.removeSensor()
                    dismiss()
                }
            }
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
            .sensoryFeedback(.selection, trigger: pendingFirmware?.id)
            .sensoryFeedback(.impact(weight: .medium), trigger: installTaps)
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
            Label("Not connected", systemImage: "antenna.radiowaves.left.and.right.slash")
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
