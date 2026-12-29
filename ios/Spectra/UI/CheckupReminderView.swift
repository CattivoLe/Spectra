import SwiftUI
import UIKit

/// The row that opens the reminders, and says how often they come. Without Pro it leads to what Pro is.
struct CheckupReminderRow: View {
    var open: () -> Void
    @Environment(CheckupReminders.self) private var reminders

    var body: some View {
        Button(action: open) {
            LabeledContent {
                if reminders.isAvailable {
                    if reminders.isOn { Text(CheckupTexts.value(reminders.setting)) } else { Text("Off") }
                } else {
                    Edition.LockBadge()
                }
            } label: {
                Text("Reminders").foregroundStyle(Color.primary)
            }
            .contentShape(.rect)
        }
    }
}

extension View {
    /// The screen the row opens. On the list and not on the row, which may go away while it is open.
    func checkupReminderSheet(_ isShown: Binding<Bool>) -> some View {
        sheet(isPresented: isShown) { CheckupReminderSheet() }
    }
}

/// Whether to remind about a checkup, how often and at what time.
private struct CheckupReminderSheet: View {
    @Environment(CheckupReminders.self) private var reminders
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// Turning it on here ended in a refusal.
    @State private var isRefused = false

    var body: some View {
        NavigationStack {
            SpectraList {
                Section {
                    Toggle("Remind me about a checkup", isOn: Binding(get: { reminders.isOn || reminders.isTurningOn }, set: turn))
                        .disabled(reminders.isTurningOn)
                    if reminders.warns(afterRefusal: isRefused) { denied }
                } footer: {
                    Text("A notification on this phone. It opens the app; a checkup does not start by itself. After a checkup the time is counted anew. After three reminders in a row without a checkup they stop until you open the app.")
                        .footerText()
                }
                if reminders.isOn {
                    Section {
                        Picker("How often", selection: Binding(get: { reminders.setting.period }, set: { reminders.set($0) })) {
                            ForEach(CheckupReminder.Period.allCases, id: \.self) { Text(CheckupTexts.period($0)).tag($0) }
                        }
                        DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                            // The time of a day of its own: today some of it may not exist.
                            .environment(\.timeZone, .gmt)
                    } footer: {
                        Group {
                            if let next = reminders.next { Text(CheckupTexts.next(next)) }
                        }
                        .footerText()
                    }
                }
            }
            .animation(.default, value: reminders.isOn)
            .navigationTitle("Reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await reminders.appeared() }
        .onChange(of: reminders.isAvailable) { _, isAvailable in
            if !isAvailable { dismiss() }
        }
    }

    private var denied: some View {
        VStack(alignment: .leading, spacing: 6) {
            MarkedText(text: Text("Notifications are off in Settings"), symbol: "exclamationmark.triangle.fill")
                .foregroundStyle(SpectraStyle.caution)
            Button("Open Settings") {
                if let settings = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(settings) }
            }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
        }
        .font(.subheadline)
    }

    private func turn(on: Bool) {
        guard on else { return reminders.turnOff() }
        Task {
            await reminders.turnOn()
            isRefused = reminders.permission == .denied
        }
    }

    private var time: Binding<Date> {
        Binding {
            Date(timeIntervalSince1970: Double(reminders.setting.hour * 3600 + reminders.setting.minute * 60))
        } set: { date in
            let time = CheckupReminder.calendar(in: .gmt).dateComponents([.hour, .minute], from: date)
            reminders.set(hour: time.hour ?? 0, minute: time.minute ?? 0)
        }
    }
}
