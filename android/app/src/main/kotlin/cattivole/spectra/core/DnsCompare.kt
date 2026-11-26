package cattivole.spectra.core

import org.json.JSONObject

/** One name the phone's resolver answered with an address an independent resolver does not give. */
data class DnsSubstitution(
    val name: String,
    /** What the phone's resolver answered. */
    val got: String,
    /** The answer is an address of a local network: a filter or a redirect close by, on the router or the phone. */
    val local: Boolean,
)

/**
 * The comparison of the phone's name lookups with an independent resolver's:
 * are the answers the real ones?
 *
 * The same site is served from many addresses, and two honest resolvers often
 * give different ones, so a difference alone proves nothing. An answer counts as
 * substituted when it is a local address where a public one is expected, or
 * when it differs and the server at that address cannot show the site's
 * certificate. Pure rules; the lookups themselves are in `LinkProbe`. Mirrors
 * the iOS `Model/DNSCompare.swift`.
 */
object DnsCompare {
    /**
     * Names every network should resolve honestly: large, stable, served over HTTPS, and not on family filters'
     * lists. They are the same for everyone, so asking about them tells the independent resolver nothing.
     */
    val NAMES = listOf("example.com", "www.wikipedia.org", "www.google.com", "www.apple.com")

    sealed interface Verdict {
        /** At least one address in common. */
        data object Same : Verdict

        /** A local address instead of a public one. */
        data class Local(val address: String) : Verdict

        /** Public on both sides and nothing in common: only the certificate can tell. */
        data class Differs(val address: String) : Verdict

        /** One side gave no IPv4 address: nothing to compare. */
        data object Unknown : Verdict
    }

    fun judge(system: List<String>, independent: List<String>): Verdict {
        val mine = system.filter { ipv4(it) != null }
        val theirs = independent.filter { ipv4(it) != null }
        val first = mine.firstOrNull() ?: return Verdict.Unknown
        if (theirs.isEmpty()) return Verdict.Unknown
        if (mine.any { it in theirs }) return Verdict.Same
        mine.firstOrNull { !isPublic(it) }?.let { inside -> if (theirs.all(::isPublic)) return Verdict.Local(inside) }
        return Verdict.Differs(first)
    }

    /** The A records of a DNS-over-HTTPS answer in JSON (`application/dns-json`). */
    fun addresses(json: String): List<String> {
        val answers = runCatching { JSONObject(json) }.getOrNull()?.optJSONArray("Answer") ?: return emptyList()
        return (0 until answers.length()).mapNotNull { index ->
            val answer = answers.optJSONObject(index) ?: return@mapNotNull null
            answer.optString("data").takeIf { answer.optInt("type") == 1 && ipv4(it) != null }
        }
    }

    fun ipv4(text: String): List<Int>? {
        val parts = text.split(".")
        if (parts.size != 4) return null
        val bytes = parts.mapNotNull { part -> part.takeIf { it.isNotEmpty() && it.length <= 3 && it.all(Char::isDigit) }?.toInt()?.takeIf { it <= 255 } }
        return bytes.takeIf { it.size == 4 }
    }

    /** An address a site on the internet can have: not private, shared, loopback, link-local, test or reserved space. */
    fun isPublic(text: String): Boolean {
        val b = ipv4(text) ?: return false
        return when {
            b[0] == 0 || b[0] == 10 || b[0] == 127 -> false
            b[0] == 100 && b[1] in 64..127 -> false // shared address space of providers
            b[0] == 169 && b[1] == 254 -> false
            b[0] == 172 && b[1] in 16..31 -> false
            b[0] == 192 && b[1] == 168 -> false
            b[0] == 198 && b[1] in 18..19 -> false // benchmarking
            b[0] >= 224 -> false // multicast and reserved
            else -> true
        }
    }
}
