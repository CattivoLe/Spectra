import SwiftUI

/// The surfaces and the one warning colour of the redesigned screens.
enum SpectraStyle {
    static let background = Color(light: 0xF6F6F9, dark: 0x08090B)
    static let card = Color(light: 0xFFFFFF, dark: 0x18191C)
    /// The accent, dark enough to read as small text on a white card.
    static let accentText = Color(light: 0x00708F, dark: 0x8ED6EA)
    /// Words on the accent.
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x00313F)
    /// Red marks a problem and nothing else.
    static let alertText = Color(light: 0xC9202B, dark: 0xF27C80)
    static let alert = Color(hex: 0xF04A50)
    /// Small text beside the main one. The system's grey is 3.4 to 1 on a white card, and small text needs 4.5.
    static let secondaryText = Color(light: 0x62656F, dark: 0x9DA0AA)
    /// Worth a look, but not a problem yet.
    static let caution = Color(light: 0x8A5A00, dark: 0xE0B45C)
}

/// The capsule of a button. The main one is filled with the accent, and a screen has one at most; the rest are quiet.
private struct SpectraCapsule: ViewModifier {
    var isMain: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .foregroundStyle(!isEnabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(isMain ? SpectraStyle.onAccent : SpectraStyle.accentText))
            .background(isEnabled && isMain ? AnyShapeStyle(SpectraStyle.accentText) : AnyShapeStyle(.fill.tertiary), in: .capsule)
    }
}

struct SpectraPillStyle: ButtonStyle {
    var isMain = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .spectraCapsule(isMain: isMain)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == SpectraPillStyle {
    /// What the screen is for.
    static var spectraMain: SpectraPillStyle { SpectraPillStyle(isMain: true) }
    /// Beside the main one, or where there is nothing to push to.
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

    /// The look of `SpectraPillStyle` for a label whose button has to be borderless.
    func spectraCapsule(isMain: Bool) -> some View { modifier(SpectraCapsule(isMain: isMain)) }
}

/// The page behind the cards: near black or near white, with two faint pools of light.
struct SpectraBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.backgroundWidth) private var shared

    var body: some View {
        let dark = scheme == .dark
        SpectraStyle.background
            .overlay {
                GeometryReader { proxy in
                    let width = shared ?? proxy.size.width
                    let left = shared == nil ? 0 : proxy.frame(in: .global).minX
                    pool(Color(hex: dark ? 0x467891 : 0x82AFC8).opacity(dark ? 0.17 : 0.24), width: width)
                        .position(x: width * 0.88 - left, y: 220)
                    pool(Color(hex: dark ? 0x465082 : 0x8C96C8).opacity(dark ? 0.15 : 0.18), width: width)
                        .position(x: width * 0.02 - left, y: 360)
                }
            }
            // The light of a wide screen reaches out of its column.
            .clipped()
            .ignoresSafeArea()
    }

    private func pool(_ color: Color, width: CGFloat) -> some View {
        EllipticalGradient(colors: [color, color.opacity(0)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: width * 1.6, height: 520)
    }
}

extension EnvironmentValues {
    /// The width of the screen when columns stand side by side: the light runs through them as one page. Nil for a page of its own.
    @Entry var backgroundWidth: CGFloat?
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }
}
