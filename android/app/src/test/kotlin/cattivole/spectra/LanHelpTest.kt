package cattivole.spectra

import cattivole.spectra.core.LanHelp
import cattivole.spectra.core.LanHelp.with
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.SensorProtocol
import cattivole.spectra.core.SubnetInfo
import cattivole.spectra.core.WakeOnLan
import cattivole.spectra.core.WakeResult
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors LANHelpTests.swift and the v12 part of SensorProtocolTests.swift. */
class LanHelpTest {
    private fun mac(text: String): MacAddress = requireNotNull(WakeOnLan.parse(text))
    private val mac = mac("3C:22:FB:11:22:33")
    private val pc = mac("8C:EC:4B:21:32:43")
    private val router = mac("50:C7:BF:12:34:56")

    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    /** The bytes test_macs_answer_layout checks in the firmware. */
    @Test
    fun decodesHardwareAddresses() {
        val data = bytes(
            0x27, 0x07, 0x00,
            0xC0, 0xA8, 0x01, 0x4D, 0x18,
            0xC0, 0xA8, 0x01, 0x01,
            0x00, 0x01, 0x02,
            0xC0, 0xA8, 0x01, 0x0A, 0x3C, 0x22, 0xFB, 0x11, 0x22, 0x33,
            0xC0, 0xA8, 0x01, 0x46, 0x8C, 0xEC, 0x4B, 0x21, 0x32, 0x43,
        )
        val part = (SensorProtocol.decode(data) as SensorProtocol.Message.Addresses).part
        assertEquals(LanHelp.Answer(7, LanHelp.Status.OK, LanHelp.Place("192.168.1.77", 24, "192.168.1.1")), part.answer)
        assertEquals(1, part.parts)
        assertEquals(mac.text, part.found["192.168.1.10"]?.text)
        assertEquals(pc.text, part.found["192.168.1.70"]?.text)
        assertNull(SensorProtocol.decode(data.copyOf(data.size - 1)))
    }

    @Test
    fun decodesWakeAnswer() {
        val data = bytes(0x28, 0x09, 0x01, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        val answer = LanHelp.Answer(9, LanHelp.Status.NOT_JOINED, LanHelp.Place("0.0.0.0", 0, "0.0.0.0"))
        assertEquals(SensorProtocol.Message.WakeAnswer(answer), SensorProtocol.decode(data))
        assertNull(SensorProtocol.decode(data.copyOf(11)))
    }

    /** The bytes test_find_macs_request and test_wake_request read in the firmware. */
    @Test
    fun encodesQuestions() {
        assertArrayEquals(
            bytes(0x10, 7, 4, 0x48, 0x6F, 0x6D, 0x65, 2, 192, 168, 1, 10, 192, 168, 1, 70),
            SensorProtocol.Command.FindAddresses(7, "Home", listOf("192.168.1.10", "192.168.1.70")).data,
        )
        assertArrayEquals(
            bytes(0x11, 9, 0, 0x8C, 0xEC, 0x4B, 0x21, 0x32, 0x43, 192, 168, 1, 70),
            SensorProtocol.Command.Wake(9, "", pc, "192.168.1.70").data,
        )
    }

    @Test
    fun eachHostKeepsItsOwnAddress() {
        val found = mapOf("192.168.1.10" to mac, "192.168.1.70" to pc)
        assertEquals(found, LanHelp.own(found, emptyMap(), "192.168.1.1"))
    }

    @Test
    fun anAddressSeveralHostsShareIsNobodys() {
        // The router answers for .10, and the host known as .20 for .70.
        val found = mapOf("192.168.1.1" to router, "192.168.1.10" to router, "192.168.1.70" to pc)
        assertTrue(LanHelp.own(found, mapOf("192.168.1.20" to pc), "192.168.1.1").isEmpty())
    }

    @Test
    fun theRouterAndKnownHostsAreLeftAlone() {
        val found = mapOf("192.168.1.1" to router, "192.168.1.70" to mac)
        assertTrue(LanHelp.own(found, mapOf("192.168.1.70" to pc), "192.168.1.1").isEmpty())
    }

    @Test
    fun theSensorHasToBeOnThePhonesNetwork() {
        val place = LanHelp.Place("192.168.1.77", 24, "192.168.1.1")
        fun phone(ip: String, prefix: Int, gateway: String?) = SubnetInfo(ip, prefix, gateway, "wlan0")
        assertTrue(place.isOn(phone("192.168.1.23", 24, "192.168.1.1")))
        assertFalse(place.isOn(phone("192.168.2.23", 24, "192.168.2.1")))
        assertFalse(place.isOn(phone("192.168.1.23", 23, "192.168.1.1")))
        // Another network with the same addresses.
        assertFalse(place.isOn(phone("192.168.1.23", 24, "192.168.1.254")))
        assertTrue(place.isOn(phone("192.168.1.23", 24, null)))
    }

    @Test
    fun theOtherBandOfTheRouterWillDo() {
        val saved = listOf("Cafe", "Attic", "Attic-5", "Home_2.4GHz", "5G")
        assertEquals(listOf("Attic-5", "Attic"), LanHelp.joinable("Attic-5", saved))
        assertEquals(listOf("Attic", "Attic-5"), LanHelp.joinable("Attic", saved))
        assertEquals(listOf("Home_2.4GHz"), LanHelp.joinable("Home_5G", saved))
        assertEquals(listOf("Home 5"), LanHelp.joinable("Home", listOf("Home2", "Home 5")))
        assertEquals(listOf("5G"), LanHelp.joinable("5G", listOf("", "5G", "Cafe")))
        assertTrue(LanHelp.joinable(null, saved).isEmpty())
    }

    @Test
    fun theSensorOnlyAddsToWhatThePhoneSent() {
        assertEquals(WakeResult.SENSOR, WakeResult.DIRECT.with(LanHelp.Wake.SENT))
        assertEquals(WakeResult.SENSOR, WakeResult.HELD_BY_VPN.with(LanHelp.Wake.SENT))
        assertEquals(WakeResult.DIRECT_SENSOR_ELSEWHERE, WakeResult.DIRECT.with(LanHelp.Wake.ELSEWHERE))
        assertEquals(WakeResult.FAILED, WakeResult.FAILED.with(LanHelp.Wake.ELSEWHERE))
        assertEquals(WakeResult.DIRECT, WakeResult.DIRECT.with(LanHelp.Wake.UNAVAILABLE))
    }
}
