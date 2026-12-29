package cattivole.spectra.core

import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.util.Locale

/**
 * One question to the NVD, the US national vulnerability database: about a device model, by the words of its
 * name, or about a program a device named in a banner, by its version. [label] is both what the user sees and all
 * that goes out: «D-Link DCS-932L», «lighttpd 1.4.35». Never an address, a MAC or a name a person gave.
 * Mirrors Vulnerabilities.swift.
 */
data class VulnQuery(
    val kind: Kind,
    val label: String,
    /** The program's name in the NVD's product dictionary, and its version. Software only. */
    val product: String? = null,
    val version: String? = null,
) {
    enum class Kind { MODEL, SOFTWARE }

    val key: String get() = "${kind.name.lowercase()}:${label.lowercase()}"

    /**
     * The request for a page of entries. A model is found by the words of its name in an entry's text; a program
     * by its version, which the NVD checks against the version ranges of each entry.
     */
    fun url(start: Int = 0, page: Int = Vulnerabilities.PAGE): String? {
        fun encoded(text: String) = URLEncoder.encode(text, "UTF-8").replace("+", "%20")
        val question = when (kind) {
            Kind.MODEL -> "keywordSearch=${encoded(label)}"
            Kind.SOFTWARE -> "virtualMatchString=${encoded("cpe:2.3:*:*:${product ?: return null}:${version ?: return null}")}"
        }
        return "${Vulnerabilities.ENDPOINT}?$question&resultsPerPage=$page&startIndex=$start"
    }
}

/** One entry of the NVD. */
data class KnownVulnerability(
    /** «CVE-2023-1389». */
    val id: String,
    /** The day it was published, «2023-03-15». */
    val published: String,
    val score: Double?,
    val severity: Severity,
    /** The day CISA put it on its list of vulnerabilities used in real attacks; null when it is not on it. */
    val exploitedSince: String?,
    /** The NVD's own description, in English, cut short. */
    val summary: String,
) {
    enum class Severity { UNKNOWN, LOW, MEDIUM, HIGH, CRITICAL }

    val exploited: Boolean get() = exploitedSince != null
    val year: String get() = published.take(4)
    val page: String get() = "https://nvd.nist.gov/vuln/detail/$id"
    val rated: String? get() = score?.let { String.format(Locale.US, "%.1f", it) }
}

/** What the NVD answered to one question: how many entries there are, and the worst of them. */
data class VulnAnswer(
    val query: VulnQuery,
    /** Every entry the NVD has for the question. */
    val total: Int,
    /** How many of them were read: the oldest hundred and the newest hundred at most. */
    val read: Int,
    /** Of the entries read: on CISA's list, and rated high or critical. */
    val exploited: Int,
    val serious: Int,
    /** The entries read, the worst first, at most [Vulnerabilities.KEPT]. */
    val items: List<KnownVulnerability>,
    val askedAt: Long,
) {
    val worst: KnownVulnerability? get() = items.firstOrNull()

    /** The most urgent of the entries; null when there is none. */
    val weight: CheckupWeight?
        get() = if (total <= 0) {
            null
        } else {
            val severity = if (serious > 0) KnownVulnerability.Severity.HIGH else KnownVulnerability.Severity.LOW
            DangerScale.vulnerability(severity, exploited > 0, query.kind == VulnQuery.Kind.MODEL)
        }
}

enum class VulnFailure {
    /** The NVD takes a few questions per half minute from an app without a key. */
    LIMITED,

    /** No answer: no internet, or the NVD is down. */
    OFFLINE,
    UNREADABLE,
}

sealed interface VulnResult {
    data class Found(val answer: VulnAnswer) : VulnResult
    data class Failed(val failure: VulnFailure) : VulnResult
}

/** A page as it came over the network, or why there is none. */
sealed interface VulnPage {
    data class Text(val json: String) : VulnPage
    data class Failed(val failure: VulnFailure) : VulnPage
}

object Vulnerabilities {
    const val ENDPOINT = "https://services.nvd.nist.gov/rest/json/cves/2.0"

    /** Entries asked for at once; the NVD gives them oldest first. */
    const val PAGE = 100

    /** Entries kept of one answer. */
    const val KEPT = 30
    const val SUMMARY_LIMIT = 280

    /** Questions about one device: its model and up to three programs. */
    const val PER_DEVICE = 4

    // What to ask

    /**
     * The questions a device's own words allow, the model first. [maker] and [model] are what the scan learned of
     * the product (never a name a person gave it); [banners] are Server lines of its web, UPnP and RTSP services.
     */
    fun queries(maker: String?, model: String?, banners: List<String>): List<VulnQuery> {
        val found = mutableListOf<VulnQuery>()
        modelQuery(maker, model)?.let { found += it }
        for (banner in banners) {
            for (query in software(banner)) if (found.none { it.key == query.key }) found += query
        }
        return found.take(PER_DEVICE)
    }

    private val MODEL_BREAK = Regex("""[\s()\[\]"',;]+""")
    private val BARE_VERSION = Regex("""v?\d+(?:\.\d+)+""", RegexOption.IGNORE_CASE)

    /**
     * A model is asked about by the words of its name: every one of them has to be in an entry's text. A name
     * that is distinctive by itself («DCS-932L», «Archer AX21») goes alone, since entries spell makers in many
     * ways; a short or plain one («Giga», «AX21») needs the maker's brand in front, and is not asked without it.
     */
    fun modelQuery(maker: String?, model: String?): VulnQuery? {
        model ?: return null
        // «Archer C7 5.0»: a bare version is not in an entry's text as a word of the name.
        val name = model.split(MODEL_BREAK).filter { it.isNotEmpty() && !BARE_VERSION.matches(it) }.take(4).joinToString(" ")
        if (name.length < 3 || name.none { it.isLetter() }) return null
        val brand = maker?.let(::brand)
        val distinctive = name.any { it.isDigit() } && name.length >= 5
        if (brand != null && name.contains(brand, ignoreCase = true)) return VulnQuery(VulnQuery.Kind.MODEL, name)
        if (distinctive) return VulnQuery(VulnQuery.Kind.MODEL, name)
        brand ?: return null
        return VulnQuery(VulnQuery.Kind.MODEL, "$brand $name")
    }

    /** Words of a company's registered name that are not its brand. */
    private val COMPANY_WORDS = setOf(
        "inc", "incorporated", "co", "ltd", "limited", "corp", "corporation", "company", "llc", "gmbh", "ag", "sa", "sas", "bv",
        "sia", "plc", "oy", "ab", "srl", "spa", "kk", "pte", "pty", "technologies", "technology", "tech", "electronics",
        "electronic", "international", "intl", "communications", "communication", "digital", "systems", "networks", "trading",
        "group", "holdings", "industries", "industrial", "computer", "computers", "mobile", "devices", "broadband", "smart",
        "com", "the", "of", "branch", "hangzhou", "shenzhen", "zhejiang", "beijing", "shanghai", "guangzhou", "guangdong",
        "dongguan", "nanjing", "suzhou", "xiamen", "taiwan", "china",
    )

    /** Makers whose registered name is not what entries call them. */
    private val BRAND_NAMES = mapOf(
        "asustek" to "ASUS", "mikrotikls" to "MikroTik", "routerboard" to "MikroTik", "hewlett" to "HP", "hon" to "Foxconn",
        "tplink" to "TP-Link", "dlink" to "D-Link",
    )

    /**
     * The brand in a maker's name: «TP-LINK TECHNOLOGIES CO.,LTD.» is TP-LINK, «Hangzhou Hikvision Digital
     * Technology» is Hikvision.
     */
    fun brand(maker: String): String? {
        val first = maker.split(Regex("""[\s,.()]+"""))
            .firstOrNull { it.isNotEmpty() && it.lowercase() !in COMPANY_WORDS && it.any { c -> c.isLetter() } } ?: return null
        return BRAND_NAMES[first.lowercase()] ?: first.takeIf { it.length >= 2 }
    }

    /**
     * Programs whose name in a banner is known in the NVD's product dictionary: banner name, lowercased, to
     * dictionary name. Only these are asked about; a banner's other words («Linux/3.14», «UPnP/1.0») are not.
     */
    val PROGRAMS = mapOf(
        "lighttpd" to "lighttpd", "nginx" to "nginx", "apache" to "http_server", "microsoft-iis" to "internet_information_services",
        "miniupnpd" to "miniupnpd", "boa" to "boa", "mini_httpd" to "mini_httpd", "thttpd" to "thttpd",
        "goahead-webs" to "goahead", "goahead" to "goahead", "goahead-http" to "goahead",
        "rompager" to "rompager", "allegro-software-rompager" to "rompager", "php" to "php", "openssl" to "openssl",
        "jetty" to "jetty", "portable sdk for upnp devices" to "libupnp", "gsoap" to "gsoap",
        "openresty" to "openresty", "miniserv" to "webmin",
    )

    private val PROGRAM = Regex("""([A-Za-z][A-Za-z0-9_\-]*(?: [A-Za-z][A-Za-z0-9_\-]*)*)[/(]v?(\d+(?:\.\d+)+[A-Za-z0-9]*)""")

    /** The programs a banner names with a version: «Linux/3.14 UPnP/1.0 MiniUPnPd/1.9» gives MiniUPnPd 1.9. */
    fun software(banner: String): List<VulnQuery> {
        val found = mutableListOf<VulnQuery>()
        for (match in PROGRAM.findAll(banner)) {
            val named = match.groupValues[1]
            val version = match.groupValues[2].lowercase()
            // «UPnP/1.0, Portable SDK for UPnP devices/1.6.19»: the whole name first, then its last word.
            val shown = listOf(named, named.substringAfterLast(' ')).firstOrNull { it.lowercase() in PROGRAMS } ?: continue
            val product = PROGRAMS.getValue(shown.lowercase())
            if (found.none { it.product == product && it.version == version }) {
                found += VulnQuery(VulnQuery.Kind.SOFTWARE, "$shown $version", product, version)
            }
        }
        return found
    }

    // Reading the answer

    /** One page of the NVD's answer: how many entries there are in all, and the ones on this page as they came. */
    fun entries(json: String): Pair<Int, List<KnownVulnerability>>? {
        val root = runCatching { JSONObject(json) }.getOrNull() ?: return null
        if (!root.has("totalResults")) return null
        val list = root.optJSONArray("vulnerabilities") ?: return null
        val items = (0 until list.length()).mapNotNull { index -> list.optJSONObject(index)?.optJSONObject("cve")?.let(::entry) }
        return root.optInt("totalResults") to items
    }

    private fun entry(cve: JSONObject): KnownVulnerability? {
        val id = cve.optString("id").takeIf { it.startsWith("CVE-") } ?: return null
        // A withdrawn entry is not a vulnerability.
        if (cve.optString("vulnStatus").equals("rejected", ignoreCase = true)) return null
        val texts = cve.optJSONArray("descriptions")
        val all = (0 until (texts?.length() ?: 0)).mapNotNull { texts?.optJSONObject(it) }
        val english = all.firstOrNull { it.optString("lang") == "en" } ?: all.firstOrNull()
        var summary = (english?.optString("value") ?: "").split(Regex("""\s+""")).filter { it.isNotEmpty() }.joinToString(" ")
        if (summary.length > SUMMARY_LIMIT) summary = summary.take(SUMMARY_LIMIT - 1) + "…"
        val rating = cve.optJSONObject("metrics")?.let(::rating)
        return KnownVulnerability(
            id = id,
            published = cve.optString("published").take(10),
            score = rating?.first,
            severity = rating?.second ?: KnownVulnerability.Severity.UNKNOWN,
            exploitedSince = cve.optString("cisaExploitAdd").takeIf { it.isNotEmpty() },
            summary = summary,
        )
    }

    /** The newest kind of CVSS rating an entry has, the NVD's own («Primary») before a vendor's. */
    private fun rating(metrics: JSONObject): Pair<Double, KnownVulnerability.Severity>? {
        for (kind in listOf("cvssMetricV40", "cvssMetricV31", "cvssMetricV30", "cvssMetricV2")) {
            val list = metrics.optJSONArray(kind) ?: continue
            val all = (0 until list.length()).mapNotNull { list.optJSONObject(it) }
            val chosen = all.firstOrNull { it.optString("type") == "Primary" } ?: all.firstOrNull() ?: continue
            val data = chosen.optJSONObject("cvssData") ?: continue
            val score = data.optDouble("baseScore").takeIf { !it.isNaN() } ?: continue
            // Version 2 keeps the word outside the vector's data and has no «critical».
            val word = data.optString("baseSeverity").ifEmpty { chosen.optString("baseSeverity") }.lowercase()
            return score to severity(word, score)
        }
        return null
    }

    fun severity(word: String, score: Double): KnownVulnerability.Severity = when (word) {
        "critical" -> KnownVulnerability.Severity.CRITICAL
        "high" -> KnownVulnerability.Severity.HIGH
        "medium" -> KnownVulnerability.Severity.MEDIUM
        "low" -> KnownVulnerability.Severity.LOW
        else -> when {
            score >= 9 -> KnownVulnerability.Severity.CRITICAL
            score >= 7 -> KnownVulnerability.Severity.HIGH
            score >= 4 -> KnownVulnerability.Severity.MEDIUM
            score > 0 -> KnownVulnerability.Severity.LOW
            else -> KnownVulnerability.Severity.UNKNOWN
        }
    }

    /** The worst first: used in real attacks, then by rating, then the newest. */
    fun ranked(items: List<KnownVulnerability>): List<KnownVulnerability> = items.sortedWith(
        compareByDescending<KnownVulnerability> { it.exploited }.thenByDescending { it.score ?: -1.0 }
            .thenByDescending { it.published }.thenByDescending { it.id },
    )

    /** The answer made of the entries read (one page, or two when the newest are on a later one). */
    fun answer(query: VulnQuery, total: Int, items: List<KnownVulnerability>, now: Long): VulnAnswer {
        val unique = items.distinctBy { it.id }
        return VulnAnswer(
            query = query,
            total = maxOf(total, unique.size),
            read = unique.size,
            exploited = unique.count { it.exploited },
            serious = unique.count { it.severity >= KnownVulnerability.Severity.HIGH },
            items = ranked(unique).take(KEPT),
            askedAt = now,
        )
    }

    /** Where the page with the newest entries starts when the first page did not reach them; null when it did. */
    fun lastPageStart(total: Int, read: Int): Int? = if (total > read && read > 0) maxOf(read, total - PAGE) else null

    /**
     * Carries one question. The NVD gives entries oldest first, so when the first page does not hold them all, the
     * last one is read too: the oldest and the newest are known, and the count is of all.
     */
    suspend fun ask(query: VulnQuery, now: Long = System.currentTimeMillis(), fetch: suspend (String) -> VulnPage): VulnResult {
        val first = query.url() ?: return VulnResult.Failed(VulnFailure.UNREADABLE)
        return when (val page = fetch(first)) {
            is VulnPage.Failed -> VulnResult.Failed(page.failure)
            is VulnPage.Text -> {
                val (total, read) = entries(page.json) ?: return VulnResult.Failed(VulnFailure.UNREADABLE)
                var items = read
                val start = lastPageStart(total, read.size)
                if (start != null) {
                    val more = query.url(start)?.let { fetch(it) }
                    if (more is VulnPage.Text) entries(more.json)?.let { items = items + it.second }
                }
                VulnResult.Found(answer(query, total, items, now))
            }
        }
    }

    // Keeping answers

    fun encode(answers: Collection<VulnAnswer>): String = JSONArray(
        answers.map { answer ->
            JSONObject()
                .put("kind", answer.query.kind.name).put("label", answer.query.label)
                .put("product", answer.query.product ?: JSONObject.NULL).put("version", answer.query.version ?: JSONObject.NULL)
                .put("total", answer.total).put("read", answer.read).put("exploited", answer.exploited).put("serious", answer.serious)
                .put("askedAt", answer.askedAt)
                .put(
                    "items",
                    JSONArray(
                        answer.items.map { item ->
                            JSONObject().put("id", item.id).put("published", item.published)
                                .put("score", item.score ?: JSONObject.NULL).put("severity", item.severity.name)
                                .put("exploitedSince", item.exploitedSince ?: JSONObject.NULL).put("summary", item.summary)
                        },
                    ),
                )
        },
    ).toString()

    fun decode(text: String?): List<VulnAnswer> {
        val list = runCatching { JSONArray(text ?: return emptyList()) }.getOrNull() ?: return emptyList()
        return (0 until list.length()).mapNotNull { index ->
            val o = list.optJSONObject(index) ?: return@mapNotNull null
            val kind = runCatching { VulnQuery.Kind.valueOf(o.optString("kind")) }.getOrNull() ?: return@mapNotNull null
            fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key)
            val items = o.optJSONArray("items")
            VulnAnswer(
                query = VulnQuery(kind, o.optString("label"), o.text("product"), o.text("version")),
                total = o.optInt("total"), read = o.optInt("read"), exploited = o.optInt("exploited"), serious = o.optInt("serious"),
                items = (0 until (items?.length() ?: 0)).mapNotNull { at ->
                    val item = items?.optJSONObject(at) ?: return@mapNotNull null
                    KnownVulnerability(
                        id = item.optString("id"), published = item.optString("published"),
                        score = if (item.isNull("score")) null else item.optDouble("score"),
                        severity = runCatching { KnownVulnerability.Severity.valueOf(item.optString("severity")) }
                            .getOrDefault(KnownVulnerability.Severity.UNKNOWN),
                        exploitedSince = item.text("exploitedSince"), summary = item.optString("summary"),
                    )
                },
                askedAt = o.optLong("askedAt"),
            )
        }
    }
}

/**
 * The NVD's answers the app has, by question: a device's screen and its ✨ summary read them from here. Kept across
 * launches, so a summary made tomorrow still knows what was found. Mirrors VulnerabilityShelf.swift.
 */
class VulnerabilityShelf(private val store: TextStore = MemoryTextStore(), private val onChange: () -> Unit = {}) {
    @Volatile var answers: Map<String, VulnAnswer> = Vulnerabilities.decode(store.read(KEY)).associateBy { it.query.key }
        private set

    @Volatile var asking: Set<String> = emptySet()
        private set

    @Volatile var failed: Map<String, VulnFailure> = emptyMap()
        private set

    fun isAsking(queries: List<VulnQuery>): Boolean = queries.any { it.key in asking }

    /** Asks what is not answered yet, one question after another; [again] asks everything anew. */
    suspend fun lookUp(queries: List<VulnQuery>, again: Boolean = false, now: Long = System.currentTimeMillis(), ask: suspend (VulnQuery) -> VulnResult) {
        val wanted = queries.filter { (again || it.key !in answers) && it.key !in asking }
        if (wanted.isEmpty()) return
        asking = asking + wanted.map { it.key }
        onChange()
        for (query in wanted) {
            when (val result = ask(query)) {
                is VulnResult.Found -> {
                    answers = answers + (query.key to result.answer.copy(askedAt = now))
                    failed = failed - query.key
                }
                is VulnResult.Failed -> failed = failed + (query.key to result.failure)
            }
            asking = asking - query.key
            onChange()
        }
        save()
    }

    private fun save() {
        val newest = answers.values.sortedWith(compareByDescending<VulnAnswer> { it.askedAt }.thenByDescending { it.query.key }).take(LIMIT)
        if (newest.size < answers.size) answers = newest.associateBy { it.query.key }
        store.write(KEY, Vulnerabilities.encode(newest))
    }

    companion object {
        /** Answers kept; the oldest go first. */
        const val LIMIT = 40
        const val KEY = "vulnerabilities"
    }
}
