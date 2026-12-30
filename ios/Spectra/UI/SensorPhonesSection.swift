import SwiftUI

/// Who may connect to the sensor, for a sensor that chooses (protocol v14).
struct SensorPhonesSection: View {
    var phones: SensorPhones
    var addPhone: () -> Void
    var forgetOthers: () -> Void
    var erase: () -> Void
    @State private var asks = false
    @State private var confirmForget = false
    @State private var confirmErase = false

    var body: some View {
        Section {
            InfoRow("Paired phones", value: "\(phones.count)")
            Button("Add a phone…", systemImage: "iphone.badge.plus") { asks = true }
                .disabled(phones.count >= phones.max)
                .confirmationDialog("Add a phone?", isPresented: $asks, titleVisibility: .visible) {
                    Button("Wait for another phone") { addPhone() }
                } message: {
                    Text("For two minutes this phone leaves the sensor alone. On the other one open Spectra, tap Find sensor and choose it.")
                }
            if phones.count > 1 {
                Button("Forget the other phones", systemImage: "iphone.slash") { confirmForget = true }
                    .confirmationDialog("Forget the other phones?", isPresented: $confirmForget, titleVisibility: .visible) {
                        Button("Forget the other phones", role: .destructive) { forgetOthers() }
                    }
            }
            Button(role: .destructive) {
                confirmErase = true
            } label: {
                Label("Erase sensor…", systemImage: "eraser").foregroundStyle(.red)
            }
            .confirmationDialog("Erase this sensor?", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Erase sensor", role: .destructive) { erase() }
            } message: {
                Text("It forgets all phones, passwords and records, and the next phone to connect owns it. To use it with this iPhone again, forget it in Settings › Bluetooth first.")
            }
        } header: {
            Text("Phones")
        } footer: {
            Text("The sensor obeys only paired phones. If you lose the phone, hold the BOOT button on the board (G0 on a Cardputer) for 5 seconds and let go: that erases the sensor.")
        }
    }
}

/// The sensor waits for another phone, and this one keeps away from it.
struct SensorAddingSection: View {
    var until: Date
    var stop: () -> Void

    var body: some View {
        Section {
            HStack {
                Text("Waiting for another phone")
                Spacer()
                Text(timerInterval: Date.now...max(until, .now), countsDown: true)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Button("Stop waiting", role: .cancel, action: stop)
        } footer: {
            Text("On the other phone open Spectra, tap Find sensor and choose this one. When it is paired, disconnect it there: the sensor talks to one phone at a time.")
        }
    }
}

/// Why the sensor was let go of, and what to do.
struct SensorRefusalSection: View {
    var name: String
    var reason: SensorHandshake.Refusal
    var retry: () -> Void
    var pairAnew: () -> Void

    var body: some View {
        Section {
            Label(name, systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
            Text(reason.explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if reason.asksToPairAnew {
                Button("Pair anew", systemImage: "link", action: pairAnew)
            } else {
                Button("Try again", systemImage: "arrow.clockwise", action: retry)
            }
        }
    }
}

extension SensorHandshake.Refusal {
    var explanation: String {
        switch self {
        case .foreign:
            String(localized: "This sensor belongs to another phone. On that phone open the sensor and tap Add a phone. If it is your sensor and that phone is gone, hold the BOOT button on the board (G0 on a Cardputer) for 5 seconds and let go: that erases the sensor.")
        case .changed:
            String(localized: "This is not the sensor the phone was paired with, or it was erased since. If you erased or flashed it yourself, tap Pair anew.")
        case .notPaired:
            String(localized: "The phone and the sensor did not pair. Try again and agree when the phone asks. If the sensor has a screen, type in the code it shows.")
        case .forgotten:
            String(localized: "The sensor does not know this phone any more. If you erased it yourself, forget it in Settings › Bluetooth, then tap Pair anew.")
        }
    }
}
