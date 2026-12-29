package cattivole.spectra

import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupSceneLayout
import cattivole.spectra.core.CheckupSceneLayout.Line.CLEAN
import cattivole.spectra.core.CheckupSceneLayout.Line.NOW
import cattivole.spectra.core.CheckupSceneLayout.Line.RUNNING
import cattivole.spectra.core.CheckupSceneLayout.Line.SOON
import cattivole.spectra.core.CheckupSceneLayout.Line.UNCHECKED
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.FirstTab
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** What each line of the scene says, and the tab the app opens on. Mirrors the iOS `CheckupSceneTests`. */
class CheckupSceneTest {
    /** Router, internet, devices, tags. */
    private fun lines(record: CheckupRecord?, running: Boolean = false) = CheckupSceneLayout.of(record, running).lines

    private fun checkup(vararg actions: CheckupAction, unchecked: List<CheckupBlock> = emptyList()) = CheckupRecord(
        "1", 1, 2, 1, "own",
        blocks = CheckupBlock.entries.associate { it.code to if (it in unchecked) CheckupBlockState.missed(CheckupReason.TIMED_OUT) else CheckupBlockState.done },
        actions = actions.toList(),
    )

    private fun action(rule: CheckupRule, weight: CheckupWeight, hidden: Boolean = false) = CheckupAction(rule.code, weight.code, hidden = hidden)

    @Test
    fun thingsStandAsOnIos() {
        val things = CheckupSceneLayout.THINGS
        assertEquals(listOf(DeviceArt.ROUTER, DeviceArt.GLOBE, DeviceArt.LAPTOP, DeviceArt.TAG), things.map { it.art })
        assertEquals(CheckupBlock.entries.toSet(), things.flatMap { it.blocks }.toSet() + CheckupBlock.PHONE)
    }

    @Test
    fun beforeTheFirstCheckup() {
        assertEquals(List(4) { UNCHECKED }, lines(null))
        assertFalse(CheckupSceneLayout.of(null, running = false).phoneNeedsAttention)
    }

    @Test
    fun everythingClean() {
        assertEquals(List(4) { CLEAN }, lines(checkup()))
        val tips = checkup(action(CheckupRule.ROUTER_UPNP, CheckupWeight.TIP), action(CheckupRule.TRACKER_NEARBY, CheckupWeight.TIP))
        assertEquals(List(4) { CLEAN }, lines(tips))
    }

    @Test
    fun worstOfItsBlocks() {
        assertEquals(
            listOf(NOW, CLEAN, CLEAN, CLEAN),
            lines(checkup(action(CheckupRule.PORT_FORWARDS, CheckupWeight.SOON), action(CheckupRule.WIFI_OPEN, CheckupWeight.NOW))),
        )
        assertEquals(listOf(CLEAN, SOON, CLEAN, CLEAN), lines(checkup(action(CheckupRule.DNS_LOCAL, CheckupWeight.SOON))))
        assertEquals(
            listOf(CLEAN, CLEAN, NOW, SOON),
            lines(checkup(action(CheckupRule.TELNET, CheckupWeight.NOW), action(CheckupRule.TRACKER_LOST, CheckupWeight.SOON))),
        )
        // A trusted device's danger is lowered in the record, and the line follows the record.
        assertEquals(listOf(CLEAN, CLEAN, SOON, CLEAN), lines(checkup(action(CheckupRule.TELNET, CheckupWeight.SOON))))
    }

    @Test
    fun oneUncheckedBlockIsEnough() {
        assertEquals(listOf(UNCHECKED, CLEAN, CLEAN, CLEAN), lines(checkup(unchecked = listOf(CheckupBlock.FORWARDING))))
        assertEquals(listOf(CLEAN, UNCHECKED, CLEAN, UNCHECKED), lines(checkup(unchecked = listOf(CheckupBlock.DNS, CheckupBlock.TRACKERS))))
        // What was found outweighs what was not looked at.
        assertEquals(
            listOf(CLEAN, NOW, CLEAN, CLEAN),
            lines(checkup(action(CheckupRule.HTTPS_INTERCEPTED, CheckupWeight.NOW), unchecked = listOf(CheckupBlock.DNS))),
        )
    }

    @Test
    fun hiddenLeavesNoTrace() {
        assertEquals(List(4) { CLEAN }, lines(checkup(action(CheckupRule.TELNET, CheckupWeight.NOW, hidden = true))))
        val lock = checkup(action(CheckupRule.SCREEN_LOCK_OFF, CheckupWeight.NOW, hidden = true))
        assertFalse(CheckupSceneLayout.of(lock, running = false).phoneNeedsAttention)
    }

    @Test
    fun phoneHasLightOnly() {
        val layout = CheckupSceneLayout.of(checkup(action(CheckupRule.OLD_PATCH, CheckupWeight.SOON)), running = false)
        assertTrue(layout.phoneNeedsAttention)
        assertEquals(List(4) { CLEAN }, layout.lines)
        val tip = CheckupSceneLayout.of(checkup(action(CheckupRule.USB_DEBUGGING, CheckupWeight.TIP)), running = false)
        assertFalse(tip.phoneNeedsAttention)
    }

    @Test
    fun duringTheRun() {
        assertEquals(List(4) { RUNNING }, lines(null, running = true))
        val blocks = listOf(CheckupBlock.WIFI, CheckupBlock.PHONE, CheckupBlock.CONNECTION, CheckupBlock.DNS).associate { it.code to CheckupBlockState.done } +
            (CheckupBlock.TRACKERS.code to CheckupBlockState.missed(CheckupReason.BLUETOOTH_OFF))
        val part = checkup().copy(blocks = blocks)
        assertEquals(listOf(RUNNING, CLEAN, RUNNING, UNCHECKED), lines(part, running = true))
        val found = part.copy(actions = listOf(action(CheckupRule.DNS_SUBSTITUTED, CheckupWeight.NOW)))
        assertEquals(listOf(RUNNING, NOW, RUNNING, UNCHECKED), lines(found, running = true))
    }

    // The tab the app opens on

    private fun open(last: String?, earlier: Boolean) = FirstTab.choose(last, earlier, checkup = "assistant", usual = "networks")

    @Test
    fun newInstallOpensOnTheCheckup() = assertEquals("assistant", open(last = null, earlier = false))

    @Test
    fun updateWithoutASavedTabOpensAsBefore() = assertEquals("networks", open(last = null, earlier = true))

    /** Up to 2.3.0 the checkup's tab was the Assistant and stood last. Phones have it saved under that name. */
    @Test
    fun tabSavedAsTheAssistantOpensTheCheckup() {
        assertEquals("assistant", open(last = "assistant", earlier = true))
        assertEquals(cattivole.spectra.ui.CHECKUP_GRAPH, cattivole.spectra.ui.tabOf("assistant-tab"))
        assertEquals(cattivole.spectra.ui.CHECKUP_GRAPH, cattivole.spectra.ui.tabOrder.first())
    }

    @Test
    fun savedTabStays() {
        assertEquals("internet", open(last = "internet", earlier = true))
        assertEquals("internet", open(last = "internet", earlier = false))
    }
}
