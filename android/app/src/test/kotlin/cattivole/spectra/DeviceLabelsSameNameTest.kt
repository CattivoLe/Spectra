package cattivole.spectra

import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupFacts
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupKnownDevice
import cattivole.spectra.core.CheckupKnownNetwork
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.DeviceLabel
import cattivole.spectra.core.DeviceLabels
import cattivole.spectra.core.DeviceTrust
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.fingerprints
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Two cameras of one model give out one maker's name, and only one is labelled. Mirrors the iOS `DeviceLabelsSameNameTests`. */
class DeviceLabelsSameNameTest {
    private var store = MemoryTextStore()
    private val hall = DeviceLabel("Hall", DeviceTrust.TRUSTED)
    private val yard = DeviceLabel("Yard", DeviceTrust.TRUSTED)

    /** Every case with the hardware addresses known and without them. */
    private fun both(test: (mac: Boolean) -> Unit) = listOf(false, true).forEach {
        store = MemoryTextStore()
        test(it)
    }

    /** [number] is the end of its hardware address, [last] of its IP address. */
    private fun camera(number: Int, last: Int, mac: Boolean) =
        LanDevice("192.0.2.$last", if (mac) MacAddress.parse("AA:BB:CC:00:00:0$number") else null, hostnames = listOf("ipcam.local"))

    /** As a scan does, after a restart. */
    private fun scan(vararg devices: LanDevice) = DeviceLabels(store).also { labels -> labels.apply(devices.toList()) }

    private fun names(vararg devices: LanDevice) = devices.map { it.customName }

    @Test
    fun secondOneIsNotTrusted() = both { mac ->
        val first = camera(2, 20, mac)
        val second = camera(3, 21, mac)
        scan(first).set(hall, first)
        val labels = scan(second, first)
        assertEquals(DeviceTrust.TRUSTED, first.trust)
        assertEquals(DeviceTrust.UNKNOWN, second.trust)
        assertNull(second.customName)
        assertNull(labels.label(second))
        // So the checkup reports it.
        val home = CheckupNetwork("Example Home", "AA:BB:CC:00:00:01", "192.0.2.0/24")
        val known = CheckupKnownNetwork(home, own = true, baselineAt = 100, devices = listOf(CheckupKnownDevice(first.fingerprints, 100, 100)))
        val facts = CheckupFacts(
            network = home, blocks = CheckupBlock.entries.associateWith { CheckupBlockState.done },
            hosts = listOf(first, second).map(CheckupHost::of),
        )
        assertEquals(listOf("192.0.2.21"), CheckupRules.actions(facts, known).firstOrNull { it.rule == "newDevice" }?.subjects?.map { it.ip })
    }

    @Test
    fun eachKeepsItsOwnLabel() = both { mac ->
        val first = camera(2, 20, mac)
        val second = camera(3, 21, mac)
        scan(first, second).set(hall, first)
        scan(first, second).set(yard, second)
        assertEquals(listOf("Hall", "Yard"), names(first, second))
        val labels = scan(second, first)
        assertEquals(listOf("Hall", "Yard"), names(first, second))
        labels.set(DeviceLabel(), second)
        scan(first, second)
        assertEquals(listOf("Hall", null), names(first, second))
    }

    @Test
    fun movedOneKeepsItsLabel() = both { mac ->
        val first = camera(2, 20, mac)
        scan(first).set(hall, first)
        val moved = camera(2, 35, mac)
        val bare = camera(2, 36, false)
        scan(moved)
        assertEquals(listOf("Hall"), names(moved))
        scan(bare)
        assertEquals(listOf("Hall"), names(bare))
    }

    /** It moved, another one came, and nothing tells which of them was labelled. The label given again is of one only. */
    @Test
    fun inDoubtNeitherIsTrusted() {
        val old = camera(2, 20, false)
        val first = camera(2, 35, false)
        val second = camera(3, 21, false)
        scan(old).set(hall, old)
        val labels = scan(first, second)
        assertEquals(listOf(DeviceTrust.UNKNOWN, DeviceTrust.UNKNOWN), listOf(first.trust, second.trust))
        labels.set(hall, first)
        scan(first, second)
        assertEquals(listOf("Hall", null), names(first, second))
    }

    /** Better no name than the other one's. */
    @Test
    fun bothMovedDoNotSwapLabels() {
        val first = camera(2, 20, false)
        val second = camera(3, 21, false)
        scan(first, second).set(hall, first)
        scan(first, second).set(yard, second)
        val moved = listOf(camera(3, 35, false), camera(2, 36, false))
        scan(moved[0], moved[1])
        assertEquals(listOf(null, null), names(moved[0], moved[1]))
    }

    @Test
    fun otherHardwareAddressIsAnotherDevice() {
        val first = camera(2, 20, true)
        val second = camera(3, 20, true)
        scan(first).set(hall, first)
        scan(second)
        assertEquals(DeviceTrust.UNKNOWN, second.trust)
    }

    /** Labels saved before they said whose they are. */
    @Test
    fun labelsSavedBeforeAreToldApartToo() = both { mac ->
        val first = camera(2, 20, mac)
        val second = camera(3, 21, mac)
        val moved = camera(2, 35, mac)
        val saved = JSONObject()
        for (print in first.fingerprints) saved.put(print, JSONObject().put("trust", "TRUSTED").put("name", "Hall"))
        store.write("deviceLabels", saved.toString())
        scan(moved)
        assertEquals(listOf("Hall"), names(moved))
        val labels = scan(second, first)
        assertEquals(listOf("Hall", null), names(first, second))
        labels.set(yard, second)
        scan(second, first)
        assertEquals(listOf("Hall", "Yard"), names(first, second))
    }
}
