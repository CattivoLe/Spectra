package cattivole.spectra

import android.content.Context
import android.content.ContextWrapper
import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.KnownHosts
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanIdentity
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.RtspService
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.SubnetInfo
import cattivole.spectra.core.TextStore
import cattivole.spectra.platform.LanScanner
import cattivole.spectra.platform.StayScan
import cattivole.spectra.platform.StaySweep
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** AC-7: the gentle scan leaves nothing in the LAN tab, from which the History, the reminders and the marks of newcomers follow. */
@OptIn(ExperimentalCoroutinesApi::class)
class StayIsolationTest {
    private class App : ContextWrapper(null) {
        override fun getApplicationContext(): Context = this
    }

    private class Memory : TextStore {
        val written = mutableListOf<String>()
        override fun read(key: String): String? = null
        override fun write(key: String, value: String) {
            written += key
        }
    }

    /** A camera on the address of a host the LAN tab knows, and one it does not know. */
    private class Line : StayScan.Line {
        override suspend fun trouble(): StayReason? = null
        override suspend fun connect(targets: List<Pair<String, Int>>): List<Boolean?> =
            targets.map { (ip, port) -> if (ip == "192.0.2.20" || ip == "192.0.2.21") port == 80 || port == 554 else null }
        override suspend fun searchEverybody() = emptyMap<String, List<LanIdentity.Ssdp>>()
        override suspend fun search(ip: String) = emptyList<LanIdentity.Ssdp>()
        override suspend fun description(location: String): String? = null
        override suspend fun announced() = LanScanner.Announced(names = mapOf("192.0.2.20" to listOf("ipcam.local")))
        override suspend fun rtsp(ip: String, port: Int) = RtspService(port, "Example", "OPTIONS")
        override suspend fun page(ip: String, port: Int): HttpBanner = HttpBanner(port, false, 200, null, null, "Example", null)
        override suspend fun hardwareAddresses() = mapOf("192.0.2.21" to MacAddress.parse("AA:BB:CC:00:00:01")!!)
    }

    @Before
    fun main() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun noMain() = Dispatchers.resetMain()

    @Test
    fun theLanTabStaysAsItWas() = runTest {
        val memory = Memory()
        val lan = LanScanner(App(), KnownHosts(memory))
        val home = SubnetInfo("192.0.2.77", 24, "192.0.2.1", "wlan0")
        fun state() = listOf(
            lan.devices.map { listOf(it.ipAddress, it.hostnames, it.openPorts, it.macAddress, it.profile, it.isNew, it.firstSeen, it.lastSeen) },
            lan.lastScanDate, lan.lastScanned, lan.listed, lan.subnet, lan.scanning, lan.progress, lan.fraction, lan.lastVerdict, lan.hasBaseline,
            lan.networkKey, lan.heldByVpn, lan.noNetwork,
        )
        for (hasScanned in listOf(false, true)) {
            if (hasScanned) lan.showDemo(home, listOf(LanDevice("192.0.2.20", hostnames = listOf("lamp"), openPorts = listOf(DiscoveredPort(22, "SSH")))))
            else assertNull(lan.lastScanDate)
            val before = state()
            var redrawn = 0
            val stop = lan.observe { redrawn += 1 }
            var last = StaySweep()
            assertNull(lan.lookGently(home, Line(), StayScan.AT_ONCE) { last = it })
            assertEquals(setOf("192.0.2.20", "192.0.2.21"), last.hosts.map { it.ip }.toSet())
            assertTrue(last.hosts.all { it.hasRtsp })
            assertEquals(before, state())
            assertEquals(0, redrawn)
            stop()
        }
        assertEquals(emptyList<String>(), memory.written)
    }
}
