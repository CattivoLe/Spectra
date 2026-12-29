package cattivole.spectra

import cattivole.spectra.core.AccessPointReading
import cattivole.spectra.core.AuthMode
import cattivole.spectra.core.Capabilities
import cattivole.spectra.core.Cipher
import cattivole.spectra.core.DangerScale
import cattivole.spectra.core.FindingSign
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.NetworkVerdict
import cattivole.spectra.core.NetworkVerdict.Kind
import cattivole.spectra.core.SecondaryChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The one line a network's card starts with. The same cases as NetworkVerdictTests.swift. */
class NetworkVerdictTest {
    private fun verdict(auth: Int, own: Boolean = false, wps: Boolean = false, group: Cipher = Cipher(4)) = NetworkVerdict.of(
        AccessPointReading(
            bssid = MacAddress.parse("AA:BB:CC:00:00:01")!!, rssi = -50, channel = 6, secondaryChannel = SecondaryChannel.NONE,
            auth = AuthMode(auth), pairwiseCipher = Cipher(4), groupCipher = group,
            capabilities = if (wps) Capabilities.WPS else 0, countryCode = null, ssidBytes = "Example Home".toByteArray(),
        ),
        own,
    )

    @Test
    fun withoutAPassword() {
        assertEquals(Kind.OPEN, verdict(0, own = true).kind)
        assertEquals(DangerScale.wifi(AuthMode(0), isOwn = true), verdict(0, own = true).weight)
        assertEquals(DangerScale.wifi(AuthMode(0), isOwn = false), verdict(0).weight)
        assertNotEquals(verdict(0, own = true).advice, verdict(0).advice)
        // The missing password matters more than a setting.
        assertEquals(Kind.OPEN, verdict(0, wps = true).kind)
    }

    @Test
    fun oldProtectionIsNamed() {
        for (auth in listOf(1, 2)) {
            assertEquals(Kind.WEAK, verdict(auth).kind)
            assertEquals(DangerScale.wifi(AuthMode(auth), isOwn = true), verdict(auth, own = true).weight)
            assertEquals("Its protection is out of date: " + AuthMode(auth).name, verdict(auth).run { title.format(protection) })
        }
        assertNotEquals(verdict(2, own = true).advice, verdict(2).advice)
    }

    @Test
    fun aSettingWeakensAGoodPassword() {
        assertEquals(Kind.SETTINGS, verdict(3, wps = true).kind)
        assertEquals(Kind.SETTINGS, verdict(3, group = Cipher.TKIP).kind)
        assertEquals(FindingSign.SOON, verdict(6, wps = true).sign)
        assertEquals(Kind.SETTINGS, verdict(9, wps = true).kind)
        assertNotEquals(verdict(3, own = true, wps = true).advice, verdict(3, wps = true).advice)
    }

    @Test
    fun nothingWrongIsATickAndAsksForNothing() {
        for (auth in listOf(3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15)) {
            assertEquals(Kind.FINE, verdict(auth).kind)
            assertEquals(FindingSign.FINE, verdict(auth).sign)
            assertNull(verdict(auth).weight)
            assertNull(verdict(auth).advice)
        }
        assertEquals(Kind.ENCRYPTED_OPEN, verdict(9).kind)
        assertEquals(FindingSign.FINE, verdict(9).sign)
    }

    /** Neither good nor bad: a tick would promise what nobody looked at. */
    @Test
    fun whatIsNotKnownIsNotJudged() {
        assertEquals(Kind.UNKNOWN, verdict(16, wps = true).kind)
        assertEquals(FindingSign.UNKNOWN, verdict(200).sign)
        assertNull(verdict(200).weight)
    }
}
