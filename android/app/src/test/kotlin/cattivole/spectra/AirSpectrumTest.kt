package cattivole.spectra

import cattivole.spectra.core.AirSpectrumLayout
import cattivole.spectra.core.AirSpectrumLayout.Network
import cattivole.spectra.core.Band
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.stationArt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors the iOS `AirSpectrumTests`. */
class AirSpectrumTest {
    private fun network(id: Int, rssi: Int, channel: Int, wide: Boolean = false, current: Boolean = false): Network {
        val half = if (wide) 4.0 else 2.0
        val centre = channel + if (wide) 2.0 else 0.0
        return Network("$id", "n$id", rssi, channel, (centre - half)..(centre + half), current)
    }

    private fun layout(vararg networks: Network, band: Band = Band.TWO_FOUR) = AirSpectrumLayout(networks.toList(), band, 360f, 140f)

    @Test fun emptyAirKeepsTheChannels() {
        val air = layout()
        assertTrue(air.humps.isEmpty())
        assertNull(air.leader)
        assertEquals((1..13).toList(), air.ticks.map { it.channel })
        for (band in Band.entries) assertTrue(layout(band = band).ticks.isNotEmpty())
    }

    @Test fun louderIsTallerAndDrawnLater() {
        val air = layout(network(1, -42, 6), network(2, -80, 1), network(3, -61, 11))
        assertEquals(listOf(-80, -61, -42), air.humps.map { it.network.rssi })
        assertEquals(air.humps.map { it.height }.sorted(), air.humps.map { it.height })
        assertTrue(air.humps.all { it.height > 0 && it.height <= 140 })
    }

    @Test fun aVeryLoudNetworkStillFits() {
        assertTrue(layout(network(1, -12, 6), network(2, -120, 6)).humps.all { it.height > 0 && it.height <= 140 })
    }

    @Test fun theNetworkInUseLeadsOverALouderOne() {
        assertEquals("2", layout(network(1, -42, 6), network(2, -60, 1, current = true)).leader)
        assertEquals("1", layout(network(1, -42, 6), network(2, -60, 1)).leader)
    }

    @Test fun aWideNetworkStandsBetweenItsChannels() {
        val air = layout(network(1, -50, 1, wide = true))
        assertEquals(air.ticks[2].x, air.humps[0].x, 0.01f)
        assertTrue(air.humps[0].half > layout(network(1, -50, 1)).humps[0].half)
    }

    @Test fun aTapFindsTheHumpUnderTheFinger() {
        val air = layout(network(1, -50, 6), network(2, -80, 6), network(3, -60, 1))
        val loud = air.humps[2]
        val quiet = air.humps[0]
        assertEquals(loud.id, air.networkAt(loud.x, loud.height - 5))
        assertEquals(quiet.id, air.networkAt(quiet.x, quiet.height - 5))
        assertNull(air.networkAt(loud.x, loud.height + 30))
        assertNull(air.networkAt(air.ticks[11].x, 40f))
    }

    @Test fun longNamesAreCutAtAWord() {
        assertEquals("Home-Guest", AirSpectrumLayout.shortName("Home-Guest"))
        assertEquals("Keenetic", AirSpectrumLayout.shortName("Keenetic-4120"))
        assertEquals("TP-Link", AirSpectrumLayout.shortName("TP-Link_2.4GHz_7F21"))
        assertEquals("My-verylong…", AirSpectrumLayout.shortName("My-verylongnetworkname"))
    }

    @Test fun fiveGHzSkipsThePartsNobodyUses() {
        val near = layout(network(1, -55, 36), network(2, -66, 44), band = Band.FIVE)
        val both = layout(network(1, -55, 36), network(2, -66, 149), band = Band.FIVE)
        assertTrue(near.ticks.all { it.channel <= 64 })
        assertTrue(both.ticks.any { it.channel == 149 })
        assertFalse(both.ticks.any { it.channel == 100 })
        assertTrue(both.humps.all { it.x in 0f..360f })
        assertTrue(both.humps[0].x > both.humps[1].x)
    }

    @Test fun numbersNeverTouch() {
        val five = listOf(36, 40, 44, 48, 52, 100, 104, 149, 153, 157, 161, 165, 177)
        val six = listOf(1, 5, 37, 69, 101, 133, 165, 197, 229)
        for ((band, channels) in listOf(Band.FIVE to five, Band.SIX to six)) {
            val air = layout(*channels.mapIndexed { at, channel -> network(at, -50 - at, channel) }.toTypedArray(), band = band)
            assertTrue(air.ticks.zipWithNext().all { (a, b) -> b.x - a.x >= AirSpectrumLayout.TICK_SPACING })
            assertTrue(air.humps.all { it.x in 0f..360f })
        }
    }

    @Test fun aStationIsDrawnByItsName() {
        assertEquals(DeviceArt.TABLET, stationArt("Ivan's iPad"))
        assertEquals(DeviceArt.LAPTOP, stationArt("MacBook Pro"))
        assertEquals(DeviceArt.PHONE, stationArt("Apple 4F:12"))
        assertEquals(DeviceArt.BOARD, stationArt("Espressif"))
        assertEquals(DeviceArt.CAMERA, stationArt("Hikvision"))
        assertEquals(DeviceArt.UNKNOWN, stationArt("3A:11:22:33:44:55"))
    }
}
