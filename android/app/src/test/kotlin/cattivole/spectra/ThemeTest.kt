package cattivole.spectra

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import cattivole.spectra.ui.DarkScheme
import cattivole.spectra.ui.LightScheme
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemeTest {
    /** As WCAG counts it. */
    private fun contrast(one: Color, other: Color): Float {
        val (dark, bright) = listOf(one.luminance(), other.luminance()).sorted()
        return (bright + 0.05f) / (dark + 0.05f)
    }

    /** In step with mainButtonStandsOut in SpectraStyleTests.swift. */
    @Test
    fun mainButtonStandsOut() {
        for (scheme in listOf(LightScheme, DarkScheme)) {
            assertTrue(contrast(scheme.onPrimary, scheme.primary) >= 4.5f)
            // Against the card and the page it lies on.
            assertTrue(contrast(scheme.primary, scheme.surfaceContainer) >= 3f)
            assertTrue(contrast(scheme.primary, scheme.background) >= 3f)
        }
    }
}
