package cattivole.spectra

import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupAdvice
import cattivole.spectra.core.CheckupChecklist
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupVerdict
import cattivole.spectra.platform.CheckupStep
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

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

    @Test
    fun foreignNetworkIsNotYoursToFix() {
        val rule = CheckupRule.DNS_SUBSTITUTED
        assertNotEquals(CheckupAdvice.steps(rule, action(rule), CheckupPlace.OWN), CheckupAdvice.steps(rule, action(rule), CheckupPlace.FOREIGN))
    }
}
