package cattivole.spectra.core

import java.text.Normalizer
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** The words the report is put together from: the ones on the screen. They live with the interface, and the core does not know it. */
interface CheckupReportWords {
    fun say(english: String, vararg args: Any?): String
    fun title(weight: CheckupWeight): String
    fun title(block: CheckupBlock): String
    fun note(block: CheckupBlock): String?
    fun title(action: CheckupAction): String
    fun title(change: CheckupChange): String
    fun title(comparison: CheckupComparison): String

    /** The network's name, or what is known instead of it. */
    fun where(record: CheckupRecord): String?

    /** The whole date, with the year. */
    fun day(millis: Long): String

    /** The same with the time. */
    fun moment(millis: Long): String
}

/**
 * What the report of a checkup says, line by line; drawing only lays it out on pages. Mirrors the iOS `CheckupReport`.
 *
 * The user sends it to a technician or a provider, so names and addresses are replaced in the data before any wording
 * is made of it, and are never looked for in a finished text.
 */
class CheckupReport(
    val title: String,
    /** The day of the checkup, for the foot of every page. */
    val day: String,
    val sections: List<Section>,
) {
    enum class Style { TITLE, VERDICT, HEADING, ACTION, LABEL, TEXT, STEP, ITEM, NOTE, FOOTER }

    data class Line(
        val style: Style,
        val text: String,
        /** What stands before the text: how urgent it is, or the number of a step. */
        val lead: String = "",
        val weight: CheckupWeight? = null,
        val verdict: CheckupVerdict? = null,
    )

    /** [blocks] are lines that stay on one page when it has room for them. */
    data class Section(val heading: Line?, val blocks: List<List<Line>>)

    companion object {
        /**
         * [comparison] is the one the checkup's screen shows. [about] names the system and the app, not the phone.
         * With [names] the report has the names of the network and the devices and their local addresses.
         */
        fun of(
            record: CheckupRecord,
            comparison: CheckupComparison?,
            names: Boolean,
            about: String,
            words: CheckupReportWords,
        ): CheckupReport {
            val changes = comparison?.run { fixed + new + gone }.orEmpty()
            val devices = (CheckupRules.visible(record) + record.fixed.map { it.action }).flatMap { it.subjects } + changes.mapNotNull { it.subject }
            return Writer(names, CheckupReportCast(names, devices, words), words).write(record, comparison, about)
        }

        const val FILE_START = "spectra-checkup-"
        const val FILE_END = ".pdf"

        /** By when the checkup ended. The same calendar and digits in any language. */
        fun fileName(record: CheckupRecord, zone: ZoneId = ZoneId.systemDefault()): String =
            FILE_START + STAMP.format(Instant.ofEpochMilli(record.finishedAt).atZone(zone)) + FILE_END

        private val STAMP = DateTimeFormatter.ofPattern("yyyyMMdd-HHmm", Locale.ROOT)
    }

    private class Writer(private val names: Boolean, private val cast: CheckupReportCast, private val words: CheckupReportWords) {
        fun write(record: CheckupRecord, comparison: CheckupComparison?, about: String): CheckupReport {
            val title = words.say("Network and phone checkup")
            val verdict = CheckupRules.verdict(record)
            // In the order they are read: devices are numbered as they come up.
            val sections = listOfNotNull(
                Section(
                    Line(Style.TITLE, title),
                    listOf(
                        listOfNotNull(
                            words.moment(record.finishedAt),
                            words.where(record.copy(network = CheckupNetwork(ssid = record.network?.ssid?.let(cast::shown)))),
                            about,
                        ).map { Line(Style.TEXT, it) },
                    ),
                ),
                Section(
                    null,
                    listOf(
                        listOf(
                            Line(Style.VERDICT, words.say(verdict.text), verdict = verdict),
                            Line(Style.TEXT, words.say("Checked %d of %d", record.doneCount, CheckupBlock.entries.size)),
                        ),
                    ),
                ),
                section("What to fix", CheckupRules.visible(record).mapNotNull { action(it, record) }),
                section(
                    "Fixed after the checkup",
                    record.fixed.filter { CheckupRule.of(it.rule) != null }.map {
                        listOf(item(words.title(it.action.copy(subjects = cast.shown(it.subjects)))))
                    },
                ),
                comparison?.let(::changes),
                section(
                    "What was checked",
                    CheckupBlock.entries.filter(record::isDone).map { block ->
                        listOfNotNull(item(words.title(block)), words.note(block)?.let { Line(Style.NOTE, it) })
                    },
                ),
                section(
                    "Not checked",
                    record.missed.map { block ->
                        listOf(item(listOfNotNull(words.title(block), record.reason(block)?.let { words.say(it.text) }).joinToString(": ")))
                    },
                ),
                CheckupRules.hidden(record).size.takeIf { it > 0 }?.let { Section(null, listOf(listOf(Line(Style.TEXT, words.say("Hidden by you: %d", it))))) },
                Section(null, listOf(listOf(Line(Style.FOOTER, words.say("Made by the app on this phone from what it can see. It is not a professional assessment."))))),
            )
            return CheckupReport(title, words.day(record.finishedAt), sections)
        }

        /** Null when there is nothing to put under the heading. */
        private fun section(heading: String, blocks: List<List<Line>>): Section? =
            if (blocks.isEmpty()) null else Section(Line(Style.HEADING, words.say(heading)), blocks)

        private fun item(text: String) = Line(Style.ITEM, text, lead = "•")

        private fun label(english: String) = Line(Style.LABEL, words.say(english))

        private fun action(action: CheckupAction, record: CheckupRecord): List<Line>? {
            val rule = CheckupRule.of(action.rule) ?: return null
            val weight = CheckupWeight.of(action.weight) ?: return null
            // A device that is not named gets no number: the next one would seem to have lost its neighbour.
            val isNamed = "%s" in rule.title || names
            val subjects = if (isNamed) cast.shown(action.subjects) else action.subjects.map(cast::nameless)
            val shown = action.copy(subjects = subjects)
            val devices = action.subjects.zip(subjects).filterNot { (subject, _) -> subject.isTag }
            return buildList {
                add(Line(Style.ACTION, words.title(shown), lead = "${words.title(weight)}:", weight = weight))
                // Without names it only repeats the title, unless that one cut the list short.
                if (devices.isNotEmpty() && (names || (isNamed && devices.size > 2))) {
                    add(Line(Style.TEXT, words.say("Devices: %s##report", devices.joinToString(", ") { (subject, shown) -> cast.withAddress(subject, shown) })))
                }
                add(label("Why it matters"))
                add(Line(Style.TEXT, words.say(CheckupAdvice.why(rule, shown))))
                add(label("How to fix"))
                CheckupAdvice.steps(rule, shown, CheckupPlace.of(record.place) ?: CheckupPlace.NONE).forEachIndexed { index, step ->
                    add(Line(Style.STEP, words.say(step), lead = "${index + 1}."))
                }
            }
        }

        private fun changes(comparison: CheckupComparison): Section? {
            if (!comparison.isWorthShowing) return null
            val lists = listOf(
                "Fixed" to shown(comparison.fixed, earlier = true),
                "New##checkup" to shown(comparison.new, earlier = false),
                // The report is read later: it speaks of its own day.
                "Not on the network then" to shown(comparison.gone, earlier = true),
            )
            return section(
                "Since the last checkup",
                listOf(listOf(Line(Style.TEXT, words.title(comparison)))) + lists.flatMap { (heading, changes) ->
                    changes.mapIndexed { index, change ->
                        val item = item(words.title(change))
                        if (index == 0) listOf(label(heading), item) else listOf(item)
                    }
                },
            )
        }

        /** The changes of one rule are about different devices. They stand together, as the comparison puts them. */
        private fun shown(changes: List<CheckupChange>, earlier: Boolean): List<CheckupChange> =
            changes.groupBy { it.rule }.values.flatMap { same ->
                val subjects = cast.shown(same.mapNotNull { it.subject }, earlier).iterator()
                same.map { change -> if (change.subject == null) change else change.copy(subject = subjects.next()) }
            }
    }
}

private val CheckupSubject.isTag: Boolean get() = prints.any { it.startsWith(TAG) }

private const val TAG = "kind:"

/**
 * Who is who in one report: the same device is called the same throughout. [named] are all the devices there may be in
 * it: a number that is somebody's name already is not given to another.
 */
private class CheckupReportCast(private val names: Boolean, named: List<CheckupSubject>, private val words: CheckupReportWords) {
    /** [name] is null when there is none to show. The number is the device's even then, so that both kinds of report agree. */
    private class Device(name: String?, number: String) {
        val title = name ?: number
    }

    private val taken: Set<String> = named.filterNot { it.isTag }.mapNotNullTo(HashSet()) { it.name?.let(::shown)?.let(ReportName::key) }

    /** Everything the devices so far were recognised by; one may be there more than once. */
    private val met = mutableListOf<Pair<List<String>, Device>>()

    /** How many of each kind have a number. */
    private val numbers = mutableMapOf<String, Int>()

    /**
     * The devices of one action or of one rule in a list, with nothing left of them but what may be shown. Two of them are
     * two, even when both came with the maker's name.
     *
     * Within one checkup a device has the same prints everywhere, and a name in common proves nothing. One of an [earlier]
     * checkup may have others by now, so it is also looked for by its hardware, and then as in a comparison but at the
     * same address, each time only if one device can be meant and by one of them alone. What was fixed is often not in the
     * report by itself: with the maker's name alone it would be taken for its neighbour, and a number too many is better
     * than that. All of them go through each step before the next one, or the first would take the name of the one beside it.
     */
    fun shown(subjects: List<CheckupSubject>, earlier: Boolean = false): List<CheckupSubject> {
        val found = arrayOfNulls<Device>(subjects.size)
        subjects.forEachIndexed { at, subject ->
            if (!subject.isTag) found[at] = met.firstOrNull { (prints, device) -> prints == subject.prints && device !in found }?.second
        }
        /** Nobody gets a device until all have been asked: which of them comes first must not matter. */
        fun find(isSame: (prints: List<String>, sets: List<List<String>>) -> Boolean) {
            val free = met.filter { it.second !in found }.groupBy({ it.second }, { it.first }).entries
            val meant = subjects.mapIndexed { at, subject ->
                if (found[at] != null || subject.isTag) null else free.singleOrNull { (_, sets) -> isSame(subject.prints, sets) }?.key
            }
            meant.forEachIndexed { at, device -> if (device != null && meant.count { it == device } == 1) found[at] = device }
        }
        if (earlier) {
            find { prints, sets -> sets.any { it.shares(HARDWARE, prints) } && !isBehindOneRepeater(prints, sets.flatten()) }
            find { prints, sets ->
                sets.any { it.shares(ADDRESS, prints) && CheckupRules.isSameDevice(prints, it) } && !sets.flatten().differs(HARDWARE, prints)
            }
        }
        return subjects.mapIndexed { at, subject ->
            if (subject.isTag) return@mapIndexed tag(subject)
            val device = found[at] ?: Device(subject.name?.let(::shown), number(subject.kind))
            met.add(subject.prints to device)
            nameless(subject).copy(name = device.title)
        }
    }

    /** Made anew, so that nothing else of the device gets into the report. Its kind and ports only choose the wording. */
    fun nameless(subject: CheckupSubject) = CheckupSubject(kind = subject.kind, ports = subject.ports, weight = subject.weight)

    /** The kind of a tag is not somebody's name. */
    private fun tag(subject: CheckupSubject): CheckupSubject {
        val kind = TrackerAssessment.Kind.entries.firstOrNull { TAG + it.code in subject.prints }
        return nameless(subject).copy(name = kind?.label ?: "Tag", prints = listOf(TAG))
    }

    private fun number(kind: String?): String {
        val title = when (kind) {
            "camera" -> "Camera %d"
            "router" -> "Router %d"
            "tv" -> "TV %d"
            "storage" -> "Storage %d"
            "printer" -> "Printer %d"
            "console" -> "Game console %d"
            "laptop", "desktop" -> "Computer %d"
            "phone", "tablet" -> "Phone or tablet %d"
            else -> "Device %d"
        }
        while (true) {
            val number = (numbers[title] ?: 0) + 1
            numbers[title] = number
            words.say(title, number).let { if (ReportName.key(it) !in taken) return it }
        }
    }

    /** "Example NAS (192.0.2.30)", or the name alone when addresses are not shown. */
    fun withAddress(subject: CheckupSubject, shown: CheckupSubject): String {
        // Anything longer than an IPv4 address may have a hardware one inside.
        val address = subject.ip?.takeIf { names && IPV4.matches(it) }
        val name = shown.name.orEmpty()
        return if (address == null) name else "${ReportName.apart(name)} ($address)"
    }

    /** A name on one line; null when it may not be shown. */
    fun shown(name: String): String? = if (names) ReportName.of(name) else null

    private fun List<String>.shares(start: String, other: List<String>) = any { it.startsWith(start) && it in other }

    /** Both have such prints, and none in common. */
    private fun List<String>.differs(start: String, other: List<String>) =
        any { it.startsWith(start) } && other.any { it.startsWith(start) } && !shares(start, other)

    /** A Wi-Fi repeater answers with its own hardware address for all that are behind it. */
    private fun isBehindOneRepeater(one: List<String>, other: List<String>) = one.differs(NAME, other) && one.differs(ADDRESS, other)

    private companion object {
        const val HARDWARE = "mac:"
        const val ADDRESS = "ip:"
        const val NAME = "name:"
        val IPV4 = Regex("""\d{1,3}(?:\.\d{1,3}){3}""")
    }
}

/** What somebody called a device or a network, made fit for a report. */
internal object ReportName {
    private val BREAKS = Regex("""[\s\p{Z}\p{Cc}]+""")

    /** Twelve hexadecimal digits, together or with any signs between them. */
    private val DIGITS = Regex("""[0-9A-Fa-f](?:[^\p{L}\p{N}]*[0-9A-Fa-f]){11}""")

    /** Six groups of one or two with the same signs between: some systems leave a leading zero out. */
    private val GROUPS = Regex("""[0-9A-Fa-f]{1,2}([^\p{L}\p{N}]+)[0-9A-Fa-f]{1,2}(?:\1[0-9A-Fa-f]{1,2}){4}""")

    /** Null when nothing can be seen of it, or a hardware address is in it. */
    fun of(name: String): String? {
        // What is not seen goes first: there may be spaces at the edges only then.
        val line = visible(name).replace(BREAKS, " ").trim()
        // Only to look for an address: the name is shown as it was written.
        val plain = plain(Normalizer.normalize(line, Normalizer.Form.NFKC))
        return line.takeUnless { it.isEmpty() || DIGITS.containsMatchIn(plain) || GROUPS.containsMatchIn(plain) }
    }

    /**
     * What follows a name written from right to left would go to its other side, next to somebody else's name. Marks that
     * are not seen keep it apart; any other name stays as it is.
     */
    fun apart(name: String): String {
        val isFromTheRight = name.codePoints().anyMatch {
            val direction = Character.getDirectionality(it)
            direction == Character.DIRECTIONALITY_RIGHT_TO_LEFT || direction == Character.DIRECTIONALITY_RIGHT_TO_LEFT_ARABIC
        }
        return if (isFromTheRight) "$APART$name$APART_END" else name
    }

    /** The same for names that look the same: "Ｃamera １" is "Camera 1". */
    fun key(name: String): String = Normalizer.normalize(name, Normalizer.Form.NFKC).lowercase()

    /** Without the signs that are not seen but hide something or turn the line round. An emoji of several is held together by one. */
    private fun visible(text: String): String {
        val points = text.codePoints().toArray()
        return buildString {
            for ((at, point) in points.withIndex()) {
                val joins = point == JOINER && isEmoji(points.getOrNull(at + 1)) &&
                    isEmoji(points.take(at).lastOrNull { it != EMOJI_STYLE && it !in SKIN })
                if (joins || Character.getType(point) != Character.FORMAT.toInt()) appendCodePoint(point)
            }
        }
    }

    private fun isEmoji(point: Int?) = point != null && (Character.getType(point) == Character.OTHER_SYMBOL.toInt() || point in OTHER_EMOJI)

    /** Digits of any script as ours, and the letters that look like a colon as one. */
    private fun plain(text: String): String = buildString {
        for (point in text.codePoints().toArray()) when {
            Character.getType(point) == Character.DECIMAL_DIGIT_NUMBER.toInt() -> append(Character.digit(point, 10))
            point in COLONS -> append(':')
            else -> appendCodePoint(point)
        }
    }

    /** Around a name whose direction is its own. No name has them inside: signs that are not seen are left out. */
    const val APART = '\u2068'
    const val APART_END = '\u2069'

    private const val JOINER = 0x200D
    private const val EMOJI_STYLE = 0xFE0F
    private val SKIN = 0x1F3FB..0x1F3FF

    /** Emoji that Unicode counts as punctuation, letters or mathematics: ‼ ⁉ ℹ ↔ ◽ ◾ ⤴ ⤵ 〰. */
    private val OTHER_EMOJI = setOf(0x203C, 0x2049, 0x2139, 0x2194, 0x25FD, 0x25FE, 0x2934, 0x2935, 0x3030)

    /** U+A789 is a sign, but these two are letters. */
    private val COLONS = setOf(0xA78F, 0x02D0)
}
