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
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.ui.byDay
import cattivole.spectra.ui.counts
import cattivole.spectra.ui.fullDate
import cattivole.spectra.ui.goneTitle
import cattivole.spectra.ui.heading
import cattivole.spectra.ui.oldNote
import cattivole.spectra.ui.title
import cattivole.spectra.ui.where
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import java.time.LocalDate
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.Locale

/** The list of past checkups: its days and the words of its rows, in both languages. */
class CheckupHistoryTest {
    private val usual = Locale.getDefault()

    @Before
    fun english() = Locale.setDefault(Locale.US)

    @After
    fun restore() = Locale.setDefault(usual)

    private fun russian() = Locale.setDefault(Locale.forLanguageTag("ru-RU"))

    private fun at(year: Int, month: Int, day: Int, hour: Int = 12) = GregorianCalendar(year, month, day, hour, 0).timeInMillis

    private fun checkup(id: String, finishedAt: Long, place: String = "own", network: CheckupNetwork? = null) = CheckupRecord(
        id, finishedAt - 60_000, finishedAt, 1, place, network,
        CheckupBlock.entries.associate {
            it.code to if (it == CheckupBlock.TRACKERS) CheckupBlockState.missed(CheckupReason.BLUETOOTH_OFF) else CheckupBlockState.done
        },
    )

    @Test
    fun listGroupsByDayNewestFirst() {
        val evening = checkup("3", at(2026, Calendar.DECEMBER, 26, 21))
        val morning = checkup("2", at(2026, Calendar.DECEMBER, 26, 8))
        val before = checkup("1", at(2026, Calendar.DECEMBER, 25, 23))
        val days = listOf(evening, morning, before).byDay()
        assertEquals(listOf(LocalDate.of(2026, 12, 26), LocalDate.of(2026, 12, 25)), days.keys.toList())
        assertEquals(listOf(listOf("3", "2"), listOf("1")), days.values.map { all -> all.map { it.id } })
        // The clock was set back in between: the day is still there once.
        assertEquals(listOf(listOf("3", "2"), listOf("1")), listOf(evening, before, morning).byDay().values.map { all -> all.map { it.id } })
        // A list cannot show two rows under one key.
        assertEquals(1, listOf(before, before).byDay().values.single().size)
    }

    @Test
    fun aDayIsNamedAsInHistory() {
        val now = at(2026, Calendar.DECEMBER, 26)
        assertEquals("Today", LocalDate.of(2026, 12, 26).heading(now))
        assertEquals("Yesterday", LocalDate.of(2026, 12, 25).heading(now))
        assertEquals("Saturday, 12 Dec", LocalDate.of(2026, 12, 12).heading(now))
        assertEquals("Wednesday, 31 Dec 2025", LocalDate.of(2025, 12, 31).heading(now))
        assertEquals("Yesterday", LocalDate.of(2025, 12, 31).heading(at(2026, Calendar.JANUARY, 1)))
        russian()
        assertEquals("Сегодня", LocalDate.of(2026, 12, 26).heading(now))
    }

    @Test
    fun aRowNamesTheNetworkOrThePlace() {
        assertEquals("Example Home", checkup("1", 1, network = CheckupNetwork(ssid = "Example Home")).where())
        assertEquals("Home network", checkup("1", 1, network = CheckupNetwork(gateway = "AA:BB:CC:00:00:01")).where())
        assertEquals("Someone else's network", checkup("1", 1, "foreign").where())
        assertEquals("No network", checkup("1", 1, "none").where())
        assertNull(checkup("1", 1, "somewhere").where())
        russian()
        assertEquals(listOf("Домашняя сеть", "Чужая сеть", "Без сети"), listOf("own", "foreign", "none").map { checkup("1", 1, it).where() })
    }

    @Test
    fun aRowSaysOnlyWhatChanged() {
        val record = checkup("1", 1)
        val change = CheckupChange(CheckupRule.FTP)
        assertEquals("Checked 6 of 7", record.counts(null))
        assertEquals("Checked 6 of 7", record.counts(CheckupComparison(since = 1)))
        // Gone from the network is not fixed.
        assertEquals("Checked 6 of 7", record.counts(CheckupComparison(since = 1, gone = listOf(change))))
        assertEquals("Checked 6 of 7 · new 1", record.counts(CheckupComparison(since = 1, new = listOf(change))))
        russian()
        assertEquals(
            "Проверено 6 из 7 · исправлено 2 · новых 1",
            record.counts(CheckupComparison(since = 1, fixed = listOf(change, change), new = listOf(change))),
        )
    }

    @Test
    fun rowAndResultCountTheSame() {
        val home = CheckupNetwork(ssid = "Example Home")
        val action = { rule: CheckupRule -> CheckupAction(rule.code, rule.weight.code) }
        val store = CheckupStore()
        store.add(checkup("1", 100, network = home).copy(actions = listOf(action(CheckupRule.ROUTER_HTTP), action(CheckupRule.ROUTER_UPNP))), emptyList())
        store.add(checkup("2", 200_000, network = home).copy(actions = listOf(action(CheckupRule.USB_DEBUGGING))), emptyList())
        // Another network: only the phone is compared, and both places say so.
        store.add(checkup("3", 400_000, network = CheckupNetwork(ssid = "Example Office")), emptyList())
        fun row(id: String) = store.find(id)!!.let { it.counts(store.comparison(it)) }
        fun result(id: String) = store.comparison(store.find(id)!!)!!.title { "26 Dec" }
        assertEquals("Checked 6 of 7", row("1"))
        assertEquals("Checked 6 of 7 · fixed 2 · new 1", row("2"))
        assertEquals("Since the last checkup (26 Dec): 2 fixed, 1 new", result("2"))
        assertEquals("Checked 6 of 7 · fixed 1", row("3"))
        assertEquals("First checkup of this network. Apart from it: 1 fixed, 0 new", result("3"))
    }

    @Test
    fun anOldResultSpeaksOfItsOwnDayAboutWhatWasAway() {
        assertEquals("Not on the network then", goneTitle(old = true))
        assertEquals("Not on the network now", goneTitle(old = false))
        russian()
        assertEquals("Тогда не было видно в сети", goneTitle(old = true))
        assertEquals("Сейчас не видно в сети", goneTitle(old = false))
    }

    @Test
    fun anOldResultSaysWhenItWasMade() {
        val now = at(2026, Calendar.DECEMBER, 26)
        fun note(finishedAt: Long, pattern: (Locale, String) -> String) = checkup("1", finishedAt).oldNote { fullDate(it, now, pattern) }
        val american = { _: Locale, parts: String -> if ('y' in parts) "MMMM d, y" else "MMMM d" }
        assertEquals("Checkup from December 12. Things may be different now", note(at(2026, Calendar.DECEMBER, 12), american))
        assertEquals("Checkup from December 31, 2025. Things may be different now", note(at(2025, Calendar.DECEMBER, 31), american))
        russian()
        val ours = { _: Locale, parts: String -> if ('y' in parts) "d MMMM y 'г.'" else "d MMMM" }
        assertEquals("Осмотр от 12 декабря. Сейчас всё может быть иначе", note(at(2026, Calendar.DECEMBER, 12), ours))
        assertEquals("Осмотр от 31 декабря 2025 г. Сейчас всё может быть иначе", note(at(2025, Calendar.DECEMBER, 31), ours))
    }
}
