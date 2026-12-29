import SwiftUI

extension Edition {
    /// The Cardputer's Cap LoRa-1262: LoRa transmitters around and the GPS fix.
    struct SensorModules: View {
        @Environment(SensorLink.self) private var link

        var body: some View {
            if link.info?.lora == true || link.capFix != nil {
                Section {
                    InfoRow("Module", value: "Cap LoRa-1262")
                    InfoRow("GPS", value: gpsLine)
                    if case .connected = link.state {
                        if link.loraScanning {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(link.loraStatus)
                                    .foregroundStyle(SpectraStyle.secondaryText)
                                    .monospacedDigit()
                            }
                        } else {
                            Button("Scan LoRa", systemImage: "antenna.radiowaves.left.and.right") {
                                link.scanLoRa()
                            }
                        }
                    }
                    if link.loraDevices.isEmpty && !link.loraScanning {
                        Text("No LoRa devices yet. LoRa transmitters speak in short bursts, so a quiet pass is common indoors.")
                            .foregroundStyle(SpectraStyle.secondaryText)
                    }
                    ForEach(Array(link.loraDevices.enumerated()), id: \.offset) { _, device in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(loraTitle(device))
                                Text(device.detail)
                                    .font(.caption)
                                    .foregroundStyle(SpectraStyle.secondaryText)
                            }
                            Spacer(minLength: 8)
                            Text("\(device.rssi)")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(SpectraStyle.secondaryText)
                        }
                    }
                } header: {
                    Text("LoRa")
                } footer: {
                    Text("The Cardputer's Cap LoRa-1262 listens on EU868 and RU864 channels. A side-button save keeps the list and the GPS fix for when the phone reconnects.")
                        .footerText()
                }
            }
        }

        private var gpsLine: String {
            guard let fix = link.capFix else { return String(localized: "Searching for satellites") }
            let coords = String(format: "%.5f, %.5f", fix.latitude, fix.longitude)
            return String(format: String(localized: "%@ · %lld satellites"), coords, Int64(fix.satellites))
        }

        private func loraTitle(_ device: SensorProtocol.LoRaDevice) -> String {
            let hex = String(format: "%08X", device.id)
            if device.join { return String(format: String(localized: "Join %@"), hex) }
            if device.lorawan {
                let arrow = device.downlink ? "↓" : "↑"
                return "\(arrow) " + String(format: String(localized: "DevAddr %@"), hex)
            }
            return String(format: String(localized: "Packet %@"), hex)
        }
    }
}
