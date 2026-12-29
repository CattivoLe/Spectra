package cattivole.spectra

import cattivole.spectra.assistant.AssistantCards
import cattivole.spectra.assistant.AssistantSnapshot
import cattivole.spectra.assistant.CardFacts
import cattivole.spectra.assistant.CardFinding
import cattivole.spectra.assistant.CardRisk
import cattivole.spectra.core.AccessPointReading
import cattivole.spectra.core.AuthMode
import cattivole.spectra.core.Capabilities
import cattivole.spectra.core.Cipher
import cattivole.spectra.core.DeauthEvent
import cattivole.spectra.core.FrameProtection
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.PhoneWifi
import cattivole.spectra.core.RadioSource
import cattivole.spectra.core.SecondaryChannel
import cattivole.spectra.core.Threats
import cattivole.spectra.core.TrackedNetwork
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Locale

/**
 * Protected management frames (802.11w): what the security type says, what the Wi‑Fi card makes of it and how a
 * deauthentication finding changes. The same cases as FrameProtectionTests.swift, and the phone's own scan besides.
 */
class FrameProtectionTest {
    private val original = Locale.getDefault()
    private val now = 1_800_000_000_000L

    @Before
    fun english() = Locale.setDefault(Locale.ENGLISH)

    @After
    fun restore() = Locale.setDefault(original)

    @Test
    fun theSecurityTypeSaysHowFarFramesAreProtected() {
        fun of(raw: Int) = FrameProtection.of(AuthMode(raw))
        // WPA3 in all its forms, OWE and DPP cannot be used without it.
        for (raw in listOf(6, 9, 10, 11, 13, 14)) assertEquals(FrameProtection.REQUIRED, of(raw))
        // The mixes offer it and let old devices in without it.
        for (raw in listOf(7, 12, 15)) assertEquals(FrameProtection.OPTIONAL, of(raw))
        // Open, WEP and WPA have no such thing.
        for (raw in listOf(0, 1, 2)) assertEquals(FrameProtection.NONE, of(raw))
        // WPA2 may run with it or without, and the scan does not say.
        for (raw in listOf(3, 4, 5, 8, 99)) assertEquals(FrameProtection.UNKNOWN, of(raw))
    }

    @Test
    fun thePhonesOwnScanSaysItOutright() {
        fun scanned(capabilities: String) = FrameProtection.of(PhoneWifi.reading("02:00:00:00:00:01", "Home", -50, 5180, capabilities, 80)!!)
        // A WPA2 network that insists on it, one that offers it, and one that says nothing.
        assertEquals(FrameProtection.REQUIRED, scanned("[WPA2-PSK-CCMP][RSN-PSK-CCMP][ESS][MFPR][MFPC]"))
        assertEquals(FrameProtection.OPTIONAL, scanned("[WPA2-PSK-CCMP][RSN-PSK-CCMP][ESS][MFPC]"))
        assertEquals(FrameProtection.UNKNOWN, scanned("[WPA2-PSK-CCMP][RSN-PSK-CCMP][ESS]"))
        // Without the flags the security type still speaks.
        assertEquals(FrameProtection.REQUIRED, scanned("[RSN-SAE-CCMP][ESS]"))
        assertNull(FrameProtection.fromScan("[WPA2-PSK-CCMP][ESS]"))
        // A WPA3-only network is not taken for a WPA2/WPA3 mix because both are "RSN".
        assertEquals(AuthMode.WPA3_PSK, PhoneWifi.parseCapabilities("[RSN-SAE-CCMP][ESS]").auth)
        assertEquals(AuthMode.WPA3_PSK, PhoneWifi.parseCapabilities("[RSN-SAE+FT/SAE-CCMP][ESS][MFPR][MFPC]").auth)
        assertEquals(AuthMode.WPA2_WPA3_PSK, PhoneWifi.parseCapabilities("[RSN-PSK+SAE-CCMP][ESS][MFPC]").auth)
        assertEquals(AuthMode.WPA2_PSK, PhoneWifi.parseCapabilities("[RSN-PSK-CCMP][ESS]").auth)
    }

    private fun network(security: String, protection: FrameProtection, current: Boolean = false) = AssistantSnapshot.Wifi(
        name = "Home", bssid = "52:FF:20:11:22:31", rssi = -48, channel = 36, band = "5", security = security,
        isCurrent = current, frameProtection = protection,
    )

    private fun card(ap: AssistantSnapshot.Wifi, deauth: Boolean = false): CardFacts {
        val findings = if (deauth) {
            listOf(AssistantSnapshot.Finding("critical", "Devices are being forced off Wi‑Fi", "8 frames", listOf(ap.bssid.lowercase()), "deauthAttack"))
        } else {
            emptyList()
        }
        return AssistantCards.wifi(AssistantSnapshot(wifi = listOf(ap), findings = findings, sensorConnected = true), ap.bssid, now)
    }

    private val protected = "Management frames are protected (802.11w): forged “disconnect” frames do not work on this network."
    private val optional = "Protected management frames (802.11w) are optional here: a device that joined the old way (WPA2) can still be knocked off by forged frames."
    private val cannot = "This kind of security cannot protect management frames (802.11w), so forged “disconnect” frames work on the network."
    private val nothingShows = "Nothing shows that this network protects its management frames (802.11w); without that, forged “disconnect” frames work. WPA3, or PMF turned on in the router, stops them."
    private val cannotTell = "The app cannot tell whether your network protects management frames (802.11w). Without it anyone nearby can knock devices off; the router's Wi‑Fi settings have the switch (PMF or WPA3)."

    @Test
    fun theWifiCardSaysWhatIsKnown() {
        val wpa3 = card(network("WPA3", FrameProtection.REQUIRED))
        assertTrue(CardFinding(CardRisk.OK, protected) in wpa3.findings)
        assertTrue(wpa3.data.contains("Protected management frames (802.11w, PMF) on this network: required"))
        assertTrue(wpa3.data.contains("PMF required"))
        assertTrue(CardFinding(CardRisk.INFO, optional) in card(network("WPA2/WPA3", FrameProtection.OPTIONAL)).findings)
    }

    @Test
    fun anUnknownNetworkIsLeftAloneUnlessItIsYoursOrUnderAttack() {
        val texts = listOf(protected, optional, cannot, nothingShows, cannotTell)
        // Somebody's WPA2 network, nothing going on: not a word.
        assertFalse(card(network("WPA2", FrameProtection.UNKNOWN)).findings.any { it.text in texts })
        // The same for an open one: its trouble is said by the encryption finding.
        assertFalse(card(network("Open", FrameProtection.NONE)).findings.any { it.text in texts })
        // Your own: worth knowing that it is not known, and where the switch is.
        val mine = card(network("WPA2", FrameProtection.UNKNOWN, current = true))
        assertTrue(CardFinding(CardRisk.INFO, cannotTell) in mine.findings)
        assertTrue(mine.data.contains("on this network: not known"))
    }

    @Test
    fun underDeauthenticationTheCardSaysWhetherItWorks() {
        assertTrue(CardFinding(CardRisk.WARNING, nothingShows) in card(network("WPA2", FrameProtection.UNKNOWN), deauth = true).findings)
        assertTrue(CardFinding(CardRisk.WARNING, cannot) in card(network("WPA", FrameProtection.NONE), deauth = true).findings)
        assertTrue(CardFinding(CardRisk.WARNING, optional) in card(network("WPA2/WPA3", FrameProtection.OPTIONAL), deauth = true).findings)
        assertTrue(CardFinding(CardRisk.OK, protected) in card(network("WPA3", FrameProtection.REQUIRED), deauth = true).findings)
    }

    @Test
    fun deauthAgainstAProtectedNetworkIsAWarningThatSaysSo() {
        val bssid = MacAddress(byteArrayOf(1, 2, 3, 4, 5, 6))
        fun tracked(auth: AuthMode) = TrackedNetwork(
            AccessPointReading(bssid, -50, 6, SecondaryChannel.NONE, auth, Cipher.CCMP, Cipher.CCMP, Capabilities.N, null, "Home".encodeToByteArray()),
            0, 0, mutableListOf(), source = RadioSource.SENSOR,
        )
        val event = DeauthEvent(bssid, MacAddress(ByteArray(6) { 0xFF.toByte() }), bssid, 7, -40, 6, 8)
        val plain = Threats.assess(listOf(tracked(AuthMode.WPA2_PSK)), listOf(event)).first()
        assertEquals(Threats.Severity.CRITICAL, plain.severity)
        assertFalse(plain.shielded)
        val shielded = Threats.assess(listOf(tracked(AuthMode.WPA3_PSK)), listOf(event)).first()
        assertEquals(Threats.Kind.DEAUTH_ATTACK, shielded.kind)
        assertEquals(Threats.Severity.WARNING, shielded.severity)
        assertTrue(shielded.shielded)
    }
}
