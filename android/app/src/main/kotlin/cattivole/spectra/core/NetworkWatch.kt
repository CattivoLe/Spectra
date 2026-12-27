package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * The rules of the background watch: a scan of the user's own network now and
 * then, with a notice when it shows a device the last scans did not.
 *
 * In the background Android does not tell an app which Wi-Fi it is on, and half
 * the world's home networks are `192.168.1.0/24` behind `192.168.1.1`. So the
 * watched network is recognised by its router: by marks the router gives to
 * anyone who asks (the name of its UPnP device, the fingerprint of the
 * certificate on its own web page). A network whose router shows other marks, or
 * none, is not scanned: it is somebody else's. Pure rules; the lookups and the
 * job are in `platform/NetworkWatcher.kt`.
 */
object NetworkWatch {
    /** The watched network: its addresses and what its router is known by. */
    data class Home(val label: String, val gateway: String, val marks: Set<String>)

    private const val USN = "usn:"
    private const val CERT = "cert:"
    private val KINDS = listOf(USN, CERT)
    private val USN_LINE = Regex("""(?im)^usn:\s*uuid:([0-9a-z_-]+)""")

    /** The mark in one answer to a UPnP search: the device's own identifier, which the standard wants unique. */
    fun usnMark(answer: String): String? = USN_LINE.find(answer)?.groupValues?.get(1)?.lowercase()?.let { USN + it }

    /** The mark of the certificate on the router's web page, from its SHA-256 in hex. */
    fun certMark(fingerprint: String): String? =
        fingerprint.filter { it.isLetterOrDigit() }.lowercase().takeIf { it.length >= 32 }?.let { CERT + it }

    /**
     * Whether the network the phone is on is the watched one: the same addresses, and the router agrees in every
     * kind of mark both readings have, of which there must be one. A router that stops answering a search is not
     * proof of another network; a router that answers with another name is.
     */
    fun isHome(home: Home, label: String, gateway: String?, marks: Set<String>): Boolean {
        if (home.label != label || home.gateway != gateway) return false
        var agreed = false
        for (kind in KINDS) {
            val known = home.marks.filter { it.startsWith(kind) }
            val seen = marks.filter { it.startsWith(kind) }
            if (known.isEmpty() || seen.isEmpty()) continue
            if (known.none { it in seen }) return false
            agreed = true
        }
        return agreed
    }

    /**
     * The devices worth a notice: new to the network, and not the ones an earlier notice was about. [present] are all
     * the devices on the network now: they tell a newcomer from the one told about, when the two share a name.
     *
     * An IP address is enough only for a device that has nothing else, now and then: the router hands the same address
     * to the next newcomer.
     */
    fun fresh(newcomers: List<LanDevice>, told: Set<String>, present: List<LanDevice> = newcomers): List<LanDevice> {
        val known = told.map(::prints)
        val all = present + newcomers.filter { device -> present.none { it === device } }
        val found = all.map { it.fingerprints }
        val seen = all.zip(CheckupRules.match(found, known)).filterIndexed { at, (_, index) ->
            index != null && found[at].any(CheckupRules::isStrong) == known[index].any(CheckupRules::isStrong)
        }.map { it.first }
        return newcomers.filter { device -> seen.none { it === device } }
    }

    /** [told] with these devices added; the oldest go once there are more than [cap]. */
    fun remember(told: Set<String>, devices: List<LanDevice>, cap: Int = 300): Set<String> =
        (told.toList() + devices.map { JSONArray(it.fingerprints).toString() }).distinct().takeLast(cap).toCollection(LinkedHashSet())

    /** The fingerprints of one device a notice was about. Before two of one name were told apart, each was kept by itself. */
    private fun prints(told: String): List<String> =
        runCatching { JSONArray(told).let { list -> List(list.length()) { list.getString(it) } } }.getOrDefault(listOf(told))

    fun encode(home: Home): String = JSONObject()
        .put("label", home.label)
        .put("gateway", home.gateway)
        .put("marks", JSONArray(home.marks.sorted()))
        .toString()

    fun decode(text: String?): Home? {
        val json = runCatching { JSONObject(text ?: return null) }.getOrNull() ?: return null
        val marks = json.optJSONArray("marks")?.let { array -> (0 until array.length()).map { array.optString(it) } }.orEmpty()
        val label = json.optString("label")
        val gateway = json.optString("gateway")
        if (label.isEmpty() || gateway.isEmpty() || marks.isEmpty()) return null
        return Home(label, gateway, marks.toSet())
    }
}
