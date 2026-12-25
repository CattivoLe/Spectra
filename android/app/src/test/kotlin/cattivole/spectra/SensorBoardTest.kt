package cattivole.spectra

import cattivole.spectra.core.SensorBoard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Which firmware image fits a sensor. Mirrors `SensorFirmwareTests` in the iOS app. */
class SensorBoardTest {
    @Test
    fun boardsWithTheSameChipGetTheirOwnImage() {
        assertEquals(SensorBoard.CARDPUTER, SensorBoard.of("ESP32-S3", "M5Cardputer"))
        assertEquals(SensorBoard.S3, SensorBoard.of("ESP32-S3", "ESP32-S3"))
        assertEquals(SensorBoard.C5, SensorBoard.of("ESP32-C5", "ESP32-C5"))
        assertEquals(SensorBoard.WROOM32, SensorBoard.of("ESP32", "WROOM32"))
    }

    @Test
    fun anUnclearBoardGetsNone() {
        // Which of the two S3 boards is not clear.
        assertNull(SensorBoard.of("ESP32-S3", null))
        assertNull(SensorBoard.of("ESP32-H2", "ESP32-H2"))
    }
}
