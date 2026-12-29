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
    /// Small text beside the main one. The system's grey is 3.4 to 1 on a white card, and small text needs 4.5.
    static let secondaryText = Color(light: 0x62656F, dark: 0x9DA0AA)
    /// Worth a look, but not a problem yet.
    static let caution = Color(light: 0x8A5A00, dark: 0xE0B45C)
}

/// The one button that matters on an empty screen: the accent on a quiet capsule.
struct SpectraPillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? AnyShapeStyle(SpectraStyle.accentText) : AnyShapeStyle(.tertiary))
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .background(.fill.tertiary, in: .capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == SpectraPillStyle {
    static var spectraPill: SpectraPillStyle { SpectraPillStyle() }
}

/// A list on the Spectra page: cards over the shared background. A row that needs none sets its own background.
struct SpectraList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(SpectraStyle.card)
        }
        // The system tint is too pale for text on a white card.
        .tint(SpectraStyle.accentText)
        .scrollContentBackground(.hidden)
        .background { SpectraBackground() }
    }
}

/// `SpectraList` for forms.
struct SpectraForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            Group { content }
                .listRowBackground(SpectraStyle.card)
        }
        // The system tint is too pale for text on a white card.
        .tint(SpectraStyle.accentText)
        .scrollContentBackground(.hidden)
        .background { SpectraBackground() }
    }
}

extension View {
    /// The words under a card or on an empty screen: the system's grey is too pale for them.
    func footerText() -> some View { foregroundStyle(SpectraStyle.secondaryText) }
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
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }
}
