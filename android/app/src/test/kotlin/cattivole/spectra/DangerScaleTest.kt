package cattivole.spectra

import cattivole.spectra.assistant.AssistantCards
import cattivole.spectra.assistant.CardRisk
import cattivole.spectra.assistant.ui.label
import cattivole.spectra.core.AuthMode
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupFacts
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupKnownNetwork
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.CheckupWeight.NOW
import cattivole.spectra.core.CheckupWeight.SOON
import cattivole.spectra.core.CheckupWeight.TIP
import cattivole.spectra.core.DangerScale
import cattivole.spectra.core.DeauthEvent
import cattivole.spectra.core.DeviceTrust
import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.KnownVulnerability.Severity
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanProfile
import cattivole.spectra.core.LinkInspection
import cattivole.spectra.core.PortMapping
import cattivole.spectra.core.PortRisk
import cattivole.spectra.core.Threats
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.needsAttention
import cattivole.spectra.core.riskFindings
import cattivole.spectra.core.riskWeight
import cattivole.spectra.core.standing
import cattivole.spectra.core.weight
import cattivole.spectra.core.weightOfPort
import cattivole.spectra.ui.title
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** One finding, one level, on every screen. The tables are those of DangerScaleTests.swift, case for case. */
class DangerScaleTest {
    private fun device(
        vararg ports: Int,
        trust: DeviceTrust = DeviceTrust.UNKNOWN,
        isNew: Boolean = false,
        gateway: Boolean = false,
        phone: Boolean = false,
        profile: LanProfile = LanProfile(),
    ) = LanDevice(
        "192.168.1.50", openPorts = ports.map { DiscoveredPort(it, "") }, portsScanned = true,
        isGateway = gateway, isLocalDevice = phone, profile = profile,
    ).also {
        it.trust = trust
        it.isNew = isNew
    }

    private fun rule(outside: Int, inside: Int, only: String? = null) =
        PortMapping(outside, inside, "192.168.1.50", "TCP", null, remoteHost = only)

    // Devices of the network

    /** The level on a device nobody has vouched for, then on a trusted one. */
    private val codes = mapOf(
        "telnet" to (NOW to SOON), "adb" to (NOW to SOON), "redis" to (NOW to SOON), "guestShares" to (NOW to SOON),
        "ftp" to (SOON to TIP), "rdp" to (SOON to TIP), "vnc" to (SOON to TIP), "appleRemote" to (SOON to TIP), "webmin" to (SOON to TIP),
        "smb" to (SOON to TIP), "nfs" to (SOON to TIP), "mqtt" to (SOON to TIP), "database" to (SOON to TIP), "rtsp" to (SOON to TIP),
        // The router's own settings: a mark on the device does not make them milder.
        "tr069" to (SOON to SOON), "forwardingOn" to (SOON to SOON), "routerWebPage" to (TIP to TIP), "upnpControl" to (TIP to TIP),
        "rpc" to (TIP to TIP), "upnp" to (TIP to TIP), "mail" to (TIP to TIP), "webPage" to (TIP to TIP), "devServer" to (TIP to TIP),
        "print" to (TIP to TIP), "ssh" to (TIP to TIP),
    )

    @Test
    fun everyPortFindingHasItsLevel() {
        for (code in PortRisk.codes - PortRisk.INBOUND) {
            assertTrue("$code has no level", code in codes)
            assertEquals(code, codes[code]?.first, DangerScale.weight(code, DeviceTrust.UNKNOWN))
            assertEquals(code, codes[code]?.second, DangerScale.weight(code, DeviceTrust.TRUSTED))
        }
    }

    @Test
    fun theListTheCardAndTheTileAgree() {
        val shared = device(445)
        assertEquals(listOf(SOON), shared.riskFindings.map { it.weight })
        assertTrue(shared.weight == SOON && shared.needsAttention)
        assertEquals(SOON, shared.weightOfPort(445))
        val open = device(22, 23, 445)
        assertEquals(listOf(NOW, SOON, TIP), open.riskFindings.map { it.weight })
        assertEquals(NOW, open.weight)
        assertEquals(listOf(TIP, NOW, SOON, null), listOf(22, 23, 445, 443).map(open::weightOfPort))
        val trusted = device(445, trust = DeviceTrust.TRUSTED)
        assertTrue(trusted.weight == TIP && !trusted.needsAttention)
        assertEquals(1, trusted.riskFindings.size)
    }

    /** The checkup and the LAN tab say the same of the same device. */
    @Test
    fun theCheckupAgreesWithTheCard() {
        val known = CheckupKnownNetwork(CheckupNetwork(ssid = "Home"), own = true)
        for (trust in listOf(DeviceTrust.UNKNOWN, DeviceTrust.TRUSTED)) {
            for (port in PortRisk.ports.sorted()) {
                val device = device(port, trust = trust)
                val facts = CheckupFacts(blocks = mapOf(CheckupBlock.DEVICES to CheckupBlockState.done), hosts = listOf(CheckupHost.of(device)))
                val action = CheckupRules.actions(facts, known).firstOrNull { it.rule != CheckupRule.REVIEW_DEVICES.code }
                assertEquals("port $port, $trust", action?.let { CheckupWeight.of(it.weight) } ?: TIP, device.riskWeight ?: TIP)
            }
        }
    }

    @Test
    fun aRuleOfTheRouterIsJudgedByWhereItLeads() {
        fun inbound(rule: PortMapping, port: Int, trust: DeviceTrust = DeviceTrust.UNKNOWN) =
            device(port, trust = trust, profile = LanProfile(inbound = listOf(rule))).riskFindings.first { it.code == PortRisk.INBOUND }.weight
        assertEquals(NOW, inbound(rule(3389, 3389), 3389))
        assertEquals(SOON, inbound(rule(3389, 3389), 3389, DeviceTrust.TRUSTED))
        assertEquals(SOON, inbound(rule(25, 25), 25))
        assertEquals(SOON, inbound(rule(3389, 3389, only = "203.0.113.7"), 3389))
        assertEquals(SOON, DangerScale.forward(rule(3389, 3389), null))
    }

    @Test
    fun theOwnersMarkAndANewcomerCount() {
        assertEquals(NOW, device(trust = DeviceTrust.SUSPICIOUS).weight)
        assertTrue(device(trust = DeviceTrust.SUSPICIOUS).needsAttention)
        assertEquals(SOON, device(isNew = true).weight)
        assertEquals(NOW, device(23, isNew = true).weight)
        assertNull(device(trust = DeviceTrust.TRUSTED, isNew = true).weight)
        assertNull(device(isNew = true, gateway = true).standing)
        assertNull(device(isNew = true, phone = true).standing)
        assertNull(device().weight)
        assertFalse(device().needsAttention)
    }

    @Test
    fun portsSeenFromOutside() {
        for (port in listOf(22, 80, 443, 3389, 8080)) assertEquals("$port", NOW, DangerScale.openPort(port))
        for (port in listOf(25, 9100, 51413)) assertEquals("$port", SOON, DangerScale.openPort(port))
        assertEquals(NOW, DangerScale.openPorts(listOf(25, 22)))
        assertNull(DangerScale.openPorts(emptyList()))
    }

    @Test
    fun vulnerabilities() {
        assertEquals(NOW, DangerScale.vulnerability(Severity.MEDIUM, exploited = true, model = false))
        assertEquals(SOON, DangerScale.vulnerability(Severity.CRITICAL, exploited = true, model = true))
        assertEquals(SOON, DangerScale.vulnerability(Severity.CRITICAL, exploited = false, model = false))
        assertEquals(SOON, DangerScale.vulnerability(Severity.HIGH, exploited = false, model = true))
        for (severity in listOf(Severity.MEDIUM, Severity.LOW, Severity.UNKNOWN)) assertEquals(TIP, DangerScale.vulnerability(severity, exploited = false, model = false))
    }

    // Wi‑Fi

    /** By the number of the mode: on the person's own network, then on someone else's. */
    @Test
    fun protectionOfWifi() {
        val table = mapOf(0 to (NOW to SOON), 1 to (NOW to SOON), 2 to (SOON to SOON))
        for (mode in 0..16) {
            assertEquals("$mode", table[mode]?.first, DangerScale.wifi(AuthMode(mode), isOwn = true))
            assertEquals("$mode", table[mode]?.second, DangerScale.wifi(AuthMode(mode), isOwn = false))
        }
    }

    @Test
    fun framesAndFindingsOnTheAir() {
        assertEquals(listOf(NOW, SOON, TIP), listOf(DeauthEvent.Severity.CRITICAL, DeauthEvent.Severity.WARNING, DeauthEvent.Severity.INFO).map(DangerScale::deauth))
        assertEquals(NOW, Threats.Finding("a", Threats.Kind.EVIL_TWIN, Threats.Severity.CRITICAL).weight)
        assertEquals(SOON, Threats.Finding("a", Threats.Kind.EVIL_TWIN, Threats.Severity.WARNING).weight)
    }

    // Bluetooth

    @Test
    fun tags() {
        assertEquals(NOW, DangerScale.tracker(TrackerAssessment.Level.ALERT, separated = true))
        assertEquals(NOW, DangerScale.tracker(TrackerAssessment.Level.ALERT, separated = null))
        assertEquals(SOON, DangerScale.tracker(TrackerAssessment.Level.WATCH, separated = true))
        assertEquals(TIP, DangerScale.tracker(TrackerAssessment.Level.WATCH, separated = null))
        assertEquals(TIP, DangerScale.tracker(TrackerAssessment.Level.INFO, separated = false))
    }

    // The internet, links, summaries

    @Test
    fun theConnection() {
        assertEquals(NOW, DangerScale.intercepted)
        assertEquals(NOW, DangerScale.substituted(local = false))
        assertEquals(SOON, DangerScale.substituted(local = true))
        assertEquals(TIP, DangerScale.inventedNames)
    }

    @Test
    fun links() {
        assertEquals(listOf(NOW, SOON, TIP), listOf(LinkInspection.Severity.DANGER, LinkInspection.Severity.CAUTION, LinkInspection.Severity.INFO).map(DangerScale::link))
    }

    @Test
    fun aSummaryTakesTheLevelOfTheFinding() {
        assertEquals(listOf(CardRisk.CRITICAL, CardRisk.WARNING, CardRisk.INFO), listOf(NOW, SOON, TIP).map { CardRisk.of(it) })
        assertEquals(
            listOf(CardRisk.CRITICAL, CardRisk.CRITICAL, CardRisk.WARNING, CardRisk.INFO, CardRisk.OK, CardRisk.OK),
            listOf("Open", "WEP", "WPA", "WPA/WPA2", "WPA2", "WPA3").map { AssistantCards.securityLevel(it, isOwn = true) },
        )
        assertEquals(List(3) { CardRisk.WARNING }, listOf("Open", "WEP", "WPA").map { AssistantCards.securityLevel(it, isOwn = false) })
        assertEquals(listOf(NOW, SOON, TIP).map { it.title() }, listOf(CardRisk.CRITICAL, CardRisk.WARNING, CardRisk.INFO).map { it.label() })
    }
}
