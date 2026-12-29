package cattivole.spectra.core

/** A guest that looks for open ports rather than for something at one of them. Mirrors TrapScan.swift. */
data class TrapScan(
    /** The program, when it gives itself away. */
    val tool: String? = null,
) {
    companion object {
        /** The sensor counts the same way. */
        private const val WINDOW_MS = 10_000L
        private const val PORTS = 3

        /** What a program leaves in the client's name or in the request, in small letters. The sensor keeps 48 characters of each. */
        private val traces = listOf(
            "nmap" to "Nmap", "nice%20ports" to "Nmap", "masscan" to "masscan", "zgrab" to "ZGrab", "nikto" to "Nikto",
            "gobuster" to "Gobuster", "dirbuster" to "DirBuster", "fuzz faster" to "ffuf",
        )

        /** Null when the guest does not look like one. */
        fun of(visits: List<TrapVisit>): TrapScan? {
            val words = visits.map { "${it.client}\n${it.request}".lowercase() }
            traces.firstOrNull { (trace, _) -> words.any { trace in it } }?.let { return TrapScan(it.second) }
            if (visits.none { it.level == TrapLevel.SCAN } && !isSweep(visits)) return null
            // This app on another phone. It asks single devices too, so its name alone says nothing.
            return TrapScan("Spectra".takeIf { name -> visits.any { it.client.startsWith(name) } })
        }

        /** A guest that goes on to sign in is not told as a scan any more, but the times stay. */
        private fun isSweep(visits: List<TrapVisit>): Boolean {
            val knocks = visits.mapNotNull { visit -> visit.first?.let { it to visit.port } }
            return knocks.any { (start, _) ->
                knocks.filter { it.first - start in 0..WINDOW_MS }.distinctBy { it.second }.size >= PORTS
            }
        }
    }
}
