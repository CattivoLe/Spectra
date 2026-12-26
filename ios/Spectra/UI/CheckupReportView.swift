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

/// Before a report is made: with names or without. The choice is not remembered, so names never go by habit.
struct CheckupReportSheet: View {
    var request: CheckupReportRequest
    var onMade: (URL) -> Void

    @Environment(CheckupStore.self) private var store
    @Environment(Edition.self) private var edition
    @Environment(\.dismiss) private var dismiss
    @State private var showsNames = false
    @State private var isMaking = false
    @State private var hasFailed = false

    var body: some View {
        NavigationStack {
            SpectraList {
                Section {
                    Toggle("Show network and device names", isOn: $showsNames)
                        .disabled(isMaking)
                } footer: {
                    Text("Without names you can send the report to a technician or your provider")
                }
                Section {
                    Button { isMaking = true } label: {
                        Text("Create report").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.spectraPill)
                    .disabled(isMaking)
                    .listRowBackground(Color.clear)
                } footer: {
                    if hasFailed { Text("Could not create the report").foregroundStyle(SpectraStyle.alertText) }
                }
            }
            .navigationTitle("Checkup report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Closing the sheet cancels it.
        .task(id: isMaking) {
            if isMaking { await make() }
        }
        .onChange(of: store.deleted.contains(request.checkup.id)) { _, isDeleted in
            if isDeleted { dismiss() }
        }
    }

    private func make() async {
        hasFailed = false
        do {
            let url = try await request.make(showsNames: showsNames, file: store.report, isAllowed: edition.allows(.checkupReport))
            guard !Task.isCancelled, !store.deleted.contains(request.checkup.id) else { return store.report.delete() }
            onMade(url)
            dismiss()
        } catch is CancellationError {
        } catch {
            hasFailed = true
        }
        isMaking = false
    }
}
