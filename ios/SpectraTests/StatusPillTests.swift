import Testing
import UIKit
@testable import Spectra

/// The words of the capsules in the navigation bars, measured at the largest text a bar shows, in both languages.
@MainActor struct StatusPillTests {
    private struct Words {
        var width: Double
        var titles: [String]
        var details: [String]
        /// With the longest numbers they are likely to have.
        var filled: [(String, [any CVarArg])]
    }

    private static let pills = [
        Words(width: StatusPillSize.lan, titles: ["Scanning now", "No Wi-Fi", "IPv6 only", "No access", "LAN"],
              details: ["Join a network", "No IPv4 to scan", "Local network", "Tap to scan", "just now"],
              filled: [("%lld s ago", [58]), ("%lld min ago", [58]), ("%lld h %lld min ago", [23, 58])]),
        Words(width: StatusPillSize.bluetooth, titles: ["Scanning now", "Paused", "Bluetooth"],
              details: ["Starting", "Switched off", "Permission is off", "No radio"],
              filled: [("%lld nearby", [188]), ("%lld of %lld nearby", [88, 188])]),
        Words(width: StatusPillSize.sensor, titles: ["Searching", "Bluetooth", "No access", "No Bluetooth", "No sensor", "Demo sensor"],
              details: ["Connecting…", "for a sensor", "Switched off", "Bluetooth", "Tap to connect", "Tap to scan"],
              filled: [("Scan %@", ["0:58 · 88%"])]),
    ]

    @Test(arguments: ["en", "ru"])
    func wordsAreNotCut(language: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        let largest = UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge)
        func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
            .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: style, compatibleWith: largest).pointSize, weight: weight)
        }
        func check(_ text: String, _ font: UIFont, in room: Double) {
            let width = (text as NSString).size(withAttributes: [.font: font]).width
            #expect(width <= room - StatusPillSize.sign, "\(language): \(text), \(width)")
        }
        func word(_ key: String) -> String {
            let word = bundle.localizedString(forKey: key, value: "-", table: nil)
            #expect(word != "-" || language == "en" || key == "LAN", "\(language): no \(key)")
            return word == "-" ? key : word
        }
        for pill in Self.pills {
            for key in pill.titles { check(word(key), font(.caption1, .semibold), in: pill.width) }
            for key in pill.details { check(word(key), font(.caption2, .regular), in: pill.width) }
            for (key, values) in pill.filled { check(String(format: word(key), arguments: values), font(.caption2, .regular), in: pill.width) }
        }
    }
}
