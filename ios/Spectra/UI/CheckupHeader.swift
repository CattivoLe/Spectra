import SwiftUI

/// Where the checkup leads from the Checkup tab. A type of its own: a checkup's id is a UUID, and so is a summary's.
enum CheckupRoute: Hashable {
    /// `result` is the last checkup, whichever that is by then.
    case preparation, result, history
    /// One of the list, by its id.
    case checkup(String)
    /// The devices an action of the checkup is about, when there are several.
    case devices(CheckupRule, of: String)
    case device(ip: String)
    case tag(UUID)
    case connection
    /// The check of a hotel room.
    case stay
}

/// What the Checkup tab opens where its two columns stand side by side. The last result is there from the start, so it is
/// not opened over itself, and a tap in the list puts its page in place of the one before.
nonisolated enum CheckupColumns {
    static func path(opening page: some Hashable, over path: NavigationPath, sideBySide: Bool) -> NavigationPath {
        var next = sideBySide ? NavigationPath() : path
        if !sideBySide || page as? CheckupRoute != .result { next.append(page) }
        return next
    }

    /// The phone was opened: the result that was on the screen is the second column by itself.
    static func opened(_ path: NavigationPath) -> NavigationPath { isResult(path) ? NavigationPath() : path }

    /// The phone was folded: `readsResult` is whether the result was opened by the person and not only shown beside the list.
    static func folded(_ path: NavigationPath, readsResult: Bool) -> NavigationPath {
        path.isEmpty && readsResult ? NavigationPath([CheckupRoute.result]) : path
    }

    static func isResult(_ path: NavigationPath) -> Bool { path == NavigationPath([CheckupRoute.result]) }
}

/// What becomes of the wait for a result that was asked for from an old one. In step with awaitedResult in
/// CheckupHeader.kt.
nonisolated enum AwaitedResult {
    /// Nothing was asked for, or it is still on its way.
    case wait
    /// It is here and opens.
    case open
    /// It will not open any more: it came while the user was elsewhere, or it will not come.
    case drop

    /// `before` are the checkups there were when the new one was asked for, nil when none was: by them the new one is
    /// told even if the newest was deleted meanwhile. `isWatched`: the tab is in front with nothing else open on it.
    init(after before: Set<String>?, isUnderway: Bool, isWatched: Bool, latest: String?) {
        if let before, !isUnderway {
            self = isWatched && latest.map { !before.contains($0) } == true ? .open : .drop
        } else {
            self = .wait
        }
    }
}

/// What a tapped reminder does on the Checkup tab.
nonisolated enum ReminderLanding {
    /// The last result, with only the tab behind it.
    case result
    /// The last result, on top of what is open there: a window over the app may belong to one of those screens and would
    /// close with it, whatever was typed into it.
    case resultOnTop
    /// The tab itself.
    case tab
    /// The tab itself, once that window is closed.
    case tabLater
    /// It is there already.
    case stay

    /// `isAtResult`: nothing but the last result is open on the tab. `isResultOnTop`: an earlier tap has put it on top of
    /// something. `isCovered`: a window is over the app.
    init(isRunning: Bool, hasCheckup: Bool, isAtRoot: Bool, isAtResult: Bool, isResultOnTop: Bool, isCovered: Bool) {
        if isRunning || !hasCheckup {
            self = isAtRoot ? .stay : isCovered ? .tabLater : .tab
        } else {
            self = isAtResult || isCovered && isResultOnTop ? .stay : isCovered && !isAtRoot ? .resultOnTop : .result
        }
    }

    /// The window is closed: whether the tab itself is still wanted. Whoever has opened something else meanwhile stays there.
    static func isStillWanted(from opened: NavigationPath, now path: NavigationPath, on tab: RootView.Tab?) -> Bool {
        path == opened && tab == .checkup
    }
}

/// The checkup at the top of the Checkup tab: the scene and the card under it, as the first sections of the list.
struct CheckupHeader: View {
    var sideBySide: Bool
    var open: (CheckupRoute) -> Void

    @Environment(CheckupStore.self) private var store
    @Environment(CheckupRunner.self) private var runner
    @Environment(StayRunner.self) private var stayRunner
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var isStarting = false

    /// While a run goes on, what it has found so far.
    private var shown: Checkup? { runner.isRunning ? store.judge(runner.facts) : store.latest }

    var body: some View {
        let shown = shown
        Section {
            Button(action: openScene) {
                CheckupSceneView(layout: CheckupSceneLayout(shown, running: runner.isRunning), running: runner.isRunning)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text("Checkup"))
            .accessibilityValue(Text(store.latest.map { CheckupTexts.verdict(CheckupRules.verdict($0)) } ?? String(localized: "No checkup yet")))
            .accessibilityHint(store.latest == nil ? Text("Opens the preparation") : Text("Opens the last result"))
            .accessibilityAction(.default, openScene)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .id(ScreenTop.id)
        }
        .listSectionSpacing(6)

        Section {
            card
            if runner.isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: runner.progress)
                        .tint(SpectraStyle.accentText)
                    Text(CheckupTexts.step(runner.step))
                        .font(.caption)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
                .padding(.vertical, 4)
            } else if let checkup = store.latest, let line = lastLine(checkup) {
                Button { open(.result) } label: {
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(Color.primary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
            }
        }
        Section { StayRow(open: sideBySide ? { open(.stay) } : nil) }
    }

    /// Before the first checkup there is no result to open.
    private func openScene() {
        guard !runner.isRunning || store.latest != nil else { return }
        open(store.latest == nil ? .preparation : .result)
    }

    // MARK: The card

    private var card: some View {
        let row = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return row {
            HStack(spacing: 12) {
                sign
                    .font(.title2)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                words
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            button
        }
        .padding(.vertical, 4)
        // The line under the row starts at the sign, not at the text after it.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    @ViewBuilder private var sign: some View {
        if !runner.isRunning, let checkup = store.latest {
            CheckupVerdictSign(verdict: CheckupRules.verdict(checkup))
        } else {
            Image(systemName: "magnifyingglass").foregroundStyle(SpectraStyle.accentText)
        }
    }

    @ViewBuilder private var words: some View {
        if runner.isRunning {
            Text(String(localized: "checkup.running", defaultValue: "Checking…")).font(.body.weight(.semibold))
        } else if let checkup = store.latest {
            Button { open(.result) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(CheckupTexts.verdict(CheckupRules.verdict(checkup)))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                    Text(detail(checkup))
                        .font(.footnote)
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .multilineTextAlignment(.leading)
                    if let progress = store.progress(of: checkup) {
                        Text(CheckupTexts.progress(progress))
                            .font(.footnote)
                            .foregroundStyle(SpectraStyle.secondaryText)
                            .multilineTextAlignment(.leading)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.borderless)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("No checkup yet").font(.body.weight(.semibold))
                Text("Your network, connection, Bluetooth and this phone in one go")
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.secondaryText)
            }
        }
    }

    private func detail(_ checkup: Checkup) -> String {
        let time = CheckupTexts.time(checkup)
        switch CheckupRules.verdict(checkup) {
        case .act, .improve:
            // The progress says how many are left.
            if store.progress(of: checkup) != nil { return time }
            return String(localized: "\(time) · to fix: \(CheckupRules.fixes(checkup).count)")
        case .incomplete, .clear:
            return String(localized: "\(time) · checked \(checkup.checkedCount) of \(CheckupBlock.allCases.count)")
        }
    }

    /// The first thing to do, or what was not checked.
    private func lastLine(_ checkup: Checkup) -> String? {
        switch CheckupRules.verdict(checkup) {
        case .act, .improve:
            let actions = CheckupRules.fixes(checkup)
            guard let first = actions.first else { return nil }
            let title = CheckupTexts.title(first)
            return actions.count == 1 ? title : String(localized: "\(title) · \(actions.count - 1) more")
        case .incomplete: return String(localized: "Not checked: \(CheckupTexts.inline(checkup.unchecked))")
        case .clear: return nil
        }
    }

    private var button: some View {
        Button {
            if runner.isRunning { runner.stop() } else { start() }
        } label: {
            Group {
                if runner.isRunning {
                    Text("Stop")
                        .padding(.horizontal, 16)
                        .accessibilityLabel(Text("Stop the checkup"))
                } else if store.latest == nil {
                    Text(String(localized: "checkup.card.start", defaultValue: "Start"))
                        .padding(.horizontal, 16)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .frame(minWidth: 44)
                        .accessibilityLabel(Text("Repeat the checkup"))
                }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .spectraCapsule(isMain: !runner.isRunning && store.latest == nil)
        }
        // Borderless: in a List row any other style fires together with the words next to it.
        .buttonStyle(.borderless)
        // One of the two at a time.
        .disabled(stayRunner.isRunning)
        .fixedSize()
    }

    private func start() {
        guard !isStarting else { return }
        isStarting = true
        Task {
            defer { isStarting = false }
            if await !runner.startIfReady() { open(.preparation) }
        }
    }
}

/// The verdict's sign: a shape as well as a colour, and never green.
struct CheckupVerdictSign: View {
    var verdict: CheckupVerdict

    var body: some View {
        FindingMark(verdict.sign)
    }
}
