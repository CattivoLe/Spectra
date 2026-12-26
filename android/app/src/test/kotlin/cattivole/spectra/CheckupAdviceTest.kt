package cattivole.spectra

import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupAdvice
import cattivole.spectra.core.CheckupChange
import cattivole.spectra.core.CheckupChecklist
import cattivole.spectra.core.CheckupComparison
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupVerdict
import cattivole.spectra.platform.CheckupStep
import cattivole.spectra.ui.date
import cattivole.spectra.ui.shortDate
import cattivole.spectra.ui.title
import cattivole.spectra.ui.tr
import cattivole.spectra.ui.whereabouts
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.Locale

/** The words of the checkup: every rule explains itself, in both languages, and a narrow wording needs a narrow case. */
class CheckupAdviceTest {
    private val russian: Map<String, String> by lazy {
        javaClass.classLoader!!.getResourceAsStream("spectra/strings-ru.tsv")!!.bufferedReader().readLines()
            .filter { '\t' in it && !it.startsWith("#") }.associate { it.substringBefore('\t') to it.substringAfter('\t') }
    }

    private fun action(rule: CheckupRule, vararg devices: Pair<String?, List<Int>?>) = CheckupAction(
        rule.code, rule.weight.code, devices.map { (kind, ports) -> CheckupSubject(kind = kind, ports = ports, weight = rule.weight.code) },
    )

    /** Every kind of device and every group of ports a wording exists for. */
    private val variants: List<Pair<String?, List<Int>?>> =
        listOf(null, "router", "console", "camera", "storage").map { it to null } +
            listOf(listOf(3389), listOf(5900), listOf(3283), listOf(10000), listOf(139, 445), listOf(2049), listOf(1883), listOf(3306)).map { null to it }

    private fun everything(): Set<String> = buildSet {
        for (rule in CheckupRule.entries) {
            for (variant in variants) {
                val action = action(rule, variant)
                add(CheckupAdvice.why(rule, action))
                for (place in CheckupPlace.entries) addAll(CheckupAdvice.steps(rule, action, place))
            }
        }
    }

    @Test
    fun everyRuleHasAReasonAndSteps() {
        for (rule in CheckupRule.entries) {
            assertTrue(rule.code, CheckupAdvice.why(rule, action(rule)).isNotBlank())
            for (place in CheckupPlace.entries) {
                assertTrue(rule.code, CheckupAdvice.steps(rule, action(rule), place).size in 2..3)
            }
        }
    }

    @Test
    fun everythingIsTranslated() {
        val keys = everything() + CheckupRule.entries.map { it.title } + CheckupVerdict.entries.map { it.text } +
            CheckupReason.entries.map { it.text } + CheckupStep.entries.map { it.text } + CheckupChecklist.entries.flatMap { listOf(it.text, it.where) }
        assertEquals(emptyList<String>(), keys.filter { it !in russian })
    }

    @Test
    fun noPromisesOfSafety() {
        val words = everything() + CheckupVerdict.entries.map { it.text }
        val promise = Regex("""\b(you are safe|fully protected|100 ?%|guarantee)""", RegexOption.IGNORE_CASE)
        assertEquals(emptyList<String>(), words.filter { promise.containsMatchIn(it) })
        val russianPromise = Regex("вы в безопасности|полностью защищ|гарантир", RegexOption.IGNORE_CASE)
        assertEquals(emptyList<String>(), words.mapNotNull { russian[it] }.filter { russianPromise.containsMatchIn(it) })
    }

    @Test
    fun aNarrowWordingFitsEveryDevice() {
        val rule = CheckupRule.REMOTE_ACCESS
        val general = CheckupAdvice.why(rule, action(rule))
        val desktop = CheckupAdvice.why(rule, action(rule, null to listOf(3389)))
        assertNotEquals(general, desktop)
        assertEquals(desktop, CheckupAdvice.why(rule, action(rule, null to listOf(3389), "desktop" to listOf(3389))))
        assertEquals(general, CheckupAdvice.why(rule, action(rule, null to listOf(3389, 5900))))
        assertEquals(general, CheckupAdvice.why(rule, action(rule, null to listOf(3389), null to listOf(5900))))
        assertEquals(general, CheckupAdvice.why(rule, action(rule, null to listOf(3389), null to null)))

        val data = CheckupRule.DATA_SERVICES
        val shares = CheckupAdvice.why(data, action(data, null to listOf(445)))
        assertEquals(shares, CheckupAdvice.why(data, action(data, null to listOf(139, 445))))
        assertNotEquals(shares, CheckupAdvice.why(data, action(data, null to listOf(445, 2049))))

        val telnet = CheckupRule.TELNET
        assertNotEquals(CheckupAdvice.why(telnet, action(telnet, "router" to null)), CheckupAdvice.why(telnet, action(telnet, "camera" to null)))
        assertEquals(CheckupAdvice.why(telnet, action(telnet)), CheckupAdvice.why(telnet, action(telnet, "router" to null, "camera" to null)))
    }

    /** Android 9 to 11 calls the setting by one Russian name, later versions by the other, and a maker may keep either. */
    @Test
    fun privateDnsIsCalledByBothItsRussianNames() {
        val rule = CheckupRule.DNS_SUBSTITUTED
        val step = CheckupAdvice.steps(rule, action(rule), CheckupPlace.OWN).single { "Private DNS" in it }
        assertTrue("«Частный DNS-сервер» или «Персональный DNS-сервер»" in russian.getValue(step))
    }

    @Test
    fun foreignNetworkIsNotYoursToFix() {
        val rule = CheckupRule.DNS_SUBSTITUTED
        assertNotEquals(CheckupAdvice.steps(rule, action(rule), CheckupPlace.OWN), CheckupAdvice.steps(rule, action(rule), CheckupPlace.FOREIGN))
    }

    @Test
    fun firstCheckupOfANetworkStillTellsAboutThePhone() {
        val fixed = CheckupChange(CheckupRule.USB_DEBUGGING)
        val day = { _: Long -> "26 Dec" }
        assertEquals(tr("First checkup of this network: nothing to compare yet"), CheckupComparison().title(day))
        assertEquals(
            tr("First checkup of this network. Apart from it: %d fixed, %d new", 1, 0),
            CheckupComparison(fixed = listOf(fixed)).title(day),
        )
        assertEquals(tr("Since the last checkup (%s): %d fixed, %d new", "26 Dec", 0, 1), CheckupComparison(since = 1, new = listOf(fixed)).title(day))
        assertEquals(tr("No changes since %s", "26 Dec"), CheckupComparison(since = 1).title(day))
        assertTrue("First checkup of this network. Apart from it: %d fixed, %d new" in russian)
    }

    @Test
    fun aDeviceIsGoneOnlyAfterAScan() {
        val camera = CheckupSubject("Example Camera", "192.0.2.30", weight = "now")
        assertEquals("192.0.2.30", camera.whereabouts(isFound = true, wasScanned = true, old = false))
        assertEquals(tr("Not on the network now"), camera.whereabouts(isFound = false, wasScanned = true, old = false))
        assertEquals("192.0.2.30", camera.whereabouts(isFound = false, wasScanned = false, old = false))
        // An old checkup keeps to what it recorded, whatever is on the network now.
        assertEquals("192.0.2.30", camera.whereabouts(isFound = false, wasScanned = true, old = true))
        assertNull(camera.copy(name = null).whereabouts(isFound = false, wasScanned = true, old = true))
        // Its title is the address already.
        assertNull(camera.copy(name = null).whereabouts(isFound = false, wasScanned = false, old = false))
    }

    @Test
    fun theYearIsWrittenOnlyWhenItIsAnother() {
        fun at(year: Int, month: Int, day: Int) = GregorianCalendar(year, month, day, 12, 0).timeInMillis
        val pattern = { _: Locale -> "d/M" }
        assertEquals("3/1", shortDate(at(2026, Calendar.JANUARY, 3), at(2026, Calendar.DECEMBER, 26), pattern))
        val before = at(2025, Calendar.DECEMBER, 31)
        assertEquals(date(before), shortDate(before, at(2026, Calendar.JANUARY, 1), pattern))
        assertTrue("2025" in date(before))
    }
}
