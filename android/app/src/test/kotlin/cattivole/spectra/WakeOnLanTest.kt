package cattivole.spectra

import cattivole.spectra.core.DeviceLabel
import cattivole.spectra.core.DeviceLabels
import cattivole.spectra.core.DeviceTrust
import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanIdentity
import cattivole.spectra.core.LanProfile
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.SubnetInfo
import cattivole.spectra.core.WakeOnLan
import cattivole.spectra.core.WindowsHost
import cattivole.spectra.core.canWake
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors WakeOnLANTests.swift. */
class WakeOnLanTest {
    private val address = requireNotNull(WakeOnLan.parse("AA:BB:CC:00:00:01"))

    @Test
    fun packetIsSixFFThenTheAddressSixteenTimes() {
        val packet = WakeOnLan.packet(address)
        assertEquals(102, packet.size)
        assertTrue(packet.take(6).all { it == 0xFF.toByte() })
        for (copy in 0 until 16) assertArrayEquals(address.bytes, packet.copyOfRange(6 + copy * 6, 12 + copy * 6))
    }

    @Test
    fun addressIsReadInEveryUsualSpelling() {
        for (text in listOf("AA:BB:CC:00:00:01", "aa-bb-cc-00-00-01", "aabb.cc00.0001", "AABBCC000001", "  aa:bb:cc:00:00:01\n")) {
            assertEquals(text, address, WakeOnLan.parse(text))
        }
    }

    @Test
    fun whatIsNoCardsAddressIsRefused() {
        val wrong = listOf(
            "", "AA:BB:CC:00:00", "AA:BB:CC:00:00:01:02", "AA:BB:CC:00:00:0G", "AA:BB-CC:00:00:01", "A:BB:CC:00:00:01",
            "+A:BB:CC:00:00:01", "AABBCC00001", "192.168.1.70",
            // Nobody's, everybody's, and a multicast group's.
            "00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF", "01:00:5E:00:00:01",
        )
        for (text in wrong) assertNull(text, WakeOnLan.parse(text))
    }

    @Test
    fun broadcastAddressFollowsThePrefix() {
        fun broadcast(ip: String, prefix: Int) = SubnetInfo(ip, prefix, null, null).broadcastAddress
        assertEquals("192.168.1.255", broadcast("192.168.1.23", 24))
        assertEquals("192.168.1.127", broadcast("192.168.1.100", 25))
        assertEquals("10.0.3.255", broadcast("10.0.1.7", 22))
        assertEquals("172.16.255.255", broadcast("172.16.4.5", 16))
        assertEquals("10.255.255.255", broadcast("10.1.2.3", 8))
        assertEquals("192.168.1.3", broadcast("192.168.1.2", 30))
        // Two addresses or one: nobody else to tell.
        assertNull(broadcast("192.168.1.2", 31))
        assertNull(broadcast("192.168.1.2", 32))
        assertNull(broadcast("nonsense", 24))
    }

    @Test
    fun subnetKnowsItsOwn() {
        val subnet = SubnetInfo("192.168.1.23", 24, null, null)
        assertTrue(subnet.contains("192.168.1.70"))
        assertFalse(subnet.contains("192.168.2.70"))
        assertFalse(subnet.contains("nonsense"))
        assertTrue(SubnetInfo("10.0.1.7", 22, null, null).contains("10.0.3.9"))
    }

    @Test
    fun computersStorageAndUnknownHostsAreOffered() {
        fun host(name: String?, gateway: Boolean = false, local: Boolean = false, profile: LanProfile = LanProfile()) = LanDevice(
            ipAddress = "192.168.1.70", hostnames = listOfNotNull(name), isGateway = gateway, isLocalDevice = local, profile = profile,
        )
        assertTrue(host("MacBook-Air.local").canWake(null))
        assertTrue(host("DiskStation.local").canWake(null))
        assertTrue(host(null, profile = LanProfile(windows = WindowsHost("OFFICE-PC", null, emptyList(), false))).canWake(null))
        assertFalse(host("Canon-Printer.local").canWake(null))
        assertFalse(host("Living-Room-TV.local").canWake(null))
        // A computer behind a firewall says nothing about itself.
        assertTrue(host(null).canWake(null))
        assertTrue(host("smart-plug").canWake(null))
        // TVs and players once their address is known, printers never.
        assertTrue(LanDevice("192.168.1.70", hostnames = listOf("Living-Room-TV.local")).apply { macAddress = address }.canWake(null))
        assertFalse(LanDevice("192.168.1.70", hostnames = listOf("Canon-Printer.local")).apply { macAddress = address }.canWake(null))
        // The owner knows better, but the router and this phone are awake as it is.
        assertTrue(host("Living-Room-TV.local").canWake(address))
        assertFalse(host("router", gateway = true).canWake(address))
        assertFalse(host("Pixel-8", local = true).canWake(address))
    }

    /** A node-status answer: the question, a compressed name, then the table of names and the card's address. */
    private fun nodeStatus(ending: ByteArray): ByteArray {
        fun entry(name: String, flags: Int) = name.padEnd(15).encodeToByteArray() + byteArrayOf(0, flags.toByte(), 0)
        return LanIdentity.netbiosNodeStatusRequest() +
            byteArrayOf(0xC0.toByte(), 0x0C, 0, 0x21, 0, 1, 0, 0, 0, 0, 0, 65, 2) +
            entry("OFFICE-PC", 0x04) + entry("WORKGROUP", 0x84) + ending
    }

    @Test
    fun windowsTellsItsAddress() {
        val answer = nodeStatus(address.bytes)
        assertEquals(listOf("OFFICE-PC", "WORKGROUP"), LanIdentity.parseNetBios(answer).map { it.name })
        assertEquals(address, LanIdentity.netbiosAddress(answer))
        // Samba sends zeros, and an answer may be cut short.
        assertNull(LanIdentity.netbiosAddress(nodeStatus(ByteArray(6))))
        assertNull(LanIdentity.netbiosAddress(answer.dropLast(1).toByteArray()))
        assertNull(LanIdentity.netbiosAddress(ByteArray(0)))
    }

    @Test
    fun linuxAnnouncesItsAddress() {
        assertEquals("picam" to address, LanIdentity.workstation("picam [aa:bb:cc:00:00:01]"))
        assertEquals("picam" to address, LanIdentity.workstation("picam\\032[aa:bb:cc:00:00:01]"))
        assertNull(LanIdentity.workstation("picam"))
        assertNull(LanIdentity.workstation("picam [00:00:00:00:00:00]"))
    }

    @Test
    fun typedAddressIsKeptWithTheLabel() {
        val store = MemoryTextStore()
        val labels = DeviceLabels(store)
        val computer = LanDevice("192.168.1.70", hostnames = listOf("office-pc"), openPorts = listOf(DiscoveredPort(445, "SMB")))
        labels.set(DeviceLabel("Work", DeviceTrust.TRUSTED, "desk"), computer)
        labels.setWakeAddress(address, computer)

        // Found again by name at another address after a restart, with the rest of the label in place.
        val later = LanDevice("192.168.1.71", hostnames = listOf("office-pc"))
        assertEquals(DeviceLabel("Work", DeviceTrust.TRUSTED, "desk", address), DeviceLabels(store).label(later))

        labels.set(DeviceLabel(), computer)
        assertNull(DeviceLabels(store).label(later))
    }

    @Test
    fun addressAloneMakesALabel() {
        val store = MemoryTextStore()
        val saved = LanDevice("192.168.1.70", hostnames = listOf("office-pc")).also { it.isNew = true }
        DeviceLabels(store).setWakeAddress(address, saved)
        assertEquals(address, DeviceLabels(store).label(saved)?.wakeAddress)
        assertTrue("a saved host stays as it was saved", saved.isNew)
        assertEquals(address, MacAddress.parse("AA:BB:CC:00:00:01"))
    }
}
