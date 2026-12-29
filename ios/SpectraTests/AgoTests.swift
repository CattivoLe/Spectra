import Foundation
import Testing
@testable import Spectra

/// The same cases as in AgoTest.kt.
struct AgoTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func stepsFromSecondsToHours() {
        func text(_ seconds: TimeInterval) -> String { Ago.text(now.addingTimeInterval(-seconds), now: now) }
        #expect(text(-5) == String(localized: "just now"))
        #expect(text(9) == String(localized: "just now"))
        #expect(text(10) == String(localized: "\(10) s ago"))
        #expect(text(59) == String(localized: "\(59) s ago"))
        #expect(text(60) == String(localized: "\(1) min ago"))
        #expect(text(3_599) == String(localized: "\(59) min ago"))
        #expect(text(3_600) == String(localized: "\(1) h \(0) min ago"))
        #expect(text(86_399) == String(localized: "\(23) h \(59) min ago"))
        #expect(!text(86_400).contains(String(localized: "\(24) h \(0) min ago")))
    }
}
