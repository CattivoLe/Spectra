import StoreKit
import SwiftUI

extension Feature {
    var title: LocalizedStringKey {
        switch self {
        case .assistant: "On-device assistant"
        case .traceMap: "Traceroute on a map"
        case .unlimitedSites: "Any number of sites"
        case .export: "Export to JSON and CSV"
        case .fullHistory: "All of History and past checkups"
        case .checkupReport: "Checkup report"
        case .checkupReminders: "Checkup reminders"
        case .fullPortScan: "Every port"
        case .appLock: "Face ID lock"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .assistant: "✨ on a screen explains what the app found in plain words, with More detail and Deep analysis. The model runs on this iPhone."
        case .traceMap: "Where each hop of the route to a site stands, on a map."
        case .unlimitedSites: "Site availability holds \(ProAccess.freeSiteLimit) sites without Pro."
        case .export: "Share the full data with another phone or open the summary in a spreadsheet."
        case .fullHistory: "Without Pro, History and past checkups show the last \(ProAccess.freeHistoryDays) days. Older ones are kept and come back with Pro."
        case .checkupReport: "A PDF for a technician or your provider, without names unless you turn them on"
        case .checkupReminders: "A notification when it is time for the next checkup: once a week, a month or three months"
        case .fullPortScan: "All 65535 TCP ports of a device, not only the common ones."
        case .appLock: "Spectra opens only with your face or the passcode."
        }
    }

    var systemImage: String {
        switch self {
        case .assistant: "sparkles"
        case .traceMap: "map"
        case .unlimitedSites: "globe"
        case .export: "square.and.arrow.up"
        case .fullHistory: "clock.arrow.circlepath"
        case .checkupReport: "doc.richtext"
        case .checkupReminders: "bell"
        case .fullPortScan: "checklist"
        case .appLock: "faceid"
        }
    }
}

/// A small "PRO" capsule next to something Pro unlocks.
struct ProBadge: View {
    var body: some View {
        Text(verbatim: "PRO")
            .font(.caption2.weight(.heavy))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .foregroundStyle(.white)
            .background(.tint, in: .capsule)
            .accessibilityLabel("Spectra Pro")
    }
}

/// Spectra Pro: what it unlocks, the one purchase, Restore purchases. Shows the owner why they have Pro instead.
struct PaywallView: View {
    /// What the person tried to use; it goes first in the list.
    var feature: Feature?
    @Environment(ProAccess.self) private var pro
    @Environment(\.dismiss) private var dismiss

    /// The testing switch stays out of the App Store pictures.
    private var showsTesting: Bool {
        #if DEBUG && targetEnvironment(simulator)
        pro.canOverride && !ScreenshotDemo.isOn
        #else
        pro.canOverride
        #endif
    }

    private var features: [Feature] {
        guard let feature else { return Feature.allCases }
        return [feature] + Feature.allCases.filter { $0 != feature }
    }

    var body: some View {
        NavigationStack {
            SpectraList {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(.tint)
                            .frame(width: 76, height: 76)
                            .background(.tint.opacity(0.12), in: .rect(cornerRadius: 18))
                        Text(verbatim: "Spectra Pro")
                            .font(.title2.bold())
                        Text("One purchase, yours for good, shared with your family.")
                            .font(.subheadline)
                            .foregroundStyle(SpectraStyle.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }

                if let statusText {
                    Section {
                        Label(statusText, systemImage: "checkmark.seal.fill")
                            .foregroundStyle(SpectraStyle.accentText)
                    }
                }

                Section {
                    ForEach(features) { item in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.body.weight(.medium))
                                Text(item.detail).font(.footnote).foregroundStyle(SpectraStyle.secondaryText)
                                if item == .assistant { AssistantDeviceNote() }
                            }
                        } icon: {
                            Image(systemName: item.systemImage).foregroundStyle(.tint)
                        }
                        .listRowBackground(item == feature ? Color.accentColor.opacity(0.12) : nil)
                    }
                } header: {
                    Text("What Pro adds")
                } footer: {
                    Text("Everything else stays free: the checkup, device scans and port risks, new-device alerts, Bluetooth and tracker warnings, link and QR checks, the connection check with the access traffic light, and the speed test.")
                        .footerText()
                }

                if !pro.isPro {
                    Section {
                        buyButton
                        if pro.pending {
                            Label("Waiting for approval. Pro turns on as soon as the purchase is approved.", systemImage: "hourglass")
                                .font(.footnote)
                                .foregroundStyle(SpectraStyle.secondaryText)
                        }
                        if let failure = pro.failure {
                            Text(failure).font(.footnote).foregroundStyle(SpectraStyle.alertText)
                        }
                    } footer: {
                        Text("Bought Probe Lab before version 1.2? Pro is already yours for good: if it does not show, tap Restore purchases.")
                            .footerText()
                    }
                }

                Section {
                    Button {
                        Task { await pro.restore() }
                    } label: {
                        HStack {
                            Text("Restore purchases")
                            if pro.restoring { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(pro.restoring)
                }

                if showsTesting {
                    Section {
                        Picker("Pro status", selection: Binding(get: { pro.testOverride }, set: { pro.setTestOverride($0) })) {
                            Text("As the App Store says").tag(ProTestOverride.none)
                            Text("Bought the paid app").tag(ProTestOverride.earlierBuyer)
                            Text("New free install").tag(ProTestOverride.newUser)
                            Text("Pro on").tag(ProTestOverride.pro)
                        }
                    } header: {
                        Text(verbatim: "Testing")
                    } footer: {
                        Text(verbatim: "Debug builds only: Xcode, the sandbox and TestFlight always report originalAppVersion 1.0.")
                            .footerText()
                    }
                }
            }
            .navigationTitle(Text(verbatim: "Spectra Pro"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await pro.refresh() }
            .onChange(of: pro.isPro) { _, isPro in
                if isPro, feature != nil { dismiss() }
            }
        }
    }

    @ViewBuilder
    private var buyButton: some View {
        if let product = pro.product {
            Button {
                Task { await pro.purchase() }
            } label: {
                HStack {
                    Spacer()
                    if pro.purchasing {
                        ProgressView().tint(SpectraStyle.accentText)
                    } else {
                        Text("Unlock Pro for \(product.displayPrice)").font(.headline)
                    }
                    Spacer()
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(.spectraMain)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .disabled(pro.purchasing)
        } else {
            HStack {
                Text("The App Store is not reachable right now.")
                    .foregroundStyle(SpectraStyle.secondaryText)
                Spacer()
                Button("Try again") { Task { await pro.refresh() } }
                    .buttonStyle(.borderless)
            }
        }
    }

    private var statusText: LocalizedStringKey? {
        switch pro.status {
        case .purchased(familyShared: true): "Pro is shared with you through Family Sharing."
        case .purchased: "You bought Spectra Pro. Thank you!"
        case .earlierPurchase: "You bought Probe Lab when it was a paid app: Pro is yours for good."
        case .testing: "Pro is on for testing."
        case .free: nil
        }
    }
}
