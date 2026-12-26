package cattivole.spectra

import cattivole.spectra.assistant.AssistantCards
import cattivole.spectra.assistant.AssistantDigest
import cattivole.spectra.assistant.AssistantSnapshot
import cattivole.spectra.assistant.CardFinding
import cattivole.spectra.assistant.CardRisk
import cattivole.spectra.assistant.InternetCards
import cattivole.spectra.core.DnsCompare
import cattivole.spectra.core.DnsReport
import cattivole.spectra.core.DnsSubstitution
import cattivole.spectra.core.InspectJson
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Locale

/** The phone's name lookups against an independent resolver's. The same cases as DNSCompareTests.swift. */
class DnsCompareTest {
    private val original = Locale.getDefault()

    @Before
    fun english() = Locale.setDefault(Locale.ENGLISH)

    @After
    fun restore() = Locale.setDefault(original)

    @Test
    fun oneAddressInCommonIsTheSameSite() {
        assertEquals(DnsCompare.Verdict.Same, DnsCompare.judge(listOf("93.184.216.34"), listOf("93.184.216.34")))
        assertEquals(DnsCompare.Verdict.Same, DnsCompare.judge(listOf("1.2.3.4", "142.250.1.5"), listOf("142.250.1.5", "142.250.1.6")))
    }

    @Test
    fun aLocalAddressForAPublicSiteIsASubstitution() {
        assertEquals(DnsCompare.Verdict.Local("192.168.1.1"), DnsCompare.judge(listOf("192.168.1.1"), listOf("142.250.1.5")))
        // A filter's sinkhole is one too.
        assertEquals(DnsCompare.Verdict.Local("0.0.0.0"), DnsCompare.judge(listOf("0.0.0.0"), listOf("142.250.1.5")))
        assertEquals(DnsCompare.Verdict.Local("10.0.0.7"), DnsCompare.judge(listOf("8.8.4.4", "10.0.0.7"), listOf("142.250.1.5")))
    }

    @Test
    fun differentPublicAddressesNeedTheCertificateToTell() {
        // A large site answers from another of its servers: not a substitution by itself.
        assertEquals(DnsCompare.Verdict.Differs("151.101.1.1"), DnsCompare.judge(listOf("151.101.1.1"), listOf("151.101.65.1")))
    }

    @Test
    fun nothingToCompareIsNotAVerdict() {
        assertEquals(DnsCompare.Verdict.Unknown, DnsCompare.judge(emptyList(), listOf("1.1.1.1")))
        assertEquals(DnsCompare.Verdict.Unknown, DnsCompare.judge(listOf("1.1.1.1"), emptyList()))
        // An IPv6-only answer is left alone: only IPv4 is compared.
        assertEquals(DnsCompare.Verdict.Unknown, DnsCompare.judge(listOf("64:ff9b::5db8:d822"), listOf("93.184.216.34")))
    }

    @Test
    fun publicAndLocalAddressesAreToldApart() {
        for (address in listOf("8.8.8.8", "93.184.216.34", "172.32.0.1", "100.63.0.1", "198.20.0.1", "223.255.255.1")) assertTrue(address, DnsCompare.isPublic(address))
        for (address in listOf("10.1.2.3", "192.168.0.1", "172.16.0.1", "172.31.255.255", "127.0.0.1", "169.254.1.1", "100.64.0.1", "100.127.0.1", "0.0.0.0", "198.18.0.1", "224.0.0.1", "255.255.255.255")) {
            assertFalse(address, DnsCompare.isPublic(address))
        }
        for (text in listOf("", "1.2.3", "1.2.3.4.5", "256.1.1.1", "a.b.c.d", "::1", "1..2.3")) {
            assertNull(text, DnsCompare.ipv4(text))
            assertFalse(DnsCompare.isPublic(text))
        }
    }

    @Test
    fun theIndependentAnswerIsReadFromJson() {
        val json = """{"Status":0,"Answer":[{"name":"www.apple.com","type":5,"TTL":300,"data":"www.apple.com.edgekey.net."},""" +
            """{"name":"e6858.dsce9.akamaiedge.net","type":1,"TTL":20,"data":"23.45.67.89"},{"name":"x","type":1,"TTL":20,"data":"23.45.67.90"}]}"""
        assertEquals(listOf("23.45.67.89", "23.45.67.90"), DnsCompare.addresses(json))
        assertTrue(DnsCompare.addresses("""{"Status":3}""").isEmpty())
        assertTrue(DnsCompare.addresses("<html>blocked</html>").isEmpty())
    }

    private fun link(compared: Int?, vararg substituted: DnsSubstitution) =
        AssistantSnapshot.Link(checkedAt = 0, status = "online", dnsCompared = compared, dnsSubstituted = substituted.toList())

    @Test
    fun theCardsSayWhatTheComparisonShowed() {
        val fine = link(4)
        assertEquals(listOf(CardFinding(CardRisk.OK, "Name lookups give the real addresses: 4 well-known sites match an independent resolver.")), InternetCards.dnsFindings(fine))
        // A card about something else does not carry the good news along.
        assertTrue(InternetCards.dnsFindings(fine, quiet = true).isEmpty())
        assertTrue(AssistantDigest.dnsLines(fine).single().contains("4 well-known sites"))

        val bad = link(4, DnsSubstitution("www.google.com", "203.0.113.9", local = false), DnsSubstitution("www.apple.com", "192.168.1.1", local = true))
        val found = InternetCards.dnsFindings(bad, quiet = true)
        assertEquals(CardRisk.CRITICAL, found[0].risk)
        assertTrue(found[0].text.startsWith("Name lookups are being redirected: www.google.com gets the address 203.0.113.9"))
        assertEquals(CardFinding(CardRisk.WARNING, "The DNS resolver answers www.apple.com with a local address (192.168.1.1): a filter or a redirect on the router or the phone."), found[1])
        val lines = AssistantDigest.dnsLines(bad)
        assertTrue(lines[0].startsWith("- DNS substitution: www.google.com is answered with 203.0.113.9"))
        assertTrue(lines[1].contains("the local address 192.168.1.1"))
        // Never compared: not a word, good or bad.
        assertTrue(InternetCards.dnsFindings(link(null)).isEmpty())
        assertTrue(AssistantDigest.dnsLines(link(null)).isEmpty())
    }

    @Test
    fun theLocalNetworkCardCarriesASubstitution() {
        val router = AssistantSnapshot.Host(ip = "192.168.1.1", name = "Router", isGateway = true)
        val s = AssistantSnapshot(hosts = listOf(router), link = link(4, DnsSubstitution("www.google.com", "203.0.113.9", local = false)))
        assertTrue(AssistantCards.lan(s, 0).findings.any { it.risk == CardRisk.CRITICAL && it.text.contains("www.google.com") })
        assertFalse(AssistantCards.lan(AssistantSnapshot(hosts = listOf(router), link = link(4)), 0).findings.any { it.text.contains("independent resolver") })
    }

    @Test
    fun aSavedCheckKeepsTheComparison() {
        val report = DnsReport(configured = listOf("192.168.1.1"), compared = 4, substituted = listOf(DnsSubstitution("www.google.com", "203.0.113.9", false)))
        assertEquals(report, InspectJson.dns(InspectJson.dns(report)))
        // A check saved before the comparison existed reads as not compared.
        val old = InspectJson.dns(InspectJson.dns(DnsReport(configured = listOf("192.168.1.1"))))
        assertNull(old.compared)
        assertNull(old.substituted)
    }

    private val differs = DnsCompare.Verdict.Differs("203.0.113.9")

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun certificatesAreAskedForTogether() = runTest {
        val ready = mutableListOf<String?>()
        val result = DnsCompare.compare(
            DnsCompare.NAMES,
            ask = { delay(1_000); differs },
            // Every server is slow to refuse.
            isGenuine = { name, _ -> delay(5_000); name == DnsCompare.NAMES[1] },
            found = { ready += it?.name },
        )
        assertEquals(6_000L, testScheduler.currentTime)
        assertEquals(4, ready.size)
        assertEquals(4 to DnsCompare.NAMES.filterIndexed { index, _ -> index != 1 }.map { DnsSubstitution(it, "203.0.113.9", local = false) }, result)
    }

    @Test
    fun slowNameHoldsUpNoOther() = runTest {
        val ready = mutableListOf<DnsSubstitution?>()
        val limited = withTimeoutOrNull(15_000) {
            DnsCompare.compare(
                listOf("slow", "same", "local", "unknown"),
                ask = {
                    when (it) {
                        "slow" -> { delay(60_000); DnsCompare.Verdict.Same }
                        "same" -> DnsCompare.Verdict.Same
                        "local" -> DnsCompare.Verdict.Local("192.168.0.2")
                        else -> DnsCompare.Verdict.Unknown
                    }
                },
                isGenuine = { _, _ -> true },
                found = { ready += it },
            )
        }
        assertNull(limited)
        assertEquals(listOf(null, DnsSubstitution("local", "192.168.0.2", local = true)), ready)
        assertNull(DnsCompare.compare(listOf("a"), { DnsCompare.Verdict.Unknown }, { _, _ -> true }) { })
    }
}
