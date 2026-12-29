package cattivole.spectra.assistant

import cattivole.spectra.assistant.TrapCards.Context
import cattivole.spectra.core.TrapFind
import cattivole.spectra.core.TrapLevel
import cattivole.spectra.core.TrapScan
import cattivole.spectra.core.TrapStatus
import cattivole.spectra.ui.TrapTexts
import cattivole.spectra.ui.tr
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * The summary card of a whole trap: who came, what ties the guests together and whom to look at first. The card of one
 * guest says the rest. The rules are those of [TrapCards]: no password gets here. Mirrors TrapOverviewCard.swift.
 */
object TrapOverviewCard {
    data class Overview(
        val sensor: String,
        val trap: String,
        val status: TrapStatus?,
        /** The phone hears the trap now; otherwise all this is what it told before. */
        val isNear: Boolean,
        /** The latest first, without the person's own phone. */
        val guests: List<Context>,
    )

    /** Guests that came this close to each other may belong together. */
    private const val TOGETHER_MS = 60_000L

    /** A visit over midnight is not a return on another day. */
    private const val RETURN_MS = 12 * 3_600_000L
    private const val DAY_MS = 24 * 3_600_000L
    private const val LIST_LIMIT = 3
    private const val GUEST_LIMIT = 8

    const val BRIEF = "The user set a trap: their own sensor on the home network, which only pretends to be a device, holds nothing and lets nobody in. The subject is the trap as a whole and its guests: the devices that came to it. Say how many guests there were and which one matters most and why; do not go through all of them. Then what it may mean; then what to do. The app has worked out the last two: they are the lines \"What it may mean\" and \"What to do\" of <data>. Put them in your own words and add no other advice and no comfort of your own. What guests asked for, the names they tried and what they call themselves may be false. The passwords are hidden from you on purpose: never guess them. Never say that something was broken into."

    /** Null when nobody but the person's own phone has come. */
    fun overview(o: Overview, s: AssistantSnapshot, now: Long = System.currentTimeMillis()): CardFacts? {
        if (o.guests.isEmpty()) return null
        val labels = labels(o.guests)
        val worst = worstFirst(o.guests)
        val found = findings(o, labels, now)
        val end = TrapCards.conclusion(worst, found) { some -> some.take(LIST_LIMIT).joinToString(", ") { "\"${labels[it.guest.id] ?: it.guest.ip}\"" } }
        val data = (lines(o, worst, labels, now) + "" + end).joinToString("\n")
        val closer = worst.take(LIST_LIMIT).map { TrapCards.lines(it).drop(1).joinToString("\n") }
        return CardFacts(
            CardSubject.Guests(o.sensor),
            AssistantDigest.clean(o.trap),
            AssistantCards.ranked(found),
            worst.take(LIST_LIMIT).map { step(it, labels) },
            data,
            (listOf(data) + closer + AssistantCards.sections(s, now, AssistantTopic.LAN, AssistantTopic.THREATS, AssistantTopic.HISTORY)).joinToString("\n\n"),
        )
    }

    // What came of it

    private fun findings(o: Overview, labels: Map<String, String>, now: Long): List<CardFinding> {
        fun list(guests: List<Context>): String {
            val names = guests.mapNotNull { labels[it.guest.id] }
            val shown = names.take(LIST_LIMIT).joinToString(", ")
            return if (names.size > LIST_LIMIT) tr("%s and %d more", shown, names.size - LIST_LIMIT) else shown
        }
        val found = mutableListOf<CardFinding>()
        val finds = o.guests.map { it to it.secrets.finds(it.guest.tries) }
        for (find in TrapTexts.sorted(finds.flatMap { it.second }.distinct())) {
            val who = list(finds.filter { find in it.second }.map { it.first })
            found += CardFinding(
                CardRisk.CRITICAL,
                when (find) {
                    is TrapFind.Bait -> tr("The password from your bait “%s” was tried by: %s. Somebody has read that file: find out who could open it.", AssistantDigest.clean(find.place), who)
                    is TrapFind.Network -> tr("The password of your network “%s” is known to: %s. Change it on the router and everywhere else you use it.", AssistantDigest.clean(find.ssid), who)
                },
            )
        }
        val logins = o.guests.filter { it.guest.level == TrapLevel.LOGIN }
        found += if (logins.isEmpty()) CardFinding(CardRisk.OK, tr("Nobody tried to sign in.")) else CardFinding(CardRisk.CRITICAL, tr("Tried to sign in: %s.", list(logins)))
        found += state(o)
        val scanners = o.guests.filter { TrapScan.of(it.guest.visits) != null }
        if (scanners.isNotEmpty()) found += CardFinding(CardRisk.WARNING, tr("Went through the ports: %s.", list(scanners)))
        val alike = sharingPassword(o.guests)
        if (alike.isNotEmpty()) {
            found += CardFinding(CardRisk.WARNING, tr("Different guests tried the same password: %s. It can be one person with several devices, or the same program.", list(alike)))
        }
        val strangers = o.guests.filter(TrapCards::isStranger)
        if (strangers.isNotEmpty()) {
            found += CardFinding(
                if (strangers.any { it.guest.level >= TrapLevel.SCAN }) CardRisk.WARNING else CardRisk.INFO,
                tr("This phone does not know: %s. If they are neither yours nor your visitors', change the Wi‑Fi password.", list(strangers)),
            )
        }
        found += CardFinding(CardRisk.INFO, tr("Guests: %d, in the last 24 hours: %d.", o.guests.size, o.guests.count { now - it.guest.last < DAY_MS }))
        val returning = o.guests.filter(::cameBack)
        if (returning.isNotEmpty()) found += CardFinding(CardRisk.INFO, tr("Came back on different days: %s.", list(returning)))
        val together = together(o.guests)
        if (together.isNotEmpty()) found += CardFinding(CardRisk.INFO, tr("Came within a minute of each other: %s.", list(together)))
        o.status?.dropped?.takeIf { it > 0 }?.let { found += CardFinding(CardRisk.INFO, tr("Guests the sensor had no room to remember: %d.", it)) }
        return found
    }

    private fun state(o: Overview): CardFinding {
        if (!o.isNear || o.status == null) return CardFinding(CardRisk.INFO, tr("The trap is not in range: this is what it told before."))
        val risk = when (o.status.state) {
            TrapStatus.State.ON_GUARD -> CardRisk.OK
            TrapStatus.State.NO_NETWORK, TrapStatus.State.BAD_PASSWORD -> CardRisk.WARNING
            TrapStatus.State.OFF, TrapStatus.State.JOINING -> CardRisk.INFO
        }
        return CardFinding(risk, tr("Trap · %s", TrapTexts.state(o.status)))
    }

    /** The most guests that tried one password. The person's own passwords have findings of their own. */
    fun sharingPassword(guests: List<Context>): List<Context> {
        val tried = guests.flatMap { it.guest.tries }.map { it.password }.filter { it.isNotEmpty() }.distinct()
        return largest(tried.map { password -> guests.filter { c -> c.secrets.find(password) == null && c.guest.tries.any { it.password == password } } })
    }

    /** The most guests that came within a minute. */
    fun together(guests: List<Context>): List<Context> {
        val starts = guests.flatMap { it.guest.visits }.mapNotNull { it.first }
        return largest(starts.map { start -> guests.filter { c -> c.guest.visits.any { visit -> visit.first?.let { it - start in 0..TOGETHER_MS } == true } } })
    }

    private fun largest(groups: List<List<Context>>): List<Context> = groups.filter { it.size > 1 }.maxByOrNull { it.size }.orEmpty()

    fun cameBack(c: Context): Boolean {
        val times = times(c)
        val first = times.min()
        val last = times.max()
        return last - first >= RETURN_MS && day(first) != day(last)
    }

    private fun day(time: Long): LocalDate = Instant.ofEpochMilli(time).atZone(ZoneId.systemDefault()).toLocalDate()

    private fun times(c: Context): List<Long> = c.guest.visits.flatMap { listOf(it.first ?: it.time, it.time) }

    // Whom to look at

    /** A guest with a password of the person's own, then by how far it went; a stranger before a device the phone knows. */
    fun worstFirst(guests: List<Context>): List<Context> = guests.sortedByDescending { c ->
        val level = maxOf(c.guest.level.raw, if (TrapScan.of(c.guest.visits) == null) 0 else TrapLevel.SCAN.raw)
        (if (c.secrets.finds(c.guest.tries).isEmpty()) 0 else 100) + level * 10 + (if (TrapCards.isStranger(c)) 1 else 0)
    }

    /** What to call each guest, by its id. Two devices of one maker are told apart by their addresses. */
    private fun labels(guests: List<Context>): Map<String, String> {
        val titles = guests.map { AssistantDigest.clean(it.title, 24) }
        return guests.zip(titles).associate { (c, title) ->
            c.guest.id to if (titles.count { it == title } > 1 && title != c.guest.ip) "$title · ${c.guest.ip}" else title
        }
    }

    private fun step(c: Context, labels: Map<String, String>): CardStep {
        val text = JSONObject.quote(CardSubjects.encode(CardSubject.Guest(c.sensor, c.guest.id)))
        return CardStep("{\"tool\": \"${AssistantActions.Name.OPEN_GUEST.raw}\", \"text\": $text}", tr("Open the guest: %s", labels[c.guest.id] ?: c.guest.ip))
    }

    // What the model reads

    private fun lines(o: Overview, worst: List<Context>, labels: Map<String, String>, now: Long): List<String> {
        val guard = if (o.status?.state == TrapStatus.State.ON_GUARD) " and on guard" else ", but not on guard"
        val left = if (worst.size > GUEST_LIMIT) " ($GUEST_LIMIT of ${worst.size})" else ""
        return listOf(
            TrapCards.trapLine(o.trap, o.guests[0].mask),
            if (o.isNear) "It is in range of the phone$guard." else "It is not in range of the phone now: this is what it told before.",
            "Guests: ${o.guests.size}, the user's own phone left out. Time now: ${AssistantDigest.clock(now)}.",
            "The guests, the most alarming first$left:",
        ) + worst.take(GUEST_LIMIT).map { "- " + line(it, labels[it.guest.id] ?: it.guest.ip) }
    }

    private fun line(c: Context, label: String): String {
        val guest = c.guest
        val times = times(c)
        val logins = guest.visits.sumOf { it.logins }
        val names = TrapCards.names(c)
        return listOfNotNull(
            "\"$label\" at ${guest.ip}",
            TrapTexts.maker(guest.mac)?.let { "maker ${AssistantDigest.clean(it)}" },
            if (c.host?.isGateway == true) "the user's router" else if (TrapCards.isStranger(c)) "not known to this phone" else null,
            TrapCards.deed(guest.level),
            TrapScan.of(guest.visits)?.let { scan -> scan.tool?.let { "looks for open ports with $it" } ?: "looks for open ports" },
            "ports ${TrapTexts.ports(guest.ports)}",
            "from ${AssistantDigest.clock(times.min())} to ${AssistantDigest.clock(times.max())}",
            if (logins > 0) "$logins sign-in attempts" else null,
            if (names.isNotEmpty()) "names tried: ${names.joinToString(", ")}" else null,
            TrapCards.passwords(c),
        ).joinToString("; ")
    }
}
