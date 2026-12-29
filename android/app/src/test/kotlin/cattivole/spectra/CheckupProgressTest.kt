package cattivole.spectra

import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupFix
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupProgress
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.ui.sinceWords
import cattivole.spectra.ui.title
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Locale

/** "Problems: 5 before, 2 left": what counts as put right and what does not. Mirrors the iOS `CheckupProgressTests`. */
class CheckupProgressTest {
    private val home = CheckupNetwork("Example Home", "AA:BB:CC:00:00:01", "192.0.2.0/24")
    private val camera = listOf("mac:AA:BB:CC:00:00:02", "ip:192.0.2.20")
    private val nas = listOf("mac:AA:BB:CC:00:00:03", "ip:192.0.2.30")
    private val tile = listOf("kind:tile")
    private val usual = Locale.getDefault()

    @Before
    fun english() = Locale.setDefault(Locale.US)

    @After
    fun restore() = Locale.setDefault(usual)

    private fun action(rule: CheckupRule, vararg devices: List<String>, weight: CheckupWeight = rule.weight, hidden: Boolean = false) =
        CheckupAction(rule.code, weight.code, devices.map { CheckupSubject(prints = it, weight = weight.code) }, hidden)

    private fun checkup(
        at: Long,
        vararg actions: CheckupAction,
        missed: Set<CheckupBlock> = emptySet(),
        away: List<List<String>> = emptyList(),
        network: CheckupNetwork? = home,
        fixed: List<CheckupFix> = emptyList(),
        place: String = "own",
    ) = CheckupRecord(
        "$at", at, at + 1, 1, place, network,
        CheckupBlock.entries.associate { it.code to if (it in missed) CheckupBlockState.missed(CheckupReason.TIMED_OUT) else CheckupBlockState.done },
        actions.toList(), unseen = away, fixed = fixed,
    )

    private fun fix(vararg devices: List<String>) =
        listOf(CheckupFix("telnet", "now", devices.map { CheckupSubject(prints = it, weight = "now") }, at = 5))

    /** The last one is the current one. */
    private fun progress(vararg checkups: CheckupRecord) =
        CheckupProgress.of(checkups.last(), checkups.reversed()) { record, prints -> prints !in record.unseen.orEmpty() }

    /** Fixed, left, unknown. */
    private fun counts(vararg checkups: CheckupRecord) = progress(*checkups).let { listOf(it.fixed, it.left, it.unknown) }

    @Test
    fun fiveBeforeTwoLeft() {
        val ftp = action(CheckupRule.FTP, nas)
        val lock = action(CheckupRule.SCREEN_LOCK_OFF)
        val telnet = action(CheckupRule.TELNET, camera)
        val result = progress(
            checkup(1, telnet, action(CheckupRule.GUEST_SHARES, nas), action(CheckupRule.WIFI_OPEN), ftp, lock),
            checkup(2, telnet, ftp, lock),
            checkup(3, ftp, lock),
        )
        assertEquals(CheckupProgress(fixed = 3, left = 2, since = 2), result)
        assertEquals(5, result.found)
        assertTrue(result.isWorthShowing)
    }

    @Test
    fun nothingFixedIsNoProgress() {
        val telnet = action(CheckupRule.TELNET, camera)
        assertFalse(progress(checkup(1, telnet)).isWorthShowing)
        assertFalse(progress(checkup(1, telnet), checkup(2, telnet, action(CheckupRule.WIFI_OPEN))).isWorthShowing)
        assertFalse(progress(checkup(1), checkup(2)).isWorthShowing)
    }

    /** As many are left as the list on screen has. */
    @Test
    fun whatIsLeftIsTheList() {
        val now = checkup(
            2, action(CheckupRule.WIFI_OPEN), action(CheckupRule.ROUTER_UPNP), action(CheckupRule.TRACKER_FOLLOWS, tile),
            action(CheckupRule.FTP, nas, hidden = true),
        )
        val before = checkup(1, action(CheckupRule.TELNET, camera), action(CheckupRule.FTP, nas))
        assertEquals(CheckupRules.fixes(now).size, progress(before, now).left)
        assertEquals(listOf(1, 2, 0), counts(before, now))
    }

    @Test
    fun awayIsNotFixed() {
        val first = checkup(1, action(CheckupRule.TELNET, camera), action(CheckupRule.WIFI_OPEN))
        assertEquals(listOf(1, 0, 1), counts(first, checkup(2, away = listOf(camera))))
        // One of two is away: nobody knows about it.
        assertEquals(listOf(0, 0, 1), counts(checkup(1, action(CheckupRule.TELNET, camera, nas)), checkup(2, away = listOf(camera))))
        // It came back without the problem.
        assertEquals(listOf(2, 0, 0), counts(first, checkup(2, away = listOf(camera)), checkup(3)))
        // Once seen put right, it stays so however long it is away.
        assertEquals(listOf(2, 0, 0), counts(first, checkup(2), checkup(3, away = listOf(camera))))
    }

    /** Two had it, one was turned off, the other was put right: the first may still have it. */
    @Test
    fun theOneThatIsAwayIsNotForgotten() {
        val both = checkup(1, action(CheckupRule.TELNET, camera, nas))
        val one = checkup(2, action(CheckupRule.TELNET, nas), away = listOf(camera))
        assertEquals(listOf(0, 1, 0), counts(both, one))
        assertEquals(listOf(0, 0, 1), counts(both, one, checkup(3, away = listOf(camera))))
        assertEquals(listOf(0, 0, 1), counts(both, checkup(2, away = listOf(camera), fixed = fix(nas))))
        // Each was seen without it, on different days.
        assertEquals(listOf(1, 0, 0), counts(both, checkup(2, away = listOf(camera)), checkup(3, away = listOf(nas))))
    }

    @Test
    fun uncheckedIsNotFixed() {
        val first = checkup(1, action(CheckupRule.TELNET, camera), action(CheckupRule.WIFI_OPEN))
        val second = checkup(2, missed = setOf(CheckupBlock.DEVICES))
        assertEquals(listOf(1, 0, 1), counts(first, second))
        assertEquals(listOf(2, 0, 0), counts(first, second, checkup(3)))
    }

    @Test
    fun hiddenAndMilderAreNotCounted() {
        val first = checkup(1, action(CheckupRule.TELNET, camera), action(CheckupRule.FTP, nas), action(CheckupRule.WIFI_OPEN))
        // The person hid one; the other became a tip since its device is trusted.
        val second = checkup(2, action(CheckupRule.TELNET, camera, hidden = true), action(CheckupRule.FTP, nas, weight = CheckupWeight.TIP))
        assertEquals(listOf(1, 0, 0), counts(first, second))
        assertEquals(listOf(1, 0, 0), counts(first, second, checkup(3)))
    }

    @Test
    fun aTagThatIsNotHeardIsNotFixed() =
        assertEquals(listOf(0, 0, 0), counts(checkup(1, action(CheckupRule.TRACKER_FOLLOWS, tile)), checkup(2)))

    @Test
    fun worseIsNotFixed() {
        val open = action(CheckupRule.INTERNET_OPEN, camera)
        val danger = action(CheckupRule.INTERNET_DANGER, camera)
        assertEquals(listOf(0, 1, 0), counts(checkup(1, open), checkup(2, danger)))
        assertEquals(listOf(0, 1, 0), counts(checkup(1, action(CheckupRule.WIFI_WEP)), checkup(2, action(CheckupRule.WIFI_OPEN))))
        assertEquals(listOf(0, 1, 0), counts(checkup(1, action(CheckupRule.DATA_SERVICES, nas)), checkup(2, action(CheckupRule.GUEST_SHARES, nas))))
        assertEquals(listOf(0, 1, 0), counts(checkup(1, action(CheckupRule.PORT_FORWARDS)), checkup(2, open)))
        // Milder: one is put right, another is left.
        assertEquals(listOf(1, 1, 0), counts(checkup(1, danger), checkup(2, open)))
    }

    @Test
    fun whatCameBackIsLeftAndCountsOnce() {
        val telnet = action(CheckupRule.TELNET, camera)
        val result = progress(checkup(1, telnet, action(CheckupRule.WIFI_OPEN)), checkup(2), checkup(3, telnet))
        assertEquals(CheckupProgress(fixed = 1, left = 1, since = 2), result)
    }

    @Test
    fun putRightByAnotherLook() {
        // All of it is of this checkup: there is no day to count from.
        assertEquals(CheckupProgress(fixed = 1, left = 1), progress(checkup(1, action(CheckupRule.WIFI_OPEN), fixed = fix(camera))))
        // On one device of two: the rest is still there.
        assertEquals(listOf(0, 1, 0), counts(checkup(1, action(CheckupRule.TELNET, nas), fixed = fix(camera))))
    }

    @Test
    fun otherNetworksDoNotCount() {
        val telnet = action(CheckupRule.TELNET, camera)
        assertEquals(listOf(0, 0, 0), counts(checkup(1, telnet, network = CheckupNetwork("Example Office")), checkup(2)))
        assertEquals(listOf(0, 0, 0), counts(checkup(1, telnet, network = null), checkup(2, network = null)))
    }

    @Test
    fun words() {
        assertEquals("Problems: 5 before, 2 left", CheckupProgress(3, 2).title())
        assertEquals("Problems: 6 before, 2 left, 1 not checked", CheckupProgress(3, 2, 1).title())
        assertNull(CheckupProgress(3, 2).sinceWords())
        assertEquals("By the checkups of this network since Dec 12", CheckupProgress(3, 2, since = 1).sinceWords { "Dec 12" })
    }

    @Test
    fun onlyOfTheLastCheckupOfAnOwnNetwork() {
        val store = CheckupStore()
        store.answer(home, own = true)
        val telnet = CheckupHost("192.0.2.20", prints = camera)
        fun add(record: CheckupRecord, vararg hosts: CheckupHost) = store.add(record.copy(unseen = null), hosts.toList()).let { store.latest!! }
        val first = add(checkup(1_000, action(CheckupRule.TELNET, camera)), telnet)
        assertNull(store.progress(first))
        // The device is off: nothing is put right yet.
        assertNull(store.progress(add(checkup(2_000))))
        val last = add(checkup(3_000), telnet)
        assertEquals(1, store.progress(last)?.fixed)
        assertNull(store.progress(store.find(first.id)!!))
        assertNull(store.progress(add(checkup(4_000, place = "foreign"), telnet)))
    }
}
