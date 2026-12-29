import SwiftUI

/// The phone knocks by itself. Above the guests: this phone joins them, and the result stays in its place.
struct TrapCheckSection: View {
    var id: String
    var status: TrapStatus
    @Environment(TrapGuard.self) private var traps

    var body: some View {
        let check = traps.checks[id]
        return Section {
            Button("Check the trap", systemImage: "checkmark.shield") { Task { await traps.check(id) } }
                .disabled(check?.isRunning == true || TrapCheck.port(of: status) == nil)
            switch check {
            case .knocking: progress("Knocking at the trap…")
            case .waiting: progress("Waiting for the sensor to tell…")
            case .passed(notices: true):
                result("It works: the trap answered, the sensor told, and a notice was sent.", "checkmark.circle.fill", SpectraStyle.accentText)
            case .passed(notices: false):
                result("The trap works, but notifications are off for Spectra: you will not hear about guests.", "bell.slash.fill", SpectraStyle.caution)
                if let url = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: url) }
            case .noAnswer:
                result("The trap did not answer. Is this phone on the network “\(status.ssid)”? Some routers also keep devices apart.", "exclamationmark.triangle.fill", SpectraStyle.caution)
            case .notTold:
                result("The trap answered, but the sensor did not tell over Bluetooth. Come closer to it and try again.", "exclamationmark.triangle.fill", SpectraStyle.caution)
            case nil: EmptyView()
            }
        } footer: {
            Text("This phone knocks at the trap itself, and a notice should come. It stays among the guests as this phone.")
        }
    }

    private func progress(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func result(_ text: LocalizedStringKey, _ symbol: String, _ color: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
    }
}

/// The baits on the page of a trap.
struct TrapBaitSection: View {
    var id: String
    /// A bait just made: the page opens it.
    @Binding var fresh: TrapBait?
    @Environment(TrapGuard.self) private var traps
    @State private var isNaming = false
    @State private var place = ""

    var body: some View {
        if let status = traps.journal.status(of: id) {
            Section {
                ForEach(traps.journal.baits) { bait in
                    NavigationLink {
                        TrapBaitView(bait: bait, status: status)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: bait.place)
                            TrapBaitState(bait: bait).font(.footnote)
                        }
                    }
                }
                Button("New bait…", systemImage: "plus") {
                    place = ""
                    isNaming = true
                }
                .alert("New bait", isPresented: $isNaming) {
                    TextField("Work laptop", text: $place)
                    Button("Create") { fresh = traps.journal.addBait(place.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        .disabled(place.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Where will you put it? This is how you will tell which file was read.")
                }
            } header: {
                Text("Baits")
            } footer: {
                Text("A file with a made-up password to this trap. Put it where nobody should look: on a computer, in a cloud, in notes. If somebody tries the password here, the file has been read.")
            }
        }
    }
}

private struct TrapBaitState: View {
    var bait: TrapBait

    var body: some View {
        if let taken = bait.taken {
            Text("Taken: \(taken.formatted(.dateTime.day().month().hour().minute()))").foregroundStyle(SpectraStyle.alertText)
        } else {
            Text("Nobody has tried it").foregroundStyle(.secondary)
        }
    }
}

/// One bait: the file to leave, and whether somebody has read it.
struct TrapBaitView: View {
    var bait: TrapBait
    var status: TrapStatus
    @Environment(TrapGuard.self) private var traps
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        let bait = traps.journal.baits.first { $0.id == self.bait.id } ?? self.bait
        let file = bait.file(for: status)
        SpectraForm {
            Section {
                TrapBaitState(bait: bait)
            }
            Section {
                Text(verbatim: file.text.trimmingCharacters(in: .newlines))
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                ShareLink(item: file, preview: SharePreview(file.name)) {
                    Label("Share the file", systemImage: "square.and.arrow.up")
                }
            } header: {
                Text(verbatim: file.name)
            } footer: {
                Text("Give the sensor a fixed address in the router's settings: otherwise the address in the file may stop leading to the trap.")
            }
            Section {
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Delete bait", systemImage: "trash").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(Text(verbatim: bait.place))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this bait?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete bait", role: .destructive) {
                traps.journal.removeBait(bait.id)
                dismiss()
            }
        } message: {
            Text("Its password will no longer be recognized. The file itself stays where you put it.")
        }
    }
}
