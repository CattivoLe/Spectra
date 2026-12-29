package cattivole.spectra.core

import kotlin.math.roundToInt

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
            if (visits.none { it.level == TrapLevel.SCAN } && sweep(visits) == null) return null
            // This app on another phone. It asks single devices too, so its name alone says nothing.
            return TrapScan("Spectra".takeIf { name -> visits.any { it.client.startsWith(name) } })
        }

        /**
         * The most ports it went through at once, and how long that took. A guest that goes on to sign in is not told as a
         * scan any more, but the times stay.
         */
        fun sweep(visits: List<TrapVisit>): Sweep? {
            val knocks = visits.mapNotNull { visit -> visit.first?.let { it to visit.port } }
            var best: Sweep? = null
            for ((start, _) in knocks) {
                val near = knocks.filter { it.first - start in 0..WINDOW_MS }
                val found = near.map { it.second }.distinct().sorted()
                if (found.size < maxOf(PORTS, (best?.ports?.size ?: 0) + 1)) continue
                best = Sweep(found, maxOf(1, (near.maxOf { it.first - start } / 1000.0).roundToInt()))
            }
            return best
        }
    }

    data class Sweep(val ports: List<Int>, val seconds: Int)
}
