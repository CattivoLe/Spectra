package cattivole.spectra

import cattivole.spectra.assistant.AssistantActions
import cattivole.spectra.assistant.AssistantCardRunner
import cattivole.spectra.assistant.AssistantCards
import cattivole.spectra.assistant.AssistantSnapshot
import cattivole.spectra.assistant.CaptureDigest
import cattivole.spectra.assistant.CardAction
import cattivole.spectra.assistant.CardCheck
import cattivole.spectra.assistant.CardFinding
import cattivole.spectra.assistant.CardPrompts
import cattivole.spectra.assistant.CardRisk
import cattivole.spectra.assistant.CardSubject
import cattivole.spectra.assistant.CardSubjects
import cattivole.spectra.core.CaptureAnalysis
import cattivole.spectra.core.CaptureSummary
import cattivole.spectra.core.Conversation
import cattivole.spectra.core.NamedCount
import cattivole.spectra.core.Talker
import cattivole.spectra.core.TrafficFlow
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Locale

/** Summary cards: findings and buttons built by the app's own rules, how a card is saved, and its narrow prompts. */
class AssistantCardsTest {
    private val original = Locale.getDefault()
    private val now = 1_800_000_000_000L

    @Before
    fun english() = Locale.setDefault(Locale.ENGLISH)

    @After
    fun restore() = Locale.setDefault(original)

    private val router = AssistantSnapshot.Host(
        ip = "192.168.1.1", mac = "AA:BB:CC:00:00:01", name = "Keenetic", maker = "Keenetic", isGateway = true,
        portsScanned = true, ports = listOf("23 Telnet", "80 HTTP"),
        risks = listOf("Telnet (High risk)"), portRisks = listOf(AssistantSnapshot.PortRiskItem("Telnet: clear-text login", high = true)),
    )
    private val camera = AssistantSnapshot.Host(ip = "192.168.1.64", name = "IPC", maker = "Hikvision", isNew = true)
    private val phone = AssistantSnapshot.Host(ip = "192.168.1.20", name = "This phone", isThisPhone = true)

    private fun calls(steps: List<cattivole.spectra.assistant.CardStep>) = steps.map { it.call }

    /** Every step must be a call the actions can run as it is. */
    private fun assertRunnable(steps: List<cattivole.spectra.assistant.CardStep>) {
        for (step in steps) {
            assertNotNull(step.call, AssistantActions.Name.of(step.tool))
            if (step.call.startsWith("{")) JSONObject(step.call)
            assertTrue(step.label, step.label.isNotBlank() && !step.label.endsWith("?"))
        }
    }

    // MARK: - LAN

    @Test
    fun aHostWithARiskyPortLeadsItsCard() {
        val facts = AssistantCards.host(AssistantSnapshot(hosts = listOf(router, camera)), "192.168.1.1", now)
        assertEquals(CardRisk.CRITICAL, facts.findings.first().risk)
        assertTrue(facts.findings.first().text.contains("Telnet"))
        assertTrue(facts.findings.any { it.text.contains("router") })
        // Already scanned: the next scan goes deeper, and the router's forwarding table is worth a look.
        assertEquals(
            listOf("""{"tool": "scan_ports", "host": "192.168.1.1", "text": "all"}""", "check_port_forwarding"),
            calls(facts.steps),
        )
        assertRunnable(facts.steps)
        // Only this host goes to the short summary; the neighbours wait for the deep analysis.
        assertTrue(facts.data.contains("192.168.1.1"))
        assertFalse(facts.data.contains("192.168.1.64"))
        assertTrue(facts.deepData.contains("192.168.1.64"))
    }

    @Test
    fun aHostWithEveryPortCheckedIsNotOfferedTheSameScan() {
        // Seen on the phone: all ports scanned, then ✨ still offered «Scan every port».
        val fryer = camera.copy(isNew = false, portsScanned = true, allPortsScanned = true, ports = listOf("54321 miIO (UDP)"))
        val facts = AssistantCards.host(AssistantSnapshot(hosts = listOf(fryer)), fryer.ip, now)
        assertTrue(facts.steps.none { it.tool == AssistantActions.Name.SCAN_PORTS.raw })
        assertTrue(facts.findings.any { it.text.contains("All 65535 ports checked") })
        val empty = fryer.copy(ports = emptyList())
        val quiet = AssistantCards.host(AssistantSnapshot(hosts = listOf(empty)), empty.ip, now)
        assertTrue(quiet.findings.any { it.text.contains("none is open") })
        assertTrue(quiet.steps.isEmpty())
    }

    @Test
    fun anUnscannedHostOffersAPortScan() {
        val facts = AssistantCards.host(AssistantSnapshot(hosts = listOf(router, camera)), "192.168.1.64", now)
        assertEquals(CardRisk.WARNING, facts.findings.first().risk) // New on the network.
        assertTrue(facts.findings.any { it.risk == CardRisk.INFO && it.text.contains("Ports have not been checked") })
        assertEquals(listOf("""{"tool": "scan_ports", "host": "192.168.1.64"}"""), calls(facts.steps))
        assertEquals("IPC · Hikvision · 192.168.1.64", facts.title)
    }

    @Test
    fun aSuspiciousMarkIsCriticalAndAQuietHostIsFine() {
        val marked = camera.copy(trust = "suspicious", isNew = false)
        assertEquals(CardRisk.CRITICAL, AssistantCards.host(AssistantSnapshot(hosts = listOf(marked)), marked.ip, now).findings.first().risk)
        val quiet = camera.copy(isNew = false, portsScanned = true, trust = "trusted")
        val facts = AssistantCards.host(AssistantSnapshot(hosts = listOf(quiet)), quiet.ip, now)
        assertEquals(CardRisk.OK, AssistantCards.worst(facts.findings))
    }

    @Test
    fun aHostThatIsGoneAsksForANewScan() {
        val facts = AssistantCards.host(AssistantSnapshot(hosts = listOf(router)), "192.168.1.99", now)
        assertEquals(listOf(CardRisk.INFO), facts.findings.map { it.risk })
        assertEquals(listOf("scan_lan"), calls(facts.steps))
    }

    @Test
    fun theNetworkCardRanksEveryHostAndTheConnection() {
        val link = AssistantSnapshot.Link(checkedAt = now, intercepted = true, exposedPorts = listOf(8080))
        val facts = AssistantCards.lan(AssistantSnapshot(hosts = listOf(camera, router, phone), link = link, networkLabel = "Home"), now)
        val risks = facts.findings.map { it.risk }
        assertEquals(risks.sortedBy { it.ordinal }, risks)
        assertEquals(3, facts.findings.count { it.risk == CardRisk.CRITICAL }) // Interception, open port, Telnet.
        assertTrue(facts.findings.any { it.risk == CardRisk.WARNING && it.text.startsWith("IPC (192.168.1.64)") })
        assertTrue(facts.findings.none { it.text.contains("This phone") })
        assertTrue(facts.findings.any { it.text.contains("Devices on Home: 3") })
        assertTrue(facts.steps.size <= 3)
        assertTrue("check_port_forwarding" in calls(facts.steps))
        assertRunnable(facts.steps)
    }

    @Test
    fun anUnscannedNetworkStartsWithAScan() {
        val facts = AssistantCards.lan(AssistantSnapshot(), now)
        assertEquals(listOf("scan_lan", "check_connection"), calls(facts.steps))
        assertTrue(facts.findings.single().text.contains("not been scanned"))
    }

    @Test
    fun theForwardingCheckBecomesAFindingAndIsNotOfferedAgain() {
        val before = AssistantCards.host(AssistantSnapshot(hosts = listOf(router)), router.ip, now)
        assertTrue("check_port_forwarding" in calls(before.steps))

        val open = router.copy(forwarding = AssistantSnapshot.Forwarding(true, listOf("TCP 8080 → 192.168.1.64:80")))
        val after = AssistantCards.host(AssistantSnapshot(hosts = listOf(open)), router.ip, now)
        assertTrue(after.findings.any { it.risk == CardRisk.WARNING && it.text.contains("TCP 8080 → 192.168.1.64:80") })
        assertFalse("check_port_forwarding" in calls(after.steps))
        val lan = AssistantCards.lan(AssistantSnapshot(hosts = listOf(open, camera)), now)
        assertFalse("check_port_forwarding" in calls(lan.steps))
        assertTrue(lan.findings.any { it.text.contains("8080") })

        val closed = router.copy(forwarding = AssistantSnapshot.Forwarding(true, emptyList()))
        assertTrue(AssistantCards.host(AssistantSnapshot(hosts = listOf(closed)), router.ip, now).findings.any { it.risk == CardRisk.OK && it.text.contains("forwards no ports") })
        val off = router.copy(forwarding = AssistantSnapshot.Forwarding(false, emptyList()))
        assertTrue(AssistantCards.host(AssistantSnapshot(hosts = listOf(off)), router.ip, now).findings.any { it.risk == CardRisk.OK && it.text.contains("UPnP") })
    }

    // MARK: - Wi‑Fi

    private val home = AssistantSnapshot.Wifi("Home", "AA:BB:CC:00:00:10", -50, 6, "2.4 GHz", "WPA2", isCurrent = true)

    @Test
    fun encryptionIsRanked() {
        assertEquals(CardRisk.CRITICAL, AssistantCards.securityLevel("Open", isOwn = true))
        assertEquals(CardRisk.CRITICAL, AssistantCards.securityLevel("WEP", isOwn = true))
        assertEquals(CardRisk.WARNING, AssistantCards.securityLevel("WPA", isOwn = true))
        assertEquals(CardRisk.INFO, AssistantCards.securityLevel("WPA/WPA2", isOwn = true))
        assertEquals(CardRisk.OK, AssistantCards.securityLevel("WPA2", isOwn = true))
        assertEquals(CardRisk.OK, AssistantCards.securityLevel("WPA3", isOwn = true))
        assertEquals(CardRisk.INFO, AssistantCards.securityLevel("Other", isOwn = true))
    }

    @Test
    fun aNetworkCardTakesOnlyItsOwnThreats() {
        val twin = AssistantSnapshot.Finding("critical", "Possible evil twin", "\"Home\" is broadcast by 2 access points", listOf("aa:bb:cc:00:00:10"))
        val elsewhere = AssistantSnapshot.Finding("warning", "Steady data stream", "\"Cafe\" moves data", listOf("11:22:33:44:55:66"))
        val crowd = (1..4).map { AssistantSnapshot.Wifi("N$it", "00:00:00:00:00:0$it", -70, 6, "2.4 GHz", "WPA2") }
        val s = AssistantSnapshot(wifi = listOf(home) + crowd, findings = listOf(twin, elsewhere), sensorConnected = true)
        val facts = AssistantCards.wifi(s, home.bssid, now)
        assertEquals(CardRisk.CRITICAL, facts.findings.first().risk)
        assertTrue(facts.findings.first().text.startsWith("Possible evil twin"))
        assertTrue(facts.findings.none { it.text.contains("Cafe") })
        assertTrue(facts.findings.any { it.risk == CardRisk.OK && it.text.contains("WPA2") })
        assertTrue(facts.findings.any { it.text.contains("Channel 6 is crowded") })
        assertEquals("""{"tool": "capture_pcap", "bssid": "AA:BB:CC:00:00:10"}""", facts.steps.first().call)
        assertRunnable(facts.steps)
        assertFalse(facts.data.contains("Cafe"))
    }

    @Test
    fun anOpenNetworkWithoutTheSensorCannotBeCaptured() {
        val open = home.copy(security = "Open")
        val facts = AssistantCards.wifi(AssistantSnapshot(wifi = listOf(open)), open.bssid, now)
        // A neighbour's network cannot be fixed; one's own can.
        assertEquals(CardRisk.WARNING, facts.findings.first().risk)
        val mine = AssistantCards.wifi(AssistantSnapshot(wifi = listOf(open.copy(isOwn = true))), open.bssid, now)
        assertEquals(CardRisk.CRITICAL, mine.findings.first().risk)
        assertTrue(facts.findings.any { it.text.contains("Without the sensor") })
        assertEquals(listOf("scan_wifi"), calls(facts.steps))
    }

    // MARK: - Bluetooth

    private val tag = AssistantSnapshot.Bluetooth(
        "AirTag", company = "Apple", rssi = -48, minutesNearby = 25, tracker = "Find My tag", trackerLevel = "alert", away = true,
        address = "C4:00:00:00:00:01",
    )
    private val speaker = AssistantSnapshot.Bluetooth("Momentum 3", company = "Sennheiser", rssi = -62, address = "C4:00:00:00:00:02")

    @Test
    fun aTrackerAwayFromItsOwnerIsCritical() {
        val facts = AssistantCards.bluetooth(AssistantSnapshot(bluetooth = listOf(tag, speaker)), "c4:00:00:00:00:01", now)
        assertEquals(CardRisk.CRITICAL, facts.findings.first().risk)
        assertTrue(facts.findings.first().text.contains("25 min"))
        assertTrue(facts.findings.any { it.text.contains("very close") })
        assertFalse(facts.data.contains("Momentum"))
    }

    @Test
    fun aTrackerReadsInTheReadersWordsWithoutADoubleFullStop() {
        Locale.setDefault(Locale.forLanguageTag("ru"))
        val apple = tag.copy(company = "Apple, Inc.", trackerLevel = "watch")
        val facts = AssistantCards.bluetooth(AssistantSnapshot(bluetooth = listOf(apple)), apple.address, now)
        assertTrue(facts.findings.joinToString { it.text }, facts.findings.first().text.startsWith("Метка Find My"))
        assertTrue(facts.findings.any { it.text.endsWith("Apple, Inc.") })
        assertTrue(facts.findings.none { it.text.contains("..") })
        // A tag that cannot say whether its owner is near is not called lost.
        val unsure = AssistantCards.bluetooth(AssistantSnapshot(bluetooth = listOf(apple.copy(away = null))), apple.address, now).findings
        assertTrue(unsure.none { it.risk == CardRisk.CRITICAL || it.risk == CardRisk.WARNING })
        assertTrue(unsure.any { it.text.contains("близко ли владелец, не сообщает") })
    }

    @Test
    fun aDeviceIsOfferedForAReadUntilItIsRead() {
        val before = AssistantCards.bluetooth(AssistantSnapshot(bluetooth = listOf(speaker)), speaker.address, now)
        assertEquals("""{"tool": "connect_bluetooth", "text": "Momentum 3"}""", before.steps.first().call)
        assertRunnable(before.steps)
        val read = AssistantSnapshot(
            bluetooth = listOf(speaker),
            gatt = "GATT of Momentum 3: Battery 80%",
            gattAddress = speaker.address,
            gattItems = listOf(AssistantSnapshot.GattItem("Battery Service", "Battery Level", "80%", writable = false, vendor = false)),
        )
        val after = AssistantCards.bluetooth(read, speaker.address, now)
        assertEquals(listOf("scan_bluetooth"), calls(after.steps))
        assertTrue(after.findings.any { it.risk == CardRisk.OK })
        assertTrue(after.data.contains("Battery 80%"))
        // Another device's read never rides along.
        val other = AssistantCards.bluetooth(read.copy(bluetooth = listOf(speaker, tag)), tag.address, now)
        assertFalse(other.data.contains("Battery"))
    }

    @Test
    fun aGattReadIsTakenApartItemByItem() {
        val items = listOf(
            AssistantSnapshot.GattItem("74EC2172-0BAD-4D01-8F77-997B2BE0722A", "4F860002-943B-49EF-BED4-2F730304427A", null, writable = true, vendor = true),
            AssistantSnapshot.GattItem("74EC2172-0BAD-4D01-8F77-997B2BE0722A", "4F860003-943B-49EF-BED4-2F730304427A", "0x0102", writable = false, vendor = true),
            AssistantSnapshot.GattItem("Device Information", "Model Number String", "A2187", writable = false, vendor = false),
            AssistantSnapshot.GattItem("Battery Service", "Battery Level", "60%", writable = false, vendor = false),
        )
        val found = AssistantCards.gattFindings(items)
        assertEquals(CardRisk.WARNING, found.first().risk)
        assertTrue(found.first().text.startsWith("1 of the maker's own characteristics accept writes"))
        // Standard values first: they say what the device is.
        assertEquals(listOf("Model Number String: A2187", "Battery Level: 60%", "4F860003-943B-49EF-BED4-2F730304427A: 0x0102"), found.filter { it.risk == CardRisk.INFO }.map { it.text })
        assertTrue(found.last().text.contains("3 services, 4 characteristics"))
        assertEquals(listOf(CardRisk.INFO), AssistantCards.gattFindings(emptyList()).map { it.risk })

        val tag = AssistantSnapshot(bluetooth = listOf(speaker), gatt = "GATT text", gattAddress = speaker.address, gattItems = items)
        val facts = AssistantCards.bluetooth(tag, speaker.address, now)
        assertEquals(CardRisk.WARNING, facts.findings.first().risk)
        assertTrue(facts.findings.any { it.text == "Model Number String: A2187" })
    }

    // MARK: - Traffic and captures

    private fun flow(id: Long, host: String, tls: Boolean, request: String? = null) =
        TrafficFlow(id, "TCP", "10.0.0.2", 40000, "93.184.216.34", if (tls) 443 else 80, host, request, "Browser", tls, 500, 5000, 0, 1000, true)

    @Test
    fun plainHttpIsAWarning() {
        val facts = AssistantCards.traffic(listOf(flow(1, "example.com", tls = false, request = "GET /"), flow(2, "api.example.org", tls = true)), "Current recording", "digest")
        assertEquals(CardRisk.WARNING, facts.findings.first().risk)
        assertTrue(facts.findings.first().text.contains("example.com"))
        assertTrue(facts.findings.none { it.risk == CardRisk.OK })
        assertTrue(facts.steps.isEmpty())
        val clean = AssistantCards.traffic(listOf(flow(2, "api.example.org", tls = true)), "Current recording", "digest")
        assertTrue(clean.findings.any { it.risk == CardRisk.OK })
        assertEquals(CardRisk.INFO, AssistantCards.traffic(emptyList(), "x", "d").findings.single().risk)
    }

    private fun capture(apps: List<NamedCount>, packets: Int = 500) = CaptureAnalysis(
        "pcap",
        CaptureSummary(packets, 1000, 1000, 0.0, 6.0, listOf("802.11 radiotap"), emptyList(), apps, listOf(Talker("AA:BB:CC:00:00:10", 300, 600)), emptyList()),
        emptyList(),
        false,
    )

    @Test
    fun aDeauthBurstInACaptureIsCritical() {
        val burst = AssistantCards.capture(capture(listOf(NamedCount("beacon", 400), NamedCount("deauth", 40))), "Home", "digest")
        assertEquals(CardRisk.CRITICAL, burst.findings.first().risk)
        val few = AssistantCards.capture(capture(listOf(NamedCount("deauth", 2))), "Home", "digest")
        assertEquals(CardRisk.WARNING, few.findings.first().risk)
        val quiet = AssistantCards.capture(capture(listOf(NamedCount("beacon", 400))), "Home", "digest")
        assertEquals(CardRisk.OK, quiet.findings.last().risk)
        assertTrue(quiet.findings.any { it.text.contains("500 packets over 6 s") })
        assertEquals(CardRisk.INFO, AssistantCards.capture(capture(emptyList(), packets = 0), "Empty", "d").findings.single().risk)
    }

    @Test
    fun everyoneIsNotADevice() {
        val everyone = "FF:FF:FF:FF:FF:FF"
        val phone = Talker("AA:BB:CC:00:00:10", 300, 600)
        val summary = CaptureSummary(
            500, 1000, 1000, 0.0, 6.0, listOf("802.11 radiotap"), emptyList(), listOf(NamedCount("beacon", 400)),
            listOf(Talker(everyone, 400, 9000), phone), listOf(Conversation(phone.endpoint, everyone, 400, 9000)),
        )
        val analysis = CaptureAnalysis("pcap", summary, emptyList(), false)
        val text = CaptureDigest.text(analysis, "Home", "taken by the Spectra sensor")
        assertFalse(text.contains("FF:FF:FF"))
        assertTrue(text.contains("Sent to everyone at once (broadcast and multicast), which is normal: 400 pkt."))
        assertTrue(text.contains("${phone.endpoint} ↔ everyone (not a device) 400 pkt"))
        val findings = AssistantCards.capture(analysis, "Home", "digest").findings.map { it.text }
        assertTrue(findings.any { phone.endpoint in it })
        assertFalse(findings.any { "FF:FF" in it })
        for (address in listOf(everyone, "01:00:5e:00:00:fb", "33:33:00:00:00:01", "224.0.0.251", "239.255.255.250", "255.255.255.255", "ff02::fb")) {
            assertTrue(address, CaptureDigest.isGroup(address))
        }
        for (address in listOf("02:11:22:33:44:55", "50:C7:BF:1E:00:A0", "192.168.1.255", "10.0.0.5", "fe80::1", "2001:db8::ff", "")) {
            assertFalse(address, CaptureDigest.isGroup(address))
        }
    }

    // MARK: - Ranking, saving, prompts

    @Test
    fun findingsAreRankedDedupedAndCapped() {
        val many = (1..12).map { CardFinding(if (it % 3 == 0) CardRisk.CRITICAL else CardRisk.INFO, "finding $it") } + CardFinding(CardRisk.INFO, "finding 1")
        val ranked = AssistantCards.ranked(many)
        assertEquals(AssistantCards.MAX_FINDINGS, ranked.size)
        assertEquals(listOf("finding 3", "finding 6", "finding 9", "finding 12"), ranked.take(4).map { it.text })
        assertEquals(ranked.map { it.text }.toSet().size, ranked.size)
    }

    @Test
    fun aSavedCardReadsBackTheSame() {
        val findings = listOf(CardFinding(CardRisk.CRITICAL, "Telnet: clear-text login"), CardFinding(CardRisk.OK, "WPA2"))
        val text = AssistantCards.render("Keenetic · 192.168.1.1", findings)
        assertEquals("Keenetic · 192.168.1.1" to findings, AssistantCards.parse(text))
        assertNull(AssistantCards.parse("Just a question from an old chat"))
        for (subject in listOf(CardSubject.Lan, CardSubject.Host("192.168.1.1"), CardSubject.Bluetooth("C4:00:00:00:00:01"), CardSubject.Wifi("AA:BB:CC:00:00:10"), CardSubject.Traffic, CardSubject.Capture)) {
            val encoded = CardSubjects.encode(subject)
            assertTrue(CardSubjects.isCard(encoded))
            assertEquals(subject, CardSubjects.decode(encoded))
        }
        assertFalse(CardSubjects.isCard(""))
        assertNull(CardSubjects.decode("You are a helpful assistant"))
    }

    @Test
    fun savedTextsKeepTheirActionInEitherLanguage() {
        assertEquals(CardAction.DEEP to "Long text", AssistantCardRunner.savedText("**Deep analysis**\n\nLong text"))
        Locale.setDefault(Locale.forLanguageTag("ru"))
        val russian = "**${CardAction.DETAILS.heading}**\n\nТекст"
        assertNotEquals("**More detail**\n\nТекст", russian)
        assertEquals(CardAction.DETAILS to "Текст", AssistantCardRunner.savedText(russian))
        // Saved in English, read after the app switched to Russian.
        assertEquals(CardAction.SUMMARY to "Words", AssistantCardRunner.savedText("**In plain words**\n\nWords"))
        assertEquals(null to "Сканировать порты", AssistantCardRunner.savedText("✓ Сканировать порты"))
    }

    @Test
    fun everyActionAndSubjectGetsItsOwnShortPrompt() {
        val prompts = CardAction.entries.filter { it != CardAction.CHECK }.flatMap { action -> CardSubject.Kind.entries.map { CardPrompts.system(action, it, Locale.ENGLISH) } }
        assertEquals(prompts.size, prompts.toSet().size)
        // After a check the prompt follows the check, not the subject: each kind of check gets its own.
        val checks = listOf("check_port_forwarding", "connect_bluetooth", "scan_ports", "capture_pcap").map { CardPrompts.system(CardAction.CHECK, CardSubject.Kind.HOST, Locale.ENGLISH, it) }
        assertEquals(checks.size, checks.toSet().size)
        // Short enough to read in a few seconds on the phone's CPU (about 4 characters a token).
        assertTrue(prompts.maxOf { it.length } < 2200)
        assertTrue(CardPrompts.system(CardAction.SUMMARY, CardSubject.Kind.HOST, Locale.forLanguageTag("ru")).endsWith("Answer in Russian."))
        // Four Russian sentences with three addresses in them; still short enough for the first card.
        assertTrue(CardAction.SUMMARY.maxTokens in 300..350)
        assertTrue(CardAction.DEEP.maxTokens > CardAction.DETAILS.maxTokens)
    }

    @Test
    fun afterACheckTheModelIsAskedAboutTheCheckNotTheSummaryAgain() {
        val facts = AssistantCards.host(AssistantSnapshot(hosts = listOf(router)), router.ip, now)
        val check = CardCheck("port forwarding check", "The router forwards no ports from the internet right now.", "check_port_forwarding")
        val text = CardPrompts.user(facts, CardAction.CHECK, check, earlier = "The router has Telnet open.")
        // Only the check and what was said: no findings or data to retell, and the question right after the result.
        assertTrue(text.contains("do not repeat any of it):\nThe router has Telnet open."))
        assertTrue(text.contains("<check name=\"port forwarding check\">\nThe router forwards no ports"))
        assertTrue(text.endsWith("</check>\n\nWhat did this check show?"))
        assertFalse(text.contains("Findings of the app"))
        assertFalse(text.contains("<data>"))
        assertFalse(text.contains("Telnet: clear-text login"))
        val system = CardPrompts.system(CardAction.CHECK, CardSubject.Kind.HOST, Locale.ENGLISH, check.tool)
        assertTrue(system.contains("Never retell the summary"))
        assertTrue(system.contains("which ports it forwards"))
        assertFalse(system.contains("what kind of device it most likely is"))
        val gatt = CardPrompts.system(CardAction.CHECK, CardSubject.Kind.BLUETOOTH, Locale.ENGLISH, "connect_bluetooth")
        assertTrue(gatt.contains("read its GATT services"))
        assertFalse(gatt.contains("someone else's tracker"))
        // Later actions still read the check, but never get the earlier summary to echo.
        val details = CardPrompts.user(facts, CardAction.DETAILS, check, earlier = "The router has Telnet open.")
        assertTrue(details.contains("<check"))
        assertFalse(details.contains("Telnet open."))
        assertFalse(CardPrompts.user(facts, CardAction.SUMMARY).contains("<check"))
        assertEquals(CardAction.CHECK to "Nothing forwarded.", AssistantCardRunner.savedText("**What the check showed**\n\nNothing forwarded."))
    }

    @Test
    fun theDeepAnalysisReadsTheWiderData() {
        val facts = AssistantCards.host(AssistantSnapshot(hosts = listOf(router, camera)), "192.168.1.64", now)
        val short = CardPrompts.user(facts, CardAction.SUMMARY)
        val deep = CardPrompts.user(facts, CardAction.DEEP)
        assertTrue(short.contains("[info] Ports have not been checked yet."))
        assertFalse(short.contains("192.168.1.1 "))
        assertTrue(deep.contains("192.168.1.1"))
        assertTrue(short.contains("<data>") && short.contains("</data>"))
    }

    @Test
    fun findingsReadInRussian() {
        Locale.setDefault(Locale.forLanguageTag("ru"))
        val facts = AssistantCards.host(AssistantSnapshot(hosts = listOf(camera)), camera.ip, now)
        assertTrue(facts.findings.joinToString { it.text }, facts.findings.all { finding -> finding.text.any { it in 'а'..'я' } })
        assertTrue(facts.steps.single().label.contains("порт", ignoreCase = true))
    }
}
