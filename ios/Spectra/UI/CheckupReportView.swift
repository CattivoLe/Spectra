import SwiftUI
import UIKit

/// The checkup a report was asked about, as it was then: another one may end and take its place meanwhile.
struct CheckupReportRequest: Identifiable {
    var checkup: Checkup
    var comparison: CheckupComparison?

    var id: String { checkup.id }

    struct Locked: Error {}

    /// Makes the file, off the main thread. Needs no network. Whether the edition allows it is asked here once more.
    func make(showsNames: Bool, file: CheckupReportFile, isAllowed: Bool) async throws -> URL {
        guard isAllowed else { throw Locked() }
        let device = UIDevice.current
        let report = CheckupReport(checkup, comparison: comparison, showsNames: showsNames,
                                   system: "\(device.systemName) \(device.systemVersion)", version: LinkHTTP.version)
        return try await Self.write(report, to: file)
    }

    @concurrent private static func write(_ report: CheckupReport, to file: CheckupReportFile) async throws -> URL {
        let data = CheckupPDF(report).data()
        try Task.checkCancellation()
        return try file.write(data, name: report.fileName)
    }
}

/// The making of one report, for as long as its sheet is open. A sheet that is closed still lives until it is off the
/// screen, which takes longer than a report does: what was made by then is not given to anyone.
@Observable final class CheckupReportMaker {
    private(set) var isMaking = false
    private(set) var hasFailed = false
    @ObservationIgnored private var isClosed = false

    func start() {
        guard !isClosed else { return }
        isMaking = true
        hasFailed = false
    }

    /// Nil when it failed or nobody waits for it any more. After a success it goes on being `isMaking`: the sheet is closing.
    func make(_ request: CheckupReportRequest, showsNames: Bool, store: CheckupStore, isAllowed: Bool) async -> URL? {
        guard !isClosed else { return nil }
        do {
            let url = try await request.make(showsNames: showsNames, file: store.report, isAllowed: isAllowed)
            if !isClosed, !Task.isCancelled, !store.deleted.contains(request.checkup.id) { return url }
            store.report.delete()
        } catch {
            hasFailed = !isClosed && !(error is CancellationError)
        }
        isMaking = false
        return nil
    }

    /// Before the sheet begins to close, unless it closes because the report is ready.
    func close(_ store: CheckupStore) {
        isClosed = true
        if isMaking { store.report.delete() }
    }
}

/// Before a report is made: with names or without. The choice is not remembered, so names never go by habit.
struct CheckupReportSheet: View {
    var request: CheckupReportRequest
    /// A report to share once the sheet is gone. Nil takes back the one that was given.
    var onMade: (URL?) -> Void

    @Environment(CheckupStore.self) private var store
    @Environment(Edition.self) private var edition
    @Environment(\.dismiss) private var dismiss
    @State private var maker = CheckupReportMaker()
    @State private var showsNames = false

    var body: some View {
        NavigationStack {
            SpectraList {
                Section {
                    Toggle("Show network and device names", isOn: $showsNames)
                        .disabled(maker.isMaking)
                } footer: {
                    Text("Without names you can send the report to a technician or your provider")
                        .footerText()
                }
                Section {
                    Button { maker.start() } label: {
                        Text("Create report").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.spectraMain)
                    .disabled(maker.isMaking)
                    .listRowBackground(Color.clear)
                } footer: {
                    Group {
                        if maker.hasFailed { Text("Could not create the report").foregroundStyle(SpectraStyle.alertText) }
                    }
                    .footerText()
                }
            }
            .navigationTitle("Checkup report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(maker.isMaking)
        .task(id: maker.isMaking) {
            guard maker.isMaking, let url = await maker.make(request, showsNames: showsNames, store: store, isAllowed: edition.allows(.checkupReport)) else { return }
            onMade(url)
            dismiss()
        }
        .onChange(of: store.deleted.contains(request.checkup.id)) { _, isDeleted in
            if isDeleted { close() }
        }
    }

    private func close() {
        maker.close(store)
        onMade(nil)
        dismiss()
    }
}
