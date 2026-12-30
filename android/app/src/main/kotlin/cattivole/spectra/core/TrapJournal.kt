package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executor

/** A guest of a trap as the phone keeps it. */
data class TrapVisit(
    /** Which sensor told, by its id on the list of sensors. */
    val sensor: String,
    val seq: Long,
    val revision: Int,
    val first: Long?,
    val last: Long?,
    /** When the phone heard of it: stands in for a time the sensor did not know. */
    val heard: Long,
    val ip: String,
    val mac: String?,
    val port: Int,
    val service: Int,
    val level: TrapLevel,
    val sentPassword: Boolean,
    val knocks: Int,
    val logins: Int,
    val users: String,
    val request: String,
    val client: String,
    val tries: List<TrapTry> = emptyList(),
    /** It came from this very phone. */
    val isOwn: Boolean = false,
) {
    constructor(guest: TrapGuest, sensor: String, now: Long, isOwn: Boolean) : this(
        sensor = sensor,
        seq = guest.seq,
        revision = guest.revision,
        first = guest.firstAge?.let { now - it * 1000 },
        last = guest.lastAge?.let { now - it * 1000 },
        heard = now,
        ip = guest.ip,
        mac = guest.mac,
        port = guest.port,
        service = guest.service,
        level = guest.level,
        sentPassword = guest.sentPassword,
        knocks = guest.knocks,
        logins = guest.logins,
        users = guest.users,
        request = guest.request,
        client = guest.client,
        tries = guest.tries,
        isOwn = isOwn,
    )

    val id: String get() = "$sensor-$seq"

    /** Whose visit it is: the hardware address when the sensor saw one, else the IP address. */
    val visitor: String get() = mac ?: ip
    val time: Long get() = last ?: heard
}

/** Everything one device did at one trap: the latest first, never empty. */
data class TrapVisitor(val visits: List<TrapVisit>) {
    val id: String get() = visits[0].visitor
    val ip: String get() = visits[0].ip
    val mac: String? get() = visits[0].mac
    val last: Long get() = visits[0].time
    val level: TrapLevel get() = visits.maxOf { it.level }
    val isOwn: Boolean get() = visits.any { it.isOwn }
    val ports: List<Int> get() = visits.map { it.port }.distinct().sorted()

    /** The latest visit's first, each once. */
    val tries: List<TrapTry> get() = visits.flatMap { it.tries }.distinct()

    companion object {
        fun all(visits: List<TrapVisit>): List<TrapVisitor> = visits.groupBy { it.visitor }.values
            .map { some -> TrapVisitor(some.sortedWith(compareByDescending<TrapVisit> { it.time }.thenByDescending { it.seq })) }
            .sortedWith(compareByDescending<TrapVisitor> { it.last }.thenByDescending { it.id })
    }
}

/**
 * The guests of all traps, kept on this phone. Used from the main thread; the file is written on [disk]. Mirrors the
 * iOS TrapJournal.swift.
 */
class TrapJournal(
    private val files: TextStore = MemoryTextStore(),
    private val disk: Executor = Executor(Runnable::run),
    private val clock: () -> Long = System::currentTimeMillis,
) {
    /** What is on disk. */
    data class Document(
        val visits: List<TrapVisit> = emptyList(),
        /** Visitors the person does not want to hear about. */
        val muted: Set<String> = emptySet(),
        /** Visits that were cleared, by sensor: number and revision. Only a guest that has done something since comes back. */
        val forgotten: Map<String, List<Forgotten>> = emptyMap(),
        /** How each trap was last known to be set, for the time it is out of range. */
        val statuses: Map<String, TrapStatus> = emptyMap(),
        val baits: List<TrapBait> = emptyList(),
        /** What visitors turned out to be called, by visitor. */
        val names: Map<String, String> = emptyMap(),
        /** What an export says about each trap, by sensor. */
        val exports: Map<String, Export> = emptyMap(),
    )

    data class Forgotten(val seq: Long, val revision: Int)

    data class Export(
        /** Made at the first export, so that a later one is known to be of the same trap. */
        val id: String? = null,
        /** The last known address of the trap: its status loses it while the sensor joins the network. */
        val ip: String? = null,
    )

    var document: Document = load()
        private set

    private fun load(): Document {
        val text = runCatching { files.read(FILE) }.getOrNull() ?: return Document()
        return TrapCodec.decode(text) ?: Document().also {
            // Not ours to overwrite: a newer version may have written it.
            runCatching { files.write("spectra-trap.${clock()}.bak", text) }
        }
    }

    // Guests

    /** Takes a guest in. Returns the visit when it did something not known before, null when it was only offered again. */
    fun receive(guest: TrapGuest, sensor: String, isOwn: Boolean = false, now: Long = clock()): TrapVisit? {
        if (Forgotten(guest.seq, guest.revision) in document.forgotten[sensor].orEmpty()) return null
        val visit = TrapVisit(guest, sensor, now, isOwn)
        // Numbers start anew on a sensor that was erased: another address or port is another guest.
        val index = document.visits.indexOfFirst { it.id == visit.id && it.ip == visit.ip && it.port == visit.port }
        if (index >= 0) {
            val old = document.visits[index]
            // The sensor tells each attempt only once.
            val tries = (old.tries + visit.tries).distinct().take(TRIES_LIMIT)
            if (old.revision == visit.revision) {
                // Offered again over a wider link, a message may hold more of them.
                change { it.copy(visits = it.visits.toMutableList().apply { set(index, old.copy(tries = tries)) }) }
                return null
            }
            val next = visit.copy(
                tries = tries,
                heard = old.heard,
                first = old.first ?: visit.first,
                last = visit.last ?: old.last,
                isOwn = old.isOwn || visit.isOwn,
            )
            change { it.copy(visits = it.visits.toMutableList().apply { set(index, next) }) }
            return next.takeIf { it.level > old.level || it.knocks > old.knocks || it.logins > old.logins }
        }
        var visits = listOf(visit) + document.visits.filterNot { it.id == visit.id }
        if (visits.size > LIMIT) visits = visits.sortedByDescending { it.time }.take(LIMIT)
        change { it.copy(visits = visits) }
        return visit
    }

    /** The attempts in a message that are not kept yet. */
    fun fresh(guest: TrapGuest, sensor: String): List<TrapTry> {
        if (Forgotten(guest.seq, guest.revision) in document.forgotten[sensor].orEmpty()) return emptyList()
        val old = document.visits.firstOrNull { it.sensor == sensor && it.seq == guest.seq && it.ip == guest.ip && it.port == guest.port }
        return guest.tries - old?.tries.orEmpty().toSet()
    }

    fun visits(visitor: String, sensor: String): List<TrapVisit> = document.visits.filter { it.sensor == sensor && it.visitor == visitor }

    fun visitors(sensor: String): List<TrapVisitor> = TrapVisitor.all(document.visits.filter { it.sensor == sensor })

    fun clear(sensor: String) = change { before ->
        val (gone, kept) = before.visits.partition { it.sensor == sensor }
        val marks = gone.sortedByDescending { it.time }.map { Forgotten(it.seq, it.revision) }
        before.copy(
            visits = kept,
            names = before.names.of(kept),
            forgotten = before.forgotten + (sensor to (marks + before.forgotten[sensor].orEmpty()).take(FORGOTTEN_LIMIT)),
        )
    }

    /** The sensor left the list: nothing about it stays. */
    fun remove(sensor: String) = change { before ->
        val kept = before.visits.filterNot { it.sensor == sensor }
        before.copy(
            visits = kept,
            names = before.names.of(kept),
            forgotten = before.forgotten - sensor,
            statuses = before.statuses - sensor,
            exports = before.exports - sensor,
        )
    }

    // Names

    fun name(visitor: String): String? = document.names[visitor]

    /** Only for a guest that is still here. */
    fun setName(visitor: String, name: String) = change { it.copy(names = (it.names + (visitor to name)).of(it.visits)) }

    /** The names go with their guests. */
    private fun Map<String, String>.of(visits: List<TrapVisit>): Map<String, String> {
        val here = visits.mapTo(HashSet()) { it.visitor }
        return filterKeys { it in here }
    }

    // Alerts

    fun isMuted(visitor: String): Boolean = visitor in document.muted

    fun mute(visitor: String, isMuted: Boolean) =
        change { it.copy(muted = if (isMuted) it.muted + visitor else it.muted - visitor) }

    // Baits

    /** The latest first. They belong to no trap: the password is recognized at any. */
    val baits: List<TrapBait> get() = document.baits

    fun addBait(place: String, now: Long = clock()): TrapBait =
        TrapBait.make(place, now).also { bait -> change { it.copy(baits = listOf(bait) + it.baits) } }

    fun removeBait(id: String) = change { it.copy(baits = it.baits.filterNot { bait -> bait.id == id }) }

    fun takeBait(id: String, now: Long = clock()) =
        change { it.copy(baits = it.baits.map { bait -> if (bait.id == id && bait.taken == null) bait.copy(taken = now) else bait }) }

    // Settings

    fun status(sensor: String): TrapStatus? = document.statuses[sensor]

    fun setStatus(sensor: String, status: TrapStatus) = change { before ->
        val ip = status.ip ?: before.statuses[sensor]?.ip
        before.copy(
            statuses = before.statuses + (sensor to status),
            exports = if (ip == null) before.exports else before.exports + (sensor to (before.exports[sensor] ?: Export()).copy(ip = ip)),
        )
    }

    // Export

    /** The trap as an export names it. */
    fun exported(sensor: String): TrapExport.Trap {
        val id = document.exports[sensor]?.id ?: UUID.randomUUID().toString()
        change { it.copy(exports = it.exports + (sensor to (it.exports[sensor] ?: Export()).copy(id = id))) }
        val status = status(sensor)
        return TrapExport.Trap(id, status, status?.ip ?: document.exports[sensor]?.ip)
    }

    // File

    private fun change(edit: (Document) -> Document) {
        val next = edit(document)
        if (next == document) return
        document = next
        // One after another, so an older state never lands on top of a newer one.
        disk.execute { runCatching { files.write(FILE, TrapCodec.encode(next)) } }
    }

    companion object {
        const val FILE = "spectra-trap.json"
        const val LIMIT = 500

        /** The sensor remembers 48 guests and offers them again to every phone that connects. */
        const val FORGOTTEN_LIMIT = 64

        /** Passwords of one visit: a guest that goes through a dictionary must not fill the phone. */
        const val TRIES_LIMIT = 100
    }
}

/** The journal's file. A text that is not one, or of a newer version, reads as null. */
internal object TrapCodec {
    private const val VERSION = 1

    fun encode(document: TrapJournal.Document): String = JSONObject()
        .put("version", VERSION)
        .put("visits", JSONArray(document.visits.map(::visit)))
        .put("muted", JSONArray(document.muted.sorted()))
        .put("forgotten", JSONObject().apply {
            document.forgotten.forEach { (sensor, marks) -> put(sensor, JSONArray(marks.map { JSONArray(listOf(it.seq, it.revision)) })) }
        })
        .put("statuses", JSONObject().apply { document.statuses.forEach { (sensor, status) -> put(sensor, status(status)) } })
        .put("baits", JSONArray(document.baits.map(::bait)))
        .put("names", JSONObject(document.names))
        .put("exports", JSONObject().apply {
            document.exports.forEach { (sensor, export) -> put(sensor, JSONObject().put("id", export.id).put("ip", export.ip)) }
        })
        .toString()

    fun decode(text: String): TrapJournal.Document? = runCatching {
        val root = JSONObject(text)
        if (root.getInt("version") > VERSION) return null
        TrapJournal.Document(
            visits = root.getJSONArray("visits").objects().map(::visit),
            muted = root.getJSONArray("muted").let { array -> (0 until array.length()).mapTo(LinkedHashSet()) { array.getString(it) } },
            forgotten = root.getJSONObject("forgotten").let { all ->
                all.keys().asSequence().associateWith { sensor ->
                    val marks = all.getJSONArray(sensor)
                    (0 until marks.length()).map { marks.getJSONArray(it) }.map { TrapJournal.Forgotten(it.getLong(0), it.getInt(1)) }
                }
            },
            statuses = root.getJSONObject("statuses").let { all ->
                all.keys().asSequence().associateWith { status(all.getJSONObject(it)) }
            },
            baits = root.optJSONArray("baits")?.objects().orEmpty().map(::bait),
            names = root.optJSONObject("names")?.let { all -> all.keys().asSequence().associateWith(all::getString) }.orEmpty(),
            exports = root.optJSONObject("exports")?.let { all ->
                all.keys().asSequence().associateWith { sensor ->
                    val row = all.getJSONObject(sensor)
                    TrapJournal.Export(if (row.has("id")) row.getString("id") else null, if (row.has("ip")) row.getString("ip") else null)
                }
            }.orEmpty(),
        )
    }.getOrNull()

    // A null value leaves its key out.
    private fun visit(visit: TrapVisit): JSONObject = JSONObject()
        .put("sensor", visit.sensor)
        .put("seq", visit.seq)
        .put("revision", visit.revision)
        .put("first", visit.first)
        .put("last", visit.last)
        .put("heard", visit.heard)
        .put("ip", visit.ip)
        .put("mac", visit.mac)
        .put("port", visit.port)
        .put("service", visit.service)
        .put("level", visit.level.raw)
        .put("sentPassword", visit.sentPassword)
        .put("knocks", visit.knocks)
        .put("logins", visit.logins)
        .put("users", visit.users)
        .put("request", visit.request)
        .put("client", visit.client)
        .put("tries", JSONArray(visit.tries.map { JSONArray(listOf(it.user, it.password)) }))
        .put("isOwn", visit.isOwn)

    private fun visit(row: JSONObject) = TrapVisit(
        sensor = row.getString("sensor"),
        seq = row.getLong("seq"),
        revision = row.getInt("revision"),
        first = if (row.has("first")) row.getLong("first") else null,
        last = if (row.has("last")) row.getLong("last") else null,
        heard = row.getLong("heard"),
        ip = row.getString("ip"),
        mac = if (row.has("mac")) row.getString("mac") else null,
        port = row.getInt("port"),
        service = row.getInt("service"),
        level = TrapLevel.of(row.getInt("level")),
        sentPassword = row.getBoolean("sentPassword"),
        knocks = row.getInt("knocks"),
        logins = row.getInt("logins"),
        users = row.getString("users"),
        request = row.getString("request"),
        client = row.getString("client"),
        tries = row.optJSONArray("tries")?.let { all ->
            (0 until all.length()).map(all::getJSONArray).map { TrapTry(it.getString(0), it.getString(1)) }
        }.orEmpty(),
        isOwn = row.getBoolean("isOwn"),
    )

    private fun bait(bait: TrapBait): JSONObject = JSONObject()
        .put("id", bait.id)
        .put("place", bait.place)
        .put("user", bait.user)
        .put("password", bait.password)
        .put("created", bait.created)
        .put("taken", bait.taken)

    private fun bait(row: JSONObject) = TrapBait(
        id = row.getString("id"),
        place = row.getString("place"),
        user = row.getString("user"),
        password = row.getString("password"),
        created = row.getLong("created"),
        taken = if (row.has("taken")) row.getLong("taken") else null,
    )

    private fun status(status: TrapStatus): JSONObject = JSONObject()
        .put("isTrap", status.isTrap)
        .put("mask", status.mask.raw)
        .put("state", status.state.raw)
        .put("ip", status.ip)
        .put("ports", JSONArray(status.ports))
        .put("dropped", status.dropped)
        .put("name", status.name)
        .put("ssid", status.ssid)

    private fun status(row: JSONObject) = TrapStatus(
        isTrap = row.getBoolean("isTrap"),
        mask = checkNotNull(TrapMask.of(row.getInt("mask"))),
        state = checkNotNull(TrapStatus.State.of(row.getInt("state"))),
        ip = if (row.has("ip")) row.getString("ip") else null,
        ports = row.getJSONArray("ports").let { array -> (0 until array.length()).map(array::getInt) },
        dropped = row.getInt("dropped"),
        name = row.getString("name"),
        ssid = row.getString("ssid"),
    )

    private fun JSONArray.objects(): List<JSONObject> = (0 until length()).map(::getJSONObject)
}
