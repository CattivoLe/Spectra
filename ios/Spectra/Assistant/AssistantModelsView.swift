import SwiftUI
import LocalChatEngine
import LocalChatKit

/// The assistant's engine and model. The engine: automatic, Ministral or Apple Intelligence. The model: one, chosen by
/// comparing small models on the app's own tasks. Download it (or delete it), optionally add the small model that helps
/// web search rank pages by meaning, and clear out models left from before there was only one.
struct AssistantModelsView: View {
    @Environment(AssistantModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var pending: CatalogModel?
    @State private var errorText: String?

    private var library: ModelLibrary { model.library }

    var body: some View {
        NavigationStack {
            SpectraList {
                if case .blocked(let blocker) = model.selection {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(blocker.title).font(.headline)
                            Text(blocker.message).font(.subheadline).foregroundStyle(SpectraStyle.secondaryText)
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                }

                AssistantEngineSection()

                if let chat = model.assistantCatalogModel {
                    Section {
                        if let installed = model.assistantModelFile {
                            installedRow(installed, summary: chat.summary)
                        } else {
                            AssistantCatalogRow(item: chat, state: library.downloads[chat.id], startsExpanded: true) { pending = chat }
                        }
                    } header: {
                        Text("Assistant")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Downloaded once from Hugging Face (\(Self.size(chat.sizeBytes))), then it works on this phone without the internet. The file is checked against its SHA-256 checksum.")
                            if !AssistantSupport.runsHere {
                                Text(AssistantSupport.memoryNote).foregroundStyle(SpectraStyle.caution)
                            }
                        }
                        .footerText()
                    }
                }

                if let helper = library.catalog.first(where: \.isEmbedding) {
                    Section("Search by meaning (optional)") {
                        if let installed = library.installed.first(where: { $0.catalog?.id == helper.id }) {
                            installedRow(installed, summary: helper.summary)
                        } else {
                            AssistantCatalogRow(item: helper, state: library.downloads[helper.id]) { pending = helper }
                        }
                    }
                }

                if !model.otherModels.isEmpty {
                    Section {
                        ForEach(model.otherModels) { item in
                            HStack {
                                Text(item.displayName)
                                Spacer()
                                Text(Self.size(item.sizeBytes)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                                Button("Delete", systemImage: "trash", role: .destructive) { remove(item) }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                            }
                            .swipeActions { Button("Delete", role: .destructive) { remove(item) } }
                        }
                    } header: {
                        Text("Other models on this phone")
                    } footer: {
                        Text("The assistant no longer uses them. Delete them to free up space.")
                            .footerText()
                    }
                }

                Section {
                    Toggle("Download over Wi‑Fi only", isOn: Binding(get: { library.wifiOnly }, set: { model.setWifiOnly($0) }))
                } footer: {
                    Text("The model is \(Self.size(model.assistantCatalogModel?.sizeBytes ?? 0)). Over mobile data that much may cost money or use up your plan.")
                        .footerText()
                }
            }
            .navigationTitle("Engine and model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog(
                "License: \(pending?.licenseName ?? "")",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { item in
                Button("Accept and download (\(Self.size(item.sizeBytes)))") { library.download(item) }
                Button("Read the license") { openURL(item.licenseURL) }
            } message: { item in
                Text("“\(item.name)” is distributed under this license. The download starts at once and continues even if you close the app.")
            }
            .alert("Error", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK") { errorText = nil }
            } message: { Text(errorText ?? "") }
        }
    }

    /// A downloaded file: what it is and its size. Swipe to delete.
    private func installedRow(_ item: InstalledModel, summary: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(SpectraStyle.accentText)
                Text(item.displayName).font(.headline)
                Spacer()
                Text(Self.size(item.sizeBytes)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
            }
            Text(LocalizedStringKey(summary)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
        }
        .swipeActions { Button("Delete", role: .destructive) { remove(item) } }
    }

    private func remove(_ item: InstalledModel) {
        Task {
            do { try await model.delete(item) } catch { errorText = error.localizedDescription }
        }
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct AssistantCatalogRow: View {
    @Environment(AssistantModel.self) private var model
    let item: CatalogModel
    let state: DownloadState?
    let onDownload: () -> Void

    init(item: CatalogModel, state: DownloadState?, startsExpanded: Bool = false, onDownload: @escaping () -> Void) {
        self.item = item
        self.state = state
        self.onDownload = onDownload
        _expanded = State(initialValue: startsExpanded)
    }

    private var fit: ModelFit {
        ModelCatalog.fit(fileSizeBytes: item.sizeBytes, physicalMemoryBytes: DeviceMetrics.physicalMemoryBytes)
    }

    /// Collapsed: one line with the name, size and download state. Tapping the row opens the rest — what the model
    /// is good at, whether it fits this phone, its warning and license — and only then offers to download it.
    @State private var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(item.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                    if item.recommended {
                        Text("recommended").font(.caption2).foregroundStyle(.primary)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(.tint.opacity(0.2), in: Capsule())
                    }
                    if item.notice != nil || fit != .comfortable {
                        Image(systemName: fit == .tooBig ? "xmark.octagon" : "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(fit == .tooBig ? SpectraStyle.alertText : SpectraStyle.caution)
                    }
                    Spacer(minLength: 4)
                    Text(AssistantModelsView.size(item.sizeBytes)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Hides the details" : "Shows the details")

            if expanded {
                Text(LocalizedStringKey(item.summary)).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                switch fit {
                case .comfortable: EmptyView()
                case .tight: Label("This phone will be tight on memory: crashes are possible", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(SpectraStyle.caution)
                case .tooBig: Label("Will not fit in this phone's memory", systemImage: "xmark.octagon").font(.caption).foregroundStyle(SpectraStyle.alertText)
                }
                if let notice = item.notice {
                    Label(LocalizedStringKey(notice), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(SpectraStyle.caution)
                }
                Text("License: \(item.licenseName)").font(.caption).foregroundStyle(.tertiary)
            }
            // A download in progress always shows; the button to start one only once the details are open.
            if state != nil || expanded { action }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var action: some View {
        let library = model.library
        switch state {
        case nil:
            Button("Download", systemImage: "arrow.down.circle", action: onDownload)
                .buttonStyle(.bordered).disabled(fit == .tooBig)

        case .downloading(let received, let total):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(received), total: Double(max(total, 1)))
                HStack {
                    Text("\(AssistantModelsView.size(received)) of \(AssistantModelsView.size(total))").font(.caption).foregroundStyle(SpectraStyle.secondaryText)
                    Spacer()
                    Button("Pause", systemImage: "pause.circle") { library.pause(item) }.labelStyle(.iconOnly)
                    Button("Cancel", systemImage: "xmark.circle") { library.cancel(item) }.labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
            }

        case .paused:
            HStack {
                Text("Paused").font(.caption).foregroundStyle(SpectraStyle.secondaryText)
                Spacer()
                Button("Resume", systemImage: "play.circle") { library.download(item) }
                Button("Cancel", systemImage: "xmark.circle") { library.cancel(item) }.labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)

        case .verifying:
            HStack { ProgressView(); Text("Checking the file…").font(.caption).foregroundStyle(SpectraStyle.secondaryText) }

        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(message).font(.caption).foregroundStyle(SpectraStyle.alertText)
                HStack {
                    Button("Try again", systemImage: "arrow.clockwise") { library.download(item) }
                    Button("Reset", systemImage: "xmark.circle") { library.cancel(item) }
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

/// Which engine writes the texts: automatic, or one of the two by hand, each with what it needs on this iPhone.
private struct AssistantEngineSection: View {
    @Environment(AssistantModel.self) private var model

    var body: some View {
        Section {
            Picker("Engine", selection: Binding(get: { model.engineChoice }, set: { model.engineChoice = $0 })) {
                ForEach(AssistantEngineChoice.allCases, id: \.self) { choice in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(choice))
                        Text(detail(choice)).font(.caption).foregroundStyle(SpectraStyle.secondaryText)
                    }
                    .tag(choice)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("Engine")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let engine = model.selection.engine { Text("Summaries are written by \(engine.title).") }
                Text("Both run on this iPhone: the findings and data never leave it. Apple's model needs no download but reads less data at once and does not support every language.")
            }
            .footerText()
        }
        .task { model.refreshEngines() }
    }

    private func title(_ choice: AssistantEngineChoice) -> String {
        switch choice {
        case .automatic: String(localized: "Automatic")
        case .ministral, .apple: choice.engine?.title ?? ""
        }
    }

    private func detail(_ choice: AssistantEngineChoice) -> String {
        switch choice {
        case .automatic:
            return String(localized: "Ministral when it is downloaded, else Apple Intelligence")
        case .ministral:
            switch model.ministralState {
            case .downloaded: return String(localized: "Downloaded")
            case .downloading: return String(localized: "Downloading…")
            case .notDownloaded(_, true): return String(localized: "Download below, \(AssistantModelsView.size(model.assistantCatalogModel?.sizeBytes ?? 0))")
            case .notDownloaded(_, false): return String(localized: "Does not fit in this iPhone's memory")
            }
        case .apple:
            return switch model.appleStatus {
            case .available: String(localized: "Built in, nothing to download")
            case .needsNewerSystem: String(localized: "Needs iOS 26 or later")
            case .deviceNotEligible: String(localized: "Not supported on this iPhone")
            case .notEnabled: String(localized: "Apple Intelligence is off in Settings")
            case .notReady: String(localized: "Apple Intelligence is downloading its model")
            case .unsupportedLanguage(let code): String(localized: "Does not support \(Locale.current.localizedString(forLanguageCode: code) ?? code) yet")
            }
        }
    }
}
