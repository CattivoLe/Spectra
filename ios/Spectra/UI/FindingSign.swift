import SwiftUI

/// What a check came to, by shape as well as by colour: one set of signs for every screen. The first three are the
/// levels of the danger scale. Also built into the share extension, so it knows nothing of the app's own types.
/// The same set as FindingSign.kt.
nonisolated enum FindingSign: CaseIterable, Sendable {
    case now, soon, tip
    /// Looked at, and all is well.
    case fine
    /// Not looked at, or no answer: neither good nor bad.
    case unknown

    var symbol: String {
        switch self {
        case .now: "exclamationmark.octagon.fill"
        case .soon: "exclamationmark.triangle.fill"
        case .tip: "info.circle.fill"
        case .fine: "checkmark.circle.fill"
        case .unknown: "questionmark.circle.fill"
        }
    }

    @MainActor var color: Color {
        switch self {
        case .now: SpectraStyle.alertText
        case .soon: SpectraStyle.caution
        case .tip, .unknown: SpectraStyle.secondaryText
        case .fine: SpectraStyle.accentText
        }
    }
}

/// The sign in its colour, as large as the font around it. The words beside it say the same, so it is silent
/// unless `label` is given.
struct FindingMark: View {
    var sign: FindingSign
    var label: String?

    init(_ sign: FindingSign, label: String? = nil) {
        (self.sign, self.label) = (sign, label)
    }

    var body: some View {
        Image(systemName: sign.symbol)
            .foregroundStyle(sign.color)
            .accessibilityLabel(Text(verbatim: label ?? ""))
            .accessibilityHidden(label == nil)
    }
}
