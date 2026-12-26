package cattivole.spectra.core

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
        ): CheckupReport = Writer(names, words).write(record, comparison, about)

        const val FILE_START = "spectra-checkup-"
        const val FILE_END = ".pdf"

        /** By when the checkup ended. The same calendar and digits in any language. */
        fun fileName(record: CheckupRecord, zone: ZoneId = ZoneId.systemDefault()): String =
            FILE_START + STAMP.format(Instant.ofEpochMilli(record.finishedAt).atZone(zone)) + FILE_END

        private val STAMP = DateTimeFormatter.ofPattern("yyyyMMdd-HHmm", Locale.ROOT)
    }

    private class Writer(private val names: Boolean, private val words: CheckupReportWords) {
        private val cast = CheckupReportCast(names, words)

        fun write(record: CheckupRecord, comparison: CheckupComparison?, about: String): CheckupReport {
            val title = words.say("Network and phone checkup")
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
                            Line(Style.VERDICT, words.say(CheckupRules.verdict(record).text)),
                            Line(Style.TEXT, words.say("Checked %d of %d", record.doneCount, CheckupBlock.entries.size)),
                        ),
                    ),
                ),
                section("What to fix", CheckupRules.visible(record).mapNotNull { action(it, record) }),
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
            val same = comparison.fixed.isEmpty() && comparison.new.isEmpty() && comparison.gone.isEmpty()
            // The first checkup of a network has nothing to be compared with.
            if (same && comparison.since == null) return null
            val lists = listOf(
                "Fixed" to comparison.fixed,
                "New##checkup" to comparison.new,
                // The report is read later: it speaks of its own day.
                "Not on the network then" to comparison.gone,
            )
            return section(
                "Since the last checkup",
                listOf(listOf(Line(Style.TEXT, words.title(comparison)))) + lists.flatMap { (heading, changes) ->
                    changes.mapIndexed { index, change ->
                        val item = item(words.title(change.copy(subject = change.subject?.let { cast.shown(listOf(it)).single() })))
                        if (index == 0) listOf(label(heading), item) else listOf(item)
                    }
                },
            )
        }
    }
}

private val CheckupSubject.isTag: Boolean get() = prints.any { it.startsWith(TAG) }

private const val TAG = "kind:"

/** Who is who in one report: the same device is called the same throughout. */
private class CheckupReportCast(private val names: Boolean, private val words: CheckupReportWords) {
    /** [name] is null when there is none to show. The number is the device's even then, so that both kinds of report agree. */
    private class Device(name: String?, number: String) {
        val title = name ?: number
    }

    /** Everything the devices so far were recognised by; one may be there more than once. */
    private val met = mutableListOf<Pair<List<String>, Device>>()

    /** How many of each kind have a number. */
    private val numbers = mutableMapOf<String, Int>()

    /** The devices of one action, with nothing left of them but what may be shown. */
    fun shown(subjects: List<CheckupSubject>): List<CheckupSubject> {
        // Two devices of one action are two, even when both came with the maker's name.
        val taken = mutableSetOf<Device>()
        return subjects.map { subject ->
            if (subject.isTag) return@map tag(subject)
            val free = met.filter { it.second !in taken }
            val same = free.firstOrNull { it.first == subject.prints }
                ?: CheckupRules.indexOf(subject.prints, free.map { it.first })?.let(free::get)
            val device = same?.second ?: Device(subject.name?.let(::shown), number(subject.kind))
            met.add(subject.prints to device)
            taken.add(device)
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
        val number = (numbers[title] ?: 0) + 1
        numbers[title] = number
        return words.say(title, number)
    }

    /** "Example NAS (192.0.2.30)", or the name alone when addresses are not shown. */
    fun withAddress(subject: CheckupSubject, shown: CheckupSubject): String {
        // Anything longer than an IPv4 address may have a hardware one inside.
        val address = subject.ip?.takeIf { names && IPV4.matches(it) }
        return if (address == null) shown.name.orEmpty() else "${shown.name} ($address)"
    }

    /** A name on one line; null when it may not be shown. */
    fun shown(name: String): String? {
        if (!names) return null
        val line = name.replace(BREAKS, " ").trim()
        return line.takeUnless { it.isEmpty() || MAC.containsMatchIn(it) }
    }

    private companion object {
        val BREAKS = Regex("""[\s\p{Cc}\p{Zl}\p{Zp}]+""")

        /** Twelve hexadecimal digits, together or with a sign between any of them. */
        val MAC = Regex("""[0-9A-Fa-f](?:[^\p{L}\p{N}]?[0-9A-Fa-f]){11}""")
        val IPV4 = Regex("""\d{1,3}(?:\.\d{1,3}){3}""")
    }
}
