import SwiftUI

/// The past checkups by day, as far back as the edition shows; the older ones are only counted. In step with
/// CheckupHistory in Checkup.kt.
nonisolated struct CheckupHistory: Equatable {
    struct Day: Equatable, Identifiable {
        /// Its first moment.
        var id: Date
        var checkups: [Checkup]
    }

    private(set) var days: [Day] = []
    /// Kept, but not shown without Pro.
    private(set) var older = 0

    /// `checkups` are newest first. Nil shows all of them.
    init(_ checkups: [Checkup], cutoff: Date?, calendar: Calendar = .current) {
        for checkup in checkups {
            if let cutoff, checkup.finished < cutoff {
                older += 1
                continue
            }
            let day = calendar.startOfDay(for: checkup.finished)
            if let index = days.firstIndex(where: { $0.id == day }) {
                days[index].checkups.append(checkup)
            } else {
                days.append(Day(id: day, checkups: [checkup]))
            }
        }
    }
}

/// Every checkup kept on the phone. Opened by the clock on the Assistant tab and from the last result.
struct CheckupHistoryView: View {
    @Binding var path: NavigationPath
    @Environment(CheckupStore.self) private var store
    @Environment(StayStore.self) private var stays
    @Environment(Edition.self) private var edition
    @Environment(CheckupReminders.self) private var reminders
    @State private var deleting: Checkup?
    @State private var asksToDeleteAll = false
    @State private var locked: Feature?
    @State private var showsReminders = false
    @ScaledMetric(relativeTo: .title3) private var signWidth = 24

    var body: some View {
        let history = CheckupHistory(store.checkups, cutoff: edition.historyCutoff)
        let isEmpty = history.days.isEmpty && history.older == 0
        SpectraList {
            // There is no result to turn them off from.
            if isEmpty, reminders.isOn {
                Section { CheckupReminderRow { showsReminders = true } }
                Section { nothing.listRowBackground(Color.clear) }
            }
            ForEach(history.days) { day in
                Section {
                    ForEach(day.checkups) { row($0) }
                } header: {
                    Text(CheckupTexts.day(day.id))
                } footer: {
                    Group {
                        if history.older == 0, day.id == history.days.last?.id { note }
                    }
                    .footerText()
                }
            }
            if history.older > 0 {
                Section {
                    Button { locked = .fullHistory } label: {
                        HStack {
                            Label("Older checkups: \(history.older)", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Edition.LockBadge()
                        }
                    }
                } footer: {
                    Group {
                        note
                    }
                    .footerText()
                }
            }
        }
        .overlay {
            if isEmpty, !reminders.isOn { nothing }
        }
        .navigationTitle("Past checkups")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.hasSomethingToDelete {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Delete all checkups", systemImage: "trash", role: .destructive) { asksToDeleteAll = true }
                    } label: {
                        Label("Checkup menu", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .confirmationDialog("Delete all checkups?", isPresented: $asksToDeleteAll, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                withAnimation { store.deleteAll() }
                leaveNothing()
            }
        } message: {
            if stays.hasSomethingToDelete {
                Text("\(erased) \(Text("The check of a hotel or a rental is erased too."))")
            } else {
                erased
            }
        }
        .unlockSheet($locked)
        .checkupReminderSheet($showsReminders)
    }

    /// Nothing is left of the result this list may have been opened from.
    private func leaveNothing() {
        if store.latest == nil, path.count > 1 { path = NavigationPath([CheckupRoute.history]) }
    }

    private var erased: Text {
        Text("The results, the known devices and the answers about your networks are erased. The checklist and hidden actions stay.")
    }

    private var nothing: some View {
        ContentUnavailableView("Your checkups will appear here", systemImage: "clock.arrow.circlepath", description: note)
    }

    private var note: Text { Text("Checkups stay on this phone, the last 100") }

    private func row(_ checkup: Checkup) -> some View {
        let verdict = CheckupRules.verdict(checkup)
        return NavigationLink(value: CheckupRoute.checkup(checkup.id)) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                CheckupVerdictSign(verdict: verdict)
                    .font(.title3)
                    .frame(width: signWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(CheckupTexts.verdict(verdict)).font(.body.weight(.semibold))
                    Text(verbatim: "\(CheckupTexts.clock(checkup)) · \(CheckupTexts.network(checkup))")
                        .font(.subheadline)
                    Text(CheckupTexts.summary(checkup, store.comparison(of: checkup)))
                        .font(.footnote)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        }
        .swipeActions {
            // Not `.destructive`: the row would leave before the question is answered.
            Button("Delete", systemImage: "trash") { deleting = checkup }.tint(.red)
        }
        .contextMenu {
            Button("Delete this checkup", systemImage: "trash", role: .destructive) { deleting = checkup }
        }
        // On the row, not on the list: the question points at what it is about.
        .checkupDeletion(Binding(get: { deleting?.id == checkup.id ? deleting : nil }, set: { deleting = $0 })) { checkup in
            withAnimation { store.delete(checkup.id) }
            leaveNothing()
        }
    }
}

extension View {
    /// Asks before one checkup is deleted.
    func checkupDeletion(_ checkup: Binding<Checkup?>, delete: @escaping (Checkup) -> Void) -> some View {
        confirmationDialog("Delete this checkup?", isPresented: Binding(get: { checkup.wrappedValue != nil }, set: { if !$0 { checkup.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: checkup.wrappedValue) { checkup in
            Button("Delete", role: .destructive) { delete(checkup) }
        } message: { _ in
            Text("Only this result is erased. The known devices and the answers about your networks stay.")
        }
    }
}
