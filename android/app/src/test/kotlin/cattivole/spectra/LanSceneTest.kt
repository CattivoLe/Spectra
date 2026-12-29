package cattivole.spectra

import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.HostKind
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanSceneLayout
import cattivole.spectra.core.LanSceneLayout.Host
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.art
import cattivole.spectra.core.kind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors the iOS `LANSceneTests`. */
class LanSceneTest {
    private fun plain(count: Int) = List(count) { Host("192.168.1.${100 + it}", DeviceArt.LAPTOP) }

    @Test fun smallNetworkFitsWhole() {
        val layout = LanSceneLayout(plain(4))
        assertEquals(4, layout.places.size)
        assertEquals(0, layout.left)
    }

    @Test fun emptyNetworkHasNoPlaces() {
        assertTrue(LanSceneLayout(emptyList()).places.isEmpty())
    }

    @Test fun bigNetworkStopsAtCapacityAndNeverSharesASpot() {
        val layout = LanSceneLayout(plain(40))
        assertEquals(LanSceneLayout.CAPACITY, layout.places.size)
        assertEquals(40 - LanSceneLayout.CAPACITY, layout.left)
        assertEquals(layout.places.size, layout.places.map { it.slot }.toSet().size)
    }

    @Test fun riskyHostsComeBeforeNewAndUnknownOnes() {
        val hosts = plain(20) +
            Host("medium", DeviceArt.STORAGE, CheckupWeight.SOON) +
            Host("new", DeviceArt.UNKNOWN, isNew = true) +
            Host("high", DeviceArt.CAMERA, CheckupWeight.NOW)
        assertEquals(listOf("high", "medium", "new", "192.168.1.100"), LanSceneLayout(hosts).places.take(4).map { it.host.ip })
    }

    @Test fun whatIsGoodToKnowIsNotAProblem() {
        val layout = LanSceneLayout(listOf(Host("a", DeviceArt.PRINTER, CheckupWeight.TIP), Host("b", DeviceArt.CAMERA, CheckupWeight.SOON)))
        assertEquals(listOf("b"), layout.places.filter { it.needsAttention }.map { it.host.ip })
    }

    @Test fun thisPhoneStaysOnItsSpotWhateverTheNetwork() {
        val phone = Host("me", DeviceArt.PHONE, isLocal = true)
        val crowded = LanSceneLayout(List(12) { Host("r$it", DeviceArt.CAMERA, CheckupWeight.NOW) } + phone)
        assertEquals(LanSceneLayout.CAPACITY, crowded.places.size)
        assertEquals(LanSceneLayout(listOf(phone)).places.single().slot, crowded.places.single { it.host.isLocal }.slot)
    }

    @Test fun devicesStandInsideTheScene() {
        for (place in LanSceneLayout(plain(6) + Host("me", DeviceArt.PHONE, isLocal = true)).places) {
            val half = DeviceArt.SIDE / 2 * place.slot.scale
            assertTrue(place.slot.x - half >= 0 && place.slot.x + half <= LanSceneLayout.WIDTH)
            assertTrue(place.slot.y - 50 * place.slot.scale >= 0 && place.slot.y <= LanSceneLayout.HEIGHT)
        }
    }

    // Drawings

    private fun host(name: String, gateway: Boolean = false, local: Boolean = false) =
        LanDevice(ipAddress = "192.168.1.50", hostnames = listOf(name), isGateway = gateway, isLocalDevice = local)

    @Test fun namesPickTheDrawing() {
        assertEquals(DeviceArt.STORAGE, host("DiskStation.local").art)
        assertEquals(DeviceArt.LAPTOP, host("MacBook-Pro.local").art)
        assertEquals(DeviceArt.PRINTER, host("HP-Printer.local").art)
        assertEquals(DeviceArt.BOARD, host("raspberrypi.local").art)
        assertEquals(DeviceArt.SPEAKER, host("Sonos-One.local").art)
    }

    @Test fun speakersFromSmartHomeMakersAreNotDrawnAsSensors() {
        val sonos = LanDevice(ipAddress = "192.168.1.50", macAddress = MacAddress.parse("78:28:CA:0A:0B:0C"), hostnames = listOf("Sonos-One.local"))
        assertEquals(DeviceArt.SPEAKER, sonos.art)
    }

    @Test fun routerAndThisPhoneOutrankTheName() {
        assertEquals(DeviceArt.ROUTER, host("DiskStation.local", gateway = true).art)
        assertEquals(DeviceArt.PHONE, host("DiskStation.local", local = true).art)
    }

    @Test fun aHostNothingIsKnownAboutIsAPlainBox() {
        assertEquals(DeviceArt.UNKNOWN, LanDevice(ipAddress = "192.168.1.77").art)
    }

    @Test fun anAndroidThatAnswersAsATelevisionIsABox() {
        val box = LanDevice(ipAddress = "192.168.1.60", hostnames = listOf("Android"), openPorts = listOf(DiscoveredPort(6466, "Android TV")))
        assertEquals(HostKind.MEDIA_BOX, box.kind)
    }
}
