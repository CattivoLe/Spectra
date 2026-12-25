package cattivole.spectra

import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanProfile
import cattivole.spectra.core.riskFindings
import cattivole.spectra.core.serviceName
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Port 5000 is told apart by what answers on it. Mirrors the iOS `PortRiskTests`. */
class Port5000Test {
    private fun host(vararg ports: Int, server: String? = null, answered: Boolean = true) = LanDevice(
        "192.168.1.50",
        // The name older versions saved.
        openPorts = ports.map { DiscoveredPort(it, if (it == 5000 || it == 1900) "UPnP" else "TCP") },
        portsScanned = true,
        profile = LanProfile(banners = if (answered) listOf(HttpBanner(5000, false, 200, server, null, null, null)) else emptyList()),
    )

    private fun name(device: LanDevice) = device.serviceName(device.openPorts.first { it.number == 5000 })

    @Test
    fun nasHasAWebPage() {
        for (device in listOf(host(5000, server = "nginx"), host(5000), host(5000, answered = false))) {
            assertEquals("HTTP", name(device))
            assertEquals(listOf("Web page without encryption"), device.riskFindings.map { it.title })
        }
        val both = host(80, 1900, 5000, server = "nginx").riskFindings
        assertEquals(listOf(80, 5000), both.first { 80 in it.ports }.ports)
        assertEquals(listOf(1900), both.first { 1900 in it.ports }.ports)
    }

    @Test
    fun upnpWhenTheServerSaysSo() {
        val device = host(80, 5000, server = "Linux/5.4 UPnP/1.0 MiniUPnPd/2.1")
        assertEquals("UPnP", name(device))
        assertEquals(listOf(5000), device.riskFindings.first { it.title == "UPnP" }.ports)
        assertEquals(listOf(80), device.riskFindings.first { 80 in it.ports }.ports)
    }

    @Test
    fun macReceivesAirPlay() {
        for (device in listOf(host(5000, server = "AirTunes/775.3.1"), host(5000, 7000, answered = false))) {
            assertEquals("AirPlay", name(device))
            assertTrue(device.riskFindings.isEmpty())
        }
    }
}
