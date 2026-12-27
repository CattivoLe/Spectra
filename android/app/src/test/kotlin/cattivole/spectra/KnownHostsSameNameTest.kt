package cattivole.spectra

import cattivole.spectra.core.KnownHosts
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.NetworkWatch
import cattivole.spectra.core.fingerprints
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Two cameras of one model give out one maker's name: the second one is new to the network, and a notice is owed for
 * it. Mirrors the iOS `KnownHostsSameNameTests`; the notices are of Android only.
 */
class KnownHostsSameNameTest {
    private var store = MemoryTextStore()
    private val network = "lan:net:192.0.2.0/24"
    private val none = emptyList<String>()

    /** Every case with the hardware addresses known and without them. */
    private fun both(test: (mac: Boolean) -> Unit) = listOf(false, true).forEach {
        store = MemoryTextStore()
        test(it)
    }

    /** [number] is the end of its hardware address, [last] of its IP address. */
    private fun device(number: Int, last: Int, mac: Boolean, name: String = "ipcam.local") =
        LanDevice("192.0.2.$last", if (mac) MacAddress.parse("AA:BB:CC:00:00:0$number") else null, hostnames = listOf(name))

    /** The new ones of a scan, after a restart. */
    private fun scan(day: Long, vararg devices: LanDevice) = KnownHosts(store).classify(devices.toList(), network, now = day).newIps

    @Test
    fun secondOneIsNew() = both { mac ->
        scan(1, device(2, 20, mac))
        val second = device(3, 21, mac)
        assertEquals(listOf("192.0.2.21"), scan(2, second, device(2, 20, mac)))
        assertTrue(second.isNew)
        // Known from now on.
        assertEquals(none, scan(3, device(2, 20, mac), device(3, 21, mac)))
    }

    @Test
    fun bothFromTheStartAreNotNew() = both { mac ->
        scan(1, device(2, 20, mac), device(3, 21, mac))
        assertEquals(none, scan(2, device(2, 20, mac), device(3, 21, mac)))
        // One moved, then both.
        assertEquals(none, scan(3, device(2, 20, mac), device(3, 35, mac)))
        assertEquals(none, scan(4, device(2, 40, mac), device(3, 41, mac)))
    }

    @Test
    fun movedOneIsNotNewAndItsOldAddressIsFree() = both { mac ->
        scan(1, device(2, 20, mac))
        assertEquals(none, scan(2, device(2, 35, mac)))
        assertEquals(listOf("192.0.2.20"), scan(3, device(2, 35, mac), device(3, 20, mac)))
    }

    @Test
    fun replacedOneIsNew() {
        scan(1, device(2, 20, true))
        assertEquals(listOf("192.0.2.20"), scan(2, device(3, 20, true)))
        assertEquals(none, scan(3, device(2, 20, true)))
    }

    @Test
    fun firstSeenIsItsOwn() = both { mac ->
        val first = device(2, 20, mac)
        val second = device(3, 21, mac)
        scan(1, first)
        scan(2, first, second)
        assertEquals(1L, KnownHosts(store).firstSeen(first, network))
        assertEquals(2L, KnownHosts(store).firstSeen(second, network))
    }

    /** The name may have come late: a known address is still enough for one that is not told to be another. */
    @Test
    fun otherNameAtAKnownAddressIsNotNew() {
        scan(1, device(2, 20, false, "lamp"))
        assertEquals(none, scan(2, device(2, 20, false, "plug")))
        assertEquals(none, scan(3, device(2, 20, false, "plug"), device(3, 40, false, "lamp")))
    }

    /** What was kept before told no device from another. One that was away during the first scan since is still known. */
    @Test
    fun memorySavedBeforeStillCounts() = both { mac ->
        val first = device(2, 20, mac)
        val away = device(4, 30, mac, "phone-of-guest")
        val old = JSONObject()
        for (print in first.fingerprints + away.fingerprints) old.put(print, 1L)
        store.write("knownHosts", JSONObject().put(network, old).toString())
        assertEquals(listOf("192.0.2.21"), scan(2, device(3, 21, mac), first))
        assertEquals(none, scan(3, first, device(4, 41, mac, "phone-of-guest")))
        assertEquals(none, scan(4, first, device(3, 21, mac), away))
    }

    @Test
    fun noticeIsOwedForTheSecondOneToo() = both { mac ->
        val first = device(2, 20, mac)
        val second = device(3, 21, mac)
        val told = NetworkWatch.remember(emptySet(), listOf(first))
        assertEquals(listOf(second), NetworkWatch.fresh(listOf(first, second), told))
        assertEquals(emptyList<LanDevice>(), NetworkWatch.fresh(listOf(second, first), NetworkWatch.remember(told, listOf(second))))
        // The same one at another address is not news.
        assertEquals(emptyList<LanDevice>(), NetworkWatch.fresh(listOf(device(2, 35, mac)), told))
        // The first one is not new to the network any more: only the second one is.
        assertEquals(listOf(second), NetworkWatch.fresh(listOf(second), told, present = listOf(second, first)))
    }

    /** Kept before as single prints: no notice twice. */
    @Test
    fun noticesGivenBeforeAreNotRepeated() = both { mac ->
        val first = device(2, 20, mac)
        val told = first.fingerprints.filterNot { it.startsWith("ip:") }.toSet() + "ip:192.0.2.80"
        val bare = LanDevice("192.0.2.80")
        assertEquals(emptyList<LanDevice>(), NetworkWatch.fresh(listOf(first, bare), told))
    }
}
