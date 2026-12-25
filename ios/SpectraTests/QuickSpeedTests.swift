import Testing
@testable import Spectra

struct QuickSpeedTests {
    /// 750 KB at 100 Mbit/s take 0.06 s: that used to be thrown away, and the speed was never shown.
    @Test func aFastLineSendsMore() throws {
        let size = try #require(QuickSpeed.nextUpload(after: 750_000, seconds: 0.06))
        #expect(size == QuickSpeed.largestUpload)
        #expect(QuickSpeed.rate(bytes: size, seconds: 0.64) == 100_000_000)
        #expect(QuickSpeed.nextUpload(after: 750_000, seconds: 0.4) == 2_812_500)
        #expect(QuickSpeed.nextUpload(after: 750_000, seconds: 0) == QuickSpeed.largestUpload)
    }

    /// No second upload over a slow line, which may be the mobile network.
    @Test func aSlowLineSendsNoMore() {
        #expect(QuickSpeed.nextUpload(after: 750_000, seconds: 0.5) == nil)
        #expect(QuickSpeed.rate(bytes: 750_000, seconds: 3) == 2_000_000)
    }

    @Test func aShortTransferTellsNothingUnlessItIsLarge() {
        #expect(QuickSpeed.rate(bytes: 750_000, seconds: 0.06) == nil)
        #expect(QuickSpeed.rate(bytes: 50_000, seconds: 1) == nil)
        #expect(QuickSpeed.rate(bytes: 8_000_000, seconds: 0.064) == 1_000_000_000)
        #expect(QuickSpeed.rate(bytes: 8_000_000, seconds: 0) == nil)
    }
}
