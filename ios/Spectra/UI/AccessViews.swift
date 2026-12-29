import SwiftUI

extension InternetAccess {
    var title: String {
        switch self {
        case .full: linkText("Full access")
        case .filtered: linkText("Some services blocked")
        case .whitelistOnly: linkText("Allow-list only")
        case .none: linkText("No access")
        }
    }

    var detail: String {
        switch self {
        case .full: linkText("Foreign sites open, and so do services that are often blocked.")
        case .filtered: linkText("The internet works, but services that are often blocked do not open.")
        case .whitelistOnly: linkText("Only sites from the provider's allow-list open. The rest of the internet does not answer.")
        case .none: linkText("Neither foreign sites nor allow-listed ones answer.")
        }
    }

    /// A real signal's colours, the same in light and dark: the lamps sit in a dark housing either way.
    fileprivate var lamp: Color {
        switch self {
        case .full: Color(hex: 0x30D158)
        case .filtered, .whitelistOnly: Color(hex: 0xFFC400)
        case .none: Color(hex: 0xFF3B30)
        }
    }
}

/// Three lamps in a dark housing, one lit: green for the open internet, yellow for blocked services or an allow-list,
/// red for nothing. An unlit lamp keeps a dim tint of its own colour, so all three read as lamps.
struct TrafficLight: View {
    var access: InternetAccess?
    var lamp: CGFloat = 12

    var body: some View {
        VStack(spacing: lamp * 0.3) {
            // Blocked services and an allow-list share the yellow lamp; the title tells them apart.
            ForEach([InternetAccess.none, .whitelistOnly, .full], id: \.self) { state in
                let lit = access?.lamp == state.lamp
                Circle()
                    .fill(state.lamp.opacity(lit ? 1 : 0.22))
                    .frame(width: lamp, height: lamp)
                    .shadow(color: lit ? state.lamp.opacity(0.9) : .clear, radius: lamp * 0.45)
            }
        }
        .padding(lamp * 0.4)
        .background(Color(hex: 0x26282C), in: .rect(cornerRadius: lamp * 0.7))
        // The title next to it says the same in words.
        .accessibilityHidden(true)
    }
}

/// The verdict with its lamp, and the sites behind it.
struct AccessSection: View {
    var report: AccessReport

    var body: some View {
        Section {
            HStack(spacing: 14) {
                TrafficLight(access: report.verdict)
                VStack(alignment: .leading, spacing: 3) {
                    Text(report.verdict.title)
                        .font(.headline)
                    Text(report.verdict.detail)
                        .font(.caption)
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if report.verdict == .filtered {
                        Text(String(format: linkText("Not opening: %@"), report.unreachable.joined(separator: ", ")))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(SpectraStyle.caution)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            DisclosureGroup("Sites asked") {
                ForEach(report.open) { ReachRow(reach: $0, note: nil) }
                ForEach(report.blocked ?? []) { ReachRow(reach: $0, note: linkText("often blocked")) }
                ForEach(report.listed) { ReachRow(reach: $0, note: linkText("allow-list")) }
            }
        } header: {
            Text("Access")
        } footer: {
            Text("Large foreign sites, services that are often blocked, and sites from the Russian allow-list are asked over HTTPS. Two often-blocked services that do not open mean the connection is filtered.")
                .footerText()
        }
    }
}

private struct ReachRow: View {
    var reach: ResourceReach
    var note: String?

    var body: some View {
        LabeledContent {
            Text(reach.ok ? millis(reach.millis ?? 0) : linkText("No reply"))
                .foregroundStyle(reach.ok ? SpectraStyle.accentText : SpectraStyle.alertText)
                .monospacedDigit()
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(reach.host)
                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
        }
    }
}

/// The person's own sites as chips. Tap one to ask it; hold to remove it.
struct ResourcesSection: View {
    @Environment(ResourceWatch.self) private var watch
    @Environment(Edition.self) private var edition
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var locked: Feature?
    @State private var newSite = ""
    @State private var rejected = false
    @State private var adding = false
    @FocusState private var editing: Bool

    var body: some View {
        Section {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(watch.hosts, id: \.self) { host in
                    ResourceChip(
                        host: host, reach: watch.results[host], checking: watch.checking.contains(host),
                        check: { watch.check(host) }, remove: { watch.remove(host) }
                    )
                }
                Button {
                    adding.toggle()
                    editing = adding
                } label: {
                    Image(systemName: adding ? "minus" : "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(SpectraStyle.accentText)
                        .frame(width: 40, height: 40)
                        .overlay { Circle().strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
                        .contentShape(.circle)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(adding ? Text("Cancel") : Text("Add a site"))
            }
            .bareRow()
            if adding {
                HStack(spacing: 8) {
                    TextField("Add a site, like youtube.com", text: $newSite)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .focused($editing)
                        .onSubmit(add)
                        .onChange(of: newSite) { _, _ in rejected = false }
                    if !newSite.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button("Add", action: add)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(SpectraStyle.accentText)
                            .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(SpectraStyle.card, in: .rect(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(rejected ? SpectraStyle.alert : Color.primary.opacity(0.1))
                }
                .bareRow()
            }
            if rejected {
                Text("That is not a site name, or it is already in the list.")
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.alertText)
                    .padding(.leading, 14)
                    .bareRow()
            }
            if !watch.missingDefaults.isEmpty, fits(watch.hosts.count + watch.missingDefaults.count) {
                Button("Restore standard sites", systemImage: "arrow.uturn.backward") { watch.restoreDefaults() }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(SpectraStyle.accentText)
                    .buttonStyle(.borderless)
                    .bareRow()
            }
        } header: {
            let row = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
            row {
                HStack {
                    Text("Site availability")
                    if let limit = edition.siteLimit {
                        Text("\(min(watch.hosts.count, limit)) of \(limit)")
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                }
                if !textSize.isAccessibilitySize { Spacer() }
                if !watch.hosts.isEmpty {
                    Button("Check all") { watch.checkAll() }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(watch.isChecking ? AnyShapeStyle(.tertiary) : AnyShapeStyle(SpectraStyle.accentText))
                        .disabled(watch.isChecking)
                }
            }
        } footer: {
            Text("Tap a site to check it, hold to remove. Asked over HTTPS without loading the page.")
                .footerText()
        }
        .unlockSheet($locked)
    }

    /// Whether a list of `count` sites is within what the edition allows.
    private func fits(_ count: Int) -> Bool { edition.siteLimit.map { count <= $0 } ?? true }

    private func add() {
        let text = newSite
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        // Sites kept from before the limit stay; only a new one needs room.
        guard fits(watch.hosts.count + 1) else {
            editing = false
            locked = .unlimitedSites
            return
        }
        if watch.add(text) {
            newSite = ""
            adding = false
            if let host = AccessCheck.normalize(text) { watch.check(host) }
        } else {
            rejected = true
        }
    }
}

private extension View {
    /// A row that lies on the page itself, without a card.
    func bareRow() -> some View {
        listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

private struct ResourceChip: View {
    var host: String
    var reach: ResourceReach?
    var checking: Bool
    var check: () -> Void
    var remove: () -> Void

    private var color: Color {
        guard let reach else { return SpectraStyle.secondaryText }
        return reach.ok ? Color(light: 0x2E9E6B, dark: 0x6CC79B) : SpectraStyle.alert
    }

    var body: some View {
        // A menu of its own per chip, not .contextMenu: inside one List row
        // SwiftUI handed a long press to the wrong chip and removed another site.
        Menu {
            Button("Check", systemImage: "arrow.clockwise", action: check)
            Button("Remove", systemImage: "trash", role: .destructive, action: remove)
        } label: {
            HStack(spacing: 6) {
                if checking {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Circle()
                        .fill(reach == nil ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(color))
                        .frame(width: 7, height: 7)
                }
                Text(host)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let reach, !checking, reach.ok, let time = reach.millis {
                    Text(millis(time))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .foregroundStyle(Color.primary)
            .background(SpectraStyle.card, in: .capsule)
            .overlay {
                Capsule().strokeBorder(reach?.ok == false && !checking ? SpectraStyle.alert.opacity(0.5) : Color.primary.opacity(0.1))
            }
            .contentShape(.capsule)
        } primaryAction: {
            check()
        }
        .menuStyle(.button)
        // A menu tints its label with the accent: the chip keeps plain text.
        .tint(.primary)
        // Borderless: in a List row any other style makes every chip fire at once.
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(host))
        .accessibilityValue(Text(reach.map { $0.ok ? linkText("Opens") : linkText("Does not open") } ?? ""))
    }
}
