package cattivole.spectra.core

/**
 * Who a guest is by what this phone knows already: the person's labels and the devices of earlier scans. Nothing is sent
 * anywhere. Mirrors TrapNames.swift.
 */
class TrapNames(
    private val labels: Map<String, DeviceLabel> = emptyMap(),
    /** Fingerprints of each device, see [KnownHosts]. */
    private val hosts: List<List<String>> = emptyList(),
) {
    constructor(labels: DeviceLabels, hosts: KnownHosts) : this(labels.all, hosts.prints)

    /** The name the person gave it. [kept]: what the device was found to be called. */
    fun label(ip: String, mac: String?, kept: String?): String? {
        if (mac != null) labels[HARDWARE + mac]?.name?.let { return it }
        val titles = listOfNotNull(kept?.let { TITLE + it.lowercase().removeSuffix(".local") }) + titles(ip, mac)
        return titles.firstNotNullOfOrNull { title -> labels[title]?.takeIf { mayBe(it.prints.orEmpty(), mac) }?.name }
    }

    /** The name it had in an earlier scan. */
    fun host(ip: String, mac: String?): String? = titles(ip, mac).firstOrNull()?.removePrefix(TITLE)

    /** The names of the one device it can be; none while there are several. */
    private fun titles(ip: String, mac: String?): List<String> {
        fun named(found: List<List<String>>) = found.map { prints -> prints.filter { it.startsWith(TITLE) } }.filter { it.isNotEmpty() }
        if (mac != null) named(hosts.filter { HARDWARE + mac in it }).firstOrNull()?.let { return it }
        // Hardware addresses are rarely seen: the address on the network is what is left, unless it is another device for sure.
        val found = named(hosts.filter { it.lastOrNull() == "ip:$ip" && mayBe(it, mac) })
        return if (found.distinctBy { it[0] }.size == 1) found[0] else emptyList()
    }

    private fun mayBe(prints: List<String>, mac: String?): Boolean =
        mac == null || HARDWARE + mac in prints || prints.none { it.startsWith(HARDWARE) }

    private companion object {
        const val HARDWARE = "mac:"
        const val TITLE = "name:"
    }
}
