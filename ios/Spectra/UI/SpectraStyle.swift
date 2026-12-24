import SwiftUI

/// The surfaces and the one warning colour of the redesigned screens.
enum SpectraStyle {
    static let background = Color(light: 0xF6F6F9, dark: 0x08090B)
    static let card = Color(light: 0xFFFFFF, dark: 0x18191C)
    /// The accent, dark enough to read as small text on a white card.
    static let accentText = Color(light: 0x00708F, dark: 0x8ED6EA)
    /// Red marks a problem and nothing else.
    static let alertText = Color(light: 0xC9202B, dark: 0xF27C80)
    static let alert = Color(hex: 0xF04A50)
}

/// The page behind the cards: near black or near white, with two faint pools of light.
struct SpectraBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        SpectraStyle.background
            .overlay {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    pool(Color(hex: dark ? 0x467891 : 0x82AFC8).opacity(dark ? 0.17 : 0.24), width: width)
                        .position(x: width * 0.88, y: 220)
                    pool(Color(hex: dark ? 0x465082 : 0x8C96C8).opacity(dark ? 0.15 : 0.18), width: width)
                        .position(x: width * 0.02, y: 360)
                }
            }
            .ignoresSafeArea()
    }

    private func pool(_ color: Color, width: CGFloat) -> some View {
        EllipticalGradient(colors: [color, color.opacity(0)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: width * 1.6, height: 520)
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }
}
