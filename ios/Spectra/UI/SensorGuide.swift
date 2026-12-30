import SwiftUI

/// Which board to buy: shown where there is no sensor yet, folded into one row until asked for.
struct SensorBoardsSection: View {
    @State private var isOpen = false

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $isOpen) {
                ForEach(SensorOffer.all) { row($0) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Which board to buy")
                    Text(verbatim: "ESP32-C5 · Cardputer · ESP32-S3 · WROOM-32")
                        .font(.footnote)
                        .foregroundStyle(SpectraStyle.secondaryText)
                }
            }
        } footer: {
            if isOpen {
                Text("One is enough. The prices are approximate, as of December 2026, without delivery.")
                    .footerText()
            }
        }
    }

    private func row(_ offer: SensorOffer) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DeviceArtView(art: .board)
            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        name(offer).lineLimit(1)
                        Spacer(minLength: 0)
                        price(offer)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        name(offer)
                        price(offer)
                    }
                }
                Text(offer.gives)
                    .font(.footnote)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ offer: SensorOffer) -> some View {
        Text(verbatim: offer.name).font(.subheadline.weight(.semibold))
    }

    private func price(_ offer: SensorOffer) -> some View {
        Text("about $\(offer.dollars)")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(SpectraStyle.secondaryText)
            .lineLimit(1)
            .fixedSize()
    }
}

/// The Wi‑Fi tab before there is a sensor: why it is empty, one button, and what to buy.
struct NoSensorGuide: View {
    var findSensor: () -> Void

    var body: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 44))
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .accessibilityHidden(true)
                Text("Wi‑Fi needs a sensor")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("iPhone cannot list nearby Wi-Fi networks by itself. Spectra hears them through a sensor: a small board that you buy once.")
                    .font(.subheadline)
                    .foregroundStyle(SpectraStyle.secondaryText)
                Button(action: findSensor) {
                    Text("Find sensor").frame(maxWidth: .infinity)
                }
                .buttonStyle(.spectraMain)
                .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        Section("What it will show") {
            Text("Networks around you and how well they are protected, the devices connected to them, hidden names, quiet channels, and attempts to force devices off Wi‑Fi.")
                .font(.subheadline)
        }
        SensorBoardsSection()
    }
}
