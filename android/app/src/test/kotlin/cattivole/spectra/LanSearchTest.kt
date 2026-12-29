package cattivole.spectra

import cattivole.spectra.core.LanDevice
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Whatever the row shows is found, the kind of device too. */
class LanSearchTest {
    @Test
    fun searchFindsTheKind() {
        val camera = LanDevice(ipAddress = "192.0.2.60")
        assertTrue(camera.matches("камера", listOf("Камера")))
        assertTrue(camera.matches("192.0.2.60", emptyList()))
        assertFalse(camera.matches("printer", listOf("Camera")))
        assertFalse(camera.matches("camera", emptyList()))
    }
}
