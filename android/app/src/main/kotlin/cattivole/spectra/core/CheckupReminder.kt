package cattivole.spectra.core

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * The reminder that it is time for a checkup: whether it is on, how often and at what time. A reminder only calls the
 * user into the app. Mirrors the iOS `CheckupReminder`.
 */
data class CheckupReminder(
    val on: Boolean = false,
    val period: Period = Period.MONTH,
    val hour: Int = 19,
    val minute: Int = 0,
    /** What the dates are counted from: the end of the last checkup, or the moment the user turned this on. Unix milliseconds. */
    val anchor: Long = 0,
) {
    /** [text] is the English key. */
    enum class Period(val code: String, val text: String) {
        WEEK("week", "Once a week"),
        MONTH("month", "Once a month"),
        QUARTER("quarter", "Once in three months");

        /** Always from the anchor, so that the 31st comes back after February. */
        internal fun after(day: LocalDate, number: Int): LocalDate = when (this) {
            WEEK -> day.plusDays(7L * number)
            MONTH -> day.plusMonths(number.toLong())
            QUARTER -> day.plusMonths(3L * number)
        }
    }

    /** The three times to remind at; after the third without an answer there is silence. */
    fun dates(zone: ZoneId): List<Long> {
        val day = Instant.ofEpochMilli(anchor).atZone(zone).toLocalDate()
        return (1..TIMES).map { number ->
            val time = period.after(day, number).atTime(hour, minute)
            // An hour that the clocks skip that night gives way to the first moment after it.
            val skipped = zone.rules.getTransition(time)?.takeIf { it.isGap }
            (skipped?.instant ?: time.atZone(zone).toInstant()).toEpochMilli()
        }
    }

    /** The next time to remind; null while this is off and after the third. */
    fun next(now: Long, zone: ZoneId): Task? {
        if (!on) return null
        val dates = dates(zone)
        val index = dates.indexOfFirst { it > now }
        return if (index < 0) null else Task(anchor, index + 1, dates[index])
    }

    /** Counts from the [last] checkup while its first date is still ahead, otherwise from [now]. For turning on and for every change. */
    fun counted(last: Long?, now: Long, zone: ZoneId): CheckupReminder {
        val from = last?.takeIf { it in 0..now && copy(anchor = it).dates(zone).first() > now }
        return copy(anchor = from ?: now)
    }

    /**
     * The app is on the screen: the count begins anew when all three dates have passed, or the clock was set back. Once
     * the clock is right again, it goes on from the [last] saved checkup, which is then later than the anchor.
     */
    fun opened(last: Long?, now: Long, zone: ZoneId): CheckupReminder {
        if (!on) return this
        val counted = if (last != null && last in anchor + 1..now) copy(anchor = last) else this
        return if (counted.anchor > now || counted.next(now, zone) == null) copy(anchor = now) else counted
    }

    /** One planned reminder: which of the three from which [anchor], and when it is due. */
    data class Task(val anchor: Long, val number: Int, val at: Long)

    /** What to do when a planned task runs. */
    data class Turn(val shows: Boolean, val quietly: Boolean, val next: Task?)

    /**
     * The system has run [task], maybe late or, after the clock or the time zone changed, early. It is shown only when
     * its date has come and nothing has moved the count since. Several dates may have passed at once: that is still one
     * reminder. During a checkup it is passed over. What comes more than an hour late, perhaps at night, makes no sound.
     */
    fun turn(task: Task?, now: Long, zone: ZoneId, checking: Boolean): Turn {
        val next = next(now, zone)
        if (!on || task == null || task.anchor != anchor) return Turn(shows = false, quietly = false, next)
        val dates = dates(zone)
        val came = dates.getOrNull(task.number - 1)?.let { it <= now } ?: false
        val late = now - (dates.lastOrNull { it <= now } ?: now)
        return Turn(shows = came && !checking, quietly = late > LATE, next)
    }

    /**
     * What should be waiting in the system, given what is [waiting] there now. One whose date has come but which has
     * not run yet stays: it is about to be shown.
     */
    fun planned(waiting: Task?, now: Long, zone: ZoneId): Task? {
        val due = waiting != null && on && waiting.anchor == anchor && waiting.at <= now && dates(zone).getOrNull(waiting.number - 1) == waiting.at
        return if (due) waiting else next(now, zone)
    }

    fun encode(): String = JSONObject()
        .put("on", on).put("period", period.code).put("hour", hour).put("minute", minute).put("anchor", anchor)
        .toString()

    companion object {
        /** The key of the setting. */
        const val KEY = "checkupReminder"

        /** Reminders in a row without a checkup. */
        const val TIMES = 3
        private const val LATE = 60 * 60 * 1000L

        /** The last moment of the year 9999: past any date worth reading. */
        private const val FAR = 253_402_300_799_999L

        /** What cannot be read, whole or in part, is a reminder that is off. */
        fun decode(text: String?): CheckupReminder {
            val json = text?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return CheckupReminder()
            return CheckupReminder(
                on = json.opt("on") as? Boolean ?: return CheckupReminder(),
                period = Period.entries.firstOrNull { it.code == json.opt("period") } ?: return CheckupReminder(),
                hour = (json.opt("hour") as? Int)?.takeIf { it in 0..23 } ?: return CheckupReminder(),
                minute = (json.opt("minute") as? Int)?.takeIf { it in 0..59 } ?: return CheckupReminder(),
                anchor = json.opt("anchor").let { it as? Long ?: (it as? Int)?.toLong() }?.takeIf { it in 0..FAR } ?: return CheckupReminder(),
            )
        }
    }
}

/**
 * Keeps the setting, and the system's one task in step with it. Every way in ends in [plan], which does nothing when
 * the right task is waiting already.
 */
class CheckupReminders(
    private val store: TextStore,
    private val desk: Desk = NoDesk,
    private val now: () -> Long = System::currentTimeMillis,
    private val zone: () -> ZoneId = ZoneId::systemDefault,
    private val onChange: () -> Unit = {},
) {
    /** The system's side: one waiting task and one notification. */
    interface Desk {
        /** What waits now, with the end of the last checkup it was told; null when nothing does. */
        fun waiting(): Pair<CheckupReminder.Task, Long?>?

        /** The clock was set since the task was put, so it will not run on its date. */
        fun clockWasSet(): Boolean

        /** Replaces what waits. [last] is the end of the last checkup, for the words. */
        fun put(task: CheckupReminder.Task, last: Long?)

        fun cancel()

        /** Shows the reminder in place of an earlier one. [last] is the end of the last checkup, for the words. */
        fun show(last: Long?, quietly: Boolean)

        /** Takes the reminder on the screen away. */
        fun clear()
    }

    /** Reminds of nothing: for the screenshot demo. */
    private object NoDesk : Desk {
        override fun waiting() = null
        override fun clockWasSet() = false
        override fun put(task: CheckupReminder.Task, last: Long?) = Unit
        override fun cancel() = Unit
        override fun show(last: Long?, quietly: Boolean) = Unit
        override fun clear() = Unit
    }

    var setting = CheckupReminder.decode(store.read(CheckupReminder.KEY))
        private set

    val next: CheckupReminder.Task? get() = setting.next(now(), zone())

    private fun keep(changed: CheckupReminder) {
        if (changed == setting) return
        setting = changed
        store.write(CheckupReminder.KEY, changed.encode())
        onChange()
    }

    /** [last] is the end of the last saved checkup. */
    fun turn(on: Boolean, last: Long?) {
        if (on == setting.on) return
        keep(setting.copy(on = on).let { if (on) it.counted(last, now(), zone()) else it })
        if (!on) desk.clear()
        plan(last)
    }

    fun change(last: Long?, period: CheckupReminder.Period = setting.period, hour: Int = setting.hour, minute: Int = setting.minute) {
        val changed = setting.copy(period = period, hour = hour, minute = minute)
        if (changed == setting) return
        keep(changed.counted(last, now(), zone()))
        plan(last)
    }

    /** One that is not worth saving, of the phone alone, answers nothing: the count and the reminder on the screen stay. */
    fun checkupFinished(record: CheckupRecord) {
        if (record.isWorthSaving) checkupSaved(record.finishedAt)
    }

    /** A checkup was saved: it answers the reminder on the screen, and the count begins from its end. */
    private fun checkupSaved(finishedAt: Long) {
        desk.clear()
        if (!setting.on) return
        keep(setting.copy(anchor = finishedAt))
        plan(finishedAt)
    }

    /**
     * The user deletes the checkup with this [id], or with null all of them; [saved] are those there were before it,
     * the last one first. The reminder on the screen has the day of the last one in it, so it goes with that one. The
     * words of the waiting task are left to [plan].
     */
    fun checkupDeleted(id: String?, saved: List<CheckupRecord>) {
        if (id == null || id == saved.firstOrNull()?.id) desk.clear()
    }

    /**
     * The system has run [task], which was told of the [last] checkup: shows the reminder or not, and puts the next one
     * in place. That is done after a failure to show, too: otherwise there would be no reminders until the app is opened.
     */
    fun run(task: CheckupReminder.Task?, last: Long?, checking: Boolean) {
        val turn = setting.turn(task, now(), zone(), checking)
        try {
            if (turn.shows) desk.show(last, turn.quietly)
        } finally {
            turn.next?.let { desk.put(it, last) }
        }
    }

    /** The app is on the screen. */
    fun opened(last: Long?) {
        keep(setting.opened(last, now(), zone()))
        plan(last)
    }

    /** Puts the right task in place, or none. Also when the last checkup is another one now, for the words. */
    fun plan(last: Long?) {
        val waiting = desk.waiting()
        val task = setting.planned(waiting?.first, now(), zone())
        when {
            task == null -> if (waiting != null) desk.cancel()
            waiting != task to last || desk.clockWasSet() -> desk.put(task, last)
        }
    }
}

/** A tap on the reminder leads to the checkup once: not again after a rotation or a return from the recent apps. */
class ReminderTap {
    private val _waiting = MutableStateFlow(false)

    /** The way there is still to be made. */
    val waiting: StateFlow<Boolean> = _waiting.asStateFlow()

    /**
     * The app was opened. [fromReminder]: by the reminder's own intent, which the system hands over again both when the
     * screen is [restored] and when the app is taken [fromRecents].
     */
    fun arrived(fromReminder: Boolean, restored: Boolean = false, fromRecents: Boolean = false) {
        if (fromReminder && !restored && !fromRecents) _waiting.value = true
    }

    /** True once for each tap. */
    fun take(): Boolean = _waiting.compareAndSet(expect = true, update = false)

    /** Where a tap leads. */
    enum class Landing {
        /** The last checkup's result is open already. */
        STAY,

        /** The first screen of the checkup's tab. */
        TAB,

        /** What the last checkup came to, over the tab. */
        RESULT,
    }

    companion object {
        /** A checkup that is [underway] is shown on the tab itself, and so is that there has been none. */
        fun landing(underway: Boolean, hasCheckup: Boolean, atResult: Boolean): Landing = when {
            underway || !hasCheckup -> Landing.TAB
            atResult -> Landing.STAY
            else -> Landing.RESULT
        }
    }
}
