import SwiftUI

/// The label of the glass capsules in the navigation bars: what is going on, over a word on it. The bar gives a capsule
/// little room and lets its text grow with the reader's setting, so the words are short: StatusPillTests measures them.
struct StatusPill<Detail: View>: View {
    /// The most it may take: the bars have one, two or three buttons beside it.
    var width: Double
    var symbol: String
    var isBusy: Bool
    var title: String
    @ViewBuilder var detail: Detail

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .symbolEffect(.variableColor.iterative, isActive: isBusy)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.caption.weight(.semibold))
                detail
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(SpectraStyle.secondaryText)
            }
            .lineLimit(1)
        }
        .frame(maxWidth: width, alignment: .leading)
    }
}

nonisolated enum StatusPillSize {
    static let lan = 200.0
    static let bluetooth = 184.0
    static let sensor = 170.0
    /// The sign and the gap after it, at the largest text a navigation bar shows.
    static let sign = 40.0
}

extension DynamicTypeSize {
    /// From here on names wrap instead of being cut, and what stands beside them goes under them. The accessibility
    /// sizes begin later, but a name next to a level no longer fits a phone from the two sizes before them.
    var needsRoom: Bool { self >= .xxLarge }
}
