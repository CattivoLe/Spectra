import SwiftUI

/// Version, what stays on the phone, which services see the IP address, and
/// the privacy policy and support links.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SpectraList {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 30))
                            .foregroundStyle(.tint)
                            .frame(width: 52, height: 52)
                            .background(.tint.opacity(0.12), in: .rect(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "Spectra")
                                .font(.title3.weight(.semibold))
                            Text("Version \(AppLinks.version)")
                                .font(.subheadline)
                                .foregroundStyle(SpectraStyle.secondaryText)
                        }
                    }
                    .padding(.vertical, 4)
                    Text("Devices on your network and their open ports, Bluetooth tags around you, links checked for phishing, and what really happens to your connection: whether the internet is open, filtered or allow-list only, and the route on a map. With Pro, an assistant on this iPhone explains it all in plain words.")
                        .font(.subheadline)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }

                Section {
                    Link(destination: AppLinks.privacy) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                    Link(destination: AppLinks.support) {
                        Label("Support", systemImage: "questionmark.circle")
                    }
                    Link(destination: AppLinks.reportProblem) {
                        Label("Report a problem", systemImage: "exclamationmark.bubble")
                    }
                    Link(destination: AppLinks.review) {
                        Label("Rate in the App Store", systemImage: "star")
                    }
                }

                Section {
                    Label {
                        Text("Spectra has no servers, accounts, analytics or ads. Scans, history and device names stay on this iPhone until you export them.")
                    } icon: {
                        Image(systemName: "iphone")
                    }
                    .font(.subheadline)
                } header: {
                    Text("Your data")
                }

                Section {
                    serviceRow("Cloudflare", "Connection check, speed test and a second opinion on your DNS")
                    serviceRow("Apple, Google, Wikipedia", "Connection check and checkup: a secure connection shows whether the site's certificate is genuine. No page is loaded")
                    serviceRow("ipwho.is", "Provider and city of your public address, and where the hops of a traceroute are")
                    serviceRow("check-host.net", "Pings, traceroutes and port checks from other countries")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sites in the access check and Site availability")
                        Text("Large foreign sites, often blocked services, Russian allow-list sites and the sites you add: a secure connection is opened to each, no page is loaded")
                            .font(.caption)
                            .foregroundStyle(SpectraStyle.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    serviceRow("Measurement Lab", "Only when picked as the speed-test server; publishes results with the IP address")
                    serviceRow("RDAP, IANA", "Domain age for a checked link")
                    serviceRow("NVD (nist.gov)", "Known vulnerabilities, only when you ask: a device's model and the programs it names")
                    serviceRow("veilixlab.com", "Firmware for a Wi‑Fi sensor, only when you check for it")
                    serviceRow("Hugging Face", "The assistant's model, only when you tap Download")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("The search service you pick")
                        Text("Only with web search on in the assistant: a device's maker and model or a link's site, shown to you before it goes. The pages found are opened as a browser would.")
                            .font(.caption)
                            .foregroundStyle(SpectraStyle.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text("Services that see your IP address")
                } footer: {
                    Text("Contacted directly from the iPhone, only when you run the check that needs them.")
                        .footerText()
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func serviceRow(_ name: String, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name)
            Text(detail)
                .font(.caption)
                .foregroundStyle(SpectraStyle.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
