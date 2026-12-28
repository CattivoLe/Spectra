package cattivole.spectra

import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.LanIdentity
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.RtspService
import cattivole.spectra.core.StayCoverage
import cattivole.spectra.core.StayFacts
import cattivole.spectra.core.StayHost
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayRules
import cattivole.spectra.core.SubnetInfo
import cattivole.spectra.platform.LanScanner
import cattivole.spectra.platform.StayLine
import cattivole.spectra.platform.StayScan
import cattivole.spectra.platform.StaySweep
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Whom the gentle scan asks and what. Mirrors the iOS `StayScanTests`. */
@OptIn(ExperimentalCoroutinesApi::class)
class StayScanTest {
    private fun subnet(prefix: Int, ip: String = "192.0.2.77", gateway: String? = "192.0.2.1") = SubnetInfo(ip, prefix, gateway, "wlan0")

    /** A made-up network that writes down everything that was sent to it. */
    private class Line(private val open: Map<String, Set<Int>> = emptyMap()) : StayScan.Line {
        val tried = mutableListOf<Pair<String, Int>>()
        val asked = mutableListOf<String>()
        var troubles: suspend () -> StayReason? = { null }
        var refuses: (String) -> Boolean = { false }

        /** Those that say nothing the first time. */
        var sleepy = emptySet<Pair<String, Int>>()
        var everybody = emptyMap<String, List<LanIdentity.Ssdp>>()
        var one = emptyMap<String, List<LanIdentity.Ssdp>>()
        var descriptions = emptyMap<String, String>()
        var mdns = LanScanner.Announced()
        var macs = emptyMap<String, MacAddress>()

        override suspend fun trouble() = troubles()
        override suspend fun connect(targets: List<Pair<String, Int>>): List<Boolean?> {
            val before = tried.toSet()
            tried += targets
            delay(1500)
            return targets.map { (ip, port) ->
                when {
                    ip to port in sleepy && ip to port !in before -> null
                    port in open[ip].orEmpty() -> true
                    ip in open || refuses(ip) -> false
                    else -> null
                }
            }
        }
        override suspend fun searchEverybody() = everybody
        override suspend fun search(ip: String) = one[ip].orEmpty().also { asked += "ssdp $ip" }
        var slowness = 0L
        var pageTakes = 0L
        override suspend fun description(location: String): String? {
            asked += "get $location"
            delay(slowness)
            return descriptions[location]
        }
        override suspend fun announced() = mdns
        override suspend fun rtsp(ip: String, port: Int): RtspService? {
            asked += "rtsp $ip:$port"
            return RtspService(port, null, "OPTIONS").takeIf { ip.endsWith(".20") }
        }
        override suspend fun page(ip: String, port: Int): HttpBanner? {
            delay(pageTakes)
            asked += "page $ip:$port"
            return HttpBanner(port, port == 443, 200, null, null, "Example", null)
        }
        override suspend fun hardwareAddresses() = macs
    }

    private fun scan(line: Line, info: SubnetInfo = subnet(24)): Pair<StayReason?, StaySweep> {
        var last = StaySweep()
        var reason: StayReason? = null
        runTest { reason = StayScan(line) { last = it }.run(info) }
        return reason to last
    }

    // Coverage

    /** AC-10. */
    @Test
    fun coverage24() {
        val all = StayCoverage(subnet(24))
        assertEquals(254, all.total)
        assertEquals((1..254).map { "192.0.2.$it" }, all.hosts)
    }

    @Test
    fun coverage22IsWhole() {
        val all = StayCoverage(subnet(22))
        assertEquals(1022 to 1022, all.total to all.hosts.size)
        assertEquals("192.0.0.1" to "192.0.3.254", all.hosts.first() to all.hosts.last())
    }

    @Test
    fun coverage21IsTheBlockAroundThePhone() {
        val all = StayCoverage(subnet(21, "198.51.100.9"))
        assertEquals(2046 to 1022, all.total to all.hosts.size)
        assertEquals("198.51.100.1" to "198.51.103.254", all.hosts.first() to all.hosts.last())
    }

    @Test
    fun coverage16IsTheBlockAroundThePhone() {
        val all = StayCoverage(subnet(16, "198.51.255.200"))
        assertEquals(65534 to 1022, all.total to all.hosts.size)
        assertEquals("198.51.252.1" to "198.51.255.254", all.hosts.first() to all.hosts.last())
    }

    @Test
    fun coverage31IsNobody() {
        val all = StayCoverage(subnet(31))
        assertEquals(0 to 0, all.total to all.hosts.size)
        assertEquals(2, StayCoverage(subnet(30)).hosts.size)
    }

    // What is sent

    /** AC-6. */
    @Test
    fun onlyThePortsOfTheList() {
        assertEquals(listOf(80, 443, 554, 7000, 8000, 8080, 8554, 62078), StayScan.ports)
        for (closed in listOf(23, 137, 445, 5555)) assertFalse(closed in StayScan.ports)
        val line = Line(mapOf("192.0.2.20" to setOf(80, 554)))
        assertNull(scan(line).first)
        assertEquals(StayScan.ports.toSet(), line.tried.map { it.second }.toSet())
        assertEquals((1..254).map { "192.0.2.$it" }.toSet() - "192.0.2.77", line.tried.map { it.first }.toSet())
        val times = line.tried.groupingBy { it }.eachCount()
        assertEquals(2, times["192.0.2.30" to 80])
        // Those that took or refused are not asked again.
        assertTrue(StayScan.ports.all { times["192.0.2.20" to it] == 1 })
    }

    /** AC-6. */
    @Test
    fun onlyTheOpenPortsAreAskedMore() {
        val line = Line(mapOf("192.0.2.20" to setOf(80, 554, 7000, 62078), "192.0.2.21" to setOf(443, 8000, 8080, 8554), "192.0.2.22" to emptySet()))
        scan(line)
        assertEquals(
            setOf(
                "rtsp 192.0.2.20:554", "ssdp 192.0.2.20", "page 192.0.2.20:80",
                "rtsp 192.0.2.21:8554", "ssdp 192.0.2.21", "page 192.0.2.21:443", "page 192.0.2.21:8000", "page 192.0.2.21:8080",
                "ssdp 192.0.2.22",
            ),
            line.asked.toSet(),
        )
        assertEquals(line.asked.size, line.asked.toSet().size)
    }

    /** AC-6: `OPTIONS` alone, and no password. */
    @Test
    fun rtspIsOnlyAskedWhatItCanDo() {
        val question = LanIdentity.rtspOptions().decodeToString()
        assertTrue(question.startsWith("OPTIONS "))
        for (word in listOf("DESCRIBE", "SETUP", "PLAY", "Authorization")) assertFalse(word in question)
    }

    /** AC-6. */
    @Test
    fun aDescriptionIsReadFromTheDeviceItself() {
        assertTrue(StayScan.mayAsk("http://192.0.2.20:49152/desc.xml", "192.0.2.20"))
        assertFalse(StayScan.mayAsk("http://192.0.2.21/desc.xml", "192.0.2.20"))
        assertFalse(StayScan.mayAsk("http://example.com/desc.xml", "192.0.2.20"))
        for (port in listOf(23, 137, 445, 5555)) assertFalse(StayScan.mayAsk("http://192.0.2.20:$port/", "192.0.2.20"))
        // A device may name any port at all, and a number that is none must do no harm.
        for (port in listOf("0", "65536", "99999", "4294967376", "99999999999999999999", "-5")) {
            assertFalse(port, StayScan.mayAsk("http://192.0.2.20:$port/a.xml", "192.0.2.20"))
            assertFalse(port, LanIdentity.locationIsOnHost("http://192.0.2.20:$port/a.xml", "192.0.2.20"))
        }
        for (address in listOf("http://192.0.2.20/a.xml", "http://192.0.2.20:1/a.xml", "http://192.0.2.20:65535/a.xml")) {
            assertTrue(address, StayScan.mayAsk(address, "192.0.2.20"))
        }
        val odd = Line().apply { everybody = mapOf("192.0.2.20" to listOf(LanIdentity.Ssdp("http://192.0.2.20:99999/a.xml", null, null))) }
        assertNull(scan(odd).first)
        assertTrue(odd.asked.none { it.startsWith("get") })
        val reply = { url: String -> listOf(LanIdentity.Ssdp(url, null, null)) }
        val line = Line().apply { everybody = mapOf("192.0.2.40" to reply("http://192.0.2.41/a.xml"), "203.0.113.9" to reply("http://203.0.113.9/a.xml")) }
        val (_, sweep) = scan(line)
        assertTrue(line.asked.none { it.startsWith("get") })
        assertEquals(listOf("192.0.2.40"), sweep.hosts.map { it.ip })
    }

    // What is found

    @Test
    fun aCameraIsFoundByItsAnswers() {
        val url = "http://192.0.2.20:49152/desc.xml"
        val line = Line(mapOf("192.0.2.1" to setOf(80), "192.0.2.20" to setOf(554))).apply {
            one = mapOf("192.0.2.20" to listOf(LanIdentity.Ssdp(url, null, null)))
            descriptions = mapOf(
                url to "<root><device><deviceType>urn:schemas-upnp-org:device:DigitalSecurityCamera:1</deviceType>" +
                    "<friendlyName>IPCAM Example</friendlyName></device></root>",
            )
        }
        val (reason, sweep) = scan(line)
        assertNull(reason)
        assertEquals(listOf(254, 254, 254), listOf(sweep.swept, sweep.total, sweep.planned))
        val camera = sweep.hosts.single { it.ip == "192.0.2.20" }
        assertEquals(listOf("rtsp", "upnpCamera", "cameraName"), StayRules.signs(camera).map { it.code })
        assertTrue(sweep.hosts.single { it.ip == "192.0.2.1" }.isRouter)
        assertEquals(1, StayRules.neighbours(sweep.hosts))
    }

    /** A port that said nothing is tried again even on a device that has answered on another one. */
    @Test
    fun sleepyPortAnswersTheSecondTime() {
        val line = Line(mapOf("192.0.2.20" to setOf(80, 554))).apply { sleepy = setOf("192.0.2.20" to 554) }
        val sweep = scan(line).second
        assertEquals(2, line.tried.count { it == "192.0.2.20" to 554 })
        assertEquals(1, line.tried.count { it == "192.0.2.20" to 80 })
        assertTrue(sweep.hosts.single().hasRtsp)
    }

    private fun described(type: String) = "<root><device><deviceType>urn:schemas-upnp-org:device:$type:1</deviceType></device></root>"

    /** A recorder may describe several devices: four are read at most, and the camera among them is the one that counts. */
    @Test
    fun theCameraAmongTheDescriptionsCounts() {
        fun type(cameraAt: Int): Pair<String?, Int> {
            val urls = (1..6).map { "http://192.0.2.20:49152/$it.xml" }
            val line = Line(mapOf("192.0.2.20" to setOf(80))).apply {
                one = mapOf("192.0.2.20" to urls.map { LanIdentity.Ssdp(it, null, null) })
                descriptions = urls.withIndex().associate { (index, url) -> url to described(if (index + 1 == cameraAt) "DigitalSecurityCamera" else "Basic") }
            }
            val sweep = scan(line).second
            return sweep.hosts.single().upnpType to line.asked.count { it.startsWith("get") }
        }
        assertEquals("DigitalSecurityCamera" to 4, type(4))
        assertEquals("DigitalSecurityCamera" to 2, type(2))
        assertEquals("Basic" to 4, type(5))
    }

    /** No description, or none that can be read: the answer to the search says itself what answers. */
    @Test
    fun theTypeWithoutADescription() {
        val camera = "urn:schemas-upnp-org:device:DigitalSecurityCamera:1"
        fun answers(vararg types: String, location: String? = null) = types.map { LanIdentity.Ssdp(location, null, it) }
        fun host(set: Line.() -> Unit) = scan(Line(mapOf("192.0.2.20" to setOf(80))).apply(set)).second.hosts.single()
        val all = answers("upnp:rootdevice", "uuid:00000000-0000-4000-8000-000000000001", "urn:schemas-upnp-org:service:Media:1", "urn:schemas-upnp-org:device:Basic:1", camera)
        for (host in listOf(host { one = mapOf("192.0.2.20" to all) }, host { everybody = mapOf("192.0.2.20" to all) })) {
            assertEquals("DigitalSecurityCamera", host.upnpType)
            assertEquals(listOf("upnpCamera"), StayRules.signs(host).map { it.code })
        }
        assertNull(host { one = mapOf("192.0.2.20" to all.take(3)) }.upnpType)
        // It is asked about, but nothing comes; or it stands on another device.
        for (url in listOf("http://192.0.2.20/a.xml", "http://192.0.2.99/a.xml", "http://192.0.2.20:99999/a.xml")) {
            assertEquals("DigitalSecurityCamera", host { one = mapOf("192.0.2.20" to answers(camera, location = url)) }.upnpType)
        }
        // A description says more, also when it is read only the second time.
        val url = "http://192.0.2.20/b.xml"
        val read = host {
            everybody = mapOf("192.0.2.20" to answers("urn:schemas-upnp-org:device:Basic:1"))
            one = mapOf("192.0.2.20" to answers("urn:schemas-upnp-org:device:Basic:1", location = url))
            descriptions = mapOf(url to described("MediaRenderer"))
        }
        assertEquals("MediaRenderer", read.upnpType)
    }

    /** What a device answers the search with, and what stands in its descriptions; every video port answers. */
    private fun upnp(types: List<String>, vararg pages: String) = scan(
        Line(mapOf("192.0.2.20" to setOf(554))).apply {
            val urls = pages.indices.map { "http://192.0.2.20/$it.xml" }
            one = mapOf(
                "192.0.2.20" to types.map { LanIdentity.Ssdp(null, null, "urn:schemas-upnp-org:device:$it:1") } + urls.map { LanIdentity.Ssdp(it, null, "upnp:rootdevice") },
            )
            descriptions = urls.zip(pages).toMap()
        },
    ).second.hosts.single()

    private fun weight(host: StayHost) = StayRules.findings(StayFacts(listOf(host))).single().weight

    /** Without a description the first type that is no camera's tells what the device is, and the camera's is the sign. */
    @Test
    fun theKindWithoutADescription() {
        for (types in listOf(listOf("BinaryLight", "DigitalSecurityCamera"), listOf("DigitalSecurityCamera", "BinaryLight", "MediaRenderer"))) {
            val host = upnp(types)
            assertEquals(listOf("rtsp", "upnpCamera"), StayRules.signs(host).map { it.code })
            assertEquals(DeviceArt.HUB, host.kind)
        }
        val renderer = upnp(listOf("MediaRenderer", "DigitalSecurityCamera"))
        // Speakers are renderers, too: without a maker or a name this type alone makes nothing a television, as everywhere in the app.
        assertEquals("camera" to "look", StayRules.findings(StayFacts(listOf(renderer))).single().let { it.kind to it.weight })
    }

    /** It is there and names no type: an ordinary one is not taken from the answer to the search, a camera's is. */
    @Test
    fun aDescriptionWithoutAType() {
        val page = "<root><device><friendlyName>Hall</friendlyName></device></root>"
        val host = upnp(listOf("MediaRenderer"), page)
        assertNull(host.upnpType)
        assertEquals("Hall" to "look", host.name to weight(host))
        assertEquals(DeviceArt.UNKNOWN, upnp(listOf("BinaryLight"), page).kind)
        assertEquals("DigitalSecurityCamera", upnp(listOf("BinaryLight", "DigitalSecurityCamera"), page).upnpType)
    }

    /** One that says nothing is none: the next is read, and without a next the answer to the search counts. */
    @Test
    fun anEmptyDescriptionIsNone() {
        val empty = "<root><device></device></root>"
        val next = upnp(listOf("BinaryLight"), empty, "<root><device><deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType><friendlyName>Hall</friendlyName></device></root>")
        assertEquals("Hall" to "MediaRenderer", next.name to next.upnpType)
        assertEquals("BinaryLight", upnp(listOf("BinaryLight"), empty).upnpType)
    }

    /** A camera may be built into something else, which is what the description is about. No other type is taken from there. */
    @Test
    fun aCameraInsideAnotherDevice() {
        val url = "http://192.0.2.20/a.xml"
        fun host(vararg types: String, toEverybody: Boolean = false) = scan(
            Line(mapOf("192.0.2.20" to setOf(80))).apply {
                val replies = mapOf("192.0.2.20" to types.map { LanIdentity.Ssdp(url, null, "urn:schemas-upnp-org:$it:1") })
                if (toEverybody) everybody = replies else one = replies
                descriptions = mapOf(url to "<root><device><deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType><friendlyName>Living Room TV</friendlyName></device></root>")
            },
        ).second.hosts.single()
        for (toEverybody in listOf(false, true)) {
            val inside = host("device:MediaRenderer", "device:DigitalSecurityCamera", toEverybody = toEverybody)
            assertEquals(listOf("upnpCamera"), StayRules.signs(inside).map { it.code })
            // What it is built into is still known.
            assertEquals("Living Room TV" to DeviceArt.TV, inside.name to inside.kind)
        }
        assertEquals("MediaRenderer", host("device:Basic").upnpType)
        assertEquals("MediaRenderer", host("service:DigitalSecurityCameraStillImage").upnpType)
    }

    @Test
    fun aNeighbourTableEntryIsNoAnswer() {
        val mac = MacAddress.parse("AA:BB:CC:00:00:01")!!
        val (_, sweep) = scan(Line().apply { macs = mapOf("192.0.2.50" to mac) })
        assertEquals(listOf(false), sweep.hosts.map { it.answered })
        assertEquals(0, StayRules.neighbours(sweep.hosts))
    }

    @Test
    fun whoAnnouncesItselfIsThere() {
        val (_, sweep) = scan(Line().apply { mdns = LanScanner.Announced(names = mapOf("192.0.2.60" to listOf("webcam.local"))) })
        assertEquals(1, StayRules.neighbours(sweep.hosts))
        assertEquals(listOf("cameraName"), StayRules.signs(sweep.hosts.single()).map { it.code })
    }

    /** AC-9: hundreds of made-up devices are not asked one by one, but the one that speaks for itself is. */
    @Test
    fun aNetworkThatAnswersForAllIsNotQuestioned() {
        val line = Line().apply {
            refuses = { true }
            mdns = LanScanner.Announced(names = mapOf("192.0.2.60" to listOf("webcam.local")))
        }
        val (_, sweep) = scan(line)
        assertEquals(StayReason.ANSWERS_FOR_ALL, StayRules.missed(sweep.asked, sweep.hosts, vpn = false, trouble = null))
        assertEquals(listOf("ssdp 192.0.2.60"), line.asked)
    }

    /** A few open video ports stand out even there. Seventeen are the same crowd again. */
    @Test
    fun aFewVideoPortsAreAskedAboutInSuchANetwork() {
        fun asked(count: Int): List<String> {
            val line = Line((20 until 20 + count).associate { "192.0.2.$it" to setOf(554) }).apply { refuses = { true } }
            val (reason, sweep) = scan(line)
            assertNull(reason)
            assertEquals(StayReason.ANSWERS_FOR_ALL, StayRules.missed(sweep.asked, sweep.hosts, vpn = false, trouble = null))
            if (count <= 16) assertEquals(listOf("rtsp"), StayRules.signs(sweep.hosts.single { it.ip == "192.0.2.20" }).map { it.code })
            return line.asked
        }
        assertEquals((20..35).map { "rtsp 192.0.2.$it:554" }.toSet(), asked(16).toSet())
        assertEquals(emptyList<String>(), asked(17))
    }

    /** The phone's own address is in neither of the two numbers. */
    @Test
    fun aSmallNetworkThatAnswersForAll() {
        val small = subnet(28, "192.0.2.5")
        val all = scan(Line().apply { refuses = { true } }, small).second
        assertEquals(14 to 13, all.swept to all.asked)
        assertEquals(StayReason.ANSWERS_FOR_ALL, StayRules.missed(all.asked, all.hosts, vpn = false, trouble = null))
        val butTwo = scan(Line().apply { refuses = { it != "192.0.2.13" && it != "192.0.2.14" } }, small).second
        assertNull(StayRules.missed(butTwo.asked, butTwo.hosts, vpn = false, trouble = null))
    }

    /** The router's second address is no neighbour, a camera there is. */
    @Test
    fun aLoneNeighbourWhereRoutersStand() {
        fun missed(ip: String, port: Int = 80): StayReason? {
            val sweep = scan(Line(mapOf("192.0.2.1" to setOf(80), ip to setOf(port)))).second
            return StayRules.missed(sweep.asked, sweep.hosts, vpn = false, trouble = null)
        }
        assertEquals(StayReason.NO_NEIGHBOURS, missed("192.0.2.254"))
        assertNull(missed("192.0.2.253"))
        assertNull(scan(Line(mapOf("192.0.2.254" to setOf(80), "192.0.2.9" to setOf(80)))).second.let { StayRules.missed(it.asked, it.hosts, false, null) })
        val line = Line(mapOf("192.0.2.254" to setOf(554))).apply { mdns = LanScanner.Announced(names = mapOf("192.0.2.254" to listOf("ipcam.local"))) }
        val camera = scan(line).second
        assertNull(StayRules.missed(camera.asked, camera.hosts, vpn = false, trouble = null))
    }

    /** Android did not name the router: the only one that answers is most likely it. */
    @Test
    fun oneAnswerWithoutAKnownRouterIsTheRouter() {
        fun seen(vararg open: Pair<String, Set<Int>>, gateway: String? = null) =
            StayRules.neighbours(scan(Line(mapOf(*open)), subnet(24, gateway = gateway)).second.hosts)
        val lone = "192.0.2.100" to setOf(80)
        assertEquals(0, seen(lone))
        assertEquals(1, seen(lone, gateway = "192.0.2.1"))
        assertEquals(2, seen(lone, "192.0.2.30" to setOf(80)))
        // Something speaks for a camera.
        val line = Line(mapOf(lone)).apply { mdns = LanScanner.Announced(names = mapOf("192.0.2.100" to listOf("ipcam.local"))) }
        assertEquals(1, StayRules.neighbours(scan(line, subnet(24, gateway = null)).second.hosts))
    }

    @Test
    fun theEdgesAreThoseOfTheWholeSubnet() {
        assertEquals(setOf("192.0.2.1", "192.0.2.254"), StayCoverage(subnet(24)).edges)
        assertEquals(setOf("198.51.0.1", "198.51.255.254"), StayCoverage(subnet(16, "198.51.100.9")).edges)
        assertEquals(emptySet<String>(), StayCoverage(subnet(31)).edges)
    }

    /** At the very edge the phone's own announcement must not make up the majority. */
    @Test
    fun thePhoneIsNotAmongThoseThatAnswered() {
        val neighbours = (100..225).map { "192.0.2.$it" }
        val line = Line(neighbours.associateWith { setOf(554) }).apply {
            mdns = LanScanner.Announced(names = mapOf("192.0.2.77" to listOf("phone.local")))
        }
        val (_, sweep) = scan(line)
        assertNull(StayRules.missed(sweep.asked, sweep.hosts, vpn = false, trouble = null))
        assertEquals(neighbours.toSet(), line.asked.filter { it.startsWith("rtsp") }.map { it.removePrefix("rtsp ").removeSuffix(":554") }.toSet())
    }

    /** Dozens of slow descriptions are read side by side, or the scan would run out of its time. */
    @Test
    fun slowDescriptionsDoNotAddUp() {
        val line = Line().apply {
            slowness = 2000
            everybody = (1..60).associate { "192.0.2.$it" to listOf(LanIdentity.Ssdp("http://192.0.2.$it/a.xml", null, null)) }
        }
        var took = 0L
        runTest {
            StayScan(line) { }.run(subnet(24))
            took = testScheduler.currentTime
        }
        assertTrue("$took", took < 30_000)
        assertTrue((1..60).all { "get http://192.0.2.$it/a.xml" in line.asked })
    }

    // What stops it

    /** AC-14, AC-5. */
    @Test
    fun nothingIsSentOnAnotherNetwork() {
        val line = Line().apply { troubles = { StayReason.NETWORK_CHANGED } }
        val (reason, sweep) = scan(line)
        assertEquals(StayReason.NETWORK_CHANGED, reason)
        assertTrue(line.tried.isEmpty() && line.asked.isEmpty())
        assertEquals(0, sweep.swept)
    }

    @Test
    fun theNetworkIsLookedAtBeforeEveryBatch() {
        val line = Line()
        line.troubles = { StayReason.NETWORK_CHANGED.takeIf { line.tried.isNotEmpty() } }
        assertEquals(StayReason.NETWORK_CHANGED, scan(line).first)
        assertEquals(64, line.tried.map { it.first }.toSet().size)
    }

    /** A VPN that comes up while the devices are being asked makes them silent: that is no "nothing found". */
    @Test
    fun theLastLookIsAfterAllQuestions() {
        for (trouble in listOf(StayReason.VPN, StayReason.NETWORK_CHANGED)) {
            val line = Line(mapOf("192.0.2.20" to setOf(80, 554)))
            line.troubles = { trouble.takeIf { "page 192.0.2.20:80" in line.asked } }
            line.pageTakes = 60_000
            assertEquals(trouble, scan(line).first)
        }
    }

    /** Back on the same network is still another connection: what was asked in between has gone nowhere. */
    @Test
    fun aConnectionThatWasLostAndCameBack() = runTest {
        var same: Boolean? = true
        fun line() = StayLine { same }
        val net = "192.0.2.0/24"
        line().run {
            assertNull(trouble(1, net))
            assertNull(trouble(1, net))
            assertEquals(StayReason.NO_ANSWER, trouble(2, net))
            // It does not become the new one by being looked at again.
            assertEquals(StayReason.NO_ANSWER, trouble(2, net))
        }
        line().run {
            assertNull(trouble(1, net))
            assertEquals(StayReason.NO_ANSWER, trouble(null, null))
            assertEquals(StayReason.NETWORK_CHANGED, trouble(1, "198.51.100.0/24"))
            same = false
            assertEquals(StayReason.NETWORK_CHANGED, trouble(2, net))
        }
        // The system does not say: neither the same nor another.
        same = null
        assertEquals(StayReason.NO_ANSWER, line().trouble(1, net))
        same = false
        // Consent was given about another network, or there is none to begin with.
        assertEquals(StayReason.NETWORK_CHANGED, line().trouble(1, net))
        assertEquals(StayReason.NETWORK_CHANGED, line().trouble(null, null))
    }

    /** What was found before that is not lost. */
    @Test
    fun aLostConnectionKeepsWhatWasFound() {
        val line = Line(mapOf("192.0.2.20" to setOf(554)))
        val began = StayLine { true }
        line.troubles = { began.trouble(if ("rtsp 192.0.2.20:554" in line.asked) 2 else 1, "192.0.2.0/24") }
        val (reason, sweep) = scan(line)
        assertEquals(StayReason.NO_ANSWER, reason)
        assertTrue(sweep.hosts.single { it.ip == "192.0.2.20" }.hasRtsp)
    }

    /** AC-10. */
    @Test
    fun aLargeNetworkIsAskedInPart() {
        val line = Line(mapOf("198.51.100.20" to setOf(80)))
        val (reason, sweep) = scan(line, subnet(16, "198.51.100.9", "198.51.0.1"))
        assertNull(reason)
        assertEquals(1022 to 65534, sweep.swept to sweep.total)
        assertNull(StayRules.missed(sweep.asked, sweep.hosts, vpn = false, trouble = null))
    }
}
