package cattivole.spectra

import cattivole.spectra.assistant.CardRisk
import cattivole.spectra.assistant.ui.sign
import cattivole.spectra.core.CheckupVerdict
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.FindingSign
import cattivole.spectra.core.FindingSign.FINE
import cattivole.spectra.core.FindingSign.NOW
import cattivole.spectra.core.FindingSign.SOON
import cattivole.spectra.core.FindingSign.TIP
import cattivole.spectra.core.FindingSign.UNKNOWN
import cattivole.spectra.core.InternetAccess
import cattivole.spectra.core.LinkInspection
import cattivole.spectra.core.ResourceReach
import cattivole.spectra.core.StayFinding
import cattivole.spectra.core.StayVerdict
import cattivole.spectra.core.TlsObservation
import cattivole.spectra.core.sign
import cattivole.spectra.ui.icon
import org.junit.Assert.assertEquals
import org.junit.Test

/** One set of signs for every conclusion. The same tables as FindingSignTests.swift, case for case. */
class FindingSignTest {
    @Test
    fun everySignHasAShapeOfItsOwn() {
        assertEquals(
            listOf("Rounded.Report", "Rounded.Warning", "Rounded.Info", "Rounded.CheckCircle", "AutoMirrored.Rounded.Help"),
            FindingSign.entries.map { it.icon.name },
        )
    }

    @Test
    fun aLevelHasOneSign() {
        assertEquals(listOf(NOW, SOON, TIP), listOf(CheckupWeight.NOW, CheckupWeight.SOON, CheckupWeight.TIP).map { it.sign })
        assertEquals(listOf(NOW, SOON, TIP, FINE), listOf(CardRisk.CRITICAL, CardRisk.WARNING, CardRisk.INFO, CardRisk.OK).map { it.sign })
    }

    @Test
    fun verdictsOfTheCheckup() {
        assertEquals(
            listOf(NOW, SOON, UNKNOWN, FINE),
            listOf(CheckupVerdict.ACT, CheckupVerdict.IMPROVE, CheckupVerdict.INCOMPLETE, CheckupVerdict.CLEAR).map { it.sign },
        )
    }

    /** Neither red nor a tick: a phone cannot tell that a room is safe, nor that it is not. */
    @Test
    fun verdictsOfAStay() {
        assertEquals(
            listOf(SOON, SOON, UNKNOWN, null),
            listOf(StayVerdict.LOOK, StayVerdict.CHECK, StayVerdict.PARTIAL, StayVerdict.QUIET).map { it.sign },
        )
        fun finding(weight: String, explained: Boolean = false) = StayFinding("a", emptyList(), weight, explained = explained).sign
        assertEquals(listOf(SOON, SOON, TIP, TIP), listOf("look", "check", "note", "later").map { finding(it) })
        assertEquals(TIP, finding("look", explained = true))
    }

    /** What does not open is a breakdown, not a danger. */
    @Test
    fun whatTheConnectionLetsThrough() {
        assertEquals(
            listOf(FINE, SOON, SOON, SOON),
            listOf(InternetAccess.FULL, InternetAccess.FILTERED, InternetAccess.WHITELIST_ONLY, InternetAccess.NONE).map { it.sign },
        )
        assertEquals(FINE, ResourceReach("example.com", ok = true, millis = 20).sign)
        assertEquals(SOON, ResourceReach("example.com", ok = false, millis = null).sign)
    }

    @Test
    fun certificates() {
        fun seen(trusted: Boolean, expected: Boolean, error: String? = null) = TlsObservation("example.com", null, trusted, expected, error).sign
        assertEquals(FINE, seen(trusted = true, expected = true))
        assertEquals(NOW, seen(trusted = false, expected = true))
        assertEquals(NOW, seen(trusted = true, expected = false))
        assertEquals(UNKNOWN, seen(trusted = false, expected = false, error = "timed out"))
    }

    @Test
    fun links() {
        val verdicts = listOf(LinkInspection.Verdict.NO_FLAGS, LinkInspection.Verdict.CAUTION, LinkInspection.Verdict.SUSPICIOUS, LinkInspection.Verdict.DANGEROUS)
        assertEquals(listOf(FINE, SOON, SOON, NOW), verdicts.map { it.sign })
        fun finding(kind: LinkInspection.Kind, severity: LinkInspection.Severity) = LinkInspection.Finding(kind, severity, "").sign
        assertEquals(NOW, finding(LinkInspection.Kind.LOOKALIKE, LinkInspection.Severity.DANGER))
        assertEquals(SOON, finding(LinkInspection.Kind.SHORTENER, LinkInspection.Severity.CAUTION))
        assertEquals(TIP, finding(LinkInspection.Kind.DOMAIN_INFO, LinkInspection.Severity.INFO))
        assertEquals(FINE, finding(LinkInspection.Kind.OFFICIAL, LinkInspection.Severity.INFO))
    }
}
