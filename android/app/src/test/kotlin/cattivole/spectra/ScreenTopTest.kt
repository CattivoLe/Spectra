package cattivole.spectra

import cattivole.spectra.ui.beginsRun
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenTopTest {
    @Test
    fun aScreenGoesUpOnceForEachRun() {
        assertTrue(beginsRun(seen = 0, now = 1))
        // Back on the screen while the same run goes on.
        assertFalse(beginsRun(seen = 1, now = 1))
        assertFalse("the end of a run leaves the reader alone", beginsRun(seen = 1, now = 0))
        assertFalse(beginsRun(seen = 0, now = 0))
        // The first ended and the next began while another screen was in front.
        assertTrue(beginsRun(seen = 1, now = 2))
    }
}
