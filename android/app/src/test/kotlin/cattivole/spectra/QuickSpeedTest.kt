package cattivole.spectra

import cattivole.spectra.core.QuickSpeed
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Mirrors the iOS `QuickSpeedTests`. */
class QuickSpeedTest {
    @Test
    fun aFastLineSendsMore() {
        assertEquals(QuickSpeed.LARGEST_UPLOAD, QuickSpeed.nextUpload(750_000, 0.06))
        assertEquals(100_000_000.0, QuickSpeed.rate(8_000_000, 0.64)!!, 1.0)
        assertEquals(2_812_500, QuickSpeed.nextUpload(750_000, 0.4))
        assertEquals(QuickSpeed.LARGEST_UPLOAD, QuickSpeed.nextUpload(750_000, 0.0))
    }

    @Test
    fun aSlowLineSendsNoMore() {
        assertNull(QuickSpeed.nextUpload(750_000, 0.5))
        assertEquals(2_000_000.0, QuickSpeed.rate(750_000, 3.0)!!, 0.1)
    }

    @Test
    fun aShortTransferTellsNothingUnlessItIsLarge() {
        assertNull(QuickSpeed.rate(750_000, 0.06))
        assertNull(QuickSpeed.rate(50_000, 1.0))
        assertEquals(1_000_000_000.0, QuickSpeed.rate(8_000_000, 0.064)!!, 1.0)
        assertNull(QuickSpeed.rate(8_000_000, 0.0))
    }
}
