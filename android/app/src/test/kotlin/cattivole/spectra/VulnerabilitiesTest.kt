package cattivole.spectra

import cattivole.spectra.assistant.AssistantCards
import cattivole.spectra.assistant.AssistantSnapshot
import cattivole.spectra.assistant.CardRisk
import cattivole.spectra.assistant.CardWeb
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.KnownVulnerability
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanProfile
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.UPnPIdentity
import cattivole.spectra.core.VulnAnswer
import cattivole.spectra.core.VulnFailure
import cattivole.spectra.core.VulnPage
import cattivole.spectra.core.VulnQuery
import cattivole.spectra.core.VulnResult
import cattivole.spectra.core.Vulnerabilities
import cattivole.spectra.core.VulnerabilityShelf
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Locale

/** What the NVD is asked about a device and how its answer is read. The same cases as VulnerabilitiesTests.swift. */
class VulnerabilitiesTest {
    private val original = Locale.getDefault()
    private val now = 1_800_000_000_000L

    @Before
    fun english() = Locale.setDefault(Locale.ENGLISH)

    @After
    fun restore() = Locale.setDefault(original)

    private fun model(label: String) = VulnQuery(VulnQuery.Kind.MODEL, label)
    private val program = VulnQuery(VulnQuery.Kind.SOFTWARE, "lighttpd 1.4.35", "lighttpd", "1.4.35")

    // What is asked

    @Test
    fun aDistinctiveModelGoesAlone() {
        assertEquals("DCS-932L", Vulnerabilities.modelQuery("D-Link Corporation", "DCS-932L")?.label)
        assertEquals("Archer AX21", Vulnerabilities.modelQuery(null, "Archer AX21")?.label)
    }

    @Test
    fun aShortOrPlainModelNeedsItsBrand() {
        assertEquals("TP-LINK AX21", Vulnerabilities.modelQuery("TP-LINK TECHNOLOGIES CO.,LTD.", "AX21")?.label)
        assertEquals("Google Chromecast", Vulnerabilities.modelQuery("Google Inc.", "Chromecast")?.label)
        assertNull(Vulnerabilities.modelQuery(null, "AX21"))
        assertNull(Vulnerabilities.modelQuery(null, "Chromecast"))
        // The brand is not said twice.
        assertEquals("Keenetic Giga", Vulnerabilities.modelQuery("Keenetic Limited", "Keenetic Giga")?.label)
    }

    @Test
    fun aBareVersionAndPunctuationAreNotWordsOfAModel() {
        assertEquals("Archer C7", Vulnerabilities.modelQuery("TP-Link", "Archer C7 5.0")?.label)
        assertEquals("RT-AC68U", Vulnerabilities.modelQuery(null, "RT-AC68U (v3.0)")?.label)
        assertNull(Vulnerabilities.modelQuery("ASUS", "1.0"))
        assertNull(Vulnerabilities.modelQuery("ASUS", null))
        // No more than four words go out.
        assertEquals("Smart TV 4K Series", Vulnerabilities.modelQuery(null, "Smart TV 4K Series 7 Ultra Edition")?.label)
    }

    @Test
    fun theBrandIsTakenOutOfACompanyName() {
        assertEquals("TP-LINK", Vulnerabilities.brand("TP-LINK TECHNOLOGIES CO.,LTD."))
        assertEquals("Hikvision", Vulnerabilities.brand("Hangzhou Hikvision Digital Technology Co.,Ltd."))
        assertEquals("ASUS", Vulnerabilities.brand("ASUSTek COMPUTER INC."))
        assertEquals("Dahua", Vulnerabilities.brand("Zhejiang Dahua Technology Co., Ltd."))
        assertEquals("MikroTik", Vulnerabilities.brand("Routerboard.com"))
        assertNull(Vulnerabilities.brand("Co., Ltd."))
    }

    @Test
    fun onlyKnownProgramsWithAVersionAreAsked() {
        val upnp = Vulnerabilities.software("Linux/3.14 UPnP/1.0 MiniUPnPd/1.9")
        assertEquals(listOf("MiniUPnPd 1.9"), upnp.map { it.label })
        assertEquals("miniupnpd", upnp.first().product)
        assertEquals("1.9", upnp.first().version)
        assertEquals(listOf("http_server", "php"), Vulnerabilities.software("Apache/2.4.29 (Ubuntu) PHP/5.6.40").map { it.product })
        assertEquals(
            listOf("Portable SDK for UPnP devices 1.6.19"),
            Vulnerabilities.software("UPnP/1.0, Portable SDK for UPnP devices/1.6.19").map { it.label },
        )
        assertEquals("0.94.14rc21", Vulnerabilities.software("Boa/0.94.14rc21").first().version)
        assertEquals("1.19", Vulnerabilities.software("mini_httpd/1.19 19dec2003").first().version)
        assertEquals("9.4.11", Vulnerabilities.software("Jetty(9.4.11.v20180605)").first().version)
        assertEquals("internet_information_services", Vulnerabilities.software("Microsoft-IIS/7.5").first().product)
        // No version, an unknown program, a protocol: nothing to ask.
        assertTrue(Vulnerabilities.software("nginx").isEmpty())
        assertTrue(Vulnerabilities.software("Hikvision-Webs/3.0 Linux/3.14 UPnP/1.0 DLNADOC/1.50").isEmpty())
        assertTrue(Vulnerabilities.software("lighttpd/1").isEmpty())
    }

    @Test
    fun theModelComesFirstAndNothingIsAskedTwice() {
        val asked = Vulnerabilities.queries(
            "D-Link", "DCS-932L",
            listOf("lighttpd/1.4.35", "lighttpd/1.4.35", "Linux/2.6 UPnP/1.0 MiniUPnPd/1.9", "PHP/5.6.40", "OpenSSL/1.0.2k"),
        )
        assertEquals(listOf("DCS-932L", "lighttpd 1.4.35", "MiniUPnPd 1.9", "PHP 5.6.40"), asked.map { it.label })
        assertTrue(Vulnerabilities.queries(null, null, listOf("Webs")).isEmpty())
    }

    @Test
    fun theAddressOfAQuestion() {
        assertEquals(
            "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=TP-LINK%20AX21&resultsPerPage=100&startIndex=0",
            model("TP-LINK AX21").url(),
        )
        assertEquals(
            "https://services.nvd.nist.gov/rest/json/cves/2.0?virtualMatchString=cpe%3A2.3%3A*%3A*%3Alighttpd%3A1.4.35&resultsPerPage=100&startIndex=100",
            program.url(start = 100),
        )
        assertNull(VulnQuery(VulnQuery.Kind.SOFTWARE, "x").url())
    }

    @Test
    fun aDeviceIsAskedAboutByItsProductNotByItsOwner() {
        val profile = LanProfile(
            upnp = UPnPIdentity(friendlyName = "Alex's camera", manufacturer = "D-Link", model = "DCS-932L", server = "Linux/2.6 UPnP/1.0 MiniUPnPd/1.9"),
            banners = listOf(HttpBanner(80, false, 200, "lighttpd/1.4.35", null, "Alex's camera", "home")),
        )
        val device = LanDevice("192.168.1.20", hostnames = listOf("alexs-camera"), profile = profile)
        val asked = CardWeb.vulnerabilityQueries(device)
        assertEquals(listOf("DCS-932L", "MiniUPnPd 1.9", "lighttpd 1.4.35"), asked.map { it.label })
        val sent = asked.mapNotNull { it.url() }.joinToString(" ")
        assertFalse(sent.contains("Alex") || sent.contains("192.168") || sent.contains("home"))
        // The phone itself is not asked about.
        assertTrue(CardWeb.vulnerabilityQueries(LanDevice("192.168.1.5", isLocalDevice = true, profile = profile)).isEmpty())
    }

    // Reading the answer

    private fun entry(
        id: String, published: String = "2020-01-02T10:00:00.000", status: String = "Analyzed",
        metrics: String = "{}", exploited: String? = null, text: String = "A flaw.",
    ): String {
        val kev = exploited?.let { ", \"cisaExploitAdd\": \"$it\"" } ?: ""
        return """{"cve": {"id": "$id", "published": "$published", "vulnStatus": "$status"$kev,
          "descriptions": [{"lang": "es", "value": "Un fallo."}, {"lang": "en", "value": "$text"}], "metrics": $metrics}}"""
    }

    private fun page(total: Int, entries: List<String>) =
        """{"resultsPerPage": ${entries.size}, "startIndex": 0, "totalResults": $total, "vulnerabilities": [${entries.joinToString(",")}]}"""

    private val v31 = """{"cvssMetricV31": [{"type": "Secondary", "cvssData": {"baseScore": 5.0, "baseSeverity": "MEDIUM"}}, {"type": "Primary", "cvssData": {"baseScore": 9.8, "baseSeverity": "CRITICAL"}}], "cvssMetricV2": [{"type": "Primary", "cvssData": {"baseScore": 7.5}, "baseSeverity": "HIGH"}]}"""
    private val v2 = """{"cvssMetricV2": [{"type": "Primary", "cvssData": {"baseScore": 3.3}, "baseSeverity": "LOW"}], "ssvcV203": [{"source": "x", "ssvcData": {}}]}"""
    private val v40 = """{"cvssMetricV40": [{"type": "Secondary", "cvssData": {"baseScore": 8.7, "baseSeverity": "HIGH"}}], "cvssMetricV31": [{"type": "Secondary", "cvssData": {"baseScore": 8.8, "baseSeverity": "HIGH"}}]}"""

    @Test
    fun anEntryIsReadWithItsNewestRating() {
        val json = page(
            5,
            listOf(
                entry("CVE-2019-11072", published = "2019-04-10T22:29:00.267", metrics = v31, text = "lighttpd before 1.4.54\\n has a   signed integer overflow."),
                entry("CVE-2012-4046", metrics = v2),
                entry("CVE-2025-4841", metrics = v40, exploited = "2025-06-01"),
                entry("CVE-2021-0001", status = "Rejected"),
                entry("CVE-2024-37606", metrics = """{"ssvcV203": [{"source": "x", "ssvcData": {}}]}"""),
            ),
        )
        val (total, items) = Vulnerabilities.entries(json)!!
        assertEquals(5, total)
        assertEquals(listOf("CVE-2019-11072", "CVE-2012-4046", "CVE-2025-4841", "CVE-2024-37606"), items.map { it.id })
        val first = items[0]
        assertEquals(9.8, first.score!!, 0.0)
        assertEquals(KnownVulnerability.Severity.CRITICAL, first.severity)
        assertEquals("2019-04-10", first.published)
        assertEquals("2019", first.year)
        assertEquals("lighttpd before 1.4.54 has a signed integer overflow.", first.summary)
        assertFalse(first.exploited)
        assertEquals("https://nvd.nist.gov/vuln/detail/CVE-2019-11072", first.page)
        assertEquals(KnownVulnerability.Severity.LOW, items[1].severity)
        assertEquals(3.3, items[1].score!!, 0.0)
        assertEquals(8.7, items[2].score!!, 0.0)
        assertEquals("2025-06-01", items[2].exploitedSince)
        assertNull(items[3].score)
        assertEquals(KnownVulnerability.Severity.UNKNOWN, items[3].severity)
        assertNull(Vulnerabilities.entries("<html>"))
        assertNull(Vulnerabilities.entries("{}"))
    }

    @Test
    fun aLongDescriptionIsCut() {
        val items = Vulnerabilities.entries(page(1, listOf(entry("CVE-2020-1", text = "word ".repeat(200)))))!!.second
        assertEquals(Vulnerabilities.SUMMARY_LIMIT, items[0].summary.length)
        assertTrue(items[0].summary.endsWith("…"))
    }

    private fun item(id: String, score: Double?, published: String = "2020-01-01", exploited: Boolean = false) = KnownVulnerability(
        id, published, score, score?.let { Vulnerabilities.severity("", it) } ?: KnownVulnerability.Severity.UNKNOWN,
        if (exploited) "2024-01-01" else null, "A flaw.",
    )

    @Test
    fun theWorstComeFirst() {
        val ranked = Vulnerabilities.ranked(
            listOf(item("CVE-1", 9.8), item("CVE-2", 5.0, exploited = true), item("CVE-3", null), item("CVE-4", 9.8, published = "2024-05-05"), item("CVE-5", 7.0)),
        )
        assertEquals(listOf("CVE-2", "CVE-4", "CVE-1", "CVE-5", "CVE-3"), ranked.map { it.id })
    }

    @Test
    fun anAnswerCountsWhatWasRead() {
        val many = (0 until 40).map { item("CVE-2020-$it", if (it < 6) 8.0 else 4.0, exploited = it == 3) } + item("CVE-2020-3", 8.0)
        val answer = Vulnerabilities.answer(model("DCS-932L"), 250, many, now)
        assertEquals(250, answer.total)
        assertEquals(40, answer.read)
        assertEquals(1, answer.exploited)
        assertEquals(6, answer.serious)
        assertEquals(Vulnerabilities.KEPT, answer.items.size)
        assertEquals("CVE-2020-3", answer.worst?.id)
        // The NVD's count can lag behind a page it has just sent.
        assertEquals(1, Vulnerabilities.answer(model("DCS-932L"), 0, listOf(item("CVE-1", 1.0)), now).total)
        assertEquals(KnownVulnerability.Severity.CRITICAL, Vulnerabilities.severity("", 9.0))
        assertEquals(KnownVulnerability.Severity.UNKNOWN, Vulnerabilities.severity("", 0.0))
    }

    @Test
    fun theNewestPageIsReadWhenTheFirstDoesNotReachIt() {
        assertNull(Vulnerabilities.lastPageStart(100, 100))
        assertNull(Vulnerabilities.lastPageStart(12, 12))
        assertEquals(100, Vulnerabilities.lastPageStart(120, 100))
        assertEquals(150, Vulnerabilities.lastPageStart(250, 100))
        assertNull(Vulnerabilities.lastPageStart(250, 0))
    }

    @Test
    fun aLongAnswerTakesTwoRequests() = runBlocking {
        val asked = mutableListOf<String>()
        val old = (0 until 100).map { entry("CVE-2010-$it", metrics = v2) }
        val new = listOf(entry("CVE-2026-7", metrics = v31, exploited = "2026-02-02"))
        val result = Vulnerabilities.ask(model("DCS-932L"), now) { url ->
            asked += url
            VulnPage.Text(page(101, if (url.endsWith("startIndex=0")) old else new))
        }
        val answer = (result as VulnResult.Found).answer
        assertEquals(2, asked.size)
        assertTrue(asked[1].endsWith("startIndex=100"))
        assertEquals(101, answer.total)
        assertEquals(101, answer.read)
        assertEquals("CVE-2026-7", answer.worst?.id)
        assertEquals(1, answer.exploited)
    }

    @Test
    fun noAnswerIsAFailureNotAnEmptyResult() = runBlocking {
        assertEquals(VulnResult.Failed(VulnFailure.LIMITED), Vulnerabilities.ask(model("DCS-932L")) { VulnPage.Failed(VulnFailure.LIMITED) })
        assertEquals(VulnResult.Failed(VulnFailure.UNREADABLE), Vulnerabilities.ask(model("DCS-932L")) { VulnPage.Text("Request forbidden") })
    }

    // The shelf

    @Test
    fun theShelfKeepsAnswersAndAsksOnlyWhatIsMissing() = runBlocking {
        val store = MemoryTextStore()
        var changes = 0
        val shelf = VulnerabilityShelf(store) { changes += 1 }
        val camera = model("DCS-932L")
        val calls = mutableListOf<String>()
        val found = Vulnerabilities.answer(camera, 2, listOf(item("CVE-1", 9.8), item("CVE-2", 5.0, exploited = true)), now)
        shelf.lookUp(listOf(camera, program), now = now) { query ->
            calls += query.label
            if (query.kind == VulnQuery.Kind.MODEL) VulnResult.Found(found) else VulnResult.Failed(VulnFailure.LIMITED)
        }
        assertEquals(listOf("DCS-932L", "lighttpd 1.4.35"), calls)
        assertEquals(2, shelf.answers[camera.key]?.total)
        assertNull(shelf.answers[program.key])
        assertEquals(VulnFailure.LIMITED, shelf.failed[program.key])
        assertTrue(shelf.asking.isEmpty())
        assertTrue(changes >= 3)
        // The second time only the unanswered question goes out; «again» asks both.
        shelf.lookUp(listOf(camera, program), now = now) { query ->
            calls += query.label
            VulnResult.Found(Vulnerabilities.answer(query, 0, emptyList(), now))
        }
        assertEquals(3, calls.size)
        assertNull(shelf.failed[program.key])
        shelf.lookUp(listOf(camera, program), again = true, now = now) { query ->
            calls += query.label
            VulnResult.Failed(VulnFailure.OFFLINE)
        }
        assertEquals(5, calls.size)
        // A failed second try does not erase what was known.
        assertEquals(2, shelf.answers[camera.key]?.total)
        // The next launch reads the same answers.
        val reopened = VulnerabilityShelf(store)
        assertEquals(shelf.answers[camera.key], reopened.answers[camera.key])
        assertEquals(0, reopened.answers[program.key]?.total)
        assertEquals(program, reopened.answers[program.key]?.query)
    }

    // The card

    @Test
    fun aProgramUsedInAttacksIsAnAlarmAndAModelAWarning() {
        val router = model("Archer AX21")
        val attacked = listOf(item("CVE-2023-1389", 8.8, exploited = true), item("CVE-2023-2", 6.0))
        val found = AssistantCards.vulnerabilityFindings(
            listOf(
                Vulnerabilities.answer(router, 5, attacked, now),
                Vulnerabilities.answer(program, 3, attacked, now),
                Vulnerabilities.answer(program, 3, listOf(item("CVE-2019-11072", 9.8)), now),
                Vulnerabilities.answer(program, 1, listOf(item("CVE-2019-1", 4.0)), now),
                Vulnerabilities.answer(router, 0, emptyList(), now),
            ),
        )
        assertEquals(listOf(CardRisk.WARNING, CardRisk.CRITICAL, CardRisk.WARNING, CardRisk.INFO, CardRisk.INFO), found.map { it.risk })
        assertTrue(found[0].text.contains("CVE-2023-1389") && found[0].text.contains("Archer AX21") && found[0].text.contains("5"))
        assertTrue(found[2].text.contains("9.8") && found[2].text.contains("CVE-2019-11072"))
        assertTrue(AssistantCards.vulnerabilityFindings(emptyList<VulnAnswer>()).isEmpty())
    }

    @Test
    fun theCardOffersTheLookupUntilItIsAnswered() {
        val host = AssistantSnapshot.Host(ip = "192.168.1.20", name = "camera", portsScanned = true, allPortsScanned = true, unasked = listOf("DCS-932L"))
        val before = AssistantCards.host(AssistantSnapshot(hosts = listOf(host)), "192.168.1.20", now)
        assertTrue(before.steps.any { it.tool == "look_up_vulnerabilities" && it.call.contains("192.168.1.20") })
        assertFalse(before.data.contains("NVD"))

        val answer = Vulnerabilities.answer(model("DCS-932L"), 12, listOf(item("CVE-2025-4841", 8.7, published = "2025-05-17")), now)
        val known = host.copy(unasked = emptyList(), vulnerabilities = listOf(answer))
        val after = AssistantCards.host(AssistantSnapshot(hosts = listOf(known)), "192.168.1.20", now)
        assertFalse(after.steps.any { it.tool == "look_up_vulnerabilities" })
        assertTrue(after.findings.any { it.risk == CardRisk.WARNING && it.text.contains("DCS-932L") })
        assertTrue(after.data.contains("Model \"DCS-932L\", entries that name it: 12 entries, 1 of them read"))
        assertTrue(after.data.contains("CVE-2025-4841 (8.7, 2025): A flaw."))
        assertTrue(after.data.contains("depends on its firmware version"))
    }
}
