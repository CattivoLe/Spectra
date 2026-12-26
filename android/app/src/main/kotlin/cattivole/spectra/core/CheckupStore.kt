package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executor

/** The file of the checkups, the same on both platforms. Times are Unix milliseconds; what is absent is left out. */
object CheckupCodec {
    const val FORMAT = "spectra-checkups"
    const val VERSION = 1

    /** Null when the text is not such a file, or is one of a newer version. A broken entry is skipped alone. */
    fun decode(text: String): CheckupDocument? {
        val root = runCatching { JSONObject(text) }.getOrNull() ?: return null
        if (root.optString("format") != FORMAT || root.optInt("version", Int.MAX_VALUE) !in 1..VERSION) return null
        val marks = root.optJSONObject("checklist")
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

    private fun JSONObject.strings(key: String): List<String> =
        getJSONArray(key).let { array -> (0 until array.length()).map(array::getString) }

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
                    subjects = action.items("subjects") {
                        val ports = it.optJSONArray("ports")?.let { all -> (0 until all.length()).map(all::getInt) }
                        CheckupSubject(it.text("name"), it.text("ip"), it.text("kind"), ports, it.strings("prints"), it.getString("weight"))
                    },
                    hidden = action.optBoolean("hidden", false),
                    value = action.text("value"),
                )
            },
        )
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
        .put("actions", record.actions.array { action ->
            JSONObject()
                .put("rule", action.rule)
                .put("weight", action.weight)
                .put("subjects", action.subjects.array {
                    JSONObject().putOpt("name", it.name).putOpt("ip", it.ip).putOpt("kind", it.kind)
                        .putOpt("ports", it.ports?.let(::JSONArray))
                        .put("prints", JSONArray(it.prints)).put("weight", it.weight)
                })
                .putOpt("hidden", true.takeIf { action.hidden })
                .putOpt("value", action.value)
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

    /** The file on disk could not be read or set aside, so it is left alone. */
    @Volatile private var frozen = false

    init {
        disk.execute {
            val found = load()
            main.execute {
                document = found
                loaded = true
                early.toList().also { early.clear() }.forEach { it() }
                notifyListeners()
            }
        }
    }

    fun observe(listener: () -> Unit) {
        listeners.add(listener)
    }

    private fun notifyListeners() = listeners.forEach { it() }

    private fun load(): CheckupDocument {
        val text = runCatching { files.read(FILE) }.getOrElse {
            frozen = true
            return CheckupDocument()
        } ?: return CheckupDocument()
        CheckupCodec.decode(text)?.let { return it }
        // Not ours to overwrite: a newer version's file, or one that broke.
        runCatching {
            val copy = "$COPY_START${clock()}$COPY_END"
            files.write(copy, text)
            check(files.read(copy) == text)
            files.write(FILE, CheckupCodec.encode(CheckupDocument()))
        }.onFailure { frozen = true }
        return CheckupDocument()
    }

    private fun change(edit: () -> Unit) {
        if (!loaded) {
            early.add { change(edit) }
            return
        }
        val before = document
        edit()
        notifyListeners()
        val now = document
        if (now == before) return
        disk.execute {
            if (!frozen) runCatching { files.write(FILE, CheckupCodec.encode(now)) }
        }
    }

    /** The checkup to show: the last one, saved or not. */
    val latest: CheckupRecord? get() = passing ?: document.checkups.firstOrNull()

    /** What is remembered about this network; a match by name goes before one by the router. */
    fun known(network: CheckupNetwork?): CheckupKnownNetwork? {
        if (network == null || !network.isRecognisable) return null
        return document.networks.firstOrNull { it.network.ssid != null && it.network.ssid == network.ssid }
            ?: document.networks.firstOrNull { it.network.isSame(network) }
    }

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

    /** Marks what the user already hid in the actions of a new checkup. */
    fun marked(record: CheckupRecord): CheckupRecord =
        record.copy(actions = record.actions.map { it.copy(hidden = CheckupRules.isCovered(it, record.network, document.hidden)) })

    /** Keeps a finished checkup; [hosts] are the devices it found, when it looked for them. */
    fun add(finished: CheckupRecord, hosts: List<CheckupHost>) = change {
        val record = marked(finished)
        if (!record.isWorthSaving) {
            passing = record
            return@change
        }
        passing = null
        document = document.copy(checkups = (listOf(record) + document.checkups).take(LIMIT))
        val network = record.network ?: return@change
        if (!network.isRecognisable || !record.isDone(CheckupBlock.DEVICES)) return@change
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

    /** What changed since the checkup before the last one. */
    fun comparison(record: CheckupRecord): CheckupComparison {
        val devices = known(record.network)?.devices.orEmpty()
        return CheckupRules.compare(record, document.checkups) { prints ->
            val index = CheckupRules.indexOf(prints, devices.map { it.prints })
            // A network that cannot be recognised is never compared, so an unknown device is one that left.
            index != null && devices[index].lastSeen >= record.startedAt
        }
    }

    /** Hides an action of the last checkup, here and, when the network can be recognised, from now on. */
    fun hide(rule: CheckupRule) = change {
        val record = latest ?: return@change
        val action = record.actions.firstOrNull { it.rule == rule.code } ?: return@change
        setHidden(record, rule, true)
        val network = record.network?.takeIf { it.isRecognisable }
        if (!rule.hiddenEverywhere && network == null) return@change
        val entry = CheckupHidden(
            rule.code, action.weight, network.takeUnless { rule.hiddenEverywhere }, action.subjects.flatMap { it.prints }, clock(),
        )
        document = document.copy(hidden = CheckupRules.hiding(entry, document.hidden))
    }

    /** Brings a hidden action of the last checkup back. */
    fun restore(rule: CheckupRule) = change {
        val record = latest ?: return@change
        setHidden(record, rule, false)
        document = document.copy(
            hidden = document.hidden.filterNot { it.rule == rule.code && CheckupRules.isInScope(it, rule, record.network) },
        )
    }

    private fun setHidden(record: CheckupRecord, rule: CheckupRule, hidden: Boolean) {
        val changed = record.copy(actions = record.actions.map { if (it.rule == rule.code) it.copy(hidden = hidden) else it })
        if (passing != null) passing = changed
        else document = document.copy(checkups = listOf(changed) + document.checkups.drop(1))
    }

    /** Sets or, with null, removes a mark of the checklist. */
    fun mark(item: CheckupChecklist, state: String?) = change {
        val rest = document.checklist - item.code
        document = document.copy(checklist = if (state == null) rest else rest + (item.code to CheckupMark(state, clock())))
    }

    /**
     * Erases the checkups and what is known of the networks, in the copies set aside too; the checklist and what is
     * hidden stay.
     */
    fun deleteAll() = change {
        passing = null
        disk.execute { runCatching { eraseCopies(COPY_START, COPY_END) } }
        document = document.copy(checkups = emptyList(), networks = emptyList())
    }

    companion object {
        const val FILE = "spectra-checkups.json"
        private const val COPY_START = "spectra-checkups."
        private const val COPY_END = ".bak"

        /** No more checkups than this are kept. */
        const val LIMIT = 100
    }
}
