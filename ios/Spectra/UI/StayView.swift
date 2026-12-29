import SwiftUI
import UIKit

/// The check of a hotel room or a rented flat, whole on one page: what will be looked at and the consent, the run, the
/// result. From a finding nothing leads to the device: neither its address nor a stream is to be opened from here.
struct StayView: View {
    @Binding var path: NavigationPath
    @Environment(StayStore.self) private var store
    @Environment(StayRunner.self) private var runner
    @Environment(CheckupRunner.self) private var checkup
    @Environment(\.scenePhase) private var scenePhase
    /// The result is on the screen, and another check is wanted.
    @State private var next: Next?
    @State private var asksToDelete = false

    private enum Next { case again, newPlace }

    /// What takes the place of a result further down: the preparation, then the run.
    private enum Top: Equatable { case before(Next), run(Int) }

    private var top: Top? { runner.current.map(Top.run) ?? next.map(Top.before) }

    var body: some View {
        SpectraList {
            if runner.isRunning {
                run
                StayRoomView()
            } else if next == nil, let stay = store.latest {
                StayResultView(stay: stay, again: { next = .again }, newPlace: { next = .newPlace }, toCheckup: { path = NavigationPath() })
            } else {
                preparation
            }
        }
        .raisesTop(on: top)
        .navigationTitle("Hotel or rental")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.isLatestSaved, !runner.isRunning, next == nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Delete this check", systemImage: "trash", role: .destructive) { asksToDelete = true }
                    } label: {
                        Label("Checkup menu", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .confirmationDialog("Delete this check?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let stay = store.latest else { return }
                store.delete(stay.id)
                if !path.isEmpty { path.removeLast() }
            }
        } message: {
            Text("The result and the marks of the room are erased.")
        }
        // Again on the way back from Settings: the person may have joined the network there.
        .task(id: scenePhase) {
            if scenePhase == .active { await runner.prepare() }
        }
        .onChange(of: next) { _, next in
            if next != nil { Task { await runner.prepare() } }
        }
        .onChange(of: runner.isRunning, initial: true) { _, isRunning in
            if isRunning { next = nil }
        }
    }

    // MARK: Before

    @ViewBuilder private var preparation: some View {
        Section {
            Text("Spectra looks at what is visible on the Wi‑Fi and which tags are nearby. It cannot find everything, so look around the room too.")
                .id(ScreenTop.id)
            if runner.hasNetwork, let ssid = runner.link?.ssid { Text("Wi‑Fi “\(ssid)”").font(.body.weight(.medium)) }
        } footer: {
            Text("Keep Spectra open until the checkup ends: it stops when the app goes to the background.")
                .footerText()
        }
        if runner.hasNetwork {
            Section {
                button(Text("Check this network and Bluetooth"), isMain: true) { start(withNetwork: true) }
            } footer: {
                Text("Spectra asks the devices on this network what they are, without passwords or video. If the network's rules forbid this, choose “Bluetooth only”.")
                    .footerText()
            }
        }
        Section {
            button(runner.hasSensor ? Text("Bluetooth and the sensor") : Text("Bluetooth only"), isMain: !runner.hasNetwork) { start(withNetwork: false) }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if runner.hasSensor { Text("The sensor listens for devices nearby that keep sending. It does not join this network.") }
                if runner.link != nil, !runner.hasNetwork { Text("To look for cameras, join the Wi‑Fi of this place.") }
            }
            .footerText()
        }
        StayLimitsView()
    }

    private func button(_ title: Text, isMain: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title.multilineTextAlignment(.center).padding(.vertical, 6).frame(maxWidth: .infinity)
        }
        .buttonStyle(SpectraPillStyle(isMain: isMain))
        // One of the two at a time.
        .disabled(runner.isAsking || checkup.isRunning)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    private func start(withNetwork: Bool) { runner.start(withNetwork: withNetwork, inSamePlace: next != .newPlace) }

    // MARK: Meanwhile

    private var run: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: runner.progress).tint(SpectraStyle.accentText)
                Text(StayTexts.step(runner.step)).font(.subheadline)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .id(ScreenTop.id)
            Button("Stop") { runner.stop() }
        }
    }
}

// MARK: - Result

private struct StayResultView: View {
    var stay: Stay
    var again: () -> Void
    var newPlace: () -> Void
    var toCheckup: () -> Void
    @Environment(StayStore.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        verdict
        let findings = StayRules.visible(stay)
        if !findings.isEmpty {
            Section {
                ForEach(findings) { StayFindingRow(finding: $0, stay: stay.id) }
            } footer: {
                Group {
                    if StayRules.hasSeveralCameras(stay) { Text(StayTexts.several) }
                }
                .footerText()
            }
            // A row remembers whether it was opened, and another check numbers its findings anew.
            .id(stay.id)
        }
        StayRoomView()
        unchecked
        StayLimitsView(hasAir: stay.isDone(.air))
        Section {
            Button("Check again", action: again)
            Button("New place", action: newPlace)
            Button("The usual checkup", action: toCheckup)
        }
    }

    private var verdict: some View {
        let verdict = StayRules.verdict(stay)
        return Section {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                StayVerdictSign(verdict: verdict)
                    .font(.title2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(StayTexts.verdict(verdict)).font(.title3.weight(.semibold))
                    Text(CheckupTexts.time(stay.finished)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                    if let ssid = stay.network?.ssid { Text("Wi‑Fi “\(ssid)”").font(.subheadline) }
                    if let rest = StayTexts.rest(verdict) { Text(rest).font(.subheadline) }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            if let seen = StayTexts.seen(stay) { Text(seen).font(.subheadline) }
            if let coverage = StayTexts.coverage(stay) { Text(coverage).font(.subheadline) }
        }
    }

    @ViewBuilder private var unchecked: some View {
        let blocks = stay.unchecked
        if !blocks.isEmpty {
            Section("Not checked") {
                ForEach(blocks, id: \.self) { block in
                    let reason = stay.state(block)?.stayReason
                    let why = reason.map(StayTexts.reason) ?? ""
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StayTexts.block(block))
                        Text(why).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                        if reason == .noPermission, let hint = StayTexts.hint(block) {
                            Text(hint).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(StayTexts.block(block)): not checked. \(why)"))
                }
                if blocks.contains(where: { stay.state($0)?.stayReason == .noPermission }), let settings = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") { openURL(settings) }
                }
            }
        }
    }
}

/// What it is, why it is here, and what to do. Only to be read: no link, no menu, nothing to connect with.
private struct StayFindingRow: View {
    var finding: StayFinding
    var stay: String
    @Environment(StayStore.self) private var store
    @State private var showsSteps: Bool

    init(finding: StayFinding, stay: String) {
        self.finding = finding
        self.stay = stay
        _showsSteps = State(initialValue: StayTexts.opensSteps(finding))
    }

    var body: some View {
        let weight = finding.knownWeight ?? .note, title = StayTexts.title(finding)
        VStack(alignment: .leading, spacing: 4) {
            MarkedText(text: Text(StayTexts.weight(weight)), symbol: weight == .note ? "info.circle" : "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(weight == .note || finding.isExplained ? AnyShapeStyle(SpectraStyle.secondaryText) : AnyShapeStyle(SpectraStyle.caution))
            Text(verbatim: title).font(.body.weight(.semibold))
            if !details(title).isEmpty { Text(verbatim: details(title)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText) }
            ForEach(StayTexts.reasons(finding), id: \.self) { Text($0).font(.subheadline) }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        DisclosureGroup("What to do", isExpanded: $showsSteps) { StayStepsView(steps: StayTexts.steps(finding)) }
        Toggle("Sorted out", isOn: Binding(get: { finding.isExplained }, set: { store.explain(finding.id, in: stay, $0) }))
            .accessibilityHint(Text(verbatim: title))
    }

    private func details(_ title: String) -> String {
        [finding.maker, finding.ip, finding.rate.map(Bitrate.text)].compactMap(\.self).filter { $0 != title }.joined(separator: " · ")
    }
}

private struct StayStepsView: View {
    var steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(index + 1).").monospacedDigit().foregroundStyle(SpectraStyle.secondaryText)
                    Text(step)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

/// What an app cannot see: the person looks and marks it.
private struct StayRoomView: View {
    @Environment(StayStore.self) private var store

    var body: some View {
        Section("Look around the room yourself") {
            ForEach(StayRoomItem.allCases, id: \.self) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(StayTexts.room(item))
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { marks(item) }
                        VStack(alignment: .leading, spacing: 8) { marks(item) }
                    }
                    if store.mark(item) == .odd {
                        Text("What to do").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        StayStepsView(steps: StayTexts.steps(item))
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder private func marks(_ item: StayRoomItem) -> some View {
        mark(item, .ok, "eye")
        mark(item, .odd, "questionmark.circle")
    }

    /// Tapped again, it takes the mark off.
    private func mark(_ item: StayRoomItem, _ state: StayMark.State, _ symbol: String) -> some View {
        let isOn = store.mark(item) == state
        return Button { store.mark(item, isOn ? nil : state) } label: {
            MarkedText(text: Text(StayTexts.mark(state)), symbol: isOn ? symbol + ".fill" : symbol)
                .font(.subheadline.weight(isOn ? .semibold : .regular))
                // Grey looked switched off. Marked, it is filled.
                .foregroundStyle(isOn ? SpectraStyle.card : SpectraStyle.accentText)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(isOn ? AnyShapeStyle(state == .odd ? SpectraStyle.caution : SpectraStyle.accentText) : AnyShapeStyle(.fill.tertiary), in: .capsule)
                .contentShape(.capsule)
        }
        // Borderless: in a List row any other style fires together with its neighbour.
        .buttonStyle(.borderless)
        .accessibilityHint(Text(StayTexts.room(item)))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Always open: what a quiet result says nothing about.
private struct StayLimitsView: View {
    /// The sensor has taken part in what is on the screen.
    var hasAir = false
    @Environment(StayRunner.self) private var runner

    var body: some View {
        Section("What this cannot find") {
            ForEach(StayTexts.limits(hearsOnly24: hasAir && runner.hearsOnly24), id: \.self) { Text($0).font(.subheadline) }
        }
    }
}

/// Neither red nor green, and no check mark: this check promises nothing.
struct StayVerdictSign: View {
    var verdict: StayVerdict

    var body: some View {
        switch verdict {
        case .look, .check: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SpectraStyle.caution)
        case .partial: Image(systemName: "questionmark.circle.fill").foregroundStyle(SpectraStyle.secondaryText)
        case .quiet: Image(systemName: "magnifyingglass").foregroundStyle(SpectraStyle.secondaryText)
        }
    }
}

// MARK: - On the tab

/// The way to it, under the card of the checkup.
struct StayRow: View {
    @Environment(StayStore.self) private var store
    @Environment(StayRunner.self) private var runner

    var body: some View {
        NavigationLink(value: CheckupRoute.stay) {
            HStack(spacing: 12) {
                sign
                    .font(.title3)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hotel or rental").font(.body.weight(.semibold))
                    Text(detail).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                    if runner.isRunning { ProgressView(value: runner.progress).tint(SpectraStyle.accentText) }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var sign: some View {
        if !runner.isRunning, let stay = store.latest {
            StayVerdictSign(verdict: StayRules.verdict(stay))
        } else {
            Image(systemName: "bed.double").foregroundStyle(SpectraStyle.accentText)
        }
    }

    private var detail: String {
        if runner.isRunning { return StayTexts.step(runner.step) }
        guard let stay = store.latest else { return String(localized: "Look for cameras and tags") }
        return "\(StayTexts.verdict(StayRules.verdict(stay))) · \(CheckupTexts.time(stay.finished))"
    }
}
