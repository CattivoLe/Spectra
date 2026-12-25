import SwiftUI

struct DeauthRow: View {
    var event: DeauthEvent

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { heading.lineLimit(1) }
                    VStack(alignment: .leading, spacing: 4) { heading }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                // At a large text size there is no room for a column of its own.
                if textSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { amount }
                }
            }

            if !textSize.isAccessibilitySize {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) { amount }
            }
        }
        .contextMenu {
            Button("Copy source MAC", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = event.source.description
            }
            Button("Copy target MAC", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = event.target.description
            }
            Button("Copy BSSID", systemImage: "number") {
                UIPasteboard.general.string = event.bssid.description
            }
        }
    }

    @ViewBuilder private var heading: some View {
        Text(headline)
            .font(.body.weight(.semibold))
            // One long word may be wider than the row at the largest text sizes.
            .minimumScaleFactor(0.6)
        Text(severityBadge)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay { Capsule().strokeBorder(color.opacity(0.5)) }
            .fixedSize()
    }

    @ViewBuilder private var amount: some View {
        Text("×\(event.count)")
            .font(.callout.monospacedDigit().weight(.semibold))
            .foregroundStyle(color)
        Text("Ch \(event.channel)")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private var headline: String {
        if event.isBroadcast {
            return String(localized: "Broadcast deauth")
        }
        return String(localized: "Targeted deauth")
    }

    private var severityBadge: String {
        switch event.severity {
        case .critical: String(localized: "ATTACK")
        case .warning: String(localized: "SUSPICIOUS")
        case .info: String(localized: "INFO")
        }
    }

    private var subtitle: String {
        let target = event.isBroadcast
            ? String(localized: "all devices")
            : event.target.description
        return "\(linkText(event.reasonDescription)) → \(target)"
    }

    private var icon: String {
        switch event.severity {
        case .critical: "xmark.shield.fill"
        case .warning: "exclamationmark.shield.fill"
        case .info: "shield.fill"
        }
    }

    private var color: Color {
        switch event.severity {
        case .critical, .warning: SpectraStyle.alertText
        case .info: .secondary
        }
    }
}
