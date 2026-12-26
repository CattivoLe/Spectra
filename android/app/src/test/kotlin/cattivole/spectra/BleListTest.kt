package cattivole.spectra

import cattivole.spectra.core.BleAdvertisement
import cattivole.spectra.core.BleDevice
import cattivole.spectra.core.BleFields
import cattivole.spectra.core.BleList
import cattivole.spectra.core.TrackerDetector
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BleListTest {
    private val first = "AA:BB:CC:00:00:01"
    private val second = "AA:BB:CC:00:00:02"
    private val tile = BleFields(serviceData = mapOf("0000feed-0000-1000-8000-00805f9b34fb" to byteArrayOf(1)))

    /** One packet, the way the scanner takes it in: the list redraws a little later. */
    private fun BleList.hear(address: String, at: Long, rssi: Int = -60, name: String? = null) {
        heard.getOrPut(address) { BleDevice(address, "Random", rssi, at) }.absorb(BleAdvertisement.parse(tile), name, rssi, at)
        refresh()
    }

    /** What a row of the tab says. */
    private fun BleList.rows() = shown.values.map { listOf(it.address, it.displayName, it.rssi, it.packetCount, it.lastSeen, it.samples.size) }

    @Test fun pausedListStandsStillWhileTheCheckupListens() {
        val list = BleList()
        list.settle(onTab = true, paused = false, checkupListens = true)
        list.hear(first, at = 0)

        // Stop on the tab, in the middle of the checkup.
        list.settle(onTab = true, paused = true, checkupListens = true)
        val asPaused = list.rows()
        list.hear(first, at = 1_000, rssi = -40, name = "Example Tag")
        list.hear(second, at = 30_000)
        assertEquals(asPaused, list.rows())
        assertEquals(1, list.shown.getValue(first).packetCount)

        // The checkup has all of it: both tags, and how long the first one has been near.
        assertEquals(2, TrackerDetector.trackers(list.heard.values, 30_000).size)
        assertEquals(2, list.heard.getValue(first).packetCount)

        // Its end moves nothing, leaving the tab does.
        list.settle(onTab = true, paused = true, checkupListens = false)
        assertEquals(asPaused, list.rows())
        list.settle(onTab = false, paused = true, checkupListens = false)
        assertEquals(setOf(first, second), list.shown.keys)
        assertEquals("Example Tag", list.shown.getValue(first).peripheralName)
    }

    @Test fun listPausedBeforeTheCheckupStandsStillOnceItIsOpen() {
        val list = BleList()
        list.settle(onTab = true, paused = false, checkupListens = false)
        list.hear(first, at = 0)
        list.settle(onTab = true, paused = true, checkupListens = false)
        list.settle(onTab = false, paused = true, checkupListens = false)

        // Out of sight it goes on filling.
        list.settle(onTab = false, paused = true, checkupListens = true)
        list.hear(first, at = 1_000)
        assertEquals(2, list.shown.getValue(first).packetCount)

        list.settle(onTab = true, paused = true, checkupListens = true)
        val asOpened = list.rows()
        list.hear(first, at = 2_000)
        list.hear(second, at = 2_000)
        assertEquals(asOpened, list.rows())

        // A scan brings it up to date at once, and it is alive again.
        list.settle(onTab = true, paused = false, checkupListens = true)
        assertEquals(setOf(first, second), list.shown.keys)
        list.hear(first, at = 3_000)
        assertEquals(4, list.shown.getValue(first).packetCount)
    }

    @Test fun clearingAPausedListClearsWhatTheCheckupHeardToo() {
        val list = BleList()
        list.hear(first, at = 0)
        list.settle(onTab = true, paused = true, checkupListens = true)
        list.hear(second, at = 0)
        list.clear()
        assertTrue(list.shown.isEmpty())
        assertTrue(list.heard.isEmpty())
        // Still paused: what comes next waits as well.
        list.hear(second, at = 1_000)
        assertTrue(list.shown.isEmpty())
        list.settle(onTab = false, paused = true, checkupListens = true)
        assertEquals(setOf(second), list.shown.keys)
    }

    @Test fun aCopyOfADeviceGoesItsOwnWay() {
        val packet = BleAdvertisement.parse(
            BleFields(
                localName = "Example", manufacturerData = byteArrayOf(0x4C, 0x00, 0x10, 0x01, 0x0B),
                serviceUuids = listOf("0000180f-0000-1000-8000-00805f9b34fb"), serviceData = tile.serviceData,
                txPower = -12, isConnectable = true,
            ),
        )
        val device = BleDevice(first, "Random", -60, 0)
        // A silence in between, so that it is near since later than it was first met.
        for (at in listOf(0L, 200_000, 201_000)) device.absorb(packet, "Example Tag", -40, at)
        device.deviceClass = "Audio"
        val copy = device.copy()
        for (field in BleDevice::class.java.declaredFields) {
            field.isAccessible = true
            assertEquals(field.name, field.get(device), field.get(copy))
        }
        copy.absorb(packet, null, -40, 260_000)
        assertEquals(201_000, device.lastSeen)
        assertEquals(3, device.samples.size)
        assertEquals(60_000, copy.presentFor(260_000))
    }
}
