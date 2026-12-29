package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject

/** Where [KnownHosts] and [DeviceLabels] keep their text; preferences in the app, a variable in tests. */
interface TextStore {
    fun read(key: String): String?
    fun write(key: String, value: String)
}

class MemoryTextStore : TextStore {
    private val values = HashMap<String, String>()
    override fun read(key: String): String? = values[key]
    override fun write(key: String, value: String) {
        values[key] = value
    }
}

/**
 * The hosts each network has shown before, so a scan can point out the ones
 * that were never there. Kept per network key and persisted across launches,
 * apart from History: clearing saved scans does not make every device new
 * again. Mirrors the iOS `KnownHosts`.
 *
 * A host is matched by any of several fingerprints: its MAC when known, the
 * names it gives out, and its address. A later scan that loses the MAC still
 * finds the host by name or address. Two hosts can share a name, so each is
 * remembered apart from the others.
 */
class KnownHosts(private val store: TextStore = MemoryTextStore()) {
    /** What one scan found out about its devices. */
    data class Verdict(
        /** The first scan of this network only records what is there. */
        val isBaseline: Boolean,
        val newIps: List<String>,
    )

    private class Known(val prints: List<String>, val firstSeen: Long)

    /**
     * network key -> fingerprint -> first time it was seen: what was kept before hosts were told apart. A host met again
     * takes its own out of here.
     */
    private val networks = HashMap<String, MutableMap<String, Long>>()

    /** network key -> its hosts. */
    private val devices = HashMap<String, MutableList<Known>>()

    init {
        runCatching {
            val root = JSONObject(store.read(KEY) ?: "{}")
            for (network in root.keys()) {
                val prints = root.getJSONObject(network)
                val map = HashMap<String, Long>()
                for (print in prints.keys()) map[print] = prints.getLong(print)
                networks[network] = map
            }
        }
        runCatching {
            val root = JSONObject(store.read(DEVICES) ?: "{}")
            for (network in root.keys()) {
                val list = root.getJSONArray(network)
                devices[network] = MutableList(list.length()) { at ->
                    val item = list.getJSONObject(at)
                    val prints = item.getJSONArray("prints")
                    Known(List(prints.length()) { prints.getString(it) }, item.getLong("firstSeen"))
                }
            }
        }
    }

    fun knows(network: String): Boolean = networks.containsKey(network)

    /** Fingerprints of every device of every network. */
    val prints: List<List<String>> get() = devices.values.flatten().map { it.prints }

    /**
     * Flags the devices this network has never shown and remembers all of
     * them. The gateway and this phone are never new.
     */
    fun classify(devices: Collection<LanDevice>, network: String, now: Long = System.currentTimeMillis()): Verdict {
        val isBaseline = !networks.containsKey(network)
        val known = networks.getOrPut(network) { HashMap() }
        val list = this.devices.getOrPut(network) { mutableListOf() }
        // Of two that cannot be told apart, the one with the lower address is the known one: the same on every scan.
        val sorted = devices.sortedBy { device -> device.ipAddress.split('.').fold(0L) { sum, part -> sum * 256 + (part.toLongOrNull() ?: 0) } }
        val found = sorted.map { it.fingerprints }
        val places = CheckupRules.match(found, list.map { it.prints })

        // What was kept before says whose nothing is, so the surest take theirs first.
        fun sureness(index: Int): Int {
            if (places[index] != null) return 4
            val kept = found[index].filter { it in known }
            if (kept.any(CheckupRules::isHardware)) return 3
            return (if (kept.any(CheckupRules::isStrong)) 1 else 0) * (if (kept.any { !CheckupRules.isStrong(it) }) 2 else 1)
        }
        val since = places.map { place -> place?.let { list[it].firstSeen } }.toMutableList()
        for ((index, _) in found.indices.map { it to sureness(it) }.sortedByDescending { it.second }) {
            for (print in found[index]) {
                val date = known.remove(print) ?: continue
                since[index] = minOf(since[index] ?: date, date)
            }
        }

        val newIps = mutableListOf<String>()
        val taken = places.filterNotNull().toSet()
        val before = list.toList()
        for ((index, device) in sorted.withIndex()) {
            val prints = found[index]
            val place = places[index]
            if (place != null) {
                list[place] = Known(CheckupRules.prints(list[place].prints, prints), since[index] ?: now)
                continue
            }
            // It may only have changed its name: the address is enough, unless the host that had it is another for sure.
            val date = since[index] ?: before.filterIndexed { at, old ->
                at !in taken && old.prints.last() == prints.last() &&
                    !(prints.any(CheckupRules::isHardware) && old.prints.any(CheckupRules::isHardware))
            }.firstOrNull()?.firstSeen
            if (!isBaseline && date == null && !device.isGateway && !device.isLocalDevice) {
                device.isNew = true
                newIps.add(device.ipAddress)
            }
            list.add(Known(prints, date ?: now))
        }
        persist()
        return Verdict(isBaseline, newIps)
    }

    /** When this network first showed the device. */
    fun firstSeen(device: LanDevice, network: String): Long? {
        val known = networks[network] ?: return null
        val prints = device.fingerprints
        val list = devices[network].orEmpty()
        CheckupRules.indexOf(prints, list.map { it.prints })?.let { return list[it].firstSeen }
        return prints.mapNotNull { known[it] }.minOrNull()
    }

    /** Drops everything learned about a network: its next scan is a baseline again. */
    fun forget(network: String) {
        networks.remove(network)
        devices.remove(network)
        persist()
    }

    private fun persist() {
        val root = JSONObject()
        for ((network, prints) in networks) root.put(network, JSONObject(prints as Map<*, *>))
        store.write(KEY, root.toString())
        val lists = JSONObject()
        for ((network, list) in devices) {
            lists.put(network, JSONArray(list.map { JSONObject().put("prints", JSONArray(it.prints)).put("firstSeen", it.firstSeen) }))
        }
        store.write(DEVICES, lists.toString())
    }

    private companion object {
        const val KEY = "knownHosts"
        const val DEVICES = "knownHostDevices"
    }
}

/** What the owner thinks of a host. */
enum class DeviceTrust(val label: String) {
    /** Nothing decided yet. */
    UNKNOWN("Not decided"),

    /** Mine, or a guest I know: no need to look at it again. */
    TRUSTED("Trusted"),

    /** Something to keep an eye on. */
    SUSPICIOUS("Suspicious"),
}

/** A name, a verdict and a note the user attached to a host. */
data class DeviceLabel(
    val name: String? = null,
    val trust: DeviceTrust = DeviceTrust.UNKNOWN,
    val note: String? = null,
    /** The hardware address to wake the host by. Phones rarely see one, so the user types it in. */
    val wakeAddress: MacAddress? = null,
    /**
     * What the device was known by when it got the label. Two devices can share a name, so this tells whose label it is.
     * Null in those saved before.
     */
    val prints: List<String>? = null,
) {
    val isEmpty: Boolean get() = name == null && trust == DeviceTrust.UNKNOWN && note == null && wakeAddress == null

    /** Blank text counts as no text. */
    fun trimmed(): DeviceLabel = DeviceLabel(name?.trim()?.ifEmpty { null }, trust, note?.trim()?.ifEmpty { null }, wakeAddress)
}

/**
 * The user's labels for hosts, found again by the same fingerprints
 * [KnownHosts] uses. Persisted across launches, on this phone only.
 */
class DeviceLabels(private val store: TextStore = MemoryTextStore()) {
    private val labels = HashMap<String, DeviceLabel>()

    /** By fingerprint. */
    val all: Map<String, DeviceLabel> get() = labels

    /** The devices of the last scan. */
    private var present: List<LanDevice> = emptyList()

    init {
        runCatching {
            val root = JSONObject(store.read(KEY) ?: "{}")
            for (print in root.keys()) {
                val item = root.getJSONObject(print)
                labels[print] = DeviceLabel(
                    name = item.optString("name").ifEmpty { null },
                    trust = DeviceTrust.entries.firstOrNull { it.name == item.optString("trust") } ?: DeviceTrust.UNKNOWN,
                    note = item.optString("note").ifEmpty { null },
                    wakeAddress = WakeOnLan.parse(item.optString("wake")),
                    prints = item.optJSONArray("prints")?.let { list -> List(list.length()) { list.getString(it) } },
                )
            }
        }
    }

    /**
     * The label for this host. A match on the address alone only counts when
     * the address is all the host has: another device that took over the
     * address must not inherit a "trusted". Nor must another device of the same
     * name: while it cannot be told whose label it is, it is nobody's.
     */
    fun label(device: LanDevice): DeviceLabel? {
        val devices = around(device)
        return labelsOf(devices)[devices.indexOfFirst { it === device }]?.copy(prints = null)
    }

    /** The devices it is told from: those of its scan. A saved host has none. */
    private fun around(device: LanDevice): List<LanDevice> = if (present.any { it === device }) present else listOf(device)

    /** The label of each of the devices that are on the network together. */
    private fun labelsOf(devices: List<LanDevice>): List<DeviceLabel?> {
        if (labels.isEmpty()) return devices.map { null }
        val found = devices.map { it.fingerprints }

        /** One saved before labels said whose they are. */
        fun old(print: String?): DeviceLabel? = labels[print]?.takeIf { it.prints == null }
        val sure = found.map { old(it.firstOrNull(CheckupRules::isHardware)) }.toMutableList()

        val owned = labels.values.filter { it.prints != null }.associateBy { it.prints!! }
        val owners = owned.keys.sortedBy { it.joinToString("\n") }
        val rest = found.indices.filter { sure[it] == null }
        for ((index, at) in rest.zip(CheckupRules.match(rest.map { found[it] }, owners, CheckupRules.Namesakes.SINGLE))) {
            val owner = owners[at ?: continue]
            if (owner.any(CheckupRules::isStrong) || found[index].none(CheckupRules::isStrong)) sure[index] = owned[owner]
        }

        return found.mapIndexed { index, prints ->
            val address = old(prints.last())
            when {
                sure[index] != null -> sure[index]
                prints.none(CheckupRules::isStrong) -> address
                else -> prints.filter { CheckupRules.isStrong(it) && !CheckupRules.isHardware(it) }.firstNotNullOfOrNull { name ->
                    val label = old(name)
                    val shared = found.indices.any { other ->
                        other != index && name in found[other] && (sure[other] == null || sure[other] == label) &&
                            found[other].none { CheckupRules.isHardware(it) && it in prints }
                    }
                    label.takeIf { it == address || !shared }
                }
            }
        }
    }

    /**
     * Stores the label under every fingerprint of the host, replacing what
     * it had, and writes it onto the host.
     */
    fun set(label: DeviceLabel, device: LanDevice) {
        keep(label, device)
        // Who the other labels belong to may be clear now.
        if (around(device).size > 1) apply(present) else apply(device)
    }

    /** Adds the address to wake the host by to its label. The host itself, which may be a saved one, stays as it is. */
    fun setWakeAddress(address: MacAddress, device: LanDevice) {
        keep((label(device) ?: DeviceLabel()).copy(wakeAddress = address), device)
    }

    private fun keep(label: DeviceLabel, device: LanDevice) {
        val own = device.fingerprints
        val devices = around(device)
        // The others keep their labels. An old one is told whose it is now: the name they share is about to be taken.
        val others = HashSet<List<String>>()
        for ((other, theirs) in devices.zip(labelsOf(devices))) {
            if (other === device || theirs == null) continue
            val prints = theirs.prints ?: other.fingerprints
            if (theirs.prints == null) {
                if (prints.none { it in own }) continue
                for (print in prints) labels[print] = theirs.copy(prints = prints)
            }
            others.add(prints)
        }
        // What this one had, also under an address it has left.
        labels.values.removeAll { kept -> kept.prints?.let { it !in others && CheckupRules.isSameDevice(own, it) } == true }

        val cleaned = label.trimmed().copy(prints = own)
        for (print in own) {
            if (!cleaned.isEmpty) labels[print] = cleaned else if (labels[print]?.prints !in others) labels.remove(print)
        }
        persist()
    }

    /**
     * Copies the stored labels onto the devices of one scan. They go together,
     * so that of two with one name only the labelled one gets it.
     */
    fun apply(devices: Collection<LanDevice>) {
        present = devices.toList()
        for ((device, label) in present.zip(labelsOf(present))) write(label, device)
    }

    /** Copies the stored label, if any, onto the host. */
    fun apply(device: LanDevice) = write(label(device), device)

    private fun write(label: DeviceLabel?, device: LanDevice) {
        device.customName = label?.name
        device.trust = label?.trust ?: DeviceTrust.UNKNOWN
        device.note = label?.note
        if (device.trust == DeviceTrust.TRUSTED) device.isNew = false
    }

    private fun persist() {
        val root = JSONObject()
        for ((print, label) in labels) {
            val item = JSONObject().put("trust", label.trust.name)
            label.name?.let { item.put("name", it) }
            label.note?.let { item.put("note", it) }
            label.wakeAddress?.let { item.put("wake", it.text) }
            label.prints?.let { item.put("prints", JSONArray(it)) }
            root.put(print, item)
        }
        store.write(KEY, root.toString())
    }

    private companion object {
        const val KEY = "deviceLabels"
    }
}

/**
 * Every way this host can be recognised again: hardware address, the names
 * it announces, and its address. Weak names ("android") and bare identifiers
 * are left out, since two devices can share them.
 */
val LanDevice.fingerprints: List<String>
    get() {
        val prints = mutableListOf<String>()
        macAddress?.let { prints.add("mac:${it.text}") }
        val names = hostnames + listOfNotNull(profile.upnp?.friendlyName, profile.windows?.computerName)
        for (raw in names) {
            val name = LanDevice.usefulHostname(raw, ipAddress) ?: continue
            val folded = name.lowercase().removeSuffix(".local")
            if (folded.isEmpty() || LanDevice.isWeakHostname(folded)) continue
            val print = "name:$folded"
            if (print !in prints) prints.add(print)
        }
        prints.add("ip:$ipAddress")
        return prints
    }
