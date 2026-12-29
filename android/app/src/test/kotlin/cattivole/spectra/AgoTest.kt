package cattivole.spectra

import cattivole.spectra.ui.ago
import java.util.Locale
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Before
import org.junit.Test

/** The same cases as in AgoTests.swift. */
class AgoTest {
    private val now = 1_800_000_000_000
    private val original = Locale.getDefault()

    @Before
    fun english() = Locale.setDefault(Locale.ENGLISH)

    @After
    fun restore() = Locale.setDefault(original)

    private fun text(seconds: Long) = ago(now - seconds * 1000, now)

    @Test
    fun stepsFromSecondsToHours() {
        assertEquals("just now", text(-5))
        assertEquals("just now", text(9))
        assertEquals("10 s ago", text(10))
        assertEquals("59 s ago", text(59))
        assertEquals("1 min ago", text(60))
        assertEquals("59 min ago", text(3_599))
        assertEquals("1 h 0 min ago", text(3_600))
        assertEquals("23 h 59 min ago", text(86_399))
        assertFalse("ago" in text(86_400))
    }
}
