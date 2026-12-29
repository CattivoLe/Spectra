package cattivole.spectra.ui

import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupChange
import cattivole.spectra.core.CheckupComparison
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupProgress
import cattivole.spectra.core.CheckupRecheck
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupReminder
import cattivole.spectra.core.CheckupReportWords
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupWeight
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

internal fun CheckupWeight.title(): String = when (this) {
    CheckupWeight.NOW -> tr("Now")
    CheckupWeight.SOON -> tr("Soon")
    CheckupWeight.TIP -> tr("Good to know")
}

internal fun CheckupBlock.title(): String = when (this) {
    CheckupBlock.WIFI -> tr("Wi‑Fi protection")
    CheckupBlock.DEVICES -> tr("Devices on the network")
    CheckupBlock.FORWARDING -> tr("Ports open to the internet")
    CheckupBlock.CONNECTION -> tr("Internet connection")
    CheckupBlock.DNS -> tr("Site addresses (DNS)")
    CheckupBlock.TRACKERS -> tr("Tracking tags")
    CheckupBlock.PHONE -> tr("The phone itself")
}

/** What a checked block still cannot see. */
internal fun CheckupBlock.note(): String? = when (this) {
    CheckupBlock.FORWARDING -> tr("Only the forwards the router reports by itself are visible. Ones added by hand may be missing.")
    CheckupBlock.TRACKERS -> tr("Only tags heard during the checkup are visible.")
    else -> null
}

/** Why the network has no name and what follows, in English: the screen translates it. In step with CheckupTexts.nameless of the iPhone. */
internal fun nameless(hasLocation: Boolean, isLocationOn: Boolean): String = when {
    !hasLocation -> "Android names the network only to apps with precise location, and Spectra does not have it. So Spectra will ask about this network again next time."
    !isLocationOn -> "Location is turned off on the phone, and Android names no networks then. So Spectra will ask about this network again next time."
    else -> "The system did not name this network, so Spectra will ask again next time."
}

/** "Not checked: devices, DNS". */
internal fun CheckupRecord.missedWords(): String = tr(
    "Not checked: %s",
    missed.joinToString(", ") { block ->
        when (block) {
            CheckupBlock.WIFI -> tr("Wi‑Fi protection##inline")
            CheckupBlock.DEVICES -> tr("devices")
            CheckupBlock.FORWARDING -> tr("ports open to the internet")
            CheckupBlock.CONNECTION -> tr("connection")
            CheckupBlock.DNS -> "DNS"
            CheckupBlock.TRACKERS -> tr("tracking tags")
            CheckupBlock.PHONE -> tr("the phone itself")
        }
    },
)

/** A tag's kind is a word of ours, kept in English; a device's name is its own. */
internal val CheckupSubject.title: String
    get() = if (prints.any { it.startsWith("kind:") }) tr(name.orEmpty()) else name ?: ip.orEmpty()

/** "MacBook, NAS and 2 more". */
private fun names(subjects: List<CheckupSubject>): String {
    val names = subjects.map { it.title }
    return when (names.size) {
        0 -> ""
        1 -> names[0]
        2 -> tr("%s and %s", names[0], names[1])
        else -> tr("%s, %s and %d more", names[0], names[1], names.size - 2)
    }
}

private fun title(rule: CheckupRule, subjects: List<CheckupSubject>, value: String?): String = when {
    rule == CheckupRule.TRACKER_FOLLOWS -> tr(rule.title, value?.toIntOrNull() ?: 10)
    rule == CheckupRule.OLD_PATCH -> tr(rule.title, patchDate(value.orEmpty()))
    "%s" in rule.title -> tr(rule.title, names(subjects))
    else -> tr(rule.title)
}

internal fun CheckupAction.title(): String = CheckupRule.of(rule)?.let { title(it, subjects, value) }.orEmpty()

/** What was to be done about it says what it was. */
internal fun CheckupChange.title(): String = title(rule, listOfNotNull(subject), value)

/** `2026-11-05` in the reader's own way. */
internal fun patchDate(patch: String): String =
    runCatching { LocalDate.parse(patch).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)) }.getOrDefault(patch)

internal fun CheckupComparison.title(day: (Long) -> String = { shortDate(it) }): String {
    val since = since ?: return if (hasNoChanges) {
        tr("First checkup of this network: nothing to compare yet")
    } else {
        // The phone and what else does not depend on the network.
        tr("First checkup of this network. Apart from it: %d fixed, %d new", fixed.size, new.size)
    }
    if (hasNoChanges) return tr("No changes since %s", day(since))
    return tr("Since the last checkup (%s): %d fixed, %d new", day(since), fixed.size, new.size)
}

/** "Problems: 5 before, 2 left". What cannot be told now is named, so that it is not taken for fixed. */
internal fun CheckupProgress.title(): String =
    if (unknown == 0) tr("Problems: %d before, %d left", found, left) else tr("Problems: %d before, %d left, %d not checked", found, left, unknown)

/** Since when it is counted; null when all of it is of one checkup. */
internal fun CheckupProgress.sinceWords(day: (Long) -> String = { shortDate(it) }): String? =
    since?.let { tr("By the checkups of this network since %s", day(it)) }

/** Above the devices with a problem that were away; an [old] checkup speaks of its own day. */
internal fun goneTitle(old: Boolean): String = if (old) tr("Not on the network then") else tr("Not on the network now")

/** Under a device's name: its address, or that it is gone. That is known only once its network [wasScanned], and an [old] checkup does not speak of now. */
internal fun CheckupSubject.whereabouts(isFound: Boolean, wasScanned: Boolean, old: Boolean): String? =
    if (!old && !isFound && wasScanned) tr("Not on the network now") else ip.takeIf { name != null }

// Past checkups

private fun dayOf(millis: Long): LocalDate = Instant.ofEpochMilli(millis).atZone(ZoneId.systemDefault()).toLocalDate()

/** The checkups by the day they ended on, in the order they are kept: newest first. A day is there once. */
internal fun List<CheckupRecord>.byDay(): Map<LocalDate, List<CheckupRecord>> = distinctBy { it.id }.groupBy { dayOf(it.finishedAt) }

/** "Today", "Yesterday" or "Saturday, 12 Dec", as in History, with the year when it is not the current one. */
internal fun LocalDate.heading(now: Long = System.currentTimeMillis()): String {
    val today = dayOf(now)
    return when (this) {
        today -> tr("Today")
        today.minusDays(1) -> tr("Yesterday")
        else -> format(DateTimeFormatter.ofPattern(if (year == today.year) "EEEE, d MMM" else "EEEE, d MMM y", Locale.getDefault()))
    }
}

/** The network's name, or what is known instead of it. */
internal fun CheckupRecord.where(): String? = network?.ssid ?: when (CheckupPlace.of(place)) {
    CheckupPlace.OWN -> tr("Home network")
    CheckupPlace.FOREIGN -> tr("Someone else's network")
    CheckupPlace.NONE -> tr("No network")
    null -> null
}

/** "Checked 6 of 7 · fixed 2 · new 1". [comparison] is what the checkup's own screen shows, null when it shows none. */
internal fun CheckupRecord.counts(comparison: CheckupComparison?): String = listOfNotNull(
    tr("Checked %d of %d", doneCount, CheckupBlock.entries.size),
    comparison?.fixed?.size?.takeIf { it > 0 }?.let { tr("fixed %d", it) },
    comparison?.new?.size?.takeIf { it > 0 }?.let { tr("new %d", it) },
).joinToString(" · ")

/** Above an old result. A date may end in a full stop of its own, as the Russian one with a year does. */
internal fun CheckupRecord.oldNote(day: (Long) -> String = { fullDate(it) }): String =
    tr("Checkup from %s. Things may be different now", day(finishedAt).removeSuffix("."))

// Reminders

/** "Once a month, 19:00", or "Off". */
internal fun CheckupReminder.summary(clock: (Long) -> String = ::clockTime): String =
    if (on) tr("%s, %s", tr(period.text), time(clock)) else tr("Off")

/** The hour and minute as the system shows time. Of a winter day: no clocks are changed on it. */
internal fun CheckupReminder.time(clock: (Long) -> String = ::clockTime): String =
    clock(LocalDate.of(2026, 1, 15).atTime(hour, minute).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli())

/** "Next: January 27, 19:00". Never with a year: it is three months away at most. */
internal fun nextReminder(at: Long, day: (Long) -> String = { fullDate(it, now = it) }, clock: (Long) -> String = ::clockTime): String =
    tr("Next: %s", tr("%s, %s", day(at), clock(at)))

/** Under "Time for a checkup": when the [last] one ended, and nothing else about it. */
internal fun reminderText(last: Long?, now: Long, day: (Long, Long) -> String = { it, today -> fullDate(it, today) }): String =
    if (last == null) tr("Check your network and phone") else tr("The last one was on %s", day(last, now))

// Another look

/** What another look at one finding came to. */
internal fun CheckupRecheck.Outcome.words(rule: CheckupRule): String = when (this) {
    CheckupRecheck.Outcome.Fixed -> tr("Fixed")
    is CheckupRecheck.Outcome.Partly -> tr("Fixed on %d of %d", fixed, of)
    CheckupRecheck.Outcome.Still -> when (rule) {
        in CheckupRecheck.byMark -> tr("Still on the network. If you know this device, mark it as Trusted.")
        in CheckupRecheck.hidesPassword ->
            tr("Still reachable. Spectra cannot see whether there is a password: if you have set one, hide this action.")
        else -> tr("Still there")
    }
    CheckupRecheck.Outcome.Silent -> tr("No answer. The device may be off, asleep or no longer on the network.")
    CheckupRecheck.Outcome.OtherNetwork -> tr("The phone is on another network now")
    is CheckupRecheck.Outcome.Unchecked -> tr("Could not check: %s", tr(reason.text))
}

// Report

/** The report speaks as the screen does, only its dates are whole: it is read elsewhere and later. */
internal class ReportWords(
    private val date: (Long) -> String = ::longDate,
    private val dateAndTime: (Long) -> String = ::longDateTime,
) : CheckupReportWords {
    override fun say(english: String, vararg args: Any?): String = if (args.isEmpty()) tr(english) else tr(english, *args)
    override fun title(weight: CheckupWeight): String = weight.title()
    override fun title(block: CheckupBlock): String = block.title()
    override fun note(block: CheckupBlock): String? = block.note()
    override fun title(action: CheckupAction): String = action.title()
    override fun title(change: CheckupChange): String = change.title()
    override fun title(comparison: CheckupComparison): String = comparison.title(date)
    override fun where(record: CheckupRecord): String? = record.where()
    override fun day(millis: Long): String = date(millis)
    override fun moment(millis: Long): String = dateAndTime(millis)
}
