package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executor

/** The file of the hotel checks, the same on both platforms. Times are Unix milliseconds; what is absent is left out. */
object StayCodec {
    const val FORMAT = "spectra-stays"
    const val VERSION = 1

    /** Null when the text is not such a file, is one of a newer version, or a check in it lacks something. */
    fun decode(text: String): StayDocument? {
        val root = runCatching { JSONObject(text) }.getOrNull() ?: return null
        if (root.optString("format") != FORMAT || root.optInt("version", Int.MAX_VALUE) !in 1..VERSION) return null
        return runCatching {
            val stays = root.getJSONArray("stays")
            StayDocument((0 until stays.length()).map { record(stays.getJSONObject(it)) })
        }.getOrNull()
    }

    fun encode(document: StayDocument): String = JSONObject()
        .put("format", FORMAT)
        .put("version", VERSION)
        .put("stays", JSONArray(document.stays.map(::json)))
        .toString()

    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else getString(key)

    private fun JSONObject.int(key: String): Int? = if (isNull(key)) null else getInt(key)

    private fun <T> JSONObject.each(key: String, read: (JSONObject) -> T): Map<String, T> {
        val all = getJSONObject(key)
        return all.keys().asSequence().associateWith { read(all.getJSONObject(it)) }
    }

    private fun record(json: JSONObject) = StayRecord(
        id = json.getString("id"),
        startedAt = json.getLong("startedAt"),
        finishedAt = json.getLong("finishedAt"),
        rules = json.getInt("rules"),
        network = json.optJSONObject("network")?.let { StayNetwork(it.text("ssid"), it.text("subnet")) },
        blocks = json.each("blocks") { CheckupBlockState(it.getString("state"), it.text("reason")) },
        swept = json.int("swept"),
        total = json.int("total"),
        seen = json.int("seen"),
        findings = json.getJSONArray("findings").let { all -> (0 until all.length()).map { finding(all.getJSONObject(it)) } },
        room = json.each("room") { CheckupMark(it.getString("state"), it.getLong("at")) },
    )

    private fun json(record: StayRecord): JSONObject = JSONObject()
        .put("id", record.id)
        .put("startedAt", record.startedAt)
        .put("finishedAt", record.finishedAt)
        .put("rules", record.rules)
        .putOpt("network", record.network?.let { JSONObject().putOpt("ssid", it.ssid).putOpt("subnet", it.subnet) })
        .put("blocks", JSONObject().also { all ->
            for ((code, block) in record.blocks) all.put(code, JSONObject().put("state", block.state).putOpt("reason", block.reason))
        })
        .putOpt("swept", record.swept)
        .putOpt("total", record.total)
        .putOpt("seen", record.seen)
        .put("findings", JSONArray(record.findings.map(::json)))
        .put("room", JSONObject().also { all ->
            for ((code, mark) in record.room) all.put(code, JSONObject().put("state", mark.state).put("at", mark.at))
        })

    private fun finding(json: JSONObject) = StayFinding(
        id = json.getString("id"),
        signs = json.getJSONArray("signs").let { all -> (0 until all.length()).map(all::getString) },
        weight = json.getString("weight"),
        name = json.text("name"),
        ip = json.text("ip"),
        kind = json.text("kind"),
        maker = json.text("maker"),
        rssi = json.int("rssi"),
        rate = if (json.isNull("rate")) null else json.getLong("rate"),
        value = json.text("value"),
        count = json.int("count"),
        explained = json.optBoolean("explained", false),
    )

    private fun json(finding: StayFinding): JSONObject = JSONObject()
        .put("id", finding.id)
        .put("signs", JSONArray(finding.signs))
        .put("weight", finding.weight)
        .putOpt("name", finding.name)
        .putOpt("ip", finding.ip)
        .putOpt("kind", finding.kind)
        .putOpt("maker", finding.maker)
        .putOpt("rssi", finding.rssi)
        .putOpt("rate", finding.rate)
        .putOpt("value", finding.value)
        .putOpt("count", finding.count)
        .putOpt("explained", true.takeIf { finding.explained })
}

/**
 * The last hotel check and the marks made in the room. Kept apart from the checkups: an older version of the app would
 * take one for a checkup without a network. Used from the main thread; the file is read and written on [disk]. Mirrors the
 * iOS `StayStore`.
 */
class StayStore(
    private val files: TextStore = MemoryTextStore(),
    private val clock: () -> Long = System::currentTimeMillis,
    private val disk: Executor = Executor(Runnable::run),
    private val main: Executor = Executor(Runnable::run),
    /** Erases the copies of the file that were set aside, by their names' start and end. */
    private val eraseCopies: (String, String) -> Unit = { _, _ -> },
    /** Whether there are such copies. */
    private val findCopies: (String, String) -> Boolean = { _, _ -> false },
) {
    var document = StayDocument()
        private set

    /** The file has been read. */
    var loaded = false
        private set

    /** The last check when it was not worth saving: shown until the app closes. */
    private var passing: StayRecord? = null

    /** The marks of the check that runs; null between the checks. */
    private var running: Map<String, CheckupMark>? = null

    /** The file is there but could not be read, so nothing is written over it. */
    private var unread = false

    /** Something was changed before the file could be read: what was in it then gives way. */
    private var changed = false
    private var hasCopies = false
    private var reading = false
    private val listeners = mutableListOf<() -> Unit>()

    init {
        read()
    }

    fun observe(listener: () -> Unit) {
        listeners.add(listener)
    }

    private fun notifyListeners() = listeners.forEach { it() }

    /** The app is on the screen again: a file that could not be read may be readable now. */
    fun readAgain() {
        if (loaded && unread) read()
    }

    private fun read() {
        if (reading) return
        reading = true
        disk.execute {
            val found = load()
            val copies = copiesAreLeft()
            main.execute {
                reading = false
                loaded = true
                hasCopies = copies
                unread = found == null
                if (found != null) {
                    if (changed) write() else document = found
                    changed = false
                }
                notifyListeners()
            }
        }
    }

    private fun copiesAreLeft(): Boolean = runCatching { findCopies(COPY_START, COPY_END) }.getOrDefault(false)

    /** Null when the file is there but cannot be dealt with now. */
    private fun load(): StayDocument? = runCatching {
        val text = files.read(FILE) ?: return@runCatching StayDocument()
        StayCodec.decode(text) ?: setAside(text)
    }.getOrNull()

    /** Not ours to overwrite: a newer version's file, or one that broke. */
    private fun setAside(text: String): StayDocument {
        val copy = "$COPY_START${clock()}$COPY_END"
        files.write(copy, text)
        check(files.read(copy) == text)
        try {
            return StayDocument().also { files.write(FILE, StayCodec.encode(it)) }
        } catch (e: Exception) {
            // Still in its place, so the next try makes a copy of its own.
            if (files.read(FILE) == text) eraseCopies(copy, "")
            throw e
        }
    }

    private fun save(new: StayDocument) {
        if (new != document) {
            document = new
            if (loaded && !unread) write() else changed = true
        }
        notifyListeners()
    }

    private fun write() {
        val now = document
        disk.execute { runCatching { files.write(FILE, StayCodec.encode(now)) } }
    }

    /** The check to show: the last one, saved or not. */
    val latest: StayRecord? get() = passing ?: document.stays.firstOrNull()

    /** [latest] is in the file. One that came to nothing is only shown, so there is nothing of it to delete. */
    val isLatestSaved: Boolean get() = passing == null && document.stays.isNotEmpty()

    /** The marks to show: those of the check that runs, or of the last one. */
    val room: Map<String, CheckupMark> get() = running ?: latest?.room.orEmpty()

    /** A check begins. In a [newPlace] nothing in the room has been looked at yet. */
    fun begin(newPlace: Boolean) {
        running = if (newPlace) emptyMap() else room
        notifyListeners()
    }

    /** Keeps a finished check with the marks made while it ran. */
    fun add(finished: StayRecord) {
        val record = finished.copy(room = room)
        running = null
        passing = record.takeUnless { it.isWorthSaving }
        save(if (record.isWorthSaving) StayDocument(listOf(record) + document.stays.take(LIMIT - 1)) else document)
    }

    /** Changes the last check, saved or not. */
    private fun change(edit: (StayRecord) -> StayRecord) {
        val shown = passing
        if (shown != null) {
            passing = edit(shown)
            notifyListeners()
        } else {
            save(StayDocument(document.stays.mapIndexed { index, stay -> if (index == 0) edit(stay) else stay }))
        }
    }

    /** Sets or, with null, removes a mark of the room. */
    fun mark(item: StayRoom, state: String?) {
        val marks = if (state == null) room - item.code else room + (item.code to CheckupMark(state, clock()))
        if (running != null) {
            running = marks
            notifyListeners()
        } else {
            change { it.copy(room = marks) }
        }
    }

    /** The user has sorted a finding out, or has not after all. */
    fun explain(finding: String, explained: Boolean) = change { record ->
        record.copy(findings = record.findings.map { if (it.id == finding) it.copy(explained = explained) else it })
    }

    /** Erases the last check. An older one does not come up in its place: only one is ever kept. */
    fun delete() {
        passing = null
        save(StayDocument())
    }

    /** Whether [deleteAll] has something to erase. A file that cannot be read, or a copy of one, may hold anything. */
    val hasSomethingToDelete: Boolean get() = latest != null || unread || hasCopies

    /** Erases the check, a file that cannot be read and the copies set aside. */
    fun deleteAll() {
        passing = null
        document = StayDocument()
        changed = true
        disk.execute {
            runCatching { eraseCopies(COPY_START, COPY_END) }
            // Even one that cannot be read: there is nothing in it to spare.
            val erased = runCatching { files.write(FILE, StayCodec.encode(StayDocument())) }.isSuccess
            val copies = copiesAreLeft()
            main.execute {
                if (erased) {
                    unread = false
                    // Something may have been added while this was on its way.
                    if (loaded && document != StayDocument()) write()
                    if (loaded) changed = false
                }
                hasCopies = copies
                notifyListeners()
            }
        }
        notifyListeners()
    }

    companion object {
        const val FILE = "spectra-stays.json"
        private const val COPY_START = "spectra-stays."
        private const val COPY_END = ".bak"

        /** No more checks than this are kept. */
        const val LIMIT = 1
    }
}
