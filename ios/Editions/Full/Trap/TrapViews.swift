import SwiftUI

/// A sensor on guard in the list of sensors.
struct TrapSensorRow: View {
    var id: String
    @Environment(TrapGuard.self) private var traps

    var body: some View {
        let guests = traps.journal.visitors(of: id).filter { !$0.isOwn }.count
        NavigationLink {
            TrapView(id: id)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(SpectraStyle.accentText)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(traps.roster.name(of: id))
                    Text(TrapState(traps, id).short)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if guests > 0 {
                    Text("Guests: \(guests)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// What to say about a trap now.
struct TrapState {
    var short: String
    var isGood = false
    var isBad = false

    init(short: String, isGood: Bool = false, isBad: Bool = false) {
        self.short = short
        self.isGood = isGood
        self.isBad = isBad
    }

    /// All traps in two lines: the one that needs a look speaks for the rest, then one on guard. Nil without traps.
    static func summary(_ traps: [(state: TrapState, name: String)], guests: Int) -> GuardSummary? {
        guard let shown = traps.first(where: \.state.isBad) ?? traps.first(where: \.state.isGood) ?? traps.first else { return nil }
        return GuardSummary(
            title: shown.state.short, detail: guests > 0 ? String(localized: "Guests: \(guests)") : shown.name,
            symbol: shown.state.isBad ? "exclamationmark.triangle.fill" : "shield.lefthalf.filled",
            note: String(localized: "A sensor set as a trap does not listen for networks. To see them here, connect another one or switch it back to scanning.")
        )
    }

    static func summary(_ traps: TrapGuard) -> GuardSummary? {
        let ids = traps.roster.traps.map(\.id)
        return summary(ids.map { (TrapState(traps, $0), traps.roster.name(of: $0)) },
                       guests: ids.reduce(0) { $0 + traps.journal.visitors(of: $1).filter { !$0.isOwn }.count })
    }

    init(_ traps: TrapGuard, _ id: String) {
        let status = traps.journal.status(of: id)
        switch traps.reach[id] {
        case .bluetoothOff:
            short = String(localized: "Bluetooth is off")
        case .connected:
            guard let status else {
                short = String(localized: "Trap · Being set up")
                return
            }
            short = String(localized: "Trap · \(TrapTexts.state(status))")
            isGood = status.state == .onGuard
            isBad = status.state == .noNetwork || status.state == .badPassword
        case .refused:
            short = String(localized: "Trap · Not connected")
            isBad = true
        case .addingPhone:
            short = String(localized: "Trap · Waits for another phone")
        case .waiting, nil:
            short = String(localized: "Trap · Not in range")
        }
    }
}

/// Offered to a scanner: the same board can stand guard instead.
struct TrapOfferSection: View {
    /// The screen shows the setup itself: a sheet of a section closes at once, and this one goes away with the link.
    var setUp: (String) -> Void
    @Environment(SensorLink.self) private var link
    @Environment(TrapGuard.self) private var traps

    var body: some View {
        if case .connected = link.state, let info = link.info, link.firmwareUpdate?.isRunning != true {
            Section {
                Button("Set as a trap…", systemImage: "shield.lefthalf.filled") {
                    if let id = link.sensorID?.uuidString { setUp(id) }
                }
                    .disabled(info.proto < SensorProtocol.roleVersion || link.sensorID == nil)
            } header: {
                Text("Trap")
            } footer: {
                if info.proto < SensorProtocol.roleVersion {
                    Text("Needs firmware 1.15.0 or newer on the sensor.")
                } else if let id = link.sensorID?.uuidString, traps.refused.contains(id) {
                    Text("The sensor did not take the settings and goes on scanning.")
                } else {
                    Text("The sensor pretends to be a storage, a camera or a server on your network and tells you who tries to get in. It does not scan meanwhile: it has one radio.")
                }
            }
        }
    }
}

/// What the trap pretends to be, and the network it stands on.
struct TrapSetupView: View {
    var id: String
    @Environment(TrapGuard.self) private var traps
    @Environment(SensorLink.self) private var link
    @Environment(CurrentWiFi.self) private var wifi
    @Environment(\.dismiss) private var dismiss
    @State private var mask = TrapMask.camera
    @State private var name = ""
    @State private var ssid = ""
    @State private var password = ""
    /// The network the sensor has already, with its password.
    @State private var kept = ""

    private var network: String { ssid.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var keepsNetwork: Bool { !kept.isEmpty && network == kept && password.isEmpty }
    private var setup: TrapSetup {
        TrapSetup(mask: mask, name: name, ssid: keepsNetwork ? "" : network, password: keepsNetwork ? "" : password)
    }

    var body: some View {
        NavigationStack {
            SpectraForm {
                Section {
                    Picker("Pretends to be", selection: $mask) {
                        ForEach(TrapMask.allCases) { Text(TrapTexts.mask($0)).tag($0) }
                    }
                    LabeledContent("Name on the network") {
                        TextField("Name on the network", text: $name, prompt: Text(verbatim: mask.usualName))
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    InfoRow("Open ports", value: TrapTexts.ports(mask.ports))
                } footer: {
                    Text("A camera is the most believable: many of them are built on the same chips as the sensor.")
                }

                Section {
                    TextField("Network name", text: $ssid)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    PasswordField(title: "Password", text: $password,
                                  prompt: keepsNetwork ? Text("Unchanged") : Text("Empty for an open network"))
                    let saved = link.saved.all
                    if !saved.isEmpty {
                        Menu("Choose a saved network") {
                            ForEach(saved) { network in
                                Button(network.ssid) {
                                    ssid = network.ssid
                                    password = network.password
                                }
                            }
                        }
                    }
                } header: {
                    Text("Network")
                } footer: {
                    Text("Only on a network of your own. The sensor keeps the password in its memory, not encrypted. An ESP32-C5 joins both bands, other boards 2.4 GHz only.")
                }

                Section {
                    Text("Guests cannot get anywhere: the services only pretend, and every sign-in is refused. The passwords they try are shown to you.")
                    Text("The sensor tells this phone over Bluetooth. When the phone is away, it remembers the last 48 guests and tells about them later.")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .navigationTitle("Trap")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") { set() }
                        .disabled(network.isEmpty || setup.command == nil)
                }
            }
            .task { await fill() }
        }
    }

    private func fill() async {
        if let status = traps.journal.status(of: id) {
            mask = status.mask
            name = status.name == status.mask.usualName ? "" : status.name
            ssid = status.ssid
            kept = status.ssid
            return
        }
        await wifi.refresh()
        guard ssid.isEmpty, let current = wifi.ssid else { return }
        ssid = current
        if password.isEmpty { password = link.saved.password(for: current) ?? "" }
    }

    private func set() {
        // The scanner's link lets go first: a sensor belongs to one of the two.
        link.letGo(of: id)
        guard traps.set(id, setup) else { return }
        Task { await TrapNotifier.askPermission() }
        dismiss()
    }
}

/// One trap: how it stands and who has been there.
struct TrapView: View {
    var id: String
    @Environment(TrapGuard.self) private var traps
    @Environment(SensorLink.self) private var link
    @Environment(LANScanner.self) private var lan
    @Environment(\.dismiss) private var dismiss
    @State private var settingUp = false
    @State private var confirmScan = false
    @State private var confirmRemove = false
    @State private var confirmClear = false
    @State private var confirmExport = false
    @State private var exported: ShareItem?
    @State private var freshBait: TrapBait?

    var body: some View {
        let status = traps.journal.status(of: id)
        let state = TrapState(traps, id)
        let visitors = traps.journal.visitors(of: id)
        let secrets = traps.secrets()
        let names = TrapNames(labels: lan.labels, hosts: lan.knownHosts)
        SpectraForm {
            Section {
                Label {
                    Text(state.short)
                } icon: {
                    Image(systemName: state.isBad ? "exclamationmark.triangle.fill" : "shield.lefthalf.filled")
                        .foregroundStyle(state.isBad ? SpectraStyle.caution : state.isGood ? SpectraStyle.accentText : Color.secondary)
                }
                if traps.hasOrder.contains(id) {
                    HStack {
                        Text("The new settings wait for the sensor to come into range.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { traps.cancelOrder(id) }
                            .buttonStyle(.borderless)
                    }
                }
                if let status {
                    InfoRow("Pretends to be", value: TrapTexts.mask(status.mask))
                    InfoRow("Name on the network", value: status.name)
                    InfoRow("Network", value: status.ssid)
                    if traps.reach[id] == .connected, status.state == .onGuard {
                        if let ip = status.ip { InfoRow("IP address", value: ip) }
                        InfoRow("Open ports", value: TrapTexts.ports(status.ports))
                    }
                }
            } footer: {
                if traps.reach[id] != .connected {
                    Text("The trap works without the phone. It tells about its guests once the phone is near.")
                } else if let status, status.dropped > 0 {
                    Text("Guests the sensor had no room to remember: \(status.dropped).")
                }
            }

            switch traps.reach[id] {
            case .refused(let reason): SensorRefusalSection(name: traps.roster.name(of: id), reason: reason, retry: { traps.retry(id) }, pairAnew: { traps.pairAnew(id) })
            case .addingPhone(let until): SensorAddingSection(until: until) { traps.retry(id) }
            default: EmptyView()
            }

            if let status, traps.reach[id] == .connected, status.state == .onGuard { TrapCheckSection(id: id, status: status) }

            Section {
                ForEach(visitors) { visitor in
                    NavigationLink {
                        TrapVisitorView(sensor: id, visitor: visitor.id)
                    } label: {
                        TrapVisitorRow(visitor: visitor, name: visitor.name(lan, names, traps.journal), find: TrapTexts.sorted(secrets.finds(in: visitor.tries)).first)
                    }
                }
                if visitors.isEmpty {
                    Text("Nobody has knocked yet.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Guests")
            } footer: {
                Text("Nothing on a home network has to go to the trap, so any guest is worth a look. A TV, a router or an app that scans the network can be one too.")
            }

            TrapNtfySection(id: id)

            TrapBaitSection(id: id, fresh: $freshBait)

            if let phones = traps.phones[id], traps.reach[id] == .connected {
                SensorPhonesSection(phones: phones, addPhone: { traps.addPhone(id) }, forgetOthers: { traps.forgetOtherPhones(id) }) {
                    Task {
                        await traps.erase(id)
                        link.forget(id)
                        dismiss()
                    }
                }
            }

            Section {
                Button("Settings…", systemImage: "slider.horizontal.3") { settingUp = true }
                Button("Back to scanning", systemImage: "dot.radiowaves.left.and.right") { confirmScan = true }
                if visitors.contains(where: { !$0.isOwn }) {
                    Button("Export guests…", systemImage: "square.and.arrow.up") { confirmExport = true }
                }
                if !visitors.isEmpty {
                    Button("Clear guests", systemImage: "eraser") { confirmClear = true }
                }
                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    Label("Remove sensor", systemImage: "trash").foregroundStyle(.red)
                }
            } footer: {
                Text("The firmware is updated while the sensor scans.")
            }
        }
        .navigationTitle(traps.roster.name(of: id))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $settingUp) { TrapSetupView(id: id) }
        .navigationDestination(item: $freshBait) { bait in
            if let status { TrapBaitView(bait: bait, status: status) }
        }
        // One guest has a card of its own that says as much.
        .summaryButton(isShown: visitors.filter { !$0.isOwn }.count > 1, subject: { .guests(sensor: id) })
        // An old result of the check says nothing about today.
        .onDisappear { traps.forgetCheck(id) }
        .confirmationDialog("Switch the trap off?", isPresented: $confirmScan, titleVisibility: .visible) {
            Button("Back to scanning") { traps.backToScanning(id) }
        } message: {
            Text("The sensor leaves the network and scans again. Its guests stay here if you set the trap again.")
        }
        .confirmationDialog("Export the guests of this trap?", isPresented: $confirmExport, titleVisibility: .visible) {
            Button("Export") { export(visitors.map { .init(visitor: $0, name: $0.ownName(lan, names, traps.journal)) }, secrets) }
        } message: {
            Text("The file will have addresses, device names, the names tried and times. It has no passwords.")
        }
        .shareSheet(item: $exported)
        .confirmationDialog("Clear the guests of this trap?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear guests", role: .destructive) { traps.clear(id) }
        }
        .confirmationDialog("Remove this sensor?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove sensor", role: .destructive) {
                traps.remove(id)
                link.forget(id)
                dismiss()
            }
        } message: {
            Text("Its guests go too. The sensor itself stays on guard: to end that, switch it back to scanning first.")
        }
        // It scans again: the page has nothing more to say.
        .onChange(of: traps.roster[id]?.isTrap == true) { _, isTrap in
            if !isTrap { dismiss() }
        }
    }

    private func export(_ guests: [TrapExport.Guest], _ secrets: TrapSecrets) {
        let file = TrapExport.file(traps.journal.exported(id), guests: guests, secrets: secrets, from: UIDevice.current.name, source: "This iPhone")
        exported = file.flatMap(writeExport).map { ShareItem(url: $0) }
    }
}

private struct TrapVisitorRow: View {
    var visitor: TrapVisitor
    var name: String
    var find: TrapFind?

    var body: some View {
        let scan = visitor.isOwn ? nil : TrapScan(visitor.visits)
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: TrapTexts.symbol(visitor.level))
                .foregroundStyle(visitor.isOwn ? Color.secondary : visitor.level >= .scan ? SpectraStyle.alertText : SpectraStyle.caution)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(visitor.isOwn ? String(localized: "This iPhone") : name)
                if let find {
                    Text(TrapTexts.title(find)).font(.footnote.weight(.semibold)).foregroundStyle(SpectraStyle.alertText)
                } else if scan == nil || visitor.level > .scan {
                    Text(TrapTexts.title(visitor.level)).font(.footnote)
                }
                if let scan { Text(TrapTexts.title(scan)).font(.footnote) }
                Text("Ports: \(TrapTexts.ports(visitor.ports))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(visitor.last, format: .relative(presentation: .named))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

extension TrapVisitor {
    /// The device of the last scan of the network, when it is that one.
    @MainActor func device(_ lan: LANScanner) -> LANDevice? {
        if let mac, let same = lan.devices.values.first(where: { $0.macAddress?.description == mac }) { return same }
        guard let device = lan.devices[ip], mac == nil || device.macAddress == nil else { return nil }
        return device
    }

    /// The person's own name for it first, then what the device is called, and only then who made it.
    @MainActor func name(_ lan: LANScanner, _ names: TrapNames, _ journal: TrapJournal) -> String {
        ownName(lan, names, journal) ?? device(lan).flatMap { $0.displayName == ip ? nil : $0.displayName } ?? TrapTexts.maker(mac) ?? ip
    }

    /// Nil when only its maker or address is known.
    @MainActor func ownName(_ lan: LANScanner, _ names: TrapNames, _ journal: TrapJournal) -> String? {
        knownName(lan, names, journal) ?? journal.name(of: id) ?? names.host(ip: ip, mac: mac)
    }

    /// The person named it, or a scan of the network has seen it. What it answered when asked for its name does not count.
    @MainActor func isKnown(_ lan: LANScanner, _ names: TrapNames, _ journal: TrapJournal) -> Bool {
        knownName(lan, names, journal) != nil || names.host(ip: ip, mac: mac) != nil
    }

    @MainActor private func knownName(_ lan: LANScanner, _ names: TrapNames, _ journal: TrapJournal) -> String? {
        let device = device(lan)
        if let name = device?.customName ?? names.label(ip: ip, mac: mac, kept: journal.name(of: id)) { return name }
        guard let device, ![ip, device.identity.manufacturer, device.manufacturer].contains(device.displayName) else { return nil }
        return device.displayName
    }
}

/// One guest: what it is and all it did.
struct TrapVisitorView: View {
    var sensor: String
    var visitor: String
    @Environment(TrapGuard.self) private var traps
    @Environment(LANScanner.self) private var lan
    @State private var showsPasswords = false

    var body: some View {
        let guest = traps.journal.visitors(of: sensor).first { $0.id == visitor }
        let names = TrapNames(labels: lan.labels, hosts: lan.knownHosts)
        SpectraForm {
            if let guest {
                if !guest.isOwn, let scan = TrapScan(guest.visits) {
                    Section {
                        Label(TrapTexts.title(scan), systemImage: "dot.viewfinder").foregroundStyle(SpectraStyle.alertText)
                    } footer: {
                        Text(TrapTexts.explain(scan))
                    }
                }
                Section {
                    InfoRow("IP address", value: guest.ip)
                    if let mac = guest.mac { InfoRow("MAC address", value: mac) }
                    if let maker = TrapTexts.maker(guest.mac) { InfoRow("Maker", value: maker) }
                    if let device = guest.device(lan) {
                        NavigationLink("Open its card") { DeviceDetailView(device: device) }
                    }
                } footer: {
                    if guest.mac == nil {
                        Text("The sensor could not see its hardware address: the guest may come from behind the router.")
                    }
                }
                if !guest.isOwn, guest.ownName(lan, names, traps.journal) == nil, traps.reach[sensor] == .connected {
                    Section {
                        if traps.asking[visitor] == true {
                            LabeledContent("Asking…") { ProgressView() }
                        } else {
                            Button("Find out its name", systemImage: "questionmark.bubble") { Task { await traps.askName(of: guest) } }
                        }
                    } footer: {
                        Text(traps.asking[visitor] == false
                            ? "Nobody told the name. The device may be gone, or it keeps its name to itself."
                            : "The app asks the router and the device itself, so its owner may notice. The device chooses the name by itself, and it can be made up.")
                    }
                }
                if !guest.tries.isEmpty {
                    let secrets = traps.secrets()
                    let isFound = !secrets.finds(in: guest.tries).isEmpty
                    Section {
                        ForEach(guest.tries, id: \.self) { one in
                            LabeledContent {
                                if showsPasswords {
                                    Text(verbatim: one.password).font(.body.monospaced()).textSelection(.enabled)
                                } else {
                                    Text(verbatim: "••••••").accessibilityLabel(Text("Password hidden"))
                                }
                            } label: {
                                if one.user.isEmpty { Text("No name") } else { Text(verbatim: one.user) }
                                if let find = secrets.find(one.password) { Text(TrapTexts.mark(find)).foregroundStyle(SpectraStyle.alertText) }
                            }
                        }
                        Button(showsPasswords ? "Hide passwords" : "Show passwords", systemImage: showsPasswords ? "eye.slash" : "eye") { showsPasswords.toggle() }
                    } header: {
                        Text("Passwords it tried")
                    } footer: {
                        Text(isFound
                            ? "The app compares them with your baits and saved networks on this phone. A password of yours is known to somebody: change it everywhere you use it."
                            : "None of them is a bait or the password of a saved network. If you know one as yours from elsewhere, change it everywhere you use it.")
                    }
                }
                Section {
                    Toggle("Don't alert about this device", isOn: Binding(
                        get: { traps.journal.isMuted(visitor) },
                        set: { traps.mute(visitor, $0) }
                    ))
                }
                Section("What it did") {
                    ForEach(guest.visits) { TrapVisitRow(visit: $0) }
                }
            } else {
                Text("Nobody has knocked yet.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(guest.map { $0.isOwn ? String(localized: "This iPhone") : $0.name(lan, names, traps.journal) } ?? visitor)
        .onDisappear { traps.forgetAsking(visitor) }
        .summaryButton(isShown: guest?.isOwn == false, subject: { .guest(sensor: sensor, visitor: visitor) })
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TrapVisitRow: View {
    var visit: TrapVisit

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(TrapTexts.service(visit.service, port: visit.port)).font(.body.weight(.medium))
                Spacer()
                Text(visit.when, format: .dateTime.day().month().hour().minute())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(TrapTexts.title(visit.level)).font(.subheadline)
            Group {
                if visit.knocks > 1 { Text("Knocks: \(visit.knocks)") }
                if visit.logins > 0 { Text("Sign-in attempts: \(visit.logins)") }
                if !visit.users.isEmpty { Text("Names tried: \(visit.users)") }
                if visit.sentPassword, visit.tries == nil { Text("Sent a password this phone does not have: the sensor could not read it or told another phone.") }
                if visit.request == "?" {
                    Text("Asked for something the service does not know")
                } else if !visit.request.isEmpty {
                    Text("Asked for: \(TrapRequest.hidingPassword(visit.request))")
                }
                if !visit.client.isEmpty { Text("Calls itself: \(visit.client)") }
                if visit.last == nil { Text("The sensor did not know the time.") }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
