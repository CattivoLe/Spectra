import Charts
import SwiftUI

struct NetworkDetailView: View {
    private var lookup: BSSID?
    private var snapshot: TrackedNetwork?

    init(id: BSSID) {
        lookup = id
    }

    /// A saved network, shown with the same card as a live one.
    init(network: TrackedNetwork) {
        snapshot = network
    }

    @Environment(NetworkStore.self) private var store
    @Environment(SensorLink.self) private var link
    @Environment(CurrentWiFi.self) private var wifi
    @Environment(CheckupStore.self) private var checkups
    @Environment(WatchList.self) private var watchList
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var decoding: PcapView.Capture?
    @State private var copied = false

    var body: some View {
        if let network = snapshot ?? lookup.flatMap({ store.networks[$0] }) {
            content(network)
        } else {
            ContentUnavailableView("Network cleared", systemImage: "wifi.slash")
        }
    }

    private func content(_ network: TrackedNetwork) -> some View {
        let reading = network.latest
        let quality = SignalQuality(rssi: reading.rssi)
        let verdict = NetworkVerdict(reading, isOwn: checkups.isOwn(ssid: network.revealedSSID ?? reading.ssid))

        return SpectraList {
            Section {
                header(network, verdict)
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if let ssid = network.revealedSSID ?? reading.ssid {
                Edition.NetworkConnection(ssid: ssid, hidden: reading.ssid == nil, method: reading.auth.joinMethod)
            }

            let notes = notes(for: network)
            if !notes.isEmpty {
                Section("Notes") {
                    ForEach(notes, id: \.text) { note in
                        Label {
                            Text(note.text)
                                .accessibilityLabel(Text(verbatim: "\(note.weight.label): \(note.text)"))
                        } icon: {
                            FindingMark(note.weight.sign)
                        }
                        .font(.subheadline)
                    }
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(reading.rssi)")
                            .font(.system(size: 52, weight: .semibold, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                        Text("dBm").font(.title3).foregroundStyle(SpectraStyle.secondaryText)
                        Spacer()
                        Text(network.isInRange ? quality.label : "Out of range")
                            .font(.headline)
                            .foregroundStyle(network.isInRange ? quality.color : SpectraStyle.secondaryText)
                    }
                    Text("avg \(network.averageRSSI) · min \(network.weakestRSSI) · max \(network.strongestRSSI) dBm")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(SpectraStyle.secondaryText)
                    SignalHistoryChart(samples: network.samples, color: quality.color)
                        .frame(height: 140)
                }
                .padding(.vertical, 6)
                .animation(.default, value: reading.rssi)
            } header: {
                Text("Signal")
            } footer: {
                SignalFootnote()
            }

            Section("Identity") {
                if network.revealedSSID != nil {
                    InfoRow("Broadcast name", value: String(localized: "Hidden"))
                }
                if let ssid = network.revealedSSID ?? reading.ssid, let password = link.knownPassword(for: ssid) {
                    InfoRow("Password") {
                        Text(password)
                            .monospaced()
                            .textSelection(.enabled)
                    }
                }
                InfoRow("BSSID") {
                    Text(reading.bssid.description)
                        .monospaced()
                        .textSelection(.enabled)
                }
                InfoRow(
                    "Address type",
                    value: reading.bssid.isLocallyAdministered
                        ? String(localized: "Randomised")
                        : String(localized: "Maker-assigned (OUI \(reading.bssid.oui))")
                )
                if !reading.bssid.isLocallyAdministered, let maker = OUIDatabase.lookup(bytes: reading.bssid.bytes) {
                    InfoRow("Maker", value: maker)
                }
                if let country = reading.countryCode {
                    InfoRow("Country", value: Locale.current.localizedString(forRegionCode: country) ?? country)
                }
                if let vendor = network.vendorInfo, !vendor.deviceName.isEmpty {
                    InfoRow("Device name", value: vendor.deviceName)
                }
                if let vendor = network.vendorInfo, !vendor.manufacturer.isEmpty {
                    InfoRow("Manufacturer", value: vendor.manufacturer)
                }
            }

            Section("Radio") {
                InfoRow("Channel", value: "\(reading.channel)")
                InfoRow("Frequency", value: Units.megahertz(reading.frequencyMHz))
                InfoRow("Band", value: Units.gigahertz(reading.band.gigahertz))
                InfoRow("Width", value: widthDescription(reading))
                InfoRow("Standards", value: reading.capabilities.standards)
                InfoRow("Generation", value: reading.capabilities.generation)
                if reading.capabilities.contains(.ftmResponder) {
                    InfoRow("Fine Timing Measurement", value: String(localized: "Supported"))
                }
                if reading.capabilities.contains(.longRange) {
                    InfoRow("Long range", value: String(localized: "802.11 LR"))
                }
            }

            if snapshot == nil, link.isConnected {
                captureSection(network)
            }

            Section("Security") {
                InfoRow("Authentication", value: reading.auth.name)
                InfoRow("Pairwise cipher", value: reading.pairwiseCipher.name)
                InfoRow("Group cipher", value: reading.groupCipher.name)
                InfoRow("Protected management frames", value: FrameProtection(auth: reading.auth).title)
                InfoRow("WPS", value: reading.capabilities.contains(.wps) ? String(localized: "On") : String(localized: "Off"))
            }

            // Clients (stations associated with this AP).
            if !network.clients.isEmpty {
                Section {
                    ForEach(network.clients) { client in
                        NavigationLink {
                            ClientDetailView(client: client)
                        } label: {
                            ClientRow(client: client)
                        }
                    }
                } header: {
                    Text("\(network.clients.count) clients")
                } footer: {
                    Text("Devices connected to this network. The sensor finds them by listening to the air.")
                        .footerText()
                }
            }

            if let traffic = network.traffic {
                Section {
                    InfoRow("Volume", value: traffic.formattedBytes)
                    InfoRow("Packets", value: "\(traffic.packets)")
                    InfoRow("Est. bitrate", value: traffic.estimatedBitrate)
                } header: {
                    Text("Traffic")
                } footer: {
                    Text("How much data the sensor heard while it listened. A high rate may mean that a camera or a microphone is streaming.")
                        .footerText()
                }
            }

            Section("Observed") {
                InfoRow("First seen") { Text(network.firstSeen.formatted(date: .abbreviated, time: .shortened)) }
                InfoRow("Last seen") { Text(network.lastSeen, style: .relative) }
                InfoRow("Readings", value: "\(network.samples.count)")
                if network.missedScans > 0 {
                    InfoRow("Missed scans", value: "\(network.missedScans)")
                }
            }
        }
        // The name is under the stage.
        .navigationTitle(reading.bssid.description)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $decoding) { capture in
            PcapView(capture: capture)
        }
        // Only a network still in the live list: a saved one is not in what the summary reads.
        .summaryButton(isShown: lookup != nil, subject: { .wifi(bssid: network.latest.bssid.description) })
        .onDisappear { link.stopRawCapture() }
        .task { await wifi.refresh() }
    }

    // MARK: Header

    /// The picture, what the network is, what to think of it and what to do: enough without scrolling.
    private func header(_ network: TrackedNetwork, _ verdict: NetworkVerdict) -> some View {
        let reading = network.latest
        let vendor = network.vendorInfo
        let maker = [vendor?.deviceName, vendor?.manufacturer, OUIDatabase.lookup(bytes: reading.bssid.bytes)].compactMap(\.self).first { !$0.isEmpty }
        let about = [maker, reading.capabilities.generation].compactMap(\.self).filter { $0 != "—" }.joined(separator: " · ")
        var marks: [(Text, CheckupWeight?)] = [
            (Text(verbatim: Units.gigahertz(reading.band.gigahertz)), nil),
            (Text(verbatim: reading.auth.name), verdict.kind == .settings ? nil : verdict.weight),
        ]
        if network.revealedSSID != nil { marks.append((Text("Hidden name"), nil)) }
        return VStack(spacing: 0) {
            DeviceStage(art: .router, weight: verdict.weight, scanning: false)
            Text(network.revealedSSID ?? reading.displayName)
                .font(.title.weight(.bold))
                .italic(reading.ssid == nil && network.revealedSSID == nil)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                // Over the last of the reflection, which has all but faded by then.
                .padding(.top, -10)
            if !about.isEmpty {
                Text(about)
                    .font(.subheadline)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            StageMarks(words: marks)
            VStack(spacing: 4) {
                Text("\(Text(Image(systemName: verdict.sign.symbol)).foregroundStyle(verdict.sign.color)) \(verdict.title)")
                    .font(.headline)
                if let advice = verdict.advice {
                    Text(advice)
                        .font(.subheadline)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.top, 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [verdict.weight?.label, verdict.title, verdict.advice].compactMap(\.self).joined(separator: ". ")))
            actions(network)
                .padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
    }

    private func actions(_ network: TrackedNetwork) -> some View {
        let bssid = network.latest.bssid.description
        let name = network.revealedSSID ?? network.latest.ssid
        let isWatched = watchList.isWatched(bssid)
        // Side by side, or one under another when the text is too large for a half of the width.
        let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return row {
            // A saved network is not on the air to be noticed.
            if snapshot == nil {
                StageAction(title: isWatched ? "Stop watching" : "Watch network", symbol: isWatched ? "star.fill" : "star") {
                    watchList.toggle(bssid)
                }
            }
            StageAction(title: copied ? "Copied" : name == nil ? "Copy BSSID" : "Copy name", symbol: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = name ?? bssid
                copied = true
            }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
    }

    /// What the ✨ button asks: this one network by name and BSSID, so the assistant's Wi‑Fi list puts it first,
    /// plus the traffic captured on it when the sensor still holds that capture.
    // MARK: Capture traffic → .pcap

    @ViewBuilder
    private func captureSection(_ network: TrackedNetwork) -> some View {
        let channel = network.latest.channel
        // A capture started from another network's card is not this one's to show.
        let mine = link.rawCaptureNetwork == network.id
        let support = link.captureSupport(channel: channel)
        Section {
            if mine, link.rawCapturing {
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Capturing on channel \(channel)…")
                        Text("\(link.rawFrameCount) frames · \(captureBytes(link.rawByteCount))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                }
                Button(role: .destructive) {
                    link.stopRawCapture()
                } label: {
                    Label("Stop capture", systemImage: "stop.circle")
                }
            } else if mine, link.rawFrameCount > 0 {
                InfoRow("Captured") {
                    Text("\(link.rawFrameCount) frames · \(captureBytes(link.rawByteCount))")
                }
                Button {
                    decoding = PcapView.Capture(name: captureFileName(), data: link.rawCapturePcap())
                } label: {
                    Label("Decode", systemImage: "doc.text.magnifyingglass")
                }
                Button {
                    link.startRawCapture(channel: channel, network: network.id)
                } label: {
                    Label("Capture again", systemImage: "arrow.clockwise")
                }
            } else {
                Button {
                    link.startRawCapture(channel: channel, network: network.id)
                } label: {
                    Label("Capture traffic → save .pcap", systemImage: "dot.radiowaves.left.and.right")
                }
                .disabled(support != .ok)
            }
            if mine, link.rawCapturing || link.rawFrameCount > 0 {
                CaptureHandshakeRow(messages: link.rawEapolMessages)
            }
        } header: {
            Text("Traffic capture")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                switch support {
                case .ok:
                    Text("Pins the sensor to channel \(channel) and streams the frames it hears into a .pcap for Wireshark. Bluetooth is narrow, so this is a short, thinned sample — not a full capture — and it stops on its own near \(SensorLink.rawFrameCap) frames.")
                case .bandNotHeard:
                    Text("This network is on 5 GHz (channel \(channel)), and this sensor hears only 2.4 GHz. Capturing it needs the ESP32-C5 sensor.")
                case .firmwareTooOld(let version):
                    Text("This network is on 5 GHz (channel \(channel)). The sensor's firmware \(version) captures on 2.4 GHz only: update the sensor to firmware \(SensorLink.fiveGHzCaptureFirmware) or newer.")
                }
                if mine, link.rawDropped {
                    Text("Some frames were dropped on the way over Bluetooth, so there are gaps.")
                }
            }
            .footerText()
        }
    }

    private func captureBytes(_ count: Int) -> String {
        Int64(count).formatted(.byteCount(style: .file))
    }

    private func captureFileName() -> String {
        "spectra-capture-\(Self.fileStamp.string(from: .now)).pcap"
    }

    private static let fileStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private func widthDescription(_ reading: AccessPointReading) -> String {
        switch reading.secondaryChannel {
        case .none: Units.megahertz(20)
        case .above: String(localized: "\(Units.megahertz(40)) (secondary above)")
        case .below: String(localized: "\(Units.megahertz(40)) (secondary below)")
        }
    }

    private struct Note {
        var text: String
        var weight = CheckupWeight.soon
    }

    /// What the verdict does not say: which settings weaken the protection, and what is good to know.
    private func notes(for network: TrackedNetwork) -> [Note] {
        let reading = network.latest
        var notes: [Note] = []
        if NetworkVerdict.hasWPS(reading) {
            notes.append(Note(text: String(localized: "WPS is on. Its PIN method is a known weak point; turn it off if this is your router.")))
        }
        if NetworkVerdict.hasTKIP(reading) {
            notes.append(Note(text: String(localized: "TKIP is enabled for old devices and weakens the whole network.")))
        }
        if reading.bssid.isLocallyAdministered {
            notes.append(Note(
                text: String(localized: "Randomised address: usually a phone hotspot, a guest network or a mesh node."),
                weight: .tip
            ))
        }
        if network.revealedSSID != nil {
            notes.append(Note(
                text: String(localized: "This network hides its name. The sensor heard it when a device was connecting."),
                weight: .tip
            ))
        }
        return notes
    }
}

struct SignalHistoryChart: View {
    var samples: [TrackedNetwork.Sample]
    var color: Color

    var body: some View {
        Chart(samples, id: \.date) { sample in
            AreaMark(
                x: .value("Time", sample.date),
                yStart: .value("Floor", -100),
                yEnd: .value("Signal", sample.rssi)
            )
            .foregroundStyle(
                LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom)
            )
            .interpolationMethod(.monotone)

            LineMark(x: .value("Time", sample.date), y: .value("Signal", sample.rssi))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: -100 ... -20)
        .chartYAxis {
            AxisMarks(position: .leading, values: [-90, -70, -50, -30]) { _ in
                AxisGridLine()
                AxisValueLabel().foregroundStyle(SpectraStyle.secondaryText)
            }
        }
        .spokenSignal(samples.map(\.rssi))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                // Anchored at the trailing edge so the newest label, right
                // at the end of the plot, is not clipped.
                AxisValueLabel(format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute().second(), anchor: .topTrailing)
                    .foregroundStyle(SpectraStyle.secondaryText)
            }
        }
        .overlay {
            if samples.count < 2 {
                Text("The graph fills in as scans come in")
                    .font(.caption)
                    .foregroundStyle(SpectraStyle.secondaryText)
            }
        }
    }
}

/// What the numbers of a signal mean, for those who never met them.
struct SignalFootnote: View {
    var body: some View {
        Text("dBm is how strong the signal is. The closer to zero, the better: −50 is strong, −80 is weak.")
            .footerText()
    }
}

extension View {
    /// The chart as one phrase: VoiceOver would read each stretch of it as numbers without a meaning.
    func spokenSignal(_ values: [Int]) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Signal"))
            .accessibilityValue(Text("Now \(values.last ?? 0) dBm, from \(values.min() ?? 0) to \(values.max() ?? 0)"))
            .accessibilityHidden(values.count < 2)
    }
}

/// A compact, live view of which WPA 4-way handshake messages (M1…M4) the capture
/// has heard so far, for the recording screen.
private struct CaptureHandshakeRow: View {
    var messages: Set<Int>

    var body: some View {
        HStack(spacing: 8) {
            Text("WPA handshake").font(.callout)
            Spacer(minLength: 8)
            ForEach(1...4, id: \.self) { number in
                let on = messages.contains(number)
                Text("M\(number)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(on ? SpectraStyle.accentText.opacity(0.18) : Color.secondary.opacity(0.12), in: Capsule())
                    .foregroundStyle(on ? SpectraStyle.accentText : SpectraStyle.secondaryText)
            }
        }
    }
}
