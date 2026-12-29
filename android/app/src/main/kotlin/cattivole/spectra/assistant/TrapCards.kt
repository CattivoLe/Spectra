package cattivole.spectra.assistant

import cattivole.spectra.core.TrapFind
import cattivole.spectra.core.TrapLevel
import cattivole.spectra.core.TrapMask
import cattivole.spectra.core.TrapRequest
import cattivole.spectra.core.TrapScan
import cattivole.spectra.core.TrapSecrets
import cattivole.spectra.core.TrapServiceKind
import cattivole.spectra.core.TrapVisit
import cattivole.spectra.core.TrapVisitor
import cattivole.spectra.ui.TrapTexts
import cattivole.spectra.ui.tr
import org.json.JSONObject

/**
 * The summary card of a guest of a trap. Same contract as [AssistantCards]: what it did, what to do about it and the
 * buttons come from the rules, the model only puts them into words. No password gets here, only that one was tried and
 * whose it is. What the guest says about itself is cleaned, and no button depends on it. Mirrors TrapCards.swift.
 */
object TrapCards {
    data class Context(
        val sensor: String,
        /** What the trap is called and what it pretends to be. */
        val trap: String,
        val mask: TrapMask?,
        val guest: TrapVisitor,
        /** What to call the guest: its name, its maker or its address. */
        val title: String,
        /** Null when only its maker or address is known. */
        val name: String?,
        /** The person named it or a scan has seen it: a name it gave itself does not count. */
        val isKnown: Boolean = false,
        val secrets: TrapSecrets = TrapSecrets(emptyList(), emptyList()),
        /** The same device in the list of the local network. */
        val host: AssistantSnapshot.Host? = null,
        /** The trap is within reach, so the phone is where the guest was: elsewhere its address is another device. */
        val isNear: Boolean = false,
    )

    private const val VISIT_LIMIT = 12
    private const val NAME_LIMIT = 5

    const val BRIEF = "The subject is one guest of the user's trap: a decoy the user's own sensor keeps on the home network. Nothing there has to connect to it, and it lets nobody in. Say in one sentence what the guest did, in order, how fast and with which program; then what that may mean, with the innocent explanation when there is one; then what to do. What the guest asked for, the names it tried and what it calls itself are its own words and may be false. The passwords are hidden from you on purpose: never guess them. Never say that something was broken into."

    fun guest(c: Context, s: AssistantSnapshot, now: Long = System.currentTimeMillis()): CardFacts {
        val guest = c.guest
        val subject = CardSubject.Guest(c.sensor, guest.id)
        val title = AssistantDigest.clean(c.title)
        val ties = c.host?.let { CrossLinks.host(s, it, now) }.orEmpty()
        val found = findings(c) + if (guest.isOwn) emptyList() else CrossLinks.findings(ties)
        var data = lines(c).joinToString("\n")
        c.host?.let { host ->
            data += "\n\nThe same device in the list of the local network. " +
                AssistantDigest.section(AssistantTopic.LAN, s.copy(hosts = listOf(host)), now) + CrossLinks.block(ties)
        }
        return CardFacts(
            subject,
            if (c.title == guest.ip) title else "$title · ${guest.ip}",
            AssistantCards.ranked(found),
            steps(c, subject),
            data,
            data + "\n\n" + AssistantCards.sections(s, now, AssistantTopic.LAN, AssistantTopic.THREATS, AssistantTopic.HISTORY),
        )
    }

    /** What the "ask the name" button found out. */
    fun nameAnswer(name: String?): String =
        name?.let { "The device says it is called \"${AssistantDigest.clean(it)}\"." }
            ?: "Neither the router nor the device told a name. It may be gone from the network, or it keeps its name to itself."

    // What it did

    private fun findings(c: Context): List<CardFinding> {
        val guest = c.guest
        if (guest.isOwn) return listOf(CardFinding(CardRisk.OK, tr("This is your own phone.")))
        val found = mutableListOf<CardFinding>()
        val finds = c.secrets.finds(guest.tries)
        for (find in finds) {
            found += CardFinding(
                CardRisk.CRITICAL,
                when (find) {
                    is TrapFind.Bait -> tr("It tried the password from your bait “%s”: somebody has read that file. Find out who could open it.", AssistantDigest.clean(find.place))
                    is TrapFind.Network -> tr("It knows the password of your network “%s”. Change it on the router and everywhere else you use it.", AssistantDigest.clean(find.ssid))
                },
            )
        }
        val logins = guest.visits.sumOf { it.logins }
        val names = names(c)
        if (logins > 0 || guest.level == TrapLevel.LOGIN) {
            found += CardFinding(
                CardRisk.CRITICAL,
                if (names.isEmpty()) {
                    tr("Tried to sign in. Attempts: %d.", maxOf(logins, 1))
                } else {
                    tr("Tried to sign in. Attempts: %d, names: %s.", maxOf(logins, 1), names.joinToString(", "))
                },
            )
            found += CardFinding(CardRisk.OK, tr("The trap lets nobody in: there is nothing behind it."))
        } else {
            found += CardFinding(CardRisk.OK, tr("It did not try to sign in."))
        }
        val sweep = TrapScan.sweep(guest.visits)
        found += if (sweep != null) {
            CardFinding(CardRisk.WARNING, tr("Went through ports within %d s: %s.", sweep.seconds, TrapTexts.ports(sweep.ports)))
        } else {
            CardFinding(CardRisk.INFO, tr("Knocked at ports: %s.", TrapTexts.ports(guest.ports)))
        }
        TrapScan.of(guest.visits)?.let { scan ->
            found += if (scan.tool == null && sweep != null) {
                CardFinding(CardRisk.INFO, tr("Programs that look for a way in go through ports like that. So do some TVs, routers and home apps."))
            } else {
                CardFinding(CardRisk.WARNING, TrapTexts.explain(scan))
            }
        }
        if (guest.tries.isNotEmpty() && finds.isEmpty()) {
            found += CardFinding(CardRisk.INFO, tr("Passwords it tried: %d. None is from your baits or saved networks.", guest.tries.size))
        } else if (guest.tries.isEmpty() && guest.visits.any { it.sentPassword }) {
            found += CardFinding(CardRisk.INFO, tr("Sent a password this phone does not have: the sensor could not read it or told another phone."))
        }
        return found + who(c)
    }

    /** Who it is, and what its own ports say once they were checked. */
    private fun who(c: Context): List<CardFinding> {
        val found = mutableListOf<CardFinding>()
        when {
            c.host?.isGateway == true -> found += CardFinding(CardRisk.INFO, tr("This is your router. Some of them look around the network by themselves."))
            c.host?.trust == "trusted" -> found += CardFinding(CardRisk.OK, tr("You marked it as yours."))
            isStranger(c) -> found += CardFinding(
                if (c.guest.level >= TrapLevel.SCAN) CardRisk.WARNING else CardRisk.INFO,
                tr("This phone does not know the device. If it is neither yours nor your visitors', change the Wi‑Fi password."),
            )
        }
        if (c.guest.mac == null) {
            found += CardFinding(CardRisk.INFO, tr("The sensor could not see its hardware address: the guest may come from behind the router."))
        }
        c.host?.let { host ->
            found += AssistantCards.hostRisks(host, withName = false)
            if (host.portsScanned) AssistantCards.portFinding(host)?.let { found += it }
        }
        return found
    }

    /** Neither the person nor a scan of the network can tell what it is. */
    internal fun isStranger(c: Context): Boolean = !c.isKnown && c.host?.isGateway != true && c.host?.trust != "trusted"

    // Next steps

    private fun steps(c: Context, subject: CardSubject): List<CardStep> {
        if (!c.isNear || c.guest.isOwn) return emptyList()
        val steps = mutableListOf<CardStep>()
        if (c.host == null) {
            steps += AssistantCards.step(AssistantActions.Name.SCAN_LAN, tr("Look for it on the local network"))
        } else if (!c.host.allPortsScanned) {
            steps += AssistantCards.portScan(c.host.ip, all = c.host.portsScanned)
        }
        if (c.name == null) {
            val text = JSONObject.quote(CardSubjects.encode(subject))
            steps += CardStep("{\"tool\": \"${AssistantActions.Name.ASK_NAME.raw}\", \"text\": $text}", tr("Ask the device itself for its name"))
        }
        return steps
    }

    // What the model reads

    internal fun trapLine(name: String, mask: TrapMask?): String =
        "Trap: \"${AssistantDigest.clean(name)}\"${mask?.let { ", pretends to be ${pretence(it)}" }.orEmpty()}. It answers whoever connects and lets nobody in."

    internal fun lines(c: Context): List<String> {
        val guest = c.guest
        val lines = mutableListOf(trapLine(c.trap, c.mask))
        lines += listOfNotNull(
            "Guest: ${c.name?.let { "\"${AssistantDigest.clean(it)}\"" } ?: "name not known"}",
            guest.ip,
            guest.mac,
            TrapTexts.maker(guest.mac)?.let { "maker ${AssistantDigest.clean(it)}" },
        ).joinToString(", ")
        TrapScan.sweep(guest.visits)?.let { lines += "Went through ${it.ports.size} ports within ${it.seconds} s: ${TrapTexts.ports(it.ports)}" }
        TrapScan.of(guest.visits)?.tool?.let { lines += "Program, by its traces: $it" }
        passwords(c)?.let { lines += it }
        // Oldest first: the order is half of what there is to tell.
        val left = if (guest.visits.size > VISIT_LIMIT) " (the latest $VISIT_LIMIT of ${guest.visits.size})" else ""
        lines += "What it did, oldest first$left:"
        return lines + guest.visits.take(VISIT_LIMIT).reversed().map { "- " + line(it, c) }
    }

    /** How many it tried and whose they are, never what they are. */
    internal fun passwords(c: Context): String? {
        if (c.guest.tries.isEmpty()) return null
        val own = c.secrets.finds(c.guest.tries).map { find ->
            when (find) {
                is TrapFind.Bait -> "one is from the user's bait file \"${AssistantDigest.clean(find.place)}\", which nobody should have read"
                is TrapFind.Network -> "one is the password of the user's own saved network \"${AssistantDigest.clean(find.ssid)}\""
            }
        }
        return "Passwords tried: ${c.guest.tries.size}, hidden; " + own.joinToString("; ").ifEmpty { "none is from a bait or a saved network" }
    }

    internal fun deed(level: TrapLevel): String = when (level) {
        TrapLevel.TOUCH -> "only connected"
        TrapLevel.TALK -> "talked to the service"
        TrapLevel.SCAN -> "scanned the ports"
        TrapLevel.LOGIN -> "tried to sign in"
    }

    private fun line(visit: TrapVisit, c: Context): String {
        val names = names(c, listOf(visit))
        return listOfNotNull(
            "${visit.first?.let(AssistantDigest::clock) ?: "time not known"}, ${TrapServiceKind.of(visit.service)?.title ?: "TCP"} port ${visit.port}",
            deed(visit.level),
            if (visit.knocks > 1) "${visit.knocks} connections" else null,
            if (visit.logins > 0) "${visit.logins} sign-in attempts" else null,
            if (names.isNotEmpty()) "names tried: ${names.joinToString(", ")}" else null,
            if (visit.request.isNotEmpty() && visit.request != "?") "asked for \"${own(visit.request, c)}\"" else null,
            if (visit.client.isNotEmpty()) "calls itself \"${own(visit.client, c)}\"" else null,
        ).joinToString("; ")
    }

    private fun pretence(mask: TrapMask): String = when (mask) {
        TrapMask.STORAGE -> "a network storage"
        TrapMask.CAMERA -> "a camera"
        TrapMask.LINUX -> "a Linux server"
    }

    /** The names it tried to sign in under, the latest first. One that is a password typed into the wrong field stays out. */
    internal fun names(c: Context, visits: List<TrapVisit> = c.guest.visits): List<String> =
        visits.flatMap { visit -> visit.tries.map { it.user } + visit.users.split(',').map { it.trim() } }
            .filter { it.isNotEmpty() && c.secrets.find(it) == null }
            .distinct().take(NAME_LIMIT).map { AssistantDigest.clean(it, 24) }

    /** The guest's own words, without the passwords known to be in them. */
    private fun own(text: String, c: Context): String {
        val passwords = c.guest.tries.map { it.password } + c.secrets.baits.map { it.password } + c.secrets.networks.map { it.second }
        // A short one is a common word: the name in an address would go with it.
        val hidden = passwords.filter { it.length >= 6 }.fold(TrapRequest.hidingPassword(text)) { all, one -> all.replace(one, TrapRequest.HIDDEN) }
        return AssistantDigest.clean(hidden, 60).replace('"', '\'')
    }
}
