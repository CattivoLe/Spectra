import SwiftUI
import UIKit

/// What an app cannot see on this phone: the person looks and marks it. Two sections of the result.
struct CheckupChecklistView: View {
    /// Nil when it was not looked at.
    var hasScreenLock: Bool?
    @Environment(CheckupStore.self) private var store

    var body: some View {
        if let hasScreenLock {
            Section("The phone knows by itself") {
                Label {
                    if hasScreenLock { Text("Screen lock is on") } else { Text("Screen lock is off") }
                } icon: {
                    Image(systemName: hasScreenLock ? "checkmark" : "exclamationmark.octagon.fill")
                        .foregroundStyle(hasScreenLock ? SpectraStyle.accentText : CheckupRule.screenLockOff.weight.color)
                }
            }
        }
        Section {
            ForEach(CheckupChecklist.items(isPhone: UIDevice.current.userInterfaceIdiom == .phone)) { item in row(item) }
        } header: {
            Text("Check for yourself")
        } footer: {
            Text("The app cannot see these. You set the marks yourself.")
                .footerText()
        }
    }

    private func row(_ item: CheckupChecklist.Item) -> some View {
        let mark = store.checklist[item.id]
        let state = mark?.known
        return Menu {
            if state != .done { Button("Mark as done", systemImage: "checkmark.circle") { store.mark(item.id, .done) } }
            if state != .skip { Button("Not for me", systemImage: "minus.circle") { store.mark(item.id, .skip) } }
            if state != nil { Button("Remove the mark", systemImage: "circle") { store.mark(item.id, nil) } }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: state == .done ? "checkmark.circle.fill" : state == .skip ? "minus.circle" : "circle")
                    .foregroundStyle(state == .done ? AnyShapeStyle(SpectraStyle.accentText) : AnyShapeStyle(SpectraStyle.secondaryText))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).foregroundStyle(Color.primary)
                    Text(item.path).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                    Group {
                        switch state {
                        case .done: Text("Done · \((mark?.date ?? .now).formatted(date: .abbreviated, time: .omitted))")
                        case .skip: Text("Not for me")
                        case nil: Text("Not marked")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.secondaryText)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .padding(.vertical, 2)
    }
}
