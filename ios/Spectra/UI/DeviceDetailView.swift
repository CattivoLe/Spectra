import SwiftUI
import UIKit

struct DeviceDetailView: View {
    private var lookup: String?
    private var snapshot: LANDevice?

    init(ip: String) {
        lookup = ip
    }

    /// A saved host, shown with the same card as a live one.
    init(device: LANDevice) {
        snapshot = device
    }

    @Environment(LANScanner.self) private var scanner
    @Environment(Edition.self) private var edition
    @State private var locked: Feature?
    @Environment(WebLinks.self) private var webLinks
    @Environment(VulnerabilityShelf.self) private var vulnerabilities
    @Environment(DeviceLabels.self) private var labels
    @State private var editingLabel = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    /// A stream address no app on this iPhone would open.
    @State private var unopenedStream: String?
    /// Editable stream URL shown before opening.
    @State private var editableStreamURL: String?
    /// The address to wake the computer by is being asked for; the text is what is typed so far.
    @State private var askingAddress = false
    @State private var typedAddress = ""
    @State private var waking = false
    @State private var woken: WakeOnLAN.Outcome?
    /// Four sockets in a row on an iPhone; fewer when the text is large.
    @ScaledMetric(relativeTo: .body) private var tileWidth = 72

    /// Scans of every port asked for here.
    @State private var asked = 0

    var body: some View {
        if let device = snapshot ?? lookup.flatMap({ scanner.devices[$0] }) {
            content(device)
        } else {
            ContentUnavailableView("Device cleared", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
        }
    }

    private func content(_ device: LANDevice) -> some View {
        List {
            Section { header(device).id(ScreenTop.id) }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
                .listSectionSpacing(14)

            Group {
                if device.portsScanned {
                    securitySection(device)
                }

                if device.isGateway, device.profile.portForwarding != nil || snapshot == nil {
                    forwardingSection(device)
                }

                portsSection(device)

                servicesSection(device)

                networkSection(device)

                vulnerabilitySection(device)
            }
            .listRowBackground(SpectraStyle.card)
        }
        // The system tint is too pale for text on a white card.
        .tint(SpectraStyle.accentText)
        .scrollContentBackground(.hidden)
        .background { SpectraBackground() }
        .raisesTop(on: asked)
        .unlockSheet($locked)
        .navigationTitle(device.ipAddress)
        .navigationBarTitleDisplayMode(.inline)
        // A host in the live list: a saved one is not in what the summary reads.
        .summaryButton(isShown: snapshot == nil, subject: { .host(ip: device.ipAddress) })
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Label", systemImage: device.trust == .unknown && device.customName == nil ? "tag" : "tag.fill") {
                    editingLabel = true
                }
            }
        }
        .alert(
            "No video player",
            isPresented: Binding(get: { unopenedStream != nil }, set: { if !$0 { unopenedStream = nil } })
        ) {
            Button("Copy address") { UIPasteboard.general.string = unopenedStream }
            Button("OK", role: .cancel) {}
        } message: {
            Text("No app on this iPhone opens \(unopenedStream ?? ""). Install a player such as VLC, then tap the port again.")
        }
        .alert(
            "Stream address",
            isPresented: Binding(get: { editableStreamURL != nil }, set: { if !$0 { editableStreamURL = nil } })
        ) {
            TextField("rtsp://…", text: Binding(
                get: { editableStreamURL ?? "" },
                set: { editableStreamURL = $0 }
            ))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            Button("Open stream") {
                guard let string = editableStreamURL, let url = URL(string: string) else { return }
                openURL(url) { accepted in
                    if !accepted { unopenedStream = string }
                }
            }
            Button("Copy") { UIPasteboard.general.string = editableStreamURL }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Edit the path if the camera needs one (e.g. /cam, /live).")
        }
        .alert("Computer's MAC address", isPresented: $askingAddress) {
            WakeAddressField(text: $typedAddress)
            Button("device.wake") {
                guard let bytes = WakeOnLAN.parse(typedAddress) else { return }
                let address = MACAddress(bytes: bytes)
                if address != wakeAddress(of: device) { labels.setWakeAddress(address, for: device) }
                wake(device, address)
            }
            .disabled(WakeOnLAN.parse(typedAddress) == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Phones are rarely allowed to read it. Look in the computer's network settings, and take the address of the cable connection if it has one.")
        }
        .sheet(isPresented: $editingLabel) {
            DeviceLabelEditor(device: device)
        }
        .sensoryFeedback(trigger: device.portScanFraction == nil) { wasIdle, isIdle in
            !wasIdle && isIdle ? .success : nil
        }
    }

    // MARK: Header

    private func header(_ device: LANDevice) -> some View {
        VStack(spacing: 0) {
            DeviceStage(art: device.art, weight: device.weight, scanning: device.portScanFraction != nil)
            Text(device.displayName)
                .font(.title.weight(.bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                // Over the last of the reflection, which has all but faded by then.
                .padding(.top, -10)
            if let about = device.identity.label.isEmpty ? device.manufacturer : device.identity.label {
                Text(about)
                    .font(.subheadline)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            marks(device)
            if let note = device.note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            actions(device)
                .padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
    }

    private func marks(_ device: LANDevice) -> some View {
        let standing = device.standing
        var words: [(LocalizedStringKey, CheckupWeight?)] = []
        if device.isLocalDevice { words.append(("This device", nil)) }
        if device.isGateway { words.append(("Gateway", nil)) }
        if let notable = device.notable { words.append((notable == .camera ? "Camera" : "IoT", nil)) }
        if device.isNew { words.append(("New", device.trust == .unknown ? standing : nil)) }
        if device.trust == .trusted { words.append(("Trusted", nil)) }
        if device.trust == .suspicious { words.append(("Suspicious", standing)) }
        return Group {
            if !words.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { marks(words) }
                    VStack(spacing: 6) { marks(words) }
                }
                .padding(.top, 10)
            }
        }
    }

    private func marks(_ words: [(LocalizedStringKey, CheckupWeight?)]) -> some View {
        ForEach(Array(words.enumerated()), id: \.offset) { _, word in
            let ink = word.1?.color ?? SpectraStyle.accentText
            Text(word.0)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .overlay { Capsule().strokeBorder(ink.opacity(word.1 == nil ? 0.35 : 0.5)) }
                .accessibilityLabel(word.1.map { Text("\($0.label): \(Text(word.0))") } ?? Text(word.0))
        }
    }

    /// The things most often wanted from a device: its web page, its picture, a fresh look at its ports.
    @ViewBuilder private func actions(_ device: LANDevice) -> some View {
        let page = mainPage(device)
        let stream = device.openPorts.lazy.compactMap { device.streamAddress($0.number) }.first
        let canWake = device.canWake(typed: labels.wakeAddress(for: device))
        // Side by side, or one under another when the text is too large for a third of the width.
        let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        VStack(spacing: 10) {
            row {
                if let page {
                    action("device.open", "arrow.up.right.square") { openURL(page) }
                        .accessibilityHint(Text("Opens \(page.absoluteString) in the browser"))
                }
                if let stream {
                    action("Video", "play.circle") { editableStreamURL = stream }
                        .accessibilityHint(Text("Opens \(stream) in a video player"))
                }
                if snapshot == nil, let ip = lookup {
                    action("Scan", "magnifyingglass") { scanner.scanPorts(for: ip) }
                        .disabled(isBusy(device))
                        .opacity(isBusy(device) ? 0.45 : 1)
                        .accessibilityLabel(Text(device.portsScanned ? "Rescan ports" : "Scan ports"))
                }
                if canWake {
                    action("device.wake", "power") {
                        let address = wakeAddress(of: device)
                        if address != nil || device.mayBeSamsungTV { wake(device, address) } else { askAddress(of: device) }
                    }
                    .disabled(waking)
                    .opacity(waking ? 0.45 : 1)
                    .accessibilityLabel(Text("Wake the device"))
                }
            }
            if let fraction = device.portScanFraction {
                ProgressView(value: fraction) {
                    Text("Scanning ports…")
                        .font(.footnote)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
                .tint(SpectraStyle.accentText)
                // The row is cut to a card's round corners: keep the bar clear of them.
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            if waking, scanner.tvIsAsking {
                Text("The TV is asking on its screen whether Spectra may control it. Choose Allow there.")
                    .font(.subheadline)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
            }
            if canWake, let woken {
                Text(words(for: woken))
                    .font(.subheadline)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.bottom, woken.isAboutPacket ? 0 : 12)
                if woken.isAboutPacket {
                    Button("Change the MAC address") { askAddress(of: device) }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(SpectraStyle.accentText)
                        .buttonStyle(.borderless)
                        .padding(.bottom, 12)
                }
            }
        }
    }

    // MARK: Waking

    /// The one the user typed goes first: it may be the address of the cable, which no scan over Wi-Fi shows.
    private func wakeAddress(of device: LANDevice) -> MACAddress? {
        labels.wakeAddress(for: device) ?? device.macAddress
    }

    private func askAddress(of device: LANDevice) {
        typedAddress = wakeAddress(of: device)?.description ?? ""
        askingAddress = true
    }

    private func wake(_ device: LANDevice, _ address: MACAddress?) {
        waking = true
        woken = nil
        Task {
            let outcome = await scanner.wake(device, address: address)
            waking = false
            if outcome == .needsAddress {
                askAddress(of: device)
                return
            }
            woken = outcome
            AccessibilityNotification.Announcement(words(for: outcome)).post()
        }
    }

    /// Never says that a computer woke up: nothing answers the packet. A Samsung TV does say.
    private func words(for outcome: WakeOnLAN.Outcome) -> String {
        switch outcome {
        case .sent: String(localized: "The wake-up packet is sent. There is never a reply to it, and the device wakes only if Wake-on-LAN is turned on in its settings. Scan the network in a minute to see whether it answers.")
        case .direct: String(localized: "The wake-up packet went only to the device's last address: this phone may not send it to the whole network. It can wake a sleeping device, but hardly one that is switched off. There is never a reply, and Wake-on-LAN has to be turned on in the device's settings.")
        case .directSensorElsewhere: String(localized: "The wake-up packet went only to the device's last address. The sensor can send it to the whole network, but it is not on this Wi-Fi. There is never a reply, and Wake-on-LAN has to be turned on in the device's settings.")
        case .sensor: String(localized: "The sensor sent the wake-up packet to the whole network. There is never a reply to it, and the device wakes only if Wake-on-LAN is turned on in its settings. Scan the network in a minute to see whether it answers.")
        case .away: String(localized: "Not sent: this phone is not on the device's network. Join it and try again.")
        case .denied: String(localized: "Not sent: iOS does not let Spectra reach the local network. Turn on Spectra in Settings → Privacy & Security → Local Network.")
        case .failed, .needsAddress: String(localized: "Not sent. Check the Wi-Fi connection and try again.")
        case .tvTurnedOn: String(localized: "The TV turned on.")
        case .tvStaysOff: String(localized: "The TV took the command but stayed off.")
        case .tvIsOn: String(localized: "The TV is already on.")
        case .tvAllowed: String(localized: "Done. From now on this button turns the TV on.")
        case .tvRefused: String(localized: "The TV did not give permission. Try again and choose Allow on its screen. If it does not ask, allow Spectra in the TV's list of connected devices.")
        case .tvNeedsPermission: String(localized: "The TV is on standby and does not know Spectra yet. Turn it on with its remote, press this button again and choose Allow on the TV's screen. This is needed once.")
        }
    }

    private func isBusy(_ device: LANDevice) -> Bool {
        scanner.isScanning || device.portScanFraction != nil
    }

    /// An encrypted page is offered before a plain one.
    private func mainPage(_ device: LANDevice) -> URL? {
        let pages = device.openPorts.compactMap { device.webAddress($0.number) }
        return pages.first { $0.scheme == "https" } ?? pages.first
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, run: @escaping () -> Void) -> some View {
        let inside = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 5))
        return Button(action: run) {
            inside {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(SpectraStyle.accentText)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    // Not .primary: a borderless button paints that in the accent.
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 62)
            .background(SpectraStyle.card, in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.08)) }
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.borderless)
    }

    // MARK: Sections

    @ViewBuilder private func portsSection(_ device: LANDevice) -> some View {
        if device.portsScanned || snapshot == nil {
            Section {
                if device.portsScanned, device.openPorts.isEmpty {
                    Label("No open ports found", systemImage: "lock.shield")
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .font(.subheadline)
                }
                if !device.openPorts.isEmpty || snapshot == nil {
                    LazyVGrid(columns: [device.openPorts.isEmpty ? GridItem(.flexible()) : GridItem(.adaptive(minimum: tileWidth), spacing: 8)], spacing: 8) {
                        ForEach(device.openPorts) { port in tile(port, of: device) }
                        if snapshot == nil, let ip = lookup {
                            allPortsTile {
                                guard edition.allows(.fullPortScan) else { return locked = .fullPortScan }
                                // The progress is under the buttons at the top.
                                asked += 1
                                scanner.scanPorts(for: ip, scope: .all)
                            }
                                .disabled(isBusy(device))
                                .opacity(isBusy(device) ? 0.45 : 1)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                }
            } header: {
                HStack {
                    Text("Ports")
                    Spacer()
                    if !device.openPorts.isEmpty { Text("\(device.openPorts.count) open") }
                }
            } footer: {
                Group {
                    if snapshot == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            if device.openPorts.contains(where: { device.webAddress($0.number) != nil }) {
                                Text("Touch and hold a port with a web page to keep it in Web interfaces on the LAN tab.")
                            }
                            Text("Checks \(DiscoveredPort.commonPorts.count) common TCP ports, or every TCP port from 1 to 65535.")
                        }
                    }
                }
                .footerText()
            }
        }
    }

    @ViewBuilder private func tile(_ port: DiscoveredPort, of device: LANDevice) -> some View {
        if let url = device.webAddress(port.number) {
            let network = scanner.webLinkNetwork
            PortTile(
                port: port, service: device.serviceName(of: port), kind: .web, weight: device.weight(ofPort: port.number),
                kept: snapshot == nil && webLinks.link(for: device, port: port.number, network: network) != nil,
                open: { openURL(url) },
                toggleKept: snapshot == nil ? { webLinks.toggle(device, port: port.number, network: network) } : nil,
                copy: { UIPasteboard.general.string = url.absoluteString }
            )
        } else if let stream = device.streamAddress(port.number) {
            PortTile(port: port, service: device.serviceName(of: port), kind: .stream, weight: device.weight(ofPort: port.number),
                     open: { editableStreamURL = stream }, copy: { UIPasteboard.general.string = stream })
        } else {
            PortTile(port: port, service: device.serviceName(of: port), weight: device.weight(ofPort: port.number))
        }
    }

    private func allPortsTile(run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 3) {
                Text("All ports")
                    .font(.caption.weight(.semibold))
                if !edition.allows(.fullPortScan) { Edition.LockBadge() }
            }
                .foregroundStyle(SpectraStyle.accentText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 56)
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(SpectraStyle.accentText.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("Scan all ports"))
    }

    @ViewBuilder private func servicesSection(_ device: LANDevice) -> some View {
        if !device.profile.isEmpty {
            Section("Services") {
                if let upnp = device.profile.upnp {
                    ServiceBlock(title: Text(verbatim: "UPnP"), lines: [
                        upnp.friendlyName,
                        [upnp.manufacturer, upnp.model].compactMap { $0 }.joined(separator: " "),
                        upnp.deviceType,
                    ], detail: upnp.server)
                }
                ForEach(Array(device.services.enumerated()), id: \.offset) { _, service in
                    let parts = serviceParts(service)
                    ServiceBlock(title: Text(linkText(service.kind)), lines: parts.lines, identifier: parts.identifier)
                }
                if let windows = device.profile.windows {
                    let name = windows.computerName?.trimmingCharacters(in: .whitespaces)
                    let domain = windows.domain?.trimmingCharacters(in: .whitespaces)
                    ServiceBlock(title: Text("Windows sharing"), lines: [
                        name.flatMap { $0.isEmpty ? nil : String(localized: "Network name: \($0)") },
                        domain.flatMap { $0.isEmpty ? nil : String(localized: "Domain: \($0)") },
                        windows.shares.isEmpty
                            ? (windows.guestSession ? String(localized: "Guest connection found no shared folders.") : nil)
                            : String(localized: "Shares: \(windows.shares.formatted(.list(type: .and)))"),
                    ])
                }
                ForEach(device.profile.banners) { banner in
                    ServiceBlock(title: Text(verbatim: "\(banner.secure ? "HTTPS" : "HTTP") \(banner.port)").monospacedDigit(),
                                 lines: [banner.summary])
                }
                ForEach(device.profile.rtsp) { service in
                    ServiceBlock(title: Text(verbatim: "RTSP \(service.port)").monospacedDigit(), lines: [service.summary])
                }
            }
        }
    }

    private func networkSection(_ device: LANDevice) -> some View {
        Section("Network") {
            InfoRow("IP address") {
                Text(device.ipAddress)
                    .monospaced()
                    .textSelection(.enabled)
            }
            if let mac = device.macAddress {
                InfoRow("MAC address") {
                    Text(mac.description)
                        .monospaced()
                        .textSelection(.enabled)
                }
                InfoRow("OUI", value: mac.oui)
                if mac.isRandomized {
                    InfoRow("Address type", value: String(localized: "Randomised"))
                } else if let mfr = mac.manufacturer {
                    InfoRow("Address type", value: String(localized: "Maker-assigned (\(mfr))"))
                }
            }
            if device.macAddress == nil, snapshot == nil, !device.isGateway, !device.isLocalDevice, let help = scanner.addressHelp {
                sensorHelp(help)
            }
            if let maker = device.identity.manufacturer {
                InfoRow("Manufacturer", value: maker)
            }
            if let system = device.identity.operatingSystem {
                InfoRow("System", value: system)
            }
            if let model = device.identity.model {
                InfoRow("Model", value: model)
            }
            if !device.hostnames.isEmpty {
                ForEach(device.hostnames, id: \.self) { name in
                    InfoRow("Hostname") {
                        Text(name)
                            .textSelection(.enabled)
                    }
                }
            }
            InfoRow("First seen") { Text(device.firstSeen.formatted(date: .abbreviated, time: .shortened)) }
            InfoRow("Last seen") { Text(device.lastSeen, style: .relative) }
        }
    }

    /// Why the address is not there yet, and what would help the sensor find it.
    private func sensorHelp(_ help: LANHelp.Progress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MAC address")
            Text(words(for: help))
                .font(.subheadline)
                .foregroundStyle(SpectraStyle.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            switch help {
            case .asking:
                ProgressView()
            case .trouble(.needsPassword(let ssid?)), .trouble(.joinFailed(let ssid)):
                Edition.SensorPassword(ssid: ssid) { scanner.askSensorAgain() }
                askAgain
            case .answered, .trouble:
                askAgain
            }
        }
        .buttonStyle(.borderless)
        .font(.body)
    }

    private var askAgain: some View {
        Button("Ask the sensor again") { scanner.askSensorAgain() }
            .disabled(scanner.isScanning)
    }

    private func words(for help: LANHelp.Progress) -> String {
        switch help {
        case .asking, .trouble(.noSensor): String(localized: "The sensor is finding it…")
        case .answered: String(localized: "The sensor asked, but got no address it could trust.")
        case .trouble(.oldFirmware): String(localized: "The sensor could find it, but its firmware is too old. Install the new one on the Sensor screen.")
        case .trouble(.needsPassword(let ssid?)): String(localized: "The sensor could find it, but it is not on “\(ssid)” and does not have the password.")
        case .trouble(.needsPassword(nil)): String(localized: "The sensor could find it, but it is not on this Wi-Fi, and the app does not know the network's name.")
        case .trouble(.joinFailed(let ssid)): String(localized: "The sensor could not join “\(ssid)”. Check its password. A board without 5 GHz needs a 2.4 GHz network.")
        case .trouble(.notJoined): String(localized: "The sensor could find it, but it is not on this Wi-Fi. A Cardputer can be joined to it from its own keyboard.")
        case .trouble(.elsewhere): String(localized: "The sensor could find it, but it is on another network.")
        case .trouble(.noAnswer): String(localized: "The sensor did not answer. Ask it again in a minute.")
        }
    }

    /// The router's UPnP forwarding table: which internet ports lead to which host.
    private func forwardingSection(_ device: LANDevice) -> some View {
        Section {
            if let table = device.profile.portForwarding {
                if !table.supported {
                    Label {
                        Text("The router does not answer UPnP requests, so its forwardings cannot be listed from here.")
                            .foregroundStyle(SpectraStyle.secondaryText)
                    } icon: {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                    .font(.subheadline)
                } else if table.byHost.isEmpty {
                    Label {
                        Text("No ports are forwarded from the internet.")
                            .foregroundStyle(SpectraStyle.secondaryText)
                    } icon: {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(SpectraStyle.accentText)
                    }
                } else {
                    ForEach(table.byHost, id: \.host) { group in
                        ForEach(group.mappings) { mapping in
                            forwardingRow(mapping)
                        }
                    }
                }
                if let external = table.externalIP {
                    InfoRow("Public address") {
                        Text(external).monospaced()
                    }
                }
            }
            if snapshot == nil {
                if scanner.checkingForwarding {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Asking the router…")
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                } else {
                    Button {
                        scanner.checkPortForwarding()
                    } label: {
                        Label(device.profile.portForwarding == nil ? "Check port forwarding" : "Check again", systemImage: "arrow.left.arrow.right")
                    }
                    .disabled(scanner.isScanning)
                }
            }
        } header: {
            Text("Port forwarding")
        } footer: {
            Text("Rules the router reports over UPnP. A rule added by hand in the router's own settings page can be missing here.")
                .footerText()
        }
    }

    private func forwardingRow(_ mapping: PortMapping) -> some View {
        let target = scanner.devices[mapping.internalClient]
        let weight = DangerScale.forward(mapping, to: target.map { CheckupHost($0, risks: [:]) })
        // At the accessibility sizes the target gets a line of its own.
        let large = typeSize.isAccessibilitySize
        let row = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        return row {
            HStack(spacing: 10) {
                Text("\(mapping.proto) \(mapping.externalPort, format: .number.grouping(.never))")
                    .font(.body.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(SpectraStyle.secondaryText)
                if large {
                    Spacer(minLength: 0)
                    Image(systemName: "globe")
                        .foregroundStyle(weight.color)
                        .accessibilityLabel(Text(weight.label))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(target?.displayName ?? mapping.internalClient):\(mapping.internalPort)")
                    .lineLimit(large ? nil : 1)
                if let description = mapping.description, !description.isEmpty {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .lineLimit(large ? nil : 1)
                }
            }
            if !large {
                Spacer(minLength: 0)
                Image(systemName: "globe")
                    .foregroundStyle(weight.color)
                    .accessibilityLabel(Text(weight.label))
            }
        }
    }

    /// What the open ports say about the host, worst first. Shown only once
    /// the ports were scanned, since "nothing found" means little before that.
    private func securitySection(_ device: LANDevice) -> some View {
        let findings = device.riskFindings
        return Section {
            if findings.isEmpty {
                Label {
                    Text(device.openPorts.isEmpty ? "No open ports, nothing to assess." : "No known risks on the open ports.")
                        .foregroundStyle(SpectraStyle.secondaryText)
                } icon: {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(SpectraStyle.accentText)
                }
            } else {
                ForEach(findings) { finding in
                    findingRow(finding)
                }
            }
        } header: {
            HStack {
                Text("Security")
                Spacer()
                if let weight = device.riskWeight {
                    Text(weight.label).foregroundStyle(weight.color)
                }
            }
        } footer: {
            Text("Judged by which ports answer. The scan does not try passwords or exploits, so a service can be safer or worse than it looks here.")
                .footerText()
        }
    }

    /// Red for now, amber for soon, grey for what is only worth knowing.
    private func findingRow(_ finding: RiskFinding) -> some View {
        let ports = Text(finding.ports.map(String.init).joined(separator: ", "))
            .font(.footnote.monospacedDigit().weight(.medium))
            .foregroundStyle(finding.weight.color)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle()
                .fill(finding.weight == .tip ? AnyShapeStyle(.tertiary) : AnyShapeStyle(finding.weight.markColor))
                .frame(width: 7, height: 7)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                .accessibilityLabel(Text(finding.weight.label))
            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(finding.title).font(.body.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        ports.lineLimit(1)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(finding.title).font(.body.weight(.semibold))
                        if !finding.ports.isEmpty { ports }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Text(finding.detail)
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    /// What the NVD knows of the device's model and of the programs its services name. Asked only by the button;
    /// the footer shows every word that goes out.
    @ViewBuilder
    private func vulnerabilitySection(_ device: LANDevice) -> some View {
        let questions = Vulnerabilities.queries(for: device)
        if !questions.isEmpty {
            let answered = questions.contains { vulnerabilities.answers[$0.key] != nil }
            let busy = vulnerabilities.isAsking(questions)
            Section {
                ForEach(questions, id: \.key) { question in
                    if let answer = vulnerabilities.answers[question.key] {
                        VulnerabilityAnswerRows(answer: answer)
                    } else if let failure = vulnerabilities.failed[question.key], !busy {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(question.label)
                            Text(failure.words)
                                .font(.subheadline)
                                .foregroundStyle(SpectraStyle.secondaryText)
                        }
                    }
                }
                Button {
                    Task { await vulnerabilities.look(up: questions, again: answered) }
                } label: {
                    HStack(spacing: 10) {
                        if busy { ProgressView() }
                        Text(busy ? "Asking the database…" : answered ? "Look up again" : "Look up in the NVD database")
                    }
                }
                .disabled(busy)
            } header: {
                Text("Known vulnerabilities")
            } footer: {
                Text("Sent to nvd.nist.gov: \(questions.map { "«\($0.label)»" }.joined(separator: ", ")). Nothing else about the device or your network goes out. A model is found by its name, so an entry may already be fixed in the firmware this device runs; a program is found by its version.")
                    .footerText()
            }
        }
    }

    /// The readable name and model on lines of their own. Google Cast and
    /// Spotify name their instances with a long hex ID, which goes on a
    /// separate monospaced line instead of passing for a name.
    private func serviceParts(_ service: ServiceAdvertisement) -> (lines: [String?], identifier: String?) {
        let (name, identifier) = ServiceBlock.splitIdentifier(service.name)
        var lines: [String?] = [name]
        // AirPlay audio once kept its metadata list ("0,1,2") as the model.
        if let model = service.model, !model.allSatisfy({ $0.isNumber || $0 == "," }),
           !(name ?? "").localizedCaseInsensitiveContains(model) {
            lines.append(model)
        }
        return (lines, identifier)
    }
}
