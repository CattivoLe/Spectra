import Testing
@testable import Spectra

@MainActor struct ScreenTopTests {
    @Test func aScreenGoesUpOnceForEachRun() {
        #expect(ScreenTop.raises(from: nil, to: 1))
        #expect(!ScreenTop.raises(from: 1, to: 1))
        // The end of a run leaves the reader alone.
        #expect(!ScreenTop.raises(from: 1, to: nil))
        // The first ended and the next began while another screen was in front.
        #expect(ScreenTop.raises(from: 1, to: 2))
    }
}
