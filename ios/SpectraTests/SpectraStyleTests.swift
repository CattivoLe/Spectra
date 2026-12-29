import SwiftUI
import Testing
import UIKit
@testable import Spectra

@MainActor struct SpectraStyleTests {
    /// As WCAG counts it.
    private func contrast(_ one: Color, _ other: Color, _ style: UIUserInterfaceStyle) -> Double {
        func light(_ color: Color) -> Double {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&red, green: &green, blue: &blue, alpha: nil)
            return zip([red, green, blue], [0.2126, 0.7152, 0.0722]).reduce(0) { sum, pair in
                let value = Double(pair.0)
                return sum + pair.1 * (value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
            }
        }
        let (dark, bright) = (min(light(one), light(other)), max(light(one), light(other)))
        return (bright + 0.05) / (dark + 0.05)
    }

    /// In step with mainButtonStandsOut in ThemeTest.kt.
    @Test(arguments: [UIUserInterfaceStyle.light, .dark]) func mainButtonStandsOut(_ style: UIUserInterfaceStyle) {
        #expect(contrast(SpectraStyle.onAccent, SpectraStyle.accentText, style) >= 4.5)
        // Against the card and the page it lies on.
        #expect(contrast(SpectraStyle.accentText, SpectraStyle.card, style) >= 3)
        #expect(contrast(SpectraStyle.accentText, SpectraStyle.background, style) >= 3)
    }
}
