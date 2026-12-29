package cattivole.spectra

import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupChange
import cattivole.spectra.core.CheckupComparison
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupSubject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What changed between two checkups, and which network and device is which. Mirrors the iOS `CheckupCompareTests`. */
class CheckupCompareTest {
    private val home = CheckupNetwork("Example Home", "AA:BB:CC:00:00:01", "192.0.2.0/24")
    private val camera = listOf("mac:AA:BB:CC:00:00:02", "ip:192.0.2.20")
    private val nas = listOf("mac:AA:BB:CC:00:00:03", "ip:192.0.2.30")

    private fun action(rule: CheckupRule, vararg devices: List<String>, hidden: Boolean = false) =
        CheckupAction(rule.code, rule.weight.code, devices.map { CheckupSubject(prints = it, weight = rule.weight.code) }, hidden)

    private fun checkup(
        at: Long,
        vararg actions: CheckupAction,
        missed: Map<CheckupBlock, CheckupReason> = emptyMap(),
        network: CheckupNetwork? = home,
        rules: Int = 1,
    ) = CheckupRecord(
        "$at", at, at + 1, rules, "own", network,
        CheckupBlock.entries.associate { block -> block.code to (missed[block]?.let(CheckupBlockState::missed) ?: CheckupBlockState.done) },
        actions.toList(),
    )

    private fun compare(now: CheckupRecord, vararg before: CheckupRecord, away: List<String>? = null) =
        CheckupRules.compare(now, before.toList() + now) { it != away }

    @Test
    fun fixed() {
        val change = compare(checkup(2, action(CheckupRule.FTP, nas)), checkup(1, action(CheckupRule.FTP, nas, camera)))
        assertEquals(listOf(CheckupRule.FTP to camera), change.fixed.map { it.rule to it.subject?.prints })
        assertTrue(change.new.isEmpty() && change.gone.isEmpty())
        assertEquals(2L, change.since)
    }

    @Test
    fun new() {
        val change = compare(checkup(2, action(CheckupRule.FTP, nas), action(CheckupRule.WIFI_OPEN)), checkup(1, action(CheckupRule.FTP, nas)))
        assertEquals(listOf(CheckupRule.WIFI_OPEN), change.new.map { it.rule })
        assertTrue(change.fixed.isEmpty())
    }

    @Test
    fun firstCheckupHasNothingToCompareWith() {
        assertNull(compare(checkup(2, action(CheckupRule.FTP, nas))).since)
        // Another network does not count either.
        assertNull(compare(checkup(2), checkup(1, network = CheckupNetwork("Example Cafe"))).since)
    }

    @Test
    fun uncheckedBlockSaysNothing() {
        val missed = mapOf(CheckupBlock.DEVICES to CheckupReason.TIMED_OUT)
        for (pair in listOf(
            checkup(2, missed = missed) to checkup(1, action(CheckupRule.FTP, nas)),
            checkup(2, action(CheckupRule.FTP, nas)) to checkup(1, missed = missed),
        )) {
            val change = compare(pair.first, pair.second)
            assertTrue(change.fixed.isEmpty() && change.new.isEmpty() && change.gone.isEmpty())
        }
    }

    @Test
    fun interruptedCheckupBetweenTwoIsSteppedOver() {
        val interrupted = checkup(2, missed = CheckupBlock.entries.filter { it.ofNetwork }.associateWith { CheckupReason.INTERRUPTED })
        val change = compare(checkup(3), interrupted, checkup(1, action(CheckupRule.FTP, nas)))
        assertEquals(listOf(CheckupRule.FTP), change.fixed.map { it.rule })
        assertEquals(2L, change.since)
    }

    @Test
    fun deviceThatLeftIsNotFixed() {
        val change = compare(checkup(2), checkup(1, action(CheckupRule.FTP, nas, camera)), away = nas)
        assertEquals(listOf(nas), change.gone.map { it.subject?.prints })
        assertEquals(listOf(camera), change.fixed.map { it.subject?.prints })
    }

    @Test
    fun dangerousPortBecameOrdinary() {
        val danger = action(CheckupRule.INTERNET_DANGER, nas)
        val open = action(CheckupRule.INTERNET_OPEN, nas)
        val better = compare(checkup(2, open), checkup(1, danger))
        assertEquals(listOf(CheckupRule.INTERNET_DANGER), better.fixed.map { it.rule })
        assertTrue(better.new.isEmpty())
        val worse = compare(checkup(2, danger), checkup(1, open))
        assertEquals(listOf(CheckupRule.INTERNET_DANGER), worse.new.map { it.rule })
        assertTrue(worse.fixed.isEmpty())
    }

    /** Folders open to guests hide the question about their password: it was not answered, only not asked. */
    @Test
    fun foldersOpenedToGuests() {
        fun service(port: Int) = action(CheckupRule.DATA_SERVICES, nas).let { it.copy(subjects = it.subjects.map { one -> one.copy(ports = listOf(port)) }) }
        val open = action(CheckupRule.GUEST_SHARES, nas)
        val worse = compare(checkup(2, open), checkup(1, service(445)))
        assertTrue(worse.fixed.isEmpty())
        assertEquals(listOf(CheckupRule.GUEST_SHARES), worse.new.map { it.rule })
        val better = compare(checkup(2, service(445)), checkup(1, open))
        assertEquals(listOf(CheckupRule.GUEST_SHARES), better.fixed.map { it.rule })
        assertTrue(better.new.isEmpty())
        // Another service of the same device is its own matter.
        assertEquals(listOf(CheckupRule.DATA_SERVICES), compare(checkup(2, open), checkup(1, service(1883))).fixed.map { it.rule })
        assertEquals(listOf(CheckupRule.DATA_SERVICES), compare(checkup(2, service(1883)), checkup(1, open)).new.map { it.rule })
    }

    @Test
    fun hiddenTagsAndReviewDoNotTakePart() {
        val hidden = action(CheckupRule.FTP, nas, hidden = true)
        for ((now, before) in listOf(
            checkup(2) to checkup(1, hidden),
            checkup(2, hidden) to checkup(1),
            checkup(2, action(CheckupRule.FTP, nas)) to checkup(1, hidden),
            checkup(2, action(CheckupRule.TRACKER_LOST, listOf("kind:tile"))) to checkup(1, action(CheckupRule.TRACKER_NEARBY, listOf("kind:tile"))),
            checkup(2) to checkup(1, action(CheckupRule.REVIEW_DEVICES)),
        )) {
            val change = compare(now, before)
            assertTrue(change.fixed.isEmpty() && change.new.isEmpty() && change.gone.isEmpty())
        }
    }

    @Test
    fun ruleTheLastVersionDidNotHaveIsNotNew() {
        assertTrue(compare(checkup(2, action(CheckupRule.FTP, nas)), checkup(1, rules = 0)).new.isEmpty())
    }

    @Test
    fun phoneIsComparedInAnyNetwork() {
        val change = compare(checkup(2), checkup(1, action(CheckupRule.SCREEN_LOCK_OFF), network = null))
        assertEquals(listOf(CheckupRule.SCREEN_LOCK_OFF), change.fixed.map { it.rule })
        assertNull(change.since)
    }

    @Test
    fun firstCheckupOfANetworkHasNothingToShow() {
        val change = listOf(CheckupChange(CheckupRule.FTP))
        assertFalse(CheckupComparison().isWorthShowing)
        assertTrue(CheckupComparison(since = 9_100).isWorthShowing)
        // The phone is compared on any network.
        assertTrue(CheckupComparison(fixed = change).isWorthShowing)
        assertTrue(CheckupComparison(new = change).isWorthShowing)
        assertTrue(CheckupComparison(gone = change).isWorthShowing)
        assertTrue(CheckupComparison(since = 9_100).hasNoChanges)
        assertFalse(CheckupComparison(since = 9_100, gone = change).hasNoChanges)
    }

    // Recognising

    @Test
    fun networkByName() {
        assertTrue(home.isSame(CheckupNetwork("Example Home")))
        assertFalse(home.isSame(CheckupNetwork("Example Cafe", "AA:BB:CC:00:00:01", "192.0.2.0/24")))
    }

    @Test
    fun networkByRouter() {
        assertTrue(home.isSame(CheckupNetwork(gateway = "AA:BB:CC:00:00:01")))
        assertFalse(home.isSame(CheckupNetwork(gateway = "AA:BB:CC:00:00:09")))
    }

    @Test
    fun networkBySubnetOnlyIsNotRecognised() {
        val subnet = CheckupNetwork(subnet = "192.0.2.0/24")
        assertFalse(subnet.isRecognisable)
        assertFalse(home.isSame(subnet))
        assertFalse(subnet.isSame(subnet))
    }

    @Test
    fun deviceByAnyStrongPrint() {
        assertTrue(CheckupRules.isSameDevice(listOf("mac:a", "name:x", "ip:1"), listOf("name:x", "ip:2")))
        assertFalse(CheckupRules.isSameDevice(listOf("mac:a", "ip:1"), listOf("mac:b", "ip:1")))
        assertTrue(CheckupRules.isSameDevice(listOf("mac:a", "ip:1"), listOf("ip:1")))
        assertFalse(CheckupRules.isSameDevice(listOf("ip:2"), listOf("ip:1")))
        assertEquals(1, CheckupRules.indexOf(listOf("mac:a", "ip:1"), listOf(listOf("ip:1"), listOf("mac:a", "ip:2"))))
    }
}
