package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executor

/** The file of the checkups, the same on both platforms. Times are Unix milliseconds; what is absent is left out. */
object CheckupCodec {
    const val FORMAT = "spectra-checkups"
    const val VERSION = 1

    /**
     * Null when the text is not such a file, is one of a newer version, or has something else in place of a whole list:
     * reading that as an empty one would lose it with the next write. A broken entry is skipped alone.
     */
    fun decode(text: String): CheckupDocument? {
        val root = runCatching { JSONObject(text) }.getOrNull() ?: return null
        if (root.optString("format") != FORMAT || root.optInt("version", Int.MAX_VALUE) !in 1..VERSION) return null
        if (listOf("checkups", "networks", "hidden").any { root.has(it) && root.optJSONArray(it) == null }) return null
        val marks = root.optJSONObject("checklist")
        if (marks == null && root.has("checklist")) return null
        return CheckupDocument(
            checkups = root.optJSONArray("checkups").readable(::record),
            networks = root.optJSONArray("networks").readable(::knownNetwork),
            hidden = root.optJSONArray("hidden").readable(::hidden),
            checklist = marks?.keys()?.asSequence()?.mapNotNull { code ->
                runCatching { marks.getJSONObject(code).let { code to CheckupMark(it.getString("state"), it.getLong("at")) } }.getOrNull()
            }?.toMap().orEmpty(),
        )
    }

    fun encode(document: CheckupDocument): String = JSONObject()
        .put("format", FORMAT)
        .put("version", VERSION)
        .put("checkups", document.checkups.array(::json))
        .put("networks", document.networks.array(::json))
        .put("hidden", document.hidden.array(::json))
        .put("checklist", JSONObject().also { all ->
            for ((code, mark) in document.checklist) all.put(code, JSONObject().put("state", mark.state).put("at", mark.at))
        })
        .toString()

    private fun <T> JSONArray?.readable(read: (JSONObject) -> T): List<T> =
        if (this == null) emptyList() else (0 until length()).mapNotNull { runCatching { read(getJSONObject(it)) }.getOrNull() }

    /** One bad item spoils the whole entry: half a checkup would tell a different story. */
    private fun <T> JSONObject.items(key: String, read: (JSONObject) -> T): List<T> =
        getJSONArray(key).let { array -> (0 until array.length()).map { read(array.getJSONObject(it)) } }

    private fun JSONArray.strings(): List<String> = (0 until length()).map(::getString)

    private fun JSONObject.strings(key: String): List<String> = getJSONArray(key).strings()

    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else getString(key)

    private fun <T> List<T>.array(write: (T) -> JSONObject): JSONArray = JSONArray().also { array -> forEach { array.put(write(it)) } }

    private fun record(json: JSONObject): CheckupRecord {
        val blocks = json.getJSONObject("blocks")
        return CheckupRecord(
            id = json.getString("id"),
            startedAt = json.getLong("startedAt"),
            finishedAt = json.getLong("finishedAt"),
            rules = json.getInt("rules"),
            place = json.getString("place"),
            network = json.optJSONObject("network")?.let(::network),
            blocks = blocks.keys().asSequence().associateWith { code ->
                blocks.getJSONObject(code).let { CheckupBlockState(it.getString("state"), it.text("reason")) }
            },
            actions = json.items("actions") { action ->
                CheckupAction(
                    rule = action.getString("rule"),
                    weight = action.getString("weight"),
                    subjects = subjects(action),
                    hidden = action.optBoolean("hidden", false),
                    value = action.text("value"),
                )
            },
            unseen = if (json.isNull("unseen")) null else json.getJSONArray("unseen").let { all ->
                (0 until all.length()).map { all.getJSONArray(it).strings() }
            },
            fixed = if (json.isNull("fixed")) emptyList() else json.items("fixed") {
                CheckupFix(it.getString("rule"), it.getString("weight"), subjects(it), it.text("value"), it.getLong("at"))
            },
        )
    }

    private fun subjects(json: JSONObject): List<CheckupSubject> = json.items("subjects") {
        val ports = it.optJSONArray("ports")?.let { all -> (0 until all.length()).map(all::getInt) }
        CheckupSubject(it.text("name"), it.text("ip"), it.text("kind"), ports, it.strings("prints"), it.getString("weight"))
    }

    private fun json(subjects: List<CheckupSubject>): JSONArray = subjects.array {
        JSONObject().putOpt("name", it.name).putOpt("ip", it.ip).putOpt("kind", it.kind)
            .putOpt("ports", it.ports?.let(::JSONArray))
            .put("prints", JSONArray(it.prints)).put("weight", it.weight)
    }

    private fun json(record: CheckupRecord): JSONObject = JSONObject()
        .put("id", record.id)
        .put("startedAt", record.startedAt)
        .put("finishedAt", record.finishedAt)
        .put("rules", record.rules)
        .put("place", record.place)
        .putOpt("network", record.network?.let(::json))
        .put("blocks", JSONObject().also { blocks ->
            for ((code, block) in record.blocks) blocks.put(code, JSONObject().put("state", block.state).putOpt("reason", block.reason))
        })
        .putOpt("unseen", record.unseen?.let { all -> JSONArray(all.map(::JSONArray)) })
        .put("actions", record.actions.array { action ->
            JSONObject()
                .put("rule", action.rule)
                .put("weight", action.weight)
                .put("subjects", json(action.subjects))
                .putOpt("hidden", true.takeIf { action.hidden })
                .putOpt("value", action.value)
        })
        .putOpt("fixed", record.fixed.takeIf { it.isNotEmpty() }?.array {
            JSONObject().put("rule", it.rule).put("weight", it.weight).put("subjects", json(it.subjects)).putOpt("value", it.value).put("at", it.at)
        })

    private fun network(json: JSONObject) = CheckupNetwork(json.text("ssid"), json.text("gateway"), json.text("subnet"))

    private fun json(network: CheckupNetwork): JSONObject =
        JSONObject().putOpt("ssid", network.ssid).putOpt("gateway", network.gateway).putOpt("subnet", network.subnet)

    private fun knownNetwork(json: JSONObject) = CheckupKnownNetwork(
        network = network(json),
        own = json.getBoolean("own"),
        baselineAt = if (json.isNull("baselineAt")) null else json.getLong("baselineAt"),
        devices = json.items("devices") { CheckupKnownDevice(it.strings("prints"), it.getLong("firstSeen"), it.getLong("lastSeen")) },
    )

    private fun json(known: CheckupKnownNetwork): JSONObject = json(known.network)
        .put("own", known.own)
        .putOpt("baselineAt", known.baselineAt)
        .put("devices", known.devices.array {
            JSONObject().put("prints", JSONArray(it.prints)).put("firstSeen", it.firstSeen).put("lastSeen", it.lastSeen)
        })

    private fun hidden(json: JSONObject) = CheckupHidden(
        rule = json.getString("rule"),
        weight = json.getString("weight"),
        network = json.optJSONObject("network")?.let(::network),
        prints = json.strings("prints"),
        at = json.getLong("at"),
    )

    private fun json(hidden: CheckupHidden): JSONObject = JSONObject()
        .put("rule", hidden.rule)
        .put("weight", hidden.weight)
        .putOpt("network", hidden.network?.let(::json))
        .put("prints", JSONArray(hidden.prints))
        .put("at", hidden.at)
}

/**
 * The checkups made on this phone, the networks they were made in, what the user hid and the checklist. Used from the
 * main thread; the file is read and written on [disk]. Mirrors the iOS `CheckupStore`.
 */
class CheckupStore(
    private val files: TextStore = MemoryTextStore(),
    private val clock: () -> Long = System::currentTimeMillis,
    private val disk: Executor = Executor(Runnable::run),
    private val main: Executor = Executor(Runnable::run),
    /** Erases the copies of the file that were set aside, by their names' start and end. */
    private val eraseCopies: (String, String) -> Unit = { _, _ -> },
    /** Whether there are such copies. */
    private val findCopies: (String, String) -> Boolean = { _, _ -> false },
) {
    var document = CheckupDocument()
        private set

    /** The file has been read. What is asked of the store before that waits in [early]. */
    var loaded = false
        private set

    /** The last checkup when it was not worth saving: shown until the app closes. */
    private var passing: CheckupRecord? = null

    private val early = mutableListOf<() -> Unit>()
    private val listeners = mutableListOf<() -> Unit>()

    /**
     * The file could not be read or set aside, so nothing is written over it. What is changed until it can be waits in
     * [unwritten], to be done again on top of what the file says.
     */
    private var unread = false

    /** There are copies set aside: they hold names and addresses too. */
    private var hasCopies = false
    private var reading = false
    private val unwritten = mutableListOf<() -> Unit>()

    init {
        read {
            loaded = true
            early.toList().also { early.clear() }.forEach { it() }
        }
    }

    /** The app is on the screen again: a file that could not be read may be readable now. */
    fun readAgain() {
        if (loaded && unread) read()
    }

    private fun read(then: () -> Unit = {}) {
        if (reading) return
        reading = true
        disk.execute {
            val found = load()
            val copies = copiesAreLeft()
            main.execute {
                reading = false
                hasCopies = copies
                unread = found == null
                if (found != null) {
                    document = found
                    if (unwritten.isNotEmpty()) {
                        passing = null
                        unwritten.toList().also { unwritten.clear() }.forEach { it() }
                        write()
                    }
                }
                then()
                notifyListeners()
            }
        }
    }

    fun observe(listener: () -> Unit) {
        listeners.add(listener)
    }

    private fun notifyListeners() = listeners.forEach { it() }

    private fun copiesAreLeft(): Boolean = runCatching { findCopies(COPY_START, COPY_END) }.getOrDefault(false)

    /** Null when the file is there but cannot be dealt with now. */
    private fun load(): CheckupDocument? = runCatching {
        val text = files.read(FILE)
        val found = if (text == null) CheckupDocument() else CheckupCodec.decode(text) ?: setAside(text)
        if (files.read(ERASE).isNullOrEmpty()) return@runCatching found
        // The user had everything deleted while the file could not be read.
        val rest = found.copy(checkups = emptyList(), networks = emptyList())
        files.write(FILE, CheckupCodec.encode(rest))
        eraseCopies(COPY_START, COPY_END)
        files.write(ERASE, "")
        rest
    }.getOrNull()

    /** Not ours to overwrite: a newer version's file, or one that broke. */
    private fun setAside(text: String): CheckupDocument {
        val copy = "$COPY_START${clock()}$COPY_END"
        files.write(copy, text)
        check(files.read(copy) == text)
        try {
            return CheckupDocument().also { files.write(FILE, CheckupCodec.encode(it)) }
        } catch (e: Exception) {
            // Still in its place, so the next try makes a copy of its own.
            if (files.read(FILE) == text) eraseCopies(copy, "")
            throw e
        }
    }

    /** [always] keeps an edit for later even when it changes nothing of what is known now. */
    private fun change(always: Boolean = false, edit: () -> Unit) {
        if (!loaded) {
            early.add { change(always, edit) }
            return
        }
        val before = document
        val shown = passing
        edit()
        notifyListeners()
        if (unread) {
            if (always || document != before || passing != shown) unwritten.add(edit)
        } else if (document != before) {
            write()
        }
    }

    private fun write() {
        val now = document
        disk.execute {
            runCatching {
                files.write(FILE, CheckupCodec.encode(now))
                // What was to be erased is gone with this: later checkups must not be.
                if (!files.read(ERASE).isNullOrEmpty()) files.write(ERASE, "")
            }
        }
    }

    /** The checkup to show: the last one, saved or not. */
    val latest: CheckupRecord? get() = passing ?: document.checkups.firstOrNull()

    /** Every checkup there is to show. */
    val ids: Set<String> get() = (listOfNotNull(passing) + document.checkups).mapTo(HashSet()) { it.id }

    /** The checkup with this [id], saved or the one shown until the app closes; null once it is deleted. */
    fun find(id: String): CheckupRecord? = passing?.takeIf { it.id == id } ?: document.checkups.firstOrNull { it.id == id }

    /** Whether this checkup tells about today: the last one, and the newest of the saved. Every other is only for reading. */
    fun isCurrent(id: String): Boolean = id == passing?.id || id == document.checkups.firstOrNull()?.id

    /** Whether there is something of this checkup to delete. */
    fun isSaved(id: String): Boolean = document.checkups.any { it.id == id }

    /** What is remembered about this network; a match by name goes before one by the router. */
    fun known(network: CheckupNetwork?): CheckupKnownNetwork? {
        if (network == null || !network.isRecognisable) return null
        return document.networks.firstOrNull { it.network.ssid != null && it.network.ssid == network.ssid }
            ?: document.networks.firstOrNull { it.network.isSame(network) }
    }

    /** Whether the person said the network of this name is theirs. Until asked, it is taken for someone else's. */
    fun isOwn(ssid: String?): Boolean = ssid != null && known(CheckupNetwork(ssid = ssid))?.own == true

    private fun setKnown(old: CheckupKnownNetwork?, new: CheckupKnownNetwork) {
        val rest = document.networks
        document = document.copy(networks = if (old == null) rest + new else rest.map { if (it === old) new else it })
    }

    /** Whose network this is. One that cannot be recognised again is not remembered. */
    fun answer(network: CheckupNetwork, own: Boolean) = change {
        if (!network.isRecognisable) return@change
        val old = known(network)
        setKnown(old, old?.copy(network = network.filled(old.network), own = own) ?: CheckupKnownNetwork(network, own))
    }

    /** Marks what the user already hid in the actions of a new checkup that found [hosts]. */
    fun marked(record: CheckupRecord, hosts: List<CheckupHost>): CheckupRecord =
        record.copy(actions = record.actions.map { it.copy(hidden = CheckupRules.isCovered(it, record.network, document.hidden, hosts)) })

    /** Keeps a finished checkup; [hosts] are the devices it found, when it looked for them. */
    fun add(finished: CheckupRecord, hosts: List<CheckupHost>) = change {
        val record = marked(finished, hosts)
        if (!record.isWorthSaving) {
            passing = record
            return@change
        }
        passing = null
        remember(record, hosts)
        // After the devices are known, and again whenever this edit is done over on top of the file.
        val kept = record.copy(unseen = CheckupRules.unseen(record, document.checkups, seenDuring(record)))
        document = document.copy(checkups = (listOf(kept) + document.checkups).take(LIMIT))
    }

    /** The devices of the network of [record], when it looked for them. */
    private fun remember(record: CheckupRecord, hosts: List<CheckupHost>) {
        val network = record.network ?: return
        if (!network.isRecognisable || !record.isDone(CheckupBlock.DEVICES)) return
        val old = known(network)
        val base = old ?: CheckupKnownNetwork(network, own = true)
        setKnown(
            old,
            base.copy(
                network = network.filled(base.network),
                baselineAt = base.baselineAt ?: record.finishedAt,
                devices = CheckupRules.devices(base.devices, hosts, record.finishedAt),
            ),
        )
    }

    /**
     * What changed since the checkup before [record], for its screen and for its row in the list alike; null when its
     * network cannot be recognised.
     */
    fun comparison(record: CheckupRecord): CheckupComparison? {
        if (record.network?.isRecognisable != true) return null
        return CheckupRules.compare(record, document.checkups, seenDuring(record))
    }

    /** How far the person has come with their network. Null when there is nothing to praise, and on an old checkup. */
    fun progress(record: CheckupRecord): CheckupProgress? {
        if (record.place != CheckupPlace.OWN.code || !record.isWorthSaving || !isCurrent(record.id)) return null
        return CheckupProgress.of(record, document.checkups) { checkup, prints ->
            checkup.unseen?.let { prints !in it } ?: seenDuring(checkup)(prints)
        }.takeIf { it.isWorthShowing }
    }

    /** Whether a device was on the network during [record], as far as is known now: later checkups move its last time on. */
    private fun seenDuring(record: CheckupRecord): (List<String>) -> Boolean {
        val devices = known(record.network)?.devices.orEmpty()
        return { device -> CheckupRules.isSeen(device, devices, record.startedAt) }
    }

    /**
     * Hides an action of a current checkup, [id] or the last one, here and, when the network can be recognised, from
     * now on. What is hidden in an older one stays as it was, and so does its verdict.
     */
    fun hide(rule: CheckupRule, id: String? = null) = clock().let { at -> change { hide(rule, id, at) } }

    private fun current(id: String?): CheckupRecord? = if (id == null) latest else find(id)?.takeIf { isCurrent(id) }

    private fun hide(rule: CheckupRule, id: String?, at: Long) {
        val record = current(id) ?: return
        val action = record.actions.firstOrNull { it.rule == rule.code } ?: return
        setHidden(record, rule, true)
        val network = record.network?.takeIf { it.isRecognisable }
        if (!rule.hiddenEverywhere && network == null) return
        val entry = CheckupHidden(
            rule.code, action.weight, network.takeUnless { rule.hiddenEverywhere }, action.subjects.flatMap { it.prints }, at,
        )
        document = document.copy(hidden = CheckupRules.hiding(entry, document.hidden))
    }

    /** Brings a hidden action of a current checkup, [id] or the last one, back. */
    fun restore(rule: CheckupRule, id: String? = null) = change {
        val record = current(id) ?: return@change
        setHidden(record, rule, false)
        document = document.copy(
            hidden = document.hidden.filterNot { it.rule == rule.code && CheckupRules.isInScope(it, rule, record.network) },
        )
    }

    /** Puts what another look at one finding has found into the checkup it is of. Older ones are only read. */
    fun settle(look: CheckupRecheck.Look, id: String, at: Long = clock()) = change {
        val record = current(id) ?: return@change
        replace(
            CheckupRecheck.settle(look, record, known(record.network), at) {
                CheckupRules.isCovered(it, record.network, document.hidden, look.facts.hosts)
            },
        )
    }

    private fun setHidden(record: CheckupRecord, rule: CheckupRule, hidden: Boolean) =
        replace(record.copy(actions = record.actions.map { if (it.rule == rule.code) it.copy(hidden = hidden) else it }))

    /** The checkup of the same id becomes [changed]. */
    private fun replace(changed: CheckupRecord) {
        if (changed.id == passing?.id) passing = changed
        else document = document.copy(checkups = document.checkups.map { if (it.id == changed.id) changed else it })
    }

    /** Sets or, with null, removes a mark of the checklist. */
    fun mark(item: CheckupChecklist, state: String?) = clock().let { at ->
        change {
            val rest = document.checklist - item.code
            document = document.copy(checklist = if (state == null) rest else rest + (item.code to CheckupMark(state, at)))
        }
    }

    /** Whether [deleteAll] has something to erase. A file that cannot be read, or a copy of one, may hold anything. */
    val hasSomethingToDelete: Boolean get() = latest != null || document.networks.isNotEmpty() || unread || hasCopies

    /** Erases one saved checkup and nothing else: the known devices, the answers about networks and the rest stay. */
    fun delete(id: String) = change {
        document = document.copy(checkups = document.checkups.filterNot { it.id == id })
    }

    /**
     * Erases the checkups and what is known of the networks, in the copies set aside too; the checklist and what is
     * hidden stay. A file that cannot be read may hold those two, so it is not destroyed: that the user wants it erased
     * is written beside it and done as soon as it can be read, at the latest on the next start.
     */
    fun deleteAll() {
        if (!loaded) {
            early.add(::deleteAll)
            return
        }
        change(always = true) {
            passing = null
            document = document.copy(checkups = emptyList(), networks = emptyList())
        }
        val waits = unread
        disk.execute {
            runCatching { eraseCopies(COPY_START, COPY_END) }
            if (waits) runCatching { files.write(ERASE, "1") }
            // Told by what is left: a copy the disk did not let go can be erased again.
            val copies = copiesAreLeft()
            main.execute {
                hasCopies = copies
                notifyListeners()
            }
        }
        readAgain()
    }

    companion object {
        const val FILE = "spectra-checkups.json"

        /** Holds something while the checkups in [FILE] are to be erased, but it could not be read. */
        const val ERASE = "spectra-checkups.erase"
        private const val COPY_START = "spectra-checkups."
        private const val COPY_END = ".bak"

        /** No more checkups than this are kept. */
        const val LIMIT = 100
    }
}
