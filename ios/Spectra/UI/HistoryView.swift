import SwiftUI
import UniformTypeIdentifiers

/// How the saved sessions are grouped on screen.
enum HistoryGrouping: String, CaseIterable, Identifiable {
    case date, place
    var id: String { rawValue }
    var label: LocalizedStringKey { self == .date ? "By date" : "By place" }
    var systemImage: String { self == .date ? "calendar" : "mappin.and.ellipse" }
}

/// One tab's saved sessions: only the records of `area`, each session cut down to them. Pushed from the tab's
/// clock button; every tab has its own. A session is a section that opens onto its records, with no page between.
struct HistoryView: View {
    var area: HistoryArea
    @Environment(HistoryStore.self) private var history
    @Environment(Edition.self) private var edition
    @AppStorage("historyGrouping") private var grouping: HistoryGrouping = .date
    @AppStorage("autosaveHistory") private var autosave = true
    @State private var confirmClear = false
    @State private var showSettings = false
    /// The sessions open in the list. The newest starts open; every other stays folded until tapped.
    @State private var expanded: Set<UUID> = []
    @State private var openedNewest = false
    /// A session opened from the map.
    @State private var opened: UUID?
    @State private var shareItem: ShareItem?
    @State private var locked: Feature?
    /// Shows the sessions imported from another phone instead of this iPhone's own.
    @State private var importedShelf = false
    @State private var importing = false
    @State private var importResult: String?

    /// This tab's part of every saved session.
    private var all: [HistoryEntry] { history.entries.forArea(area) }

    private var hasImported: Bool { all.contains { $0.importedFrom != nil } }

    /// This shelf's sessions, all of them: what Clear removes.
    private var shelf: [HistoryEntry] {
        let imported = importedShelf && hasImported
        return all.filter { ($0.importedFrom != nil) == imported }
    }

    /// What the list shows. Sessions older than the edition shows stay saved.
    private var shown: [HistoryEntry] {
        guard let cutoff = edition.historyCutoff else { return shelf }
        return shelf.filter { $0.savedAt >= cutoff }
    }

    private var hiddenCount: Int { shelf.count - shown.count }

    /// The sessions in the order they are listed: newest first, or place by place.
    private var ordered: [HistoryEntry] {
        let newest = shown.sorted { $0.savedAt > $1.savedAt }
        guard grouping == .place else { return newest }
        var places: [String] = []
        for entry in newest where !places.contains(entry.placeName) { places.append(entry.placeName) }
        return places.flatMap { place in newest.filter { $0.placeName == place } }
    }

    private var showsMap: Bool { Edition.showsPlaces && grouping == .place && shown.contains(where: \.hasFix) }

    var body: some View {
        SwiftUI.Group {
            SwiftUI.Group {
                if showsMap {
                    Edition.HistoryMap(entries: shown, opened: $opened)
                } else {
                    sessionList
                }
            }
            .safeAreaInset(edge: .top) {
                if hasImported {
                    Picker("Shelf", selection: $importedShelf) {
                        Text("This iPhone").tag(false)
                        Text("Imported").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                }
            }
            .navigationTitle("History")
            .modifier(HistorySubtitle(text: area.title))
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
                guard case .success(let url) = result else { return }
                importHistory(from: url)
            }
            .alert(
                "Import",
                isPresented: Binding(get: { importResult != nil }, set: { if !$0 { importResult = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importResult ?? "")
            }
            .navigationDestination(item: $opened) { id in
                HistoryDetailView(id: id, area: area)
            }
            .confirmationDialog("Clear history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear history", role: .destructive) {
                    history.clear(imported: importedShelf && hasImported, area: area)
                    if !hasImported { importedShelf = false }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                if importedShelf && hasImported {
                    Text("Imported \(area.title) records are removed. Scans on this iPhone and other tabs stay.")
                } else {
                    Text("Saved \(area.title) records are removed. Other tabs keep theirs.")
                }
            }
            .sheet(isPresented: $showSettings) {
                HistorySettingsView(autosave: $autosave)
            }
            .shareSheet(item: $shareItem)
            .unlockSheet($locked)
            .toolbar { historyToolbar }
        }
    }

    @ToolbarContentBuilder
    private var historyToolbar: some ToolbarContent {
        if Edition.showsPlaces, !shown.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                groupingButton(.date)
            }
            ToolbarItem(placement: .topBarTrailing) {
                groupingButton(.place)
            }
            if #available(iOS 26, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Import…", systemImage: "square.and.arrow.down") { importing = true }
                if !shown.isEmpty {
                    HistoryExportMenu(entries: shown, shareItem: $shareItem, locked: $locked)
                }
                Divider()
                Button("Settings…", systemImage: "gearshape") { showSettings = true }
                if !shelf.isEmpty {
                    Divider()
                    Button("Clear history", systemImage: "trash", role: .destructive) {
                        confirmClear = true
                    }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }

    private func importHistory(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let added = history.importDocument(data) else {
            importResult = String(localized: "Could not read that file.")
            return
        }
        if added > 0 { importedShelf = true }
        importResult = added == 0
            ? String(localized: "Nothing new in that file.")
            : String(localized: "Imported \(added) scans.")
    }

    private func groupingButton(_ mode: HistoryGrouping) -> some View {
        let selected = grouping == mode
        return Button { grouping = mode } label: {
            Label(mode.label, systemImage: mode.systemImage)
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : SpectraStyle.secondaryText)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var sessionList: some View {
        SpectraList {
            ForEach(ordered) { entry in
                let isExpanded = expanded.contains(entry.id)
                Section {
                    if isExpanded { HistoryRows(entry: entry) }
                } header: {
                    SessionHeader(
                        entry: entry,
                        placeFirst: grouping == .place,
                        isExpanded: isExpanded,
                        shareItem: $shareItem,
                        locked: $locked,
                        openPlace: Edition.showsPlaces && entry.hasFix ? { opened = entry.id } : nil,
                        delete: { history.delete(entry.id, area: area) }
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if isExpanded { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
                        }
                    }
                } footer: {
                    Group {
                        if isExpanded { Text(entry.savedLine) }
                    }
                    .footerText()
                }
            }
            if hiddenCount > 0 {
                Section {
                    Button { locked = .fullHistory } label: {
                        HStack {
                            Label("Older sessions: \(hiddenCount)", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Edition.LockBadge()
                        }
                    }
                } footer: {
                    Text("Older sessions stay on this iPhone.")
                        .footerText()
                }
            }
        }
        .onAppear {
            guard !openedNewest else { return }
            openedNewest = true
            if let newest = ordered.first { expanded.insert(newest.id) }
        }
        .overlay {
            if shown.isEmpty, hiddenCount == 0 {
                ContentUnavailableView(
                    "Nothing saved",
                    systemImage: "clock.arrow.circlepath",
                    description: Text(autosave
                                      ? area.emptyHint
                                      : String(localized: "Autosave is off. Use the save button on a scan or a check to keep it here."))
                        .foregroundStyle(SpectraStyle.secondaryText)
                )
            }
        }
    }

}

/// The tab's name under the History title, where the system can show one.
private struct HistorySubtitle: ViewModifier {
    var text: String

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.navigationSubtitle(text)
        } else {
            content
        }
    }
}

/// The clock in a tab's top bar: that tab's saved sessions, pushed onto the tab's own stack.
struct HistoryButton: ToolbarContent {
    var area: HistoryArea
    @Binding var isPresented: Bool

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("History", systemImage: "clock.arrow.circlepath") { isPresented = true }
        }
    }
}

extension HistoryEntry {
    /// The place's name; empty when the session has none.
    var placeName: String { placeLabel ?? "" }

    var hasFix: Bool { latitude != nil && longitude != nil }

    fileprivate var hasRecords: Bool {
        !networks.isEmpty || !probes.isEmpty || !deauths.isEmpty || !lan.isEmpty || !bluetooth.isEmpty || !connections.isEmpty
    }

    /// The phone's own scans are stored with an English name, the same in every language.
    private var sourceName: String {
        source == "This iPhone" ? String(localized: "This iPhone") : source
    }

    var dayName: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(savedAt) { return String(localized: "Today") }
        if calendar.isDateInYesterday(savedAt) { return String(localized: "Yesterday") }
        return savedAt.formatted(.dateTime.weekday(.wide).month().day())
    }

    var savedLine: String {
        "\(sourceName) · \(savedAt.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// A session in the list: its day and place, how many records it holds, and what can be done with it.
private struct SessionHeader: View {
    var entry: HistoryEntry
    var placeFirst: Bool
    var isExpanded: Bool
    @Binding var shareItem: ShareItem?
    @Binding var locked: Feature?
    /// Shows where the session was saved, when it carries a fix.
    var openPlace: (() -> Void)?
    var delete: () -> Void
    var toggle: () -> Void

    private var place: String { entry.placeName.isEmpty ? String(localized: "No location") : entry.placeName }
    private var time: String { entry.savedAt.formatted(date: .omitted, time: .shortened) }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(placeFirst ? place : entry.dayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(verbatim: placeFirst ? "\(entry.dayName), \(time)" : entry.placeName.isEmpty ? time : "\(time) · \(entry.placeName)")
                            .font(.caption)
                            .foregroundStyle(SpectraStyle.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if entry.newHostCount > 0 {
                        Text("\(entry.newHostCount) new")
                            .font(.caption)
                            .foregroundStyle(SpectraStyle.accentText)
                    }
                    Text("\(entry.itemCount)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(SpectraStyle.secondaryText)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(SpectraStyle.secondaryText)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                if let openPlace {
                    Button("Show where it was saved", systemImage: "map", action: openPlace)
                }
                HistoryExportMenu(entries: [entry], shareItem: $shareItem, locked: $locked)
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More")
        }
        .textCase(nil)
    }
}

private struct HistorySettingsView: View {
    @Binding var autosave: Bool
    @State private var infoPage: Edition.InfoPage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SpectraForm {
                Section {
                    Toggle("Save scans automatically", isOn: $autosave)
                } footer: {
                    Text("When on, Wi‑Fi, LAN and Bluetooth scans are kept in History on their own. Scans of the same kind, on the same day, in the same place are merged into one session instead of piling up.")
                        .footerText()
                }
                Edition.InfoButtons(page: $infoPage)
            }
            .infoSheet($infoPage)
            .navigationTitle("History settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct HistoryDetailView: View {
    var id: UUID
    var area: HistoryArea
    @Environment(HistoryStore.self) private var history
    @Environment(\.dismiss) private var dismiss
    @State private var shareItem: ShareItem?
    @State private var locked: Feature?

    /// The session as this tab shows it: another tab's records in it stay out of sight.
    private var entry: HistoryEntry? { history.entries.first { $0.id == id }?.only(area) }

    var body: some View {
        SpectraList {
            if let entry {
                Edition.HistoryPlace(entry: entry)
                Section {
                    HistoryRows(entry: entry)
                } footer: {
                    Text(entry.savedLine)
                        .footerText()
                }
            }
        }
        .navigationTitle(entry?.dayName ?? String(localized: "History"))
        .navigationBarTitleDisplayMode(.inline)
        .shareSheet(item: $shareItem)
        .unlockSheet($locked)
        .toolbar {
            if let entry {
                ToolbarItem(placement: .topBarTrailing) {
                    HistoryExportMenu(entries: [entry], shareItem: $shareItem, locked: $locked)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        history.delete(id, area: area)
                        dismiss()
                    }
                }
            }
        }
    }

}

/// Every record of a session, as rows that open the same cards as the live lists.
private struct HistoryRows: View {
    var entry: HistoryEntry

    var body: some View {
        ForEach(entry.deauths) { event in
            DeauthRow(event: event)
        }
        ForEach(entry.networks) { network in
            NavigationLink {
                NetworkDetailView(network: network)
            } label: {
                NetworkRow(network: network)
            }
        }
        if !entry.probes.isEmpty {
            Text("\(entry.probes.count) looking for a network")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(SpectraStyle.secondaryText)
        }
        ForEach(entry.probes) { probe in
            NavigationLink {
                ClientDetailView(
                    client: WiFiClient(mac: probe.mac, apBSSID: nil, rssi: probe.rssi, isAssociated: false),
                    savedProbe: probe
                )
            } label: {
                ProbeDeviceRow(device: probe)
            }
        }
        ForEach(entry.connections) { saved in
            NavigationLink {
                LinkView(saved: saved)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusLabel(saved.snapshot.status))
                    Text(snapshotDetail(saved.snapshot, viaVpn: saved.viaVpn))
                        .font(.caption)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
        }
        ForEach(entry.lan) { saved in
            let device = saved.device()
            NavigationLink {
                DeviceDetailView(device: device)
            } label: {
                DeviceRow(device: device)
            }
        }
        ForEach(entry.bluetooth) { saved in
            let device = saved.device()
            NavigationLink {
                BLEDeviceDetailView(device: device)
            } label: {
                BLEDeviceRow(device: device, now: device.lastSeen)
            }
        }
        // A capture from the Cardputer stores summary lines, not the records.
        ForEach(entry.hasRecords ? [] : entry.lines) { line in
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title)
                    if !line.detail.isEmpty {
                        Text(line.detail)
                            .font(.caption)
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                }
                Spacer(minLength: 8)
                if !line.trailing.isEmpty {
                    Text(line.trailing)
                        .font(.body.monospacedDigit())
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
        }
    }
}

/// Export formats for saved sessions. "Spectra" is the full history file the
/// iPhone and Android apps import from each other; the rest are for other tools.
struct HistoryExportMenu: View {
    var entries: [HistoryEntry]
    @Binding var shareItem: ShareItem?
    /// Set instead of opening the menu when the edition keeps export for those who bought it.
    @Binding var locked: Feature?
    @Environment(Edition.self) private var edition

    var body: some View {
        if edition.allows(.export) {
            menu
        } else {
            Button("Export", systemImage: "square.and.arrow.up") { locked = .export }
        }
    }

    private var menu: some View {
        Menu {
            Button("Spectra") { share(HistoryDocument.file(entries, from: origin)) }
            // A map file of sessions without places would be empty.
            ForEach(Exporter.Format.allCases.filter { Edition.showsPlaces || !$0.needsPlaces }) { format in
                Button(format.label) { share(Exporter.file(format, from: entries)) }
            }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
    }

    /// Imported sessions from one phone keep that phone's name; anything else is this iPhone's.
    private var origin: String {
        let origins = Set(entries.map(\.importedFrom))
        if origins.count == 1, let only = origins.first ?? nil { return only }
        return UIDevice.current.name
    }

    private func share(_ file: Exporter.File) {
        if let url = writeExport(file) { shareItem = ShareItem(url: url) }
    }
}
