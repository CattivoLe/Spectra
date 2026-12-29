import SwiftUI
import UIKit

/// The checkup's screens, for the stack of the Checkup tab.
struct CheckupDestination: View {
    var route: CheckupRoute
    @Binding var path: NavigationPath
    /// The checkups there were when a new one was asked for from an old one: its result opens when it ends.
    @Binding var resultAwaitedAfter: Set<String>?

    var body: some View {
        switch route {
        case .preparation: CheckupPreparationView(path: $path)
        case .result: CheckupResultView(id: nil, path: $path, resultAwaitedAfter: $resultAwaitedAfter)
        case .history: CheckupHistoryView(path: $path)
        case .checkup(let id): CheckupResultView(id: id, path: $path, resultAwaitedAfter: $resultAwaitedAfter)
        case .devices(let rule, let id): CheckupDevicesView(rule: rule, id: id, path: $path)
        case .device(let ip): DeviceDetailView(ip: ip)
        case .tag(let id): BLEDeviceDetailView(id: id)
        case .connection: LinkView()
        case .stay: StayView(path: $path)
        }
    }
}

// MARK: - Preparation

/// What the checkup needs and whose network this is. Shown only while something of it is not settled.
struct CheckupPreparationView: View {
    @Binding var path: NavigationPath
    @Environment(CheckupRunner.self) private var runner
    @Environment(StayRunner.self) private var stayRunner
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// It stays while the system asks and until the checkup begins: nothing else flashes by in between.
    @State private var shown: CheckupRunner.Preparation?

    var body: some View {
        SpectraList {
            switch shown {
            case .question(let network): question(network)
            case .access: access
            case .asking, nil: EmptyView()
            }
        }
        .navigationTitle("Before the checkup")
        .navigationBarTitleDisplayMode(.inline)
        .task { await runner.prepare() }
        .onChange(of: runner.preparation, initial: true) { _, preparation in
            if let preparation, preparation != .asking { shown = preparation }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await runner.recheckAccess() } }
        }
        // iOS may tell the app about it only after the app is back on the screen.
        .onChange(of: runner.access.location) { _, _ in Task { await runner.recheckAccess() } }
        .onDisappear { runner.leavePreparation() }
        // The checkup shows itself at the top of the tab.
        .onChange(of: runner.isRunning, initial: true) { _, running in
            if running { path = NavigationPath() }
        }
    }

    @ViewBuilder private var access: some View {
        let access = runner.access
        Section {
            Text("Spectra needs access to a few things. The phone will ask about them. Whatever you do not allow stays unchecked.")
            row("Location", "location", access.location,
                "iOS gives apps the network's name and protection only with precise location. The checkup does not store where you are.")
            row("Local network", LANView.symbol, access.localNetwork,
                "To find the devices on your network and ask the router which ports are open. Only on a network you call your own.")
            row("Bluetooth", "wave.3.right", access.bluetooth, "To notice tracking tags near you.")
        } footer: {
            Group {
                if let link = runner.link, !link.isJoined {
                    Text("There is no Wi‑Fi now, so only Bluetooth and the phone itself will be checked.")
                }
            }
            .footerText()
        }
        Section {
            Button { runner.proceed() } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(.spectraMain)
            .disabled(stayRunner.isRunning)
            .listRowBackground(Color.clear)
        } footer: {
            Text("Keep Spectra open until the checkup ends: it stops when the app goes to the background.")
                .footerText()
        }
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ access: CheckupAccess, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(SpectraStyle.accentText)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold))
                    Text(text).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if access != .denied { state(access) }
                }
                .accessibilityElement(children: .combine)
                if access == .denied {
                    FlowLayout(spacing: 12, lineSpacing: 6) {
                        state(access).padding(.vertical, 6)
                        settingsButton
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func state(_ access: CheckupAccess) -> some View {
        switch access {
        case .allowed: MarkedText(text: Text("Allowed"), symbol: "checkmark").font(.footnote).foregroundStyle(SpectraStyle.accentText)
        case .notAsked: Text("Not asked yet").font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
        case .nameOff: Text("Allowed, but the network name is turned off in the app").font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
        case .denied: Text("Not allowed").font(.footnote).foregroundStyle(SpectraStyle.caution)
        }
    }

    /// The system asks only once: after a refusal the way is through its settings.
    @ViewBuilder private var settingsButton: some View {
        if let settings = URL(string: UIApplication.openSettingsURLString) {
            Button("Open Settings") { openURL(settings) }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    @ViewBuilder private func question(_ network: CheckupNetwork) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Is this your network?")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let ssid = network.ssid { Text("Wi‑Fi “\(ssid)”").font(.body.weight(.medium)) }
            }
            .padding(.vertical, 2)
            Text("In your own network the checkup looks for devices and open ports. It does not scan other people's networks: for a hotel or a rental there is a separate check.")
            Text("Your own is the one you look after: at home or in your office. In a hotel, a café or at friends' it is someone else's.")
                .foregroundStyle(SpectraStyle.secondaryText)
            if !network.isRecognisable {
                let location = runner.access.location
                VStack(alignment: .leading, spacing: 8) {
                    Text(CheckupTexts.nameless(location)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                    if location == .denied { settingsButton }
                }
                .padding(.vertical, 2)
            }
        }
        Section {
            VStack(spacing: 10) {
                answer("Yes, it is mine", own: true)
                answer("No, someone else's", own: false)
            }
            // The check of a hotel room goes first.
            .disabled(stayRunner.isRunning)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    /// Both look the same: a filled one would suggest the answer, and only the person knows it.
    private func answer(_ title: LocalizedStringKey, own: Bool) -> some View {
        Button { runner.answer(own: own) } label: {
            Text(title).multilineTextAlignment(.center).padding(.vertical, 6).frame(maxWidth: .infinity)
        }
        .buttonStyle(.spectraPill)
    }
}

// MARK: - Result

/// "Hide this action?" about one checkup: another may end and take its place on the screen meanwhile.
struct CheckupHideQuestion: Equatable {
    var action: CheckupAction
    var checkup: String

    /// Not once that checkup is old: nothing can be hidden in it any more.
    func isOpen(in store: CheckupStore) -> Bool { store.isCurrent(checkup) }
}

/// A checkup: what to do, what was not checked and why, what changed. An old one is only read: an address in it may
/// belong to another device by now.
struct CheckupResultView: View {
    /// The one opened from the list; nil is the last one.
    var id: String?
    @Binding var path: NavigationPath
    @Binding var resultAwaitedAfter: Set<String>?
    @Environment(CheckupStore.self) private var store
    @Environment(CheckupRunner.self) private var runner
    @Environment(StayRunner.self) private var stayRunner
    @Environment(Edition.self) private var edition
    @Environment(CheckupReminders.self) private var reminders
    @Environment(CheckupRechecker.self) private var rechecker
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var showsAll = false
    // What each question is about: the checkup on the screen may be another one by the time it is answered.
    @State private var hiding: CheckupHideQuestion?
    @State private var deleting: Checkup?
    @State private var answering: CheckupNetwork?
    /// Deleted here, so the way out is already chosen.
    @State private var isDeleted = false
    @State private var reporting: CheckupReportRequest?
    /// A report that is ready, until its sheet is gone and the share sheet can open.
    @State private var made: URL?
    @State private var shareItem: ShareItem?
    @State private var locked: Feature?
    @State private var showsReminders = false

    private var checkup: Checkup? { store.checkup(id) }
    private var asksToHide: Bool { hiding?.isOpen(in: store) ?? false }
    private var isCurrent: Bool { checkup.map(store.isCurrent) ?? false }

    var body: some View {
        SpectraList {
            if let checkup {
                if !isCurrent { old(checkup) }
                verdict(checkup)
                comparison(checkup)
                actions(checkup)
                fixed(checkup)
                unchecked(checkup)
                hidden(checkup)
                if isCurrent {
                    CheckupChecklistView(hasScreenLock: checkup.isDone(.phone) ? !checkup.actions.contains { $0.knownRule == .screenLockOff } : nil)
                }
                checked(checkup)
                network(checkup)
                // The last one has the reminders also when it is opened from the list, which is behind it then.
                if isCurrent {
                    Section {
                        if id == nil { NavigationLink("Past checkups", value: CheckupRoute.history) }
                        CheckupReminderRow { if reminders.isAvailable { showsReminders = true } else { locked = .checkupReminders } }
                    }
                }
            }
        }
        .sensoryFeedback(.success, trigger: rechecker.fixes)
        .onChange(of: rechecker.fixes) { AccessibilityNotification.Announcement(String(localized: "Fixed")).post() }
        .navigationTitle("Checkup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let checkup {
                ToolbarItem(placement: .primaryAction) { reportButton(checkup) }
            }
            // One that was not kept is not in the list to be deleted from.
            if let checkup, checkup.id != store.unsaved?.id {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Delete this checkup", systemImage: "trash", role: .destructive) { deleting = checkup }
                    } label: {
                        Label("Checkup menu", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(item: $reporting, onDismiss: { shareItem = made.map { ShareItem(url: $0) } }) { request in
            CheckupReportSheet(request: request) { made = $0 }
        }
        .shareSheet(item: $shareItem)
        .unlockSheet($locked)
        .checkupReminderSheet($showsReminders)
        .checkupDeletion($deleting) { checkup in
            isDeleted = true
            store.delete(checkup.id)
            if id == nil || store.latest == nil {
                path = NavigationPath([CheckupRoute.history])
            } else if !path.isEmpty {
                path.removeLast()
            }
        }
        // Gone for another reason.
        .onChange(of: checkup == nil) { _, isGone in
            if isGone, id != nil, !isDeleted { dismiss() }
        }
        // Not to come back if that checkup becomes the newest again.
        .onChange(of: asksToHide) { _, asks in
            if !asks { hiding = nil }
        }
        .confirmationDialog("Hide this action?", isPresented: Binding(get: { asksToHide }, set: { if !$0 { hiding = nil } }),
                            titleVisibility: .visible, presenting: hiding) { question in
            Button("Hide") { store.hide(question.action, in: question.checkup) }
        } message: { question in
            if question.action.knownRule.map(CheckupRules.isHiddenEverywhere) == true {
                Text("It will not affect the result on any network. It returns by itself if it becomes more urgent.")
            } else {
                Text("It will not affect the result on this network. It returns by itself if it becomes more urgent or another device gets the same problem.")
            }
        }
        .confirmationDialog("Is this your network?", isPresented: Binding(get: { answering != nil }, set: { if !$0 { answering = nil } }),
                            titleVisibility: .visible, presenting: answering) { network in
            Button("Yes, it is mine") { store.answer(own: true, for: network) }
            Button("No, someone else's") { store.answer(own: false, for: network) }
        } message: { _ in
            Text("Your own is the one you look after: at home or in your office. In a hotel, a café or at friends' it is someone else's.")
        }
    }

    private func reportButton(_ checkup: Checkup) -> some View {
        let isOpen = edition.allows(.checkupReport)
        return Button {
            guard isOpen else { return locked = .checkupReport }
            made = nil
            reporting = CheckupReportRequest(checkup: checkup, comparison: store.comparison(of: checkup))
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.and.arrow.up").accessibilityLabel(Text("Share report"))
                if !isOpen { Edition.LockBadge() }
            }
        }
    }

    // MARK: An old one

    private func old(_ checkup: Checkup) -> some View {
        Section {
            Text(CheckupTexts.note(checkup))
            Button { checkAgain(opensResult: true) } label: {
                Text("Check up now").frame(maxWidth: .infinity)
            }
            .buttonStyle(.spectraMain)
            .disabled(runner.isRunning || stayRunner.isRunning)
        }
    }

    // MARK: Verdict and changes

    private func verdict(_ checkup: Checkup) -> some View {
        let verdict = CheckupRules.verdict(checkup)
        return Section {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                CheckupVerdictSign(verdict: verdict)
                    .font(.title2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(CheckupTexts.verdict(verdict)).font(.title3.weight(.semibold))
                    Text(CheckupTexts.time(checkup)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                    // What was left out is named once, with its reason, in its own section.
                    Text("Checked \(checkup.checkedCount) of \(CheckupBlock.allCases.count)").font(.subheadline)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            if let progress = store.progress(of: checkup) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(CheckupTexts.progress(progress)).font(.subheadline)
                    ProgressView(value: Double(progress.fixed), total: Double(progress.found))
                        .tint(SpectraStyle.accentText)
                        .accessibilityHidden(true)
                    if let since = CheckupTexts.since(progress) {
                        Text(since).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            if checkup.knownPlace == .foreign {
                Text("On someone else's network the usual checkup looks only at your connection, Bluetooth and the phone itself. To look for cameras, choose “Hotel or rental”.").font(.footnote)
            }
            if !checkup.isWorthSaving {
                Text("Nothing could be checked except the phone itself, so this checkup was not saved.").font(.footnote)
            }
        }
    }

    @ViewBuilder private func comparison(_ checkup: Checkup) -> some View {
        if let comparison = store.comparison(of: checkup), comparison.isWorthShowing {
            Section("Since the last checkup") {
                if comparison.hasNoChanges {
                    Text(CheckupTexts.comparison(comparison))
                } else {
                    // Closed: a long list would push what there is to do off the screen.
                    DisclosureGroup {
                        changes(String(localized: "Fixed"), comparison.fixed)
                        changes(String(localized: "checkup.compare.new", defaultValue: "New"), comparison.new)
                        changes(CheckupTexts.gone(isCurrent: isCurrent), comparison.gone)
                    } label: {
                        Text(CheckupTexts.comparison(comparison))
                    }
                }
            }
        }
    }

    @ViewBuilder private func changes(_ title: String, _ changes: [CheckupChange]) -> some View {
        if !changes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(SpectraStyle.secondaryText)
                ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                    Text(CheckupTexts.title(change)).font(.subheadline)
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Actions

    /// What another look at one finding has found put right.
    @ViewBuilder private func fixed(_ checkup: Checkup) -> some View {
        if let fixes = checkup.fixed?.filter({ $0.action.knownRule != nil }), !fixes.isEmpty {
            Section("Fixed") {
                ForEach(fixes) { fix in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(SpectraStyle.accentText).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(CheckupTexts.title(fix))
                            Text("Checked: \(CheckupTexts.time(fix.date))").font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder private func actions(_ checkup: Checkup) -> some View {
        let (shown, more) = CheckupRules.pick(CheckupRules.visible(checkup))
        if !shown.isEmpty {
            Section("What to fix") {
                ForEach(showsAll ? shown + more : shown) { action in
                    CheckupActionRow(action: action, checkup: checkup, path: $path, hide: isCurrent ? { hiding = CheckupHideQuestion(action: action, checkup: checkup.id) } : nil)
                }
                if !more.isEmpty {
                    Button { withAnimation { showsAll.toggle() } } label: {
                        if showsAll { Text("Show fewer") } else { Text("\(more.count) more") }
                    }
                }
            }
        }
    }

    @ViewBuilder private func hidden(_ checkup: Checkup) -> some View {
        let actions = CheckupRules.hidden(checkup)
        if !actions.isEmpty {
            Section {
                DisclosureGroup("Hidden by you: \(actions.count)") {
                    ForEach(actions) { action in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(CheckupTexts.title(action))
                            if isCurrent {
                                Button("Show again") { store.unhide(action, in: checkup.id) }
                                    .buttonStyle(.borderless)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    // MARK: Blocks

    @ViewBuilder private func unchecked(_ checkup: Checkup) -> some View {
        let blocks = checkup.unchecked
        if !blocks.isEmpty {
            let reasons = blocks.compactMap { checkup.state($0)?.why }
            Section("Not checked") {
                ForEach(blocks, id: \.self) { block in
                    let reason = checkup.state(block)?.why
                    let why = reason.map(CheckupTexts.reason) ?? ""
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CheckupTexts.block(block))
                        Text(why).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                        // The devices and the ports open to the internet need the same access: it is asked for once.
                        if isCurrent, reason == .noPermission, block != .forwarding || checkup.state(.devices)?.why != .noPermission, let hint = CheckupTexts.hint(block) {
                            Text(hint).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                        }
                        ForEach(CheckupTexts.notes(block, isDone: false), id: \.self) { note in
                            Text(note).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(CheckupTexts.block(block)): not checked. \(why)"))
                }
                if isCurrent, reasons.contains(.noPermission), let settings = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") { openURL(settings) }
                }
                if isCurrent, reasons.contains(where: \.isWorthRetrying) {
                    Button("Check again") { checkAgain(opensResult: false) }
                        .disabled(runner.isRunning || stayRunner.isRunning)
                }
            }
        }
    }

    /// The same as the button on the card: the run is shown at the top of the tab.
    private func checkAgain(opensResult: Bool) {
        resultAwaitedAfter = opensResult ? Set((store.checkups + [store.unsaved].compactMap(\.self)).map(\.id)) : nil
        Task {
            var way = NavigationPath()
            if await !runner.startIfReady() { way.append(CheckupRoute.preparation) }
            path = way
        }
    }

    @ViewBuilder private func checked(_ checkup: Checkup) -> some View {
        let blocks = CheckupBlock.allCases.filter(checkup.isDone)
        if !blocks.isEmpty {
            Section("What was checked") {
                ForEach(blocks, id: \.self) { block in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(SpectraStyle.accentText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(CheckupTexts.block(block))
                                .accessibilityLabel(Text("\(CheckupTexts.block(block)): checked"))
                            ForEach(CheckupTexts.notes(block, isDone: true), id: \.self) { note in
                                Text(note).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Network

    @ViewBuilder private func network(_ checkup: Checkup) -> some View {
        if let network = checkup.network {
            let was = checkup.knownPlace == .own
            let own = isCurrent ? store.known(network)?.own ?? was : was
            Section {
                if let ssid = network.ssid { Text("Wi‑Fi “\(ssid)”") }
                HStack {
                    if own { Text("Your network") } else { Text("Someone else's network") }
                    if isCurrent, network.isRecognisable {
                        Spacer()
                        Button("Change") { answering = network }
                            .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Network")
            } footer: {
                Group {
                    if isCurrent, !network.isRecognisable {
                        Text(CheckupTexts.nameless(runner.access.location))
                    } else if own != was {
                        Text("The new answer applies from the next checkup.")
                    }
                }
                .footerText()
            }
        }
    }
}

// MARK: - One action

/// Title and urgency; opened, it says why and how, and leads to the place where it is done.
private struct CheckupActionRow: View {
    var action: CheckupAction
    var checkup: Checkup
    @Binding var path: NavigationPath
    /// Nil in an old checkup: nothing there leads to a device or hides an action.
    var hide: (() -> Void)?

    @Environment(LANScanner.self) private var lan
    @Environment(BLEScanner.self) private var ble
    @Environment(TabOpener.self) private var tabs
    @Environment(CheckupRunner.self) private var runner
    @Environment(StayRunner.self) private var stayRunner
    @Environment(CheckupRechecker.self) private var rechecker

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text("Why it matters").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(CheckupTexts.why(action)).font(.subheadline)
                Text("How to fix").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(Array(CheckupTexts.steps(action, place: checkup.knownPlace).enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "\(index + 1).").monospacedDigit().foregroundStyle(SpectraStyle.secondaryText)
                        Text(step)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
                if let hide {
                    if let rule = action.knownRule, CheckupRecheck.isPossible(rule) { again(rule) }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) { buttons(hide) }
                        VStack(alignment: .leading, spacing: 4) { buttons(hide) }
                    }
                    // Borderless: in a List row any other style makes the whole row press them all.
                    .buttonStyle(.borderless)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        } label: {
            let weight = action.knownWeight ?? .tip
            let title = CheckupTexts.title(action)
            VStack(alignment: .leading, spacing: 3) {
                MarkedText(text: Text(CheckupTexts.weight(weight)), symbol: weight.sign.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(weight.color)
                Text(title).foregroundStyle(Color.primary)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(CheckupTexts.weight(weight)). \(title)"))
        }
    }

    /// Looks at this finding alone. What came of it stays under the steps; once fixed, the action leaves the list.
    @ViewBuilder private func again(_ rule: CheckupRule) -> some View {
        if rechecker.isRunning(rule, in: checkup.id) {
            HStack(spacing: 8) {
                ProgressView()
                Text("Checking…").font(.subheadline).foregroundStyle(SpectraStyle.secondaryText)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
        } else {
            if let note = rechecker.note(rule, in: checkup.id) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CheckupTexts.recheck(note.outcome, of: rule)).font(.subheadline.weight(.medium))
                    Text("Checked: \(CheckupTexts.time(note.at))").font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
            Button { rechecker.check(rule, in: checkup.id) } label: {
                // Not a Label: a List widens its icon and moves the line under the row to its title.
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise").accessibilityHidden(true)
                    Text("Check again")
                }
            }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
            .disabled(rechecker.running != nil || runner.isRunning || stayRunner.isRunning)
        }
    }

    @ViewBuilder private func buttons(_ hide: @escaping () -> Void) -> some View {
        Group {
            switch target {
            case .devices(let rule): Button("Show devices") { path.append(CheckupRoute.devices(rule, of: checkup.id)) }
            case .device(let ip): Button("Open the device") { path.append(CheckupRoute.device(ip: ip)) }
            case .router(let ip): Button("Open the router") { path.append(CheckupRoute.device(ip: ip)) }
            case .connection: Button("Open Connection") { path.append(CheckupRoute.connection) }
            case .tag(let id): Button("Open the tag") { path.append(CheckupRoute.tag(id)) }
            case .bluetooth: Button("Open Bluetooth") { tabs.wanted = .bluetooth }
            case .lan: Button("Open LAN") { tabs.wanted = .lan }
            case nil: EmptyView()
            }
            Button("Hide", action: hide)
        }
        .frame(minHeight: 44)
    }

    private enum Target {
        case devices(CheckupRule), device(ip: String), router(ip: String), connection, tag(UUID), bluetooth, lan
    }

    private var target: Target? {
        guard let rule = action.knownRule else { return nil }
        switch rule {
        case .wifiOpen, .wifiWep, .wifiWpa1, .portForwards, .tr069, .routerUpnp, .routerHttp:
            guard let router = lan.gateway, lan.isStill(on: checkup.network) else { return .lan }
            return .router(ip: router.ipAddress)
        case .httpsIntercepted, .dnsSubstituted, .dnsLocal, .dnsInvents: return .connection
        case .trackerFollows:
            let prints = Set(action.subjects.flatMap(\.prints))
            let tag = TrackerDetector.trackers(in: Array(ble.devices.values), now: .now)
                .first { $0.assessment.level == .alert && prints.contains(CheckupTag($0.assessment).fingerprint) }
            return tag.map { .tag($0.device.id) } ?? .bluetooth
        case .trackerLost, .trackerNearby: return .bluetooth
        case .reviewDevices: return .lan
        case .screenLockOff, .wifiOpenForeign, .oldPatch, .usbDebugging: return nil
        case .internetDanger, .adb, .telnet, .guestShares, .redis, .suspiciousDevice, .newDevice, .internetOpen, .remoteAccess,
             .dataServices, .camera, .ftp:
            if action.subjects.count > 1 { return .devices(rule) }
            guard let device = action.subjects.first.flatMap({ lan.device(for: $0, on: checkup.network) }) else { return .lan }
            return .device(ip: device.ipAddress)
        }
    }
}

/// The devices of one action. One that is gone from the list leads to the LAN tab. Once another checkup has ended, this
/// one is old and only read: the address may be another device's by now.
private struct CheckupDevicesView: View {
    var rule: CheckupRule
    var id: String
    @Binding var path: NavigationPath
    @Environment(CheckupStore.self) private var store
    @Environment(LANScanner.self) private var lan
    @Environment(TabOpener.self) private var tabs

    var body: some View {
        SpectraList {
            if let checkup = store.checkup(id), let action = checkup.actions.first(where: { $0.knownRule == rule }) {
                ForEach(Array(action.subjects.enumerated()), id: \.offset) { _, subject in
                    if store.isCurrent(checkup) {
                        let device = lan.device(for: subject, on: checkup.network)
                        Button {
                            if let device { path.append(CheckupRoute.device(ip: device.ipAddress)) } else { tabs.wanted = .lan }
                        } label: {
                            HStack(spacing: 14) {
                                row(subject, isMissing: lan.isMissing(subject, on: checkup.network))
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(SpectraStyle.secondaryText)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                    } else {
                        row(subject, isMissing: false).accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle("Devices on the network")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ subject: CheckupSubject, isMissing: Bool) -> some View {
        HStack(spacing: 14) {
            DeviceArtView(art: subject.kind.flatMap(DeviceArt.init) ?? .unknown)
            VStack(alignment: .leading, spacing: 2) {
                Text(subject.title).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                if isMissing {
                    Text("Not on the network now").font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                } else if subject.name != nil, let ip = subject.ip {
                    Text(ip).font(.footnote.monospacedDigit()).foregroundStyle(SpectraStyle.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Pieces

/// A sign and a word close together: a `Label` in a list keeps the sign in a wide column.
struct MarkedText: View {
    var text: Text
    var symbol: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            text
        }
    }
}

private extension CheckupReason {
    /// Another run may get further. Without access, on someone else's network or on a cable it would not.
    var isWorthRetrying: Bool {
        switch self {
        case .noPermission, .foreignNetwork, .wired, .unsupported: false
        default: true
        }
    }
}

extension LANScanner {
    /// The list may be of another network by now: the same address there is another device.
    func isStill(on network: CheckupNetwork?) -> Bool {
        guard LANNetwork(ssid: network?.ssid).agrees(with: LANNetwork(ssid: lastFinish?.ssid)) else { return false }
        guard let was = network?.gateway, let now = gateway?.macAddress?.description else { return network?.subnet == subnetInfo?.networkLabel }
        return was == now
    }

    func device(for subject: CheckupSubject, on network: CheckupNetwork?) -> LANDevice? {
        guard isStill(on: network) else { return nil }
        let devices = sortedDevices
        return CheckupRules.index(of: subject.prints, in: devices.map(\.fingerprints)).map { devices[$0] }
    }

    /// The device is not on the network now. Only a scan of that network since the app was opened can tell.
    func isMissing(_ subject: CheckupSubject, on network: CheckupNetwork?) -> Bool {
        lastScanDate != nil && lastFinish?.isWhole == true && isStill(on: network) && device(for: subject, on: network) == nil
    }
}
