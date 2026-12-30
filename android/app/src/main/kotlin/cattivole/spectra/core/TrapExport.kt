package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * The guests of one trap as a history file, for Plexis Graph. It has no password a guest tried, no bait and nothing that
 * tells which board the sensor is: here its id is its hardware address. Mirrors TrapExport.swift key for key.
 */
object TrapExport {
    /** Changes only when a key gets another meaning. */
    const val VERSION = 1

    data class Guest(
        val visitor: TrapVisitor,
        /** The person's label or what the device is called; never its maker or address. */
        val name: String?,
    )

    data class Trap(
        /** Stays the same for the sensor. */
        val id: String,
        val status: TrapStatus?,
        /** The last one known: a trap that is joining its network has none in the status. */
        val ip: String?,
    )

    data class File(val name: String, val text: String)

    /** Null when only this phone has been at the trap. [from] and [source] are those of the history's own files. */
    fun file(trap: Trap, guests: List<Guest>, secrets: TrapSecrets, from: String, source: String, now: Long = System.currentTimeMillis()): File? {
        val others = guests.filterNot { it.visitor.isOwn }
        if (others.isEmpty()) return null
        val words = Words(others, secrets)
        // A null value leaves its key out.
        val section = JSONObject()
            .put("version", VERSION)
            .put("mask", trap.status?.mask?.let(::key))
            .put("name", trap.status?.name?.ifEmpty { null })
            .put("ip", trap.ip)
            .put("guests", JSONArray(others.map { guest(it, words) }))
        val entry = JSONObject()
            .put("id", trap.id)
            .put("kind", "trap")
            .put("savedAt", now)
            .put("source", source)
            .put("placeKey", trap.status?.ssid?.ifEmpty { null }?.let { "lan:ssid:$it" })
            .put("trap", section)
        val root = JSONObject().put("from", from).put("entries", JSONArray().put(entry))
        return File("spectra-trap-${SimpleDateFormat("yyyyMMdd-HHmm", Locale.US).format(Date(now))}.json", root.toString())
    }

    private fun guest(guest: Guest, words: Words): JSONObject {
        val visitor = guest.visitor
        val finds = words.secrets.finds(visitor.tries)
        val matches = listOfNotNull("network".takeIf { finds.any { it is TrapFind.Network } }, "bait".takeIf { finds.any { it is TrapFind.Bait } })
        return JSONObject()
            .put("ip", visitor.ip)
            .put("mac", visitor.mac)
            .put("name", guest.name?.ifEmpty { null })
            .put("scan", TrapScan.of(visitor.visits)?.let { JSONObject().put("tool", it.tool) })
            .put("matches", matches.ifEmpty { null }?.let { JSONArray(it) })
            .put("visits", JSONArray(visitor.visits.map { visit(it, words) }))
    }

    private fun visit(visit: TrapVisit, words: Words): JSONObject = JSONObject()
        .put("ip", visit.ip)
        .put("port", visit.port)
        .put("service", TrapServiceKind.of(visit.service)?.name?.lowercase(Locale.ROOT))
        .put("level", key(visit.level))
        .put("firstSeen", visit.first)
        .put("lastSeen", visit.last)
        .put("heardAt", visit.heard)
        .put("knocks", visit.knocks)
        .put("logins", visit.logins)
        .put("users", words.users(visit).ifEmpty { null }?.let { JSONArray(it) })
        .put("sentPassword", visit.sentPassword)
        .put("request", words.clean(visit.request).ifEmpty { null })
        .put("client", words.clean(visit.client).ifEmpty { null })

    private fun key(mask: TrapMask): String = when (mask) {
        TrapMask.STORAGE -> "storage"
        TrapMask.CAMERA -> "camera"
        TrapMask.LINUX -> "linux"
    }

    private fun key(level: TrapLevel): String = when (level) {
        TrapLevel.TOUCH -> "touch"
        TrapLevel.TALK -> "talk"
        TrapLevel.SCAN -> "scan"
        TrapLevel.LOGIN -> "login"
    }

    /** The guests' own words, without the passwords known to be in them. */
    private class Words(guests: List<Guest>, val secrets: TrapSecrets) {
        // A short one is a common word. The longest first: one may be a part of another.
        private val passwords = (guests.flatMap { it.visitor.tries }.map { it.password } + secrets.baits.map { it.password } + secrets.networks.map { it.second })
            .filter { it.length >= 6 }.distinct().sortedByDescending { it.length }

        /**
         * The names tried in one visit, each once. The sensor's line has no room for all of them, so the attempts come
         * first. A name that is a bait or the password of a saved network was typed into the wrong field: it stays out.
         */
        fun users(visit: TrapVisit): List<String> = (visit.tries.map { it.user } + visit.users.split(",").map { it.trim() })
            .filter { it.isNotEmpty() && secrets.find(it) == null }.distinct()

        fun clean(text: String): String =
            TrapRequest.withoutSignIn(passwords.fold(TrapRequest.hidingPassword(text)) { all, one -> all.replace(one, TrapRequest.HIDDEN) })
    }
}
