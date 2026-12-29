import SwiftUI

struct ProbeDeviceRow: View {
    var device: ProbingDevice

    @Environment(LANScanner.self) private var scanner
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 12) {
            DeviceArtView(art: art)

            VStack(alignment: .leading, spacing: 4) {
                // With large text the badge goes under the name, which then wraps.
                let heading = textSize.needsRoom ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
                heading {
                    Text(device.displayName)
                        .font(.body.weight(.semibold))
                        .lineLimit(textSize.needsRoom ? nil : 1)
                        // An address cut short tells nothing.
                        .minimumScaleFactor(0.8)
                    if device.mac.isLocallyAdministered {
                        Text("Random")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(SpectraStyle.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .overlay { Capsule().strokeBorder(.secondary.opacity(0.5)) }
                            .fixedSize()
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(SpectraStyle.secondaryText)
                    .lineLimit(textSize.needsRoom ? nil : 2)
            }

            Spacer(minLength: 0)

            SignalLevel(rssi: device.rssi)
                .foregroundStyle(SpectraStyle.secondaryText)
        }
        .contextMenu {
            Button("Copy MAC", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = device.mac.description
            }
            if !device.ssids.isEmpty {
                Button("Copy SSIDs", systemImage: "list.clipboard") {
                    UIPasteboard.general.string = device.ssids.joined(separator: ", ")
                }
            }
        }
    }

    private var subtitle: String {
        var parts = [String(localized: "Ch \(device.channel)")]
        if device.ssids.isEmpty {
            parts.append(String(localized: "broadcast"))
        } else {
            parts.append(device.ssids.joined(separator: ", "))
        }
        if let host = lanHost, host.displayName != device.displayName {
            parts.append(String(localized: "on LAN \(host.displayName)"))
        }
        return parts.joined(separator: " · ")
    }

    private var lanHost: LANDevice? {
        let address = device.mac.description
        return scanner.devices.values.first { $0.macAddress?.description == address }
    }

    private var art: DeviceArt {
        if let host = lanHost { return host.art }
        let name = device.displayName.lowercased()
        func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        if has("ipad") { return .tablet }
        if has("mac", "book") { return .laptop }
        if has("apple", "iphone", "samsung", "xiaomi", "huawei") { return .phone }
        if has("amazon", "echo") { return .speaker }
        if has("google", "chromecast") { return .box }
        if has("raspberry", "espressif") { return .board }
        return .unknown
    }
}
