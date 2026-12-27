package cattivole.spectra

import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupReminder
import cattivole.spectra.core.CheckupReminder.Period
import cattivole.spectra.core.CheckupReminder.Task
import cattivole.spectra.core.CheckupReminders
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.ReminderTap
import cattivole.spectra.core.ReminderTap.Landing
import cattivole.spectra.ui.fullDate
import cattivole.spectra.ui.nextReminder
import cattivole.spectra.ui.reminderText
import cattivole.spectra.ui.summary
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale
import java.util.TimeZone

/** The checkup reminder: its dates, its setting, what the system's task does and what a tap does. */
class CheckupReminderTest {
    private var zone = ZoneId.of("Europe/Belgrade")
    private val usualLocale = Locale.getDefault()
    private val usualZone = TimeZone.getDefault()

    @Before
    fun belgradeInEnglish() {
        Locale.setDefault(Locale.US)
        TimeZone.setDefault(TimeZone.getTimeZone(zone))
    }

    @After
    fun restore() {
        Locale.setDefault(usualLocale)
        TimeZone.setDefault(usualZone)
    }

    private fun russian() = Locale.setDefault(Locale.forLanguageTag("ru-RU"))

    private fun at(text: String, zone: ZoneId = this.zone) = LocalDateTime.parse(text).atZone(zone).toInstant().toEpochMilli()

    private fun monthly(anchor: String) = CheckupReminder(on = true, anchor = at(anchor))

    private fun CheckupReminder.days(zone: ZoneId = this@CheckupReminderTest.zone) =
        dates(zone).map { java.time.Instant.ofEpochMilli(it).atZone(zone).toLocalDateTime().toString() }

    private val minute = 60_000L
    private val hour = 60 * minute
    private val day = 24 * hour

    // The system's side

    private class FakeDesk : CheckupReminders.Desk {
        var task: Pair<Task, Long?>? = null
        var puts = 0
        var clears = 0
        var set = false
        val shown = mutableListOf<Long?>()
        var fails = false
        override fun waiting() = task
        override fun clockWasSet() = set
        override fun put(task: Task, last: Long?) {
            this.task = task to last
            puts += 1
            set = false
        }

        override fun cancel() {
            task = null
        }

        override fun show(last: Long?, quietly: Boolean) {
            if (fails) error("the system refused")
            shown += last
        }

        override fun clear() {
            clears += 1
        }
    }

    private var now = at("2026-12-27T15:00")
    private val desk = FakeDesk()
    private val store = MemoryTextStore()
    private fun reminders() = CheckupReminders(store, desk, { now }, { zone })

    /** The system runs what waits, in a process of its own. Whether it was shown. */
    private fun run(): Boolean {
        val (task, last) = desk.task!!
        val before = desk.shown.size
        desk.task = null
        reminders().run(task, last, checking = false)
        return desk.shown.size > before
    }

    private fun checkup(id: String, finishedAt: Long, vararg blocks: CheckupBlock = CheckupBlock.entries.toTypedArray()) =
        CheckupRecord(id, finishedAt - minute, finishedAt, rules = 1, place = "own", blocks = blocks.associate { it.code to CheckupBlockState.done })

    // Dates

    @Test
    fun sharedExamples() {
        val examples = listOf(
            Triple("2026-12-27T15:00", Period.MONTH, listOf("2027-01-27", "2027-02-27", "2027-03-27")),
            Triple("2027-01-31T12:00", Period.MONTH, listOf("2027-02-28", "2027-03-31", "2027-04-30")),
            Triple("2026-12-27T20:00", Period.WEEK, listOf("2027-01-03", "2027-01-10", "2027-01-17")),
            Triple("2026-11-30T12:00", Period.QUARTER, listOf("2027-02-28", "2027-05-30", "2027-08-30")),
            Triple("2028-01-30T12:00", Period.MONTH, listOf("2028-02-29", "2028-03-30", "2028-04-30")),
        )
        for ((anchor, period, days) in examples) {
            assertEquals(anchor, days.map { "${it}T19:00" }, monthly(anchor).copy(period = period).days())
        }
    }

    @Test
    fun anHourTheClocksSkipIsTheNextOneThereIs() {
        // On 28 March 2027 the clocks in Belgrade go from 02:00 to 03:00.
        val skipped = monthly("2027-02-28T12:00").copy(hour = 2, minute = 30)
        assertEquals(listOf("2027-03-28T03:00", "2027-04-28T02:30", "2027-05-28T02:30"), skipped.days())
        // On 31 October they go back, and there are two 02:30: the first counts.
        val twice = skipped.copy(period = Period.WEEK, anchor = at("2027-10-24T12:00"))
        assertEquals(at("2027-10-31T00:00") + 2 * hour + 30 * minute, twice.dates(zone).first())
        // The hour on the wall stays, though the day between is an hour shorter.
        assertEquals("2027-04-27T19:00", monthly("2027-03-27T12:00").days().first())
    }

    @Test
    fun datesFollowTheTimeZoneOfThePhone() {
        val reminder = monthly("2026-12-27T15:00")
        assertEquals("2027-01-27T19:00", reminder.days(ZoneId.of("Asia/Tokyo")).first())
        assertEquals(8 * hour, reminder.dates(zone).first() - reminder.dates(ZoneId.of("Asia/Tokyo")).first())
    }

    @Test
    fun theCalendarIsGregorianEverywhere() {
        Locale.setDefault(Locale.forLanguageTag("th-TH-u-ca-buddhist"))
        assertEquals("2027-01-27T19:00", monthly("2026-12-27T15:00").days().first())
    }

    @Test
    fun passedDatesAreSkipped() {
        val reminder = monthly("2026-12-27T15:00")
        assertEquals(Task(reminder.anchor, 1, at("2027-01-27T19:00")), reminder.next(now, zone))
        assertEquals(2, reminder.next(at("2027-01-27T19:00"), zone)?.number)
        assertEquals(3, reminder.next(at("2027-03-01T10:00"), zone)?.number)
        assertNull(reminder.next(at("2027-03-27T19:00"), zone))
    }

    // Setting

    @Test
    fun theSettingIsWrittenAndRead() {
        val text = """{"on":true,"period":"month","hour":19,"minute":0,"anchor":1798380000000}"""
        val reminder = CheckupReminder(on = true, period = Period.MONTH, hour = 19, minute = 0, anchor = 1_798_380_000_000)
        assertEquals(reminder, CheckupReminder.decode(text))
        for (one in listOf(reminder, reminder.copy(on = false, period = Period.QUARTER, hour = 0, minute = 59), reminder.copy(period = Period.WEEK, anchor = 5))) {
            assertEquals(one, CheckupReminder.decode(one.encode()))
        }
    }

    @Test
    fun aBrokenOrUnknownSettingIsOff() {
        val off = CheckupReminder()
        assertFalse(off.on)
        assertEquals(listOf(Period.MONTH, 19, 0), listOf(off.period, off.hour, off.minute))
        val broken = listOf(
            null, "", "{", "[]", "true", "{}",
            """{"on":true,"period":"year","hour":19,"minute":0,"anchor":1}""",
            """{"on":true,"period":"month","hour":24,"minute":0,"anchor":1}""",
            """{"on":true,"period":"month","hour":-1,"minute":0,"anchor":1}""",
            """{"on":true,"period":"month","hour":19,"minute":60,"anchor":1}""",
            """{"on":true,"period":"month","hour":"19","minute":0,"anchor":1}""",
            """{"on":"yes","period":"month","hour":19,"minute":0,"anchor":1}""",
            """{"on":true,"period":"month","hour":19,"minute":0}""",
            """{"on":true,"period":"month","hour":19,"minute":0,"anchor":-1}""",
            """{"on":true,"period":"month","hour":19,"minute":0,"anchor":9223372036854775807}""",
        )
        for (text in broken) assertEquals(text, off, CheckupReminder.decode(text))
    }

    @Test
    fun nothingIsPlannedWhileItIsOff() {
        val reminders = reminders()
        assertFalse(reminders.setting.on)
        reminders.opened(at("2026-12-20T12:00"))
        reminders.checkupFinished(checkup("new", now))
        reminders.change(null, period = Period.WEEK)
        assertNull(desk.task)
        assertNull(reminders.next)
        assertEquals(0, desk.puts)
    }

    @Test
    fun turnedOffNothingWaitsAndNothingIsShown() {
        val reminders = reminders()
        reminders.turn(on = true, last = null)
        assertEquals(at("2027-01-27T19:00"), desk.task?.first?.at)
        reminders.turn(on = false, last = null)
        assertNull(desk.task)
        assertEquals(1, desk.clears)
        // What was chosen is kept for the next time.
        reminders.change(null, period = Period.QUARTER, hour = 8)
        reminders().run { assertEquals(listOf(false, Period.QUARTER, 8), listOf(setting.on, setting.period, setting.hour)) }
    }

    @Test
    fun turningOnCountsFromTheLastCheckupWhileItsDateIsAhead() {
        fun anchor(last: String?) = CheckupReminder(on = true).counted(last?.let(::at), now, zone).anchor
        assertEquals(at("2026-12-12T10:00"), anchor("2026-12-12T10:00"))
        // A month has passed since it: from now.
        assertEquals(now, anchor("2026-11-20T10:00"))
        // Its date is today and still ahead, and then it is not.
        assertEquals(at("2026-11-27T10:00"), anchor("2026-11-27T10:00"))
        assertEquals(now, CheckupReminder(on = true, hour = 15).counted(at("2026-11-27T10:00"), now, zone).anchor)
        assertEquals(now, anchor(null))
        // Made while the clock ran ahead.
        assertEquals(now, anchor("2026-12-28T10:00"))
    }

    @Test
    fun aChangeOfPeriodOrTimeCountsAgainByTheSameRule() {
        val last = at("2026-12-12T10:00")
        val reminders = reminders()
        reminders.turn(on = true, last)
        assertEquals(last, reminders.setting.anchor)
        // A week since it has passed.
        reminders.change(last, period = Period.WEEK)
        assertEquals(now, reminders.setting.anchor)
        assertEquals(at("2027-01-03T19:00"), desk.task?.first?.at)
        reminders.change(last, period = Period.QUARTER)
        assertEquals(last, reminders.setting.anchor)
        reminders.change(last, hour = 9, minute = 30)
        assertEquals(Task(last, 1, at("2027-03-12T09:30")), desk.task?.first)
        // The same choice again is no change.
        now += day
        val puts = desk.puts
        reminders.change(last, period = Period.QUARTER, hour = 9, minute = 30)
        assertEquals(puts, desk.puts)
    }

    // The count

    @Test
    fun aCheckupMovesTheDatesAndClearsTheReminder() {
        val reminders = reminders()
        reminders.turn(on = true, last = null)
        now = at("2027-01-27T19:05")
        assertTrue(run())
        now = at("2027-01-28T12:00")
        reminders.checkupFinished(checkup("new", now))
        assertEquals(1, desk.clears)
        assertEquals(Task(now, 1, at("2027-02-28T19:00")) to now, desk.task)
        // Kept: the next start of the app reads the same.
        assertEquals(now, reminders().setting.anchor)
    }

    @Test
    fun threeInARowAndThenSilence() {
        reminders().turn(on = true, last = null)
        val shown = mutableListOf<Long>()
        while (true) {
            now = desk.task?.first?.at ?: break
            if (run()) shown += now
        }
        assertEquals(listOf("2027-01-27T19:00", "2027-02-27T19:00", "2027-03-27T19:00").map { at(it) }, shown)
    }

    @Test
    fun openedAfterTheThirdDateTheCountBeginsAnew() {
        reminders().turn(on = true, last = null)
        desk.task = null
        now = at("2027-05-10T12:00")
        val reminders = reminders()
        reminders.opened(last = null)
        assertEquals(now, reminders.setting.anchor)
        assertEquals(at("2027-06-10T19:00"), desk.task?.first?.at)
        // Before the third it does not.
        now = at("2027-07-20T12:00")
        desk.task = null
        reminders.opened(last = null)
        assertEquals(at("2027-05-10T12:00"), reminders.setting.anchor)
        assertEquals(3, desk.task?.first?.number)
    }

    @Test
    fun aClockSetBackBeginsTheCountAnew() {
        val reminders = reminders()
        reminders.turn(on = true, last = null)
        now = at("2026-06-01T12:00")
        reminders.opened(last = null)
        assertEquals(now, reminders.setting.anchor)
        assertEquals(at("2026-07-01T19:00"), desk.task?.first?.at)
    }

    @Test
    fun aClockSetBackAndForthCountsFromTheLastCheckupAgain() {
        val last = at("2026-12-20T10:00")
        val reminders = reminders()
        reminders.turn(on = true, last)
        now = at("2026-12-19T12:00")
        reminders.opened(last)
        assertEquals(now, reminders.setting.anchor)
        now = at("2026-12-27T15:00")
        reminders.opened(last)
        assertEquals(last, reminders.setting.anchor)
        assertEquals(Task(last, 1, at("2027-01-20T19:00")) to last, desk.task)
        // And stays so.
        val puts = desk.puts
        reminders.opened(last)
        assertEquals(last to puts, reminders.setting.anchor to desk.puts)
        // One that ended this very moment counts, one still ahead does not, and from one long ago all dates have passed.
        fun anchor(last: String, today: String) = monthly("2026-12-19T12:00").opened(at(last), at(today), zone).anchor
        assertEquals(at("2026-12-20T10:00"), anchor("2026-12-20T10:00", today = "2026-12-20T10:00"))
        assertEquals(at("2026-12-19T12:00"), anchor("2026-12-20T10:01", today = "2026-12-20T10:00"))
        assertEquals(at("2027-06-01T12:00"), anchor("2026-12-20T10:00", today = "2027-06-01T12:00"))
        // Turned on after a checkup too old to count from: that one is earlier than the anchor.
        assertEquals(at("2026-12-19T12:00"), anchor("2026-10-01T10:00", today = "2026-12-27T15:00"))
        // Off, nothing is counted.
        val off = CheckupReminder(anchor = 5)
        assertEquals(off, off.opened(last, now, zone))
    }

    @Test
    fun aCheckupThatIsNotSavedAnswersNothing() {
        val saved = checkup("1", at("2026-12-20T10:00"))
        val reminders = reminders()
        val checkups = CheckupStore()
        checkups.add(saved, emptyList())
        reminders.turn(on = true, saved.finishedAt)
        now = at("2027-01-20T19:05")
        assertTrue(run())
        val (setting, task) = reminders.setting to desk.task
        // Only the phone itself was checked.
        val passing = checkup("2", now, CheckupBlock.PHONE)
        checkups.add(passing, emptyList())
        reminders.checkupFinished(passing)
        reminders.opened(checkups.document.checkups.firstOrNull()?.finishedAt)
        assertEquals("2", checkups.latest?.id)
        assertEquals(setting, reminders.setting)
        assertEquals(task, desk.task)
        assertEquals(0, desk.clears)
        // One that is saved does both.
        reminders.checkupFinished(checkup("3", now, CheckupBlock.PHONE, CheckupBlock.WIFI))
        assertEquals(now, reminders.setting.anchor)
        assertEquals(1, desk.clears)
    }

    @Test
    fun aClockSetWithinTheMonthPutsTheTaskAgain() {
        val reminders = reminders()
        reminders.turn(on = true, last = null)
        now += 3 * day
        desk.set = true
        reminders.opened(last = null)
        assertEquals(2, desk.puts)
        assertEquals(at("2027-01-27T19:00"), desk.task?.first?.at)
    }

    @Test
    fun planningAgainChangesNothing() {
        val last = at("2026-12-20T10:00")
        val reminders = reminders()
        reminders.turn(on = true, last)
        val (setting, task) = reminders.setting to desk.task
        repeat(3) {
            now += hour
            reminders.opened(last)
            reminders.plan(last)
        }
        assertEquals(1, desk.puts)
        assertEquals(setting, reminders.setting)
        assertEquals(task, desk.task)
        assertEquals(0, desk.clears)
    }

    @Test
    fun aLostTaskIsPutBack() {
        reminders().turn(on = true, last = null)
        desk.task = null
        now += day
        reminders().opened(last = null)
        assertEquals(at("2027-01-27T19:00"), desk.task?.first?.at)
    }

    @Test
    fun openingTheAppDoesNotTakeAwayWhatIsAboutToBeShown() {
        val reminders = reminders()
        reminders.turn(on = true, last = null)
        now = at("2027-01-27T19:10")
        reminders.opened(last = null)
        assertEquals(1, desk.task?.first?.number)
        assertTrue(run())
        assertEquals(2, desk.task?.first?.number)
    }

    @Test
    fun deletingTheLastCheckupChangesTheWords() {
        val last = at("2026-12-20T10:00")
        val reminders = reminders()
        reminders.turn(on = true, last)
        val task = desk.task?.first
        reminders.plan(at("2026-12-12T10:00"))
        assertEquals(task to at("2026-12-12T10:00"), desk.task)
        reminders.plan(null)
        assertEquals(task to null, desk.task)
    }

    @Test
    fun deletingTheLastCheckupTakesTheReminderAway() {
        val (older, last) = checkup("1", at("2026-12-01T10:00")) to checkup("2", at("2026-12-20T10:00"))
        val reminders = reminders()
        reminders.turn(on = true, last.finishedAt)
        now = at("2027-01-20T19:05")
        assertTrue(run())
        // Its words are of the last one, so an older one does not matter.
        reminders.checkupDeleted(older.id, listOf(last, older))
        assertEquals(0, desk.clears)
        reminders.checkupDeleted(last.id, listOf(last, older))
        assertEquals(1, desk.clears)
        reminders.plan(older.finishedAt)
        assertEquals(Task(last.finishedAt, 2, at("2027-02-20T19:00")) to older.finishedAt, desk.task)
        // All at once, also while the file cannot be read and none are known.
        reminders.checkupDeleted(null, listOf(older))
        reminders.checkupDeleted(null, emptyList())
        assertEquals(3, desk.clears)
    }

    @Test
    fun aFailureToShowDoesNotLoseTheNextDate() {
        val last = at("2026-12-20T10:00")
        reminders().turn(on = true, last)
        now = at("2027-01-20T19:05")
        desk.fails = true
        assertTrue(runCatching { run() }.isFailure)
        assertEquals(Task(last, 2, at("2027-02-20T19:00")) to last, desk.task)
        desk.fails = false
        now = at("2027-02-20T19:00")
        assertTrue(run())
        assertEquals(listOf<Long?>(last), desk.shown)
    }

    @Test
    fun openedInAnotherTimeZoneTheTaskIsPutForTheHourThere() {
        val reminders = reminders()
        reminders.turn(on = true, last = null)
        val (anchor, first) = reminders.setting.anchor to desk.task?.first
        zone = ZoneId.of("Asia/Tokyo")
        reminders.opened(last = null)
        assertEquals(anchor, reminders.setting.anchor)
        assertEquals(Task(anchor, 1, at("2027-01-27T19:00", zone)), desk.task?.first)
        assertEquals(8 * hour, first!!.at - desk.task!!.first.at)
        assertEquals(2, desk.puts)
        // And back.
        zone = ZoneId.of("Europe/Belgrade")
        reminders.opened(last = null)
        assertEquals(first, desk.task?.first)
    }

    @Test
    fun aClockSetPastTheDateStillShowsTheReminder() {
        val reminders = reminders()
        reminders.turn(on = true, last = null)
        val first = desk.task
        now = at("2027-02-01T12:00")
        desk.set = true
        reminders.opened(last = null)
        // The system counts by another clock, so the task is put again, for now.
        assertEquals(2, desk.puts)
        assertEquals(first, desk.task)
        assertTrue(run())
        assertEquals(2, desk.task?.first?.number)
        assertEquals(1, desk.shown.size)
    }

    // The system's task

    @Test
    fun aTaskOfAnEarlierCountIsNotShown() {
        val reminder = monthly("2027-01-10T12:00")
        val old = Task(at("2026-12-27T15:00"), 1, at("2027-01-27T19:00"))
        val turn = reminder.turn(old, at("2027-01-27T19:00"), zone, checking = false)
        assertFalse(turn.shows)
        assertEquals(Task(reminder.anchor, 1, at("2027-02-10T19:00")), turn.next)
        assertEquals(turn, reminder.turn(null, at("2027-01-27T19:00"), zone, checking = false))
    }

    @Test
    fun aTaskBeforeItsDateIsNotShown() {
        val reminder = monthly("2026-12-27T15:00")
        val first = reminder.next(now, zone)!!
        val early = reminder.turn(first, first.at - 1, zone, checking = false)
        assertFalse(early.shows)
        assertEquals(first, early.next)
        // The second one, run between the two dates, does not show the first again.
        val second = Task(reminder.anchor, 2, at("2027-02-27T19:00"))
        val between = reminder.turn(second, at("2027-02-01T12:00"), zone, checking = false)
        assertFalse(between.shows)
        assertEquals(second, between.next)
    }

    @Test
    fun inAnotherTimeZoneTheTaskWaitsForTheHourThere() {
        val reminder = monthly("2026-12-27T15:00")
        val first = reminder.next(now, zone)!!
        val lisbon = ZoneId.of("Europe/Lisbon")
        val turn = reminder.turn(first, first.at, lisbon, checking = false)
        assertFalse(turn.shows)
        assertEquals(first.copy(at = first.at + hour), turn.next)
    }

    @Test
    fun aTaskOfAReminderThatIsOffDoesNothing() {
        val reminder = monthly("2026-12-27T15:00")
        val first = reminder.next(now, zone)!!
        assertEquals(CheckupReminder.Turn(shows = false, quietly = false, next = null), reminder.copy(on = false).turn(first, first.at, zone, checking = false))
    }

    @Test
    fun severalPassedDatesAreOneReminder() {
        val reminder = monthly("2026-12-27T15:00")
        val turn = reminder.turn(reminder.next(now, zone), at("2027-03-01T10:00"), zone, checking = false)
        assertTrue(turn.shows)
        assertEquals(3, turn.next?.number)
        val last = reminder.turn(reminder.next(now, zone), at("2027-04-20T10:00"), zone, checking = false)
        assertTrue(last.shows)
        assertNull(last.next)
    }

    @Test
    fun moreThanAnHourLateIsWithoutSound() {
        val reminder = monthly("2026-12-27T15:00")
        val first = reminder.next(now, zone)!!
        fun quietly(late: Long) = reminder.turn(first, first.at + late, zone, checking = false).also { assertTrue(it.shows) }.quietly
        assertFalse(quietly(0))
        assertFalse(quietly(hour))
        assertTrue(quietly(hour + 1))
        // Late for the first date and in time for the second.
        assertFalse(quietly(at("2027-02-27T19:10") - first.at))
    }

    @Test
    fun duringACheckupNothingIsShown() {
        val reminder = monthly("2026-12-27T15:00")
        val first = reminder.next(now, zone)!!
        val turn = reminder.turn(first, first.at, zone, checking = true)
        assertFalse(turn.shows)
        assertEquals(2, turn.next?.number)
    }

    // The tap

    @Test
    fun aTapWorksOnce() {
        val tap = ReminderTap()
        assertFalse(tap.take())
        tap.arrived(fromReminder = true)
        assertTrue(tap.waiting.value)
        assertTrue(tap.take())
        assertFalse(tap.take())
        // The same intent comes again after a rotation and from the recent apps.
        tap.arrived(fromReminder = true, restored = true)
        tap.arrived(fromReminder = true, fromRecents = true)
        // Another way into the app, such as the notice of new devices.
        tap.arrived(fromReminder = false)
        assertFalse(tap.take())
        // The next reminder is another tap.
        tap.arrived(fromReminder = true)
        assertTrue(tap.take())
    }

    @Test
    fun aTapWaitsThroughARotation() {
        val tap = ReminderTap()
        tap.arrived(fromReminder = true)
        tap.arrived(fromReminder = true, restored = true)
        assertTrue(tap.take())
        assertFalse(tap.take())
    }

    @Test
    fun aTapOpensTheLastResult() {
        assertEquals(Landing.RESULT, ReminderTap.landing(underway = false, hasCheckup = true, atResult = false))
        assertEquals(Landing.STAY, ReminderTap.landing(underway = false, hasCheckup = true, atResult = true))
    }

    @Test
    fun withoutACheckupOrDuringOneItIsTheTabItself() {
        for (atResult in listOf(false, true)) {
            assertEquals(Landing.TAB, ReminderTap.landing(underway = false, hasCheckup = false, atResult))
            assertEquals(Landing.TAB, ReminderTap.landing(underway = true, hasCheckup = true, atResult))
            assertEquals(Landing.TAB, ReminderTap.landing(underway = true, hasCheckup = false, atResult))
        }
    }

    // Words

    /** Android's best pattern for these parts, which plain Java does not know. */
    private fun fullDay(millis: Long, today: Long) = fullDate(millis, today) { locale, parts ->
        when {
            locale.language == "ru" -> if ('y' in parts) "d MMMM y 'г.'" else "d MMMM"
            'y' in parts -> "MMMM d, y"
            else -> "MMMM d"
        }
    }

    @Test
    fun theReminderTellsOnlyTheDay() {
        fun text(last: String?, today: String) = reminderText(last?.let(::at), at(today), ::fullDay)
        assertEquals("The last one was on December 12", text("2026-12-12T10:00", "2026-12-27T19:00"))
        assertEquals("The last one was on December 12, 2026", text("2026-12-12T10:00", "2027-01-12T19:00"))
        assertEquals("Check your network and phone", text(null, "2027-01-12T19:00"))
        russian()
        assertEquals("Последний был 12 декабря", text("2026-12-12T10:00", "2026-12-27T19:00"))
        assertEquals("Последний был 12 декабря 2026 г.", text("2026-12-12T10:00", "2027-01-12T19:00"))
        assertEquals("Проверьте сеть и телефон", text(null, "2027-01-12T19:00"))
    }

    @Test
    fun theRowTellsHowOftenAndWhen() {
        val clock = { millis: Long -> java.time.Instant.ofEpochMilli(millis).atZone(zone).toLocalTime().toString() }
        assertEquals("Off", CheckupReminder().summary(clock))
        assertEquals("Once a month, 19:00", CheckupReminder(on = true).summary(clock))
        assertEquals("Once in three months, 08:05", CheckupReminder(on = true, period = Period.QUARTER, hour = 8, minute = 5).summary(clock))
        assertEquals("Next: January 27, 19:00", nextReminder(at("2027-01-27T19:00"), { fullDay(it, it) }, clock))
        russian()
        assertEquals("Выкл.", CheckupReminder().summary(clock))
        assertEquals("Раз в неделю, 19:00", CheckupReminder(on = true, period = Period.WEEK).summary(clock))
        assertEquals("Следующее: 27 января, 19:00", nextReminder(at("2027-01-27T19:00"), { fullDay(it, it) }, clock))
    }

    @Test
    fun theWordsAreInBothLanguages() {
        val russian = javaClass.classLoader!!.getResourceAsStream("spectra/strings-ru.tsv")!!.bufferedReader().readLines()
            .filter { '\t' in it }.associate { it.substringBefore('\t') to it.substringAfter('\t') }
        val words = Period.entries.map { it.text } + listOf(
            "Reminders", "%s, %s", "Remind me about a checkup", "How often", "Next: %s", "Notifications are off in Settings", "Open Settings",
            "Time for a checkup", "The last one was on %s", "Check your network and phone", "Checkup reminders", "Off", "Time", "Done", "Cancel",
            "A notification on this phone. It opens the app; a checkup does not start by itself. After a checkup the time is counted anew. " +
                "After three reminders in a row without a checkup they stop until you open the app.",
        )
        assertEquals(emptyList<String>(), words.filter { it !in russian })
    }
}
