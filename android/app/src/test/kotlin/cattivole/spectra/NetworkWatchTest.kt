package cattivole.spectra

import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.NetworkWatch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The background watch: which network is the watched one, and which newcomers a notice is owed for. */
class NetworkWatchTest {
    private val usn = "usn:5a1c0f1e-0000-1000-8000-50ff20112230"
    private val cert = "cert:" + "ab".repeat(32)
    private val home = NetworkWatch.Home("192.168.1.0/24", "192.168.1.1", setOf(usn, cert))

    @Test
    fun theRouterIsKnownByItsUpnpNameAndItsCertificate() {
        val answer = "HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=120\r\nST: upnp:rootdevice\r\n" +
            "USN: uuid:5A1C0F1E-0000-1000-8000-50FF20112230::upnp:rootdevice\r\nSERVER: Linux UPnP/1.1\r\n\r\n"
        assertEquals(usn, NetworkWatch.usnMark(answer))
        assertNull(NetworkWatch.usnMark("HTTP/1.1 200 OK\r\nST: upnp:rootdevice\r\n\r\n"))
        // A header elsewhere that merely mentions a uuid is not the device's name.
        assertNull(NetworkWatch.usnMark("HTTP/1.1 200 OK\r\nX-Note: usn: uuid:abc\r\n\r\n"))
        assertEquals(cert, NetworkWatch.certMark("AB".repeat(32)))
        assertEquals(cert, NetworkWatch.certMark("AB:".repeat(32)))
        assertNull(NetworkWatch.certMark("abcd"))
    }

    @Test
    fun theSameAddressesAndTheSameRouterAreHome() {
        assertTrue(NetworkWatch.isHome(home, "192.168.1.0/24", "192.168.1.1", setOf(usn, cert)))
        // One kind of mark is enough when the router did not answer the other question this time.
        assertTrue(NetworkWatch.isHome(home, "192.168.1.0/24", "192.168.1.1", setOf(cert)))
        assertTrue(NetworkWatch.isHome(home, "192.168.1.0/24", "192.168.1.1", setOf(usn, "usn:another-device-of-the-router")))
    }

    @Test
    fun aCafeWithTheSameAddressesIsNotHome() {
        // The usual case: the same subnet behind the same address, another router.
        assertFalse(NetworkWatch.isHome(home, "192.168.1.0/24", "192.168.1.1", setOf("usn:0000-cafe", "cert:" + "cd".repeat(32))))
        // One mark agrees and the other does not: not the same box.
        assertFalse(NetworkWatch.isHome(home, "192.168.1.0/24", "192.168.1.1", setOf(usn, "cert:" + "cd".repeat(32))))
        // A router that says nothing proves nothing, so nothing is scanned.
        assertFalse(NetworkWatch.isHome(home, "192.168.1.0/24", "192.168.1.1", emptySet()))
        // Marks of kinds the saved reading does not have cannot be compared.
        assertFalse(NetworkWatch.isHome(NetworkWatch.Home("192.168.1.0/24", "192.168.1.1", setOf(usn)), "192.168.1.0/24", "192.168.1.1", setOf(cert)))
        // Other addresses are another network whatever answers.
        assertFalse(NetworkWatch.isHome(home, "192.168.0.0/24", "192.168.0.1", setOf(usn, cert)))
        assertFalse(NetworkWatch.isHome(home, "192.168.1.0/24", null, setOf(usn, cert)))
    }

    private fun device(ip: String, mac: String? = null, name: String? = null) =
        LanDevice(ip, macAddress = mac?.let { MacAddress.parse(it) }, hostnames = listOfNotNull(name))

    @Test
    fun aNewcomerIsToldAboutOnce() {
        val camera = device("192.168.1.64", mac = "44:19:B6:00:00:64", name = "ipc-yard.local")
        val bare = device("192.168.1.80")
        var told = emptySet<String>()
        assertEquals(listOf(camera, bare), NetworkWatch.fresh(listOf(camera, bare), told))
        told = NetworkWatch.remember(told, listOf(camera, bare))
        assertTrue(NetworkWatch.fresh(listOf(camera, bare), told).isEmpty())
        // The camera on another address is still the camera.
        assertTrue(NetworkWatch.fresh(listOf(device("192.168.1.91", mac = "44:19:B6:00:00:64")), told).isEmpty())
        // Another device that was handed the camera's old address is news.
        val phone = device("192.168.1.64", mac = "AA:BB:CC:00:00:01")
        assertEquals(listOf(phone), NetworkWatch.fresh(listOf(phone), told))
    }

    @Test
    fun theMemoryOfNoticesDoesNotGrowWithoutEnd() {
        var told = emptySet<String>()
        for (index in 1..40) told = NetworkWatch.remember(told, listOf(device("10.0.0.$index", name = "host-$index.local")), cap = 30)
        assertEquals(30, told.size)
        val (newest, oldest) = listOf(40, 1).map { device("10.0.0.$it", name = "host-$it.local") }
        assertEquals(listOf(oldest), NetworkWatch.fresh(listOf(newest, oldest), told))
    }

    @Test
    fun theWatchedNetworkIsKept() {
        assertEquals(home, NetworkWatch.decode(NetworkWatch.encode(home)))
        assertNull(NetworkWatch.decode(null))
        assertNull(NetworkWatch.decode("not json"))
        // Without marks there is nothing to know the network by: as good as not watched.
        assertNull(NetworkWatch.decode("""{"label":"192.168.1.0/24","gateway":"192.168.1.1","marks":[]}"""))
    }
}
