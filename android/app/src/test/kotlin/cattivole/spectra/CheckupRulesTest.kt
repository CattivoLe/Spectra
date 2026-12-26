package cattivole.spectra

import cattivole.spectra.core.AuthMode
import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupFacts
import cattivole.spectra.core.CheckupHidden
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupKnownDevice
import cattivole.spectra.core.CheckupKnownNetwork
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupTag
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupVerdict
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.DeviceTrust
import cattivole.spectra.core.DiscoveredPort
import cattivole.spectra.core.DnsSubstitution
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanProfile
import cattivole.spectra.core.PhoneFacts
import cattivole.spectra.core.Port5000
import cattivole.spectra.core.PortForwarding
import cattivole.spectra.core.PortMapping
import cattivole.spectra.core.PortRisk
import cattivole.spectra.core.RtspService
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.WifiProtection
import cattivole.spectra.core.WindowsHost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The table of rules, the forwardings, the verdict and hiding. Mirrors the iOS `CheckupRulesTests`. */
class CheckupRulesTest {
    private val home = CheckupNetwork("Example Home", "AA:BB:CC:00:00:01", "192.0.2.0/24")
    private val looked = CheckupKnownNetwork(home, own = true, baselineAt = 100)
    private val allDone = CheckupBlock.entries.associateWith { CheckupBlockState.done }

    private fun facts(vararg hosts: LanDevice) =
        CheckupFacts(network = home, blocks = allDone, protection = WifiProtection.GOOD, hosts = hosts.map(CheckupHost::of))

    /** A device the owner has already judged, so that being new does not get in the way. */
    private fun device(
        ip: String,
        vararg ports: Int,
        name: String? = null,
        trust: DeviceTrust = DeviceTrust.UNKNOWN,
        router: Boolean = false,
        profile: LanProfile = LanProfile(),
    ) = LanDevice(
        ip, hostnames = listOfNotNull(name), openPorts = ports.map { DiscoveredPort(it, DiscoveredPort.serviceName(it)) },
        portsScanned = true, isGateway = router, profile = profile,
    ).also { it.trust = trust }

    /** Known since the first checkup. */
    private fun knowing(vararg devices: LanDevice) =
        looked.copy(devices = CheckupRules.devices(emptyList(), devices.map(CheckupHost::of), 100))

    private fun codes(facts: CheckupFacts, known: CheckupKnownNetwork? = looked) =
        CheckupRules.actions(facts, known).map { it.rule to it.weight }

    private fun tag(level: TrackerAssessment.Level, separated: Boolean?, minutes: Int = 3, kind: TrackerAssessment.Kind = TrackerAssessment.Kind.TILE) =
        CheckupTag(kind, level, separated, minutes)

    // The router answers UPnP whenever the forwardings are checked, so its tip is always there.
    private val upnp = "routerUpnp" to "tip"

    @Test
    fun nothingFound() {
        assertEquals(listOf(upnp), codes(facts()))
        assertTrue(codes(facts().copy(blocks = allDone - CheckupBlock.FORWARDING)).isEmpty())
    }

    @Test
    fun aRuleForEveryPort() {
        val cases = mapOf(
            5555 to ("adb" to "now"), 23 to ("telnet" to "now"), 6379 to ("redis" to "now"),
            3389 to ("remoteAccess" to "soon"), 5900 to ("remoteAccess" to "soon"), 3283 to ("remoteAccess" to "soon"),
            10000 to ("remoteAccess" to "soon"), 139 to ("dataServices" to "soon"), 445 to ("dataServices" to "soon"),
            2049 to ("dataServices" to "soon"), 1883 to ("dataServices" to "soon"), 3306 to ("dataServices" to "soon"),
            5432 to ("dataServices" to "soon"), 554 to ("camera" to "soon"), 8554 to ("camera" to "soon"),
            21 to ("ftp" to "soon"), 7547 to ("tr069" to "soon"),
        )
        for ((port, expected) in cases) {
            val host = device("192.0.2.20", port)
            assertEquals("port $port", listOf(expected, upnp), codes(facts(host), knowing(host)))
        }
        for (port in listOf(111, 1900, 25, 80, 3000, 9100, 22)) {
            val host = device("192.0.2.20", port)
            assertEquals("port $port", listOf(upnp), codes(facts(host), knowing(host)))
        }
    }

    @Test
    fun sharesWithoutAPassword() {
        val host = device("192.0.2.30", 445, profile = LanProfile(windows = WindowsHost(shares = listOf("Public"), guestSession = true)))
        assertEquals(listOf("guestShares" to "now", upnp), codes(facts(host), knowing(host)))
    }

    @Test
    fun routerPageWithoutHttps() {
        val router = device("192.0.2.1", 80, router = true, trust = DeviceTrust.TRUSTED)
        val actions = CheckupRules.actions(facts(router), knowing(router))
        assertEquals(listOf("routerUpnp", "routerHttp"), actions.map { it.rule })
        assertTrue(actions.all { it.subjects.isEmpty() })
    }

    @Test
    fun connectionAndDns() {
        val found = facts().copy(
            intercepted = true, inventsNames = true,
            substituted = listOf(DnsSubstitution("example.com", "203.0.113.9", false), DnsSubstitution("www.apple.com", "192.0.2.5", true)),
        )
        val all = listOf("httpsIntercepted" to "now", "dnsSubstituted" to "now", "dnsLocal" to "soon", upnp, "dnsInvents" to "tip")
        assertEquals(all, codes(found))
        assertEquals(listOf(upnp), codes(found.copy(blocks = allDone - CheckupBlock.CONNECTION - CheckupBlock.DNS)))
    }

    @Test
    fun wifi() {
        fun one(protection: WifiProtection, place: CheckupPlace) =
            codes(facts().copy(protection = protection, place = place)).filter { it != upnp }.singleOrNull()
        assertEquals("wifiOpen" to "now", one(WifiProtection.OPEN, CheckupPlace.OWN))
        assertEquals("wifiWep" to "now", one(WifiProtection.WEP, CheckupPlace.OWN))
        assertEquals("wifiWpa1" to "soon", one(WifiProtection.WPA1, CheckupPlace.OWN))
        assertEquals("wifiOpenForeign" to "soon", one(WifiProtection.OPEN, CheckupPlace.FOREIGN))
        assertEquals("wifiOpenForeign" to "soon", one(WifiProtection.WEP, CheckupPlace.FOREIGN))
        assertNull(one(WifiProtection.WPA1, CheckupPlace.FOREIGN))
        assertNull(one(WifiProtection.GOOD, CheckupPlace.OWN))
    }

    @Test
    fun protectionIsUnknownRatherThanGuessed() {
        val wpa2 = AuthMode(3)
        assertNull(WifiProtection.of(null, null, emptyList()))
        assertEquals(WifiProtection.OPEN, WifiProtection.of(AuthMode.OPEN, null, listOf(AuthMode.OPEN)))
        assertNull(WifiProtection.of(AuthMode.OPEN, null, listOf(AuthMode.OPEN, wpa2)))
        assertNull(WifiProtection.of(AuthMode.OPEN, "secret", listOf(AuthMode.OPEN)))
        assertEquals(WifiProtection.WEP, WifiProtection.of(AuthMode(1), null, emptyList()))
        assertEquals(WifiProtection.WPA1, WifiProtection.of(AuthMode(2), null, emptyList()))
        assertEquals(WifiProtection.GOOD, WifiProtection.of(AuthMode(4), null, emptyList()))
        assertNull(WifiProtection.of(AuthMode(99), null, emptyList()))
    }

    @Test
    fun phone() {
        val found = facts().copy(phone = PhoneFacts(screenLock = false, patch = "2026-01-05", patchIsOld = true, usbDebugging = true))
        assertEquals(listOf("screenLockOff" to "now", "oldPatch" to "soon", "usbDebugging" to "tip", upnp), codes(found))
        assertEquals("2026-01-05", CheckupRules.actions(found, looked).first { it.rule == "oldPatch" }.value)
    }

    @Test
    fun trackers() {
        val found = facts().copy(
            tags = listOf(
                tag(TrackerAssessment.Level.ALERT, null, 11), tag(TrackerAssessment.Level.ALERT, true, 14, TrackerAssessment.Kind.FIND_MY),
                tag(TrackerAssessment.Level.WATCH, true, kind = TrackerAssessment.Kind.FIND_MY),
                tag(TrackerAssessment.Level.WATCH, null), tag(TrackerAssessment.Level.WATCH, null),
                tag(TrackerAssessment.Level.INFO, false),
            ),
        )
        val actions = CheckupRules.actions(found, looked).filter { it.rule != "routerUpnp" }
        assertEquals(listOf("trackerFollows", "trackerLost", "trackerNearby"), actions.map { it.rule })
        assertEquals(listOf("14", null, "tile"), actions.map { it.value })
        assertEquals(listOf("now", "soon", "tip"), actions.map { it.weight })
        assertEquals(listOf(listOf("kind:findMy"), listOf("kind:tile")), actions[0].subjects.map { it.prints })
        assertEquals(1, actions[2].subjects.size)
        assertEquals("Tile", actions[2].subjects.single().name)
        assertEquals("tag", actions[2].subjects.single().kind)
    }

    @Test
    fun newAndSuspiciousDevices() {
        val old = device("192.0.2.10", name = "old-laptop")
        val fresh = device("192.0.2.11", name = "stranger")
        val router = device("192.0.2.1", router = true)
        val me = LanDevice("192.0.2.2", isLocalDevice = true)
        val known = knowing(old)
        val actions = CheckupRules.actions(facts(old, fresh, router, me), known)
        assertEquals(listOf("newDevice", "routerUpnp"), actions.map { it.rule })
        assertEquals(listOf("192.0.2.11"), actions[0].subjects.map { it.ip })
        // It stays until the owner judges it, though the network has already shown it.
        val later = known.copy(devices = known.devices + CheckupKnownDevice(listOf("name:stranger", "ip:192.0.2.11"), 200, 200))
        assertEquals("newDevice", CheckupRules.actions(facts(old, fresh), later).first().rule)
        fresh.trust = DeviceTrust.TRUSTED
        assertEquals(listOf(upnp), codes(facts(old, fresh), later))
        fresh.trust = DeviceTrust.SUSPICIOUS
        assertEquals(listOf("suspiciousDevice" to "now", upnp), codes(facts(old, fresh), later))
    }

    @Test
    fun firstCheckupAsksToReviewDevices() {
        val stranger = device("192.0.2.11")
        val tip = "reviewDevices" to "tip"
        assertEquals(listOf(upnp, tip), codes(facts(stranger), null))
        assertEquals(listOf(upnp, tip), codes(facts(stranger), looked.copy(baselineAt = null)))
    }

    @Test
    fun trustedDeviceIsOneStepMilder() {
        val steps = listOf(23 to ("telnet" to "soon"), 21 to ("ftp" to "tip"))
        for ((port, expected) in steps) assertEquals(expected, codes(facts(device("192.0.2.20", port, trust = DeviceTrust.TRUSTED))).first())
        assertEquals(CheckupWeight.SOON, CheckupWeight.NOW.lowered)
        assertNull(CheckupWeight.TIP.lowered)
    }

    @Test
    fun oneActionForSeveralDevices() {
        val hosts = arrayOf(
            device("192.0.2.31", 445, trust = DeviceTrust.TRUSTED), device("192.0.2.30", 139, 445, 3306, name = "example-nas"),
            device("192.0.2.12", 1883, name = "Broker"),
        )
        val action = CheckupRules.actions(facts(*hosts), knowing(*hosts)).first()
        assertEquals("dataServices", action.rule)
        assertEquals("soon", action.weight)
        assertEquals(listOf("192.0.2.12" to "soon", "192.0.2.30" to "soon", "192.0.2.31" to "tip"), action.subjects.map { it.ip to it.weight })
        // Known by its address alone: no name and no kind are made up.
        assertNull(action.subjects.last().name)
        assertNull(action.subjects.last().kind)
    }

    // Selection

    private fun actions(vararg rules: CheckupRule) = rules.map { CheckupAction(it.code, it.weight.code) }

    @Test
    fun noMoreThanFive() {
        val six = actions(CheckupRule.ADB, CheckupRule.TELNET, CheckupRule.REDIS, CheckupRule.FTP, CheckupRule.CAMERA, CheckupRule.TR069)
        val pick = CheckupRules.pick(six + actions(CheckupRule.ROUTER_HTTP))
        assertEquals(six.take(5), pick.shown)
        assertEquals(listOf("tr069", "routerHttp"), pick.more.map { it.rule })
    }

    @Test
    fun tipsOnlyFillAShortList() {
        val tips = actions(CheckupRule.ROUTER_UPNP, CheckupRule.ROUTER_HTTP, CheckupRule.DNS_INVENTS, CheckupRule.TRACKER_NEARBY)
        assertEquals(3, CheckupRules.pick(tips).shown.size)
        assertEquals(listOf("adb", "ftp", "routerUpnp"), CheckupRules.pick(actions(CheckupRule.ADB, CheckupRule.FTP) + tips).shown.map { it.rule })
        assertEquals(4, CheckupRules.pick(actions(CheckupRule.ADB, CheckupRule.FTP, CheckupRule.CAMERA) + tips).more.size)
        assertTrue(CheckupRules.pick(emptyList()).shown.isEmpty())
    }

    // Completeness

    @Test
    fun everyPortRiskHasAnOutcome() {
        for (code in PortRisk.codes) assertNotNull(code, CheckupRules.outcome(code))
        assertNull(CheckupRules.outcome("fromTheFuture"))
        val mild = PortRisk.codes.filter { CheckupRules.outcome(it) == CheckupRules.PortOutcome.Nothing }.toSet()
        assertEquals(setOf("rpc", "upnp", "mail", "webPage", "devServer", "print", "ssh"), mild)
    }

    @Test
    fun everyPortRiskPortIsDangerousOrOrdinary() {
        assertTrue(CheckupRules.dangerousPorts.intersect(CheckupRules.ordinaryPorts).isEmpty())
        assertEquals(emptySet<Int>(), PortRisk.ports - CheckupRules.dangerousPorts - CheckupRules.ordinaryPorts)
        assertEquals(setOf(443, 548, 5001, 8123, 8443), CheckupRules.dangerousPorts - PortRisk.ports)
    }

    @Test
    fun rulesAreInTheOrderOfTheTable() {
        assertEquals(
            "internetDanger adb telnet guestShares redis httpsIntercepted dnsSubstituted wifiOpen wifiWep screenLockOff trackerFollows " +
                "suspiciousDevice newDevice internetOpen portForwards remoteAccess dataServices camera ftp tr069 dnsLocal wifiWpa1 " +
                "trackerLost oldPatch wifiOpenForeign usbDebugging routerUpnp routerHttp dnsInvents trackerNearby reviewDevices",
            CheckupRule.entries.joinToString(" ") { it.code },
        )
        assertEquals(CheckupRule.entries.sortedBy { it.weight }, CheckupRule.entries)
    }

    // Forwardings

    private fun rule(external: Int, internal: Int = external, proto: String = "TCP", remote: String? = null, on: Boolean = true) =
        PortMapping(external, internal, "192.0.2.20", proto, enabled = on, remoteHost = remote)

    private val open = CheckupRule.INTERNET_OPEN
    private val danger = CheckupRule.INTERNET_DANGER
    private val computer = CheckupHost("192.0.2.20", kind = DeviceArt.DESKTOP, portsScanned = true)

    @Test
    fun everyRowOfTheForwardingTable() {
        val camera = computer.copy(kind = DeviceArt.CAMERA)
        assertEquals(open, CheckupRules.judge(rule(80, remote = "198.51.100.7"), camera))
        assertEquals(danger, CheckupRules.judge(rule(80, remote = ""), camera))
        assertEquals(danger, CheckupRules.judge(rule(40000), computer.copy(hasRtsp = true)))
        assertEquals(open, CheckupRules.judge(rule(22, proto = "UDP"), computer.copy(openPorts = setOf(22))))
        assertEquals(open, CheckupRules.judge(rule(80, 32400), computer.copy(openPorts = setOf(32400), webPorts = setOf(32400))))
        assertEquals(open, CheckupRules.judge(rule(22), computer))
        assertEquals(danger, CheckupRules.judge(rule(22), computer.copy(openPorts = setOf(22))))
        assertEquals(danger, CheckupRules.judge(rule(22), computer.copy(portsScanned = false)))
        assertEquals(danger, CheckupRules.judge(rule(40000, 7777), computer.copy(webPorts = setOf(7777))))
        assertEquals(danger, CheckupRules.judge(rule(3389, 33890), computer))
        assertEquals(open, CheckupRules.judge(rule(33890), computer))
    }

    @Test
    fun port5000IsAWebPageOnlyWhenItIsOne() {
        val host = computer.copy(openPorts = setOf(5000), webPorts = setOf(5000))
        assertEquals(danger, CheckupRules.judge(rule(5000), host))
        assertEquals(open, CheckupRules.judge(rule(5000), host.copy(port5000 = Port5000.AIRPLAY)))
        assertEquals(open, CheckupRules.judge(rule(5000), host.copy(port5000 = Port5000.UPNP)))
    }

    @Test
    fun examplesFromTheSpec() {
        fun judged(rule: PortMapping, vararg ports: Int, name: String? = null, trust: DeviceTrust = DeviceTrust.UNKNOWN, page: Int? = null, rtsp: Boolean = false): Pair<String, String> {
            val profile = LanProfile(
                inbound = listOf(rule),
                banners = listOfNotNull(page).map { HttpBanner(it, true, 200, null, null, "Sign in", null) },
                rtsp = if (rtsp) listOf(RtspService(554, null, null)) else emptyList(),
            )
            val host = device("192.0.2.20", *ports, name = name, trust = trust, profile = profile)
            return codes(facts(host), knowing(host)).first { it.first.startsWith("internet") }
        }
        assertEquals("internetOpen" to "soon", judged(rule(3074, proto = "UDP"), name = "xbox"))
        assertEquals("internetOpen" to "tip", judged(rule(3074, proto = "UDP"), name = "xbox", trust = DeviceTrust.TRUSTED))
        assertEquals("internetOpen" to "soon", judged(rule(51413)))
        assertEquals("internetDanger" to "now", judged(rule(8080, 80), 80, 554, rtsp = true))
        assertEquals("internetDanger" to "now", judged(rule(40000, proto = "UDP"), 554, rtsp = true))
        assertEquals("internetDanger" to "now", judged(rule(443, 5001), 5001, name = "synology", page = 5001))
        assertEquals("internetDanger" to "soon", judged(rule(443, 5001), 5001, name = "synology", page = 5001, trust = DeviceTrust.TRUSTED))
        assertEquals("internetDanger" to "now", judged(rule(3389), 3389))
        assertEquals("internetOpen" to "soon", judged(rule(3389)))
        assertEquals("internetOpen" to "soon", judged(rule(33890)))
        assertEquals("internetDanger" to "now", judged(rule(3389, 33890)))
        assertEquals("internetOpen" to "soon", judged(rule(32400), 32400))
    }

    @Test
    fun ruleToADeviceThatWasNotFound() {
        val router = device("192.0.2.1", router = true, profile = LanProfile(portForwarding = PortForwarding(1, true, mappings = listOf(rule(8080, 80)))))
        val found = facts(router).copy(forwardings = listOf(rule(8080, 80)))
        assertEquals(listOf("portForwards" to "soon", upnp), codes(found))
        assertEquals(listOf(upnp), codes(found.copy(forwardings = emptyList())))
    }

    @Test
    fun oneOutcomePerDeviceTheWorst() {
        val host = device("192.0.2.20", 22, profile = LanProfile(inbound = listOf(rule(51413), rule(22), rule(80, on = false))))
        assertEquals(listOf("internetDanger" to "now", upnp), codes(facts(host), knowing(host)))
        val off = device("192.0.2.20", 22, profile = LanProfile(inbound = listOf(rule(22, on = false))))
        assertEquals(listOf(upnp), codes(facts(off), knowing(off)))
    }

    // Verdict

    private fun record(blocks: Map<CheckupBlock, CheckupBlockState> = allDone, vararg actions: CheckupAction, place: CheckupPlace = CheckupPlace.OWN) =
        CheckupRecord("1", 1, 2, 1, place.code, home, blocks.mapKeys { it.key.code }, actions.toList())

    @Test
    fun verdicts() {
        fun of(vararg rules: CheckupRule) = CheckupRules.verdict(record(actions = actions(*rules).toTypedArray()))
        assertEquals(CheckupVerdict.ACT, of(CheckupRule.FTP, CheckupRule.ADB))
        assertEquals(CheckupVerdict.IMPROVE, of(CheckupRule.FTP, CheckupRule.ROUTER_HTTP))
        assertEquals(CheckupVerdict.CLEAR, of(CheckupRule.ROUTER_HTTP))
        assertEquals(CheckupVerdict.CLEAR, of())
    }

    @Test
    fun clearNeedsEveryEssentialBlock() {
        for (block in CheckupBlock.entries) {
            val missed = record(allDone + (block to CheckupBlockState.missed(CheckupReason.TIMED_OUT)))
            val essential = block in listOf(CheckupBlock.WIFI, CheckupBlock.DEVICES, CheckupBlock.CONNECTION, CheckupBlock.DNS)
            assertEquals(block.code, if (essential) CheckupVerdict.INCOMPLETE else CheckupVerdict.CLEAR, CheckupRules.verdict(missed))
            assertEquals(listOf(block), missed.missed)
            assertEquals(CheckupReason.TIMED_OUT, missed.reason(block))
            assertEquals(6, missed.doneCount)
        }
    }

    @Test
    fun cableDoesNotLowerTheVerdict() {
        val wired = allDone + (CheckupBlock.WIFI to CheckupBlockState.missed(CheckupReason.WIRED))
        assertEquals(CheckupVerdict.CLEAR, CheckupRules.verdict(record(wired)))
    }

    @Test
    fun foreignNetworkIsNeverClear() {
        val foreign = CheckupBlockState.missed(CheckupReason.FOREIGN_NETWORK)
        val blocks = allDone + (CheckupBlock.DEVICES to foreign) + (CheckupBlock.FORWARDING to foreign)
        assertEquals(CheckupVerdict.INCOMPLETE, CheckupRules.verdict(record(blocks, place = CheckupPlace.FOREIGN)))
    }

    @Test
    fun portsAreNamedWhereTheWordingNeedsThem() {
        val host = device("192.0.2.20", 5900, 3389, 445, 139, 21, 23)
        val found = CheckupRules.actions(facts(host), knowing(host)).associate { it.rule to it.subjects.singleOrNull()?.ports }
        assertEquals(listOf(3389, 5900), found["remoteAccess"])
        assertEquals(listOf(139, 445), found["dataServices"])
        assertNull(found["ftp"])
        assertNull(found["telnet"])
    }

    @Test
    fun tipsAreNotCounted() {
        val checkup = record(actions = arrayOf(CheckupAction("adb", "now"), CheckupAction("ftp", "soon"), CheckupAction("routerUpnp", "tip"), CheckupAction("camera", "soon", hidden = true)))
        assertEquals(listOf("adb", "ftp"), CheckupRules.fixes(checkup).map { it.rule })
    }

    // Hiding

    private fun subject(vararg prints: String) = cattivole.spectra.core.CheckupSubject(prints = prints.toList(), weight = "soon")

    @Test
    fun hiddenDoesNotCount() {
        val hidden = CheckupAction("adb", "now", hidden = true)
        val checkup = record(actions = arrayOf(hidden, CheckupAction("ftp", "soon")))
        assertEquals(CheckupVerdict.IMPROVE, CheckupRules.verdict(checkup))
        assertEquals(listOf("adb"), CheckupRules.hidden(checkup).map { it.rule })
        assertEquals(listOf("ftp"), CheckupRules.visible(checkup).map { it.rule })
    }

    @Test
    fun hiddenComesBack() {
        val nas = arrayOf("mac:AA:BB:CC:00:00:03", "ip:192.0.2.30")
        val hidden = listOf(CheckupHidden("ftp", "soon", home, nas.toList() + "ip:192.0.2.31", 1))
        fun covered(action: CheckupAction, network: CheckupNetwork? = home) = CheckupRules.isCovered(action, network, hidden)
        assertTrue(covered(CheckupAction("ftp", "soon", listOf(subject(*nas)))))
        assertTrue(covered(CheckupAction("ftp", "tip", listOf(subject(*nas), subject("ip:192.0.2.31")))))
        // It got more urgent.
        assertFalse(covered(CheckupAction("ftp", "now", listOf(subject(*nas).copy(weight = "now")))))
        // Another device has it now.
        assertFalse(covered(CheckupAction("ftp", "soon", listOf(subject(*nas), subject("mac:AA:BB:CC:00:00:09", "ip:192.0.2.32")))))
        // Another device took over the address.
        assertFalse(covered(CheckupAction("ftp", "soon", listOf(subject("mac:AA:BB:CC:00:00:09", "ip:192.0.2.30")))))
        assertFalse(covered(CheckupAction("telnet", "soon", listOf(subject(*nas)))))
        assertFalse(covered(CheckupAction("ftp", "soon", listOf(subject(*nas))), CheckupNetwork("Example Cafe")))
        assertFalse(covered(CheckupAction("ftp", "soon", listOf(subject(*nas))), null))
    }

    @Test
    fun comparisonFollowsTheTable() {
        fun record(id: String, at: Long, vararg rules: String) = CheckupRecord(
            id, at, at, 1, "own", home,
            CheckupBlock.entries.associate { it.code to CheckupBlockState.done },
            rules.map { CheckupAction(it, CheckupRule.of(it)!!.weight.code) },
        )
        // By the blocks the Wi‑Fi comes first and the phone last.
        val table = listOf("httpsIntercepted", "dnsSubstituted", "wifiOpen", "screenLockOff", "portForwards")
        val before = record("1", 1)
        val after = record("2", 2, *table.reversed().toTypedArray())
        assertEquals(table, CheckupRules.compare(after, listOf(before)) { true }.new.map { it.rule.code })
        assertEquals(table, CheckupRules.compare(before.copy(startedAt = 3), listOf(after)) { true }.fixed.map { it.rule.code })
    }

    @Test
    fun listOfDevicesBelongsToItsNetwork() {
        val list = CheckupNetwork("Example Cafe", subnet = "192.0.2.0/24")
        assertFalse(list.mayBe(home.copy(subnet = "192.0.2.0/24")))
        assertTrue(list.mayBe(list.copy(gateway = "AA:BB:CC:00:00:01")))
        assertFalse(list.mayBe(list.copy(subnet = "198.51.100.0/24")))
        // One of the two has no name.
        assertTrue(list.copy(ssid = null).mayBe(list))
        assertFalse(CheckupNetwork(gateway = "AA:BB:CC:00:00:02", subnet = "192.0.2.0/24").mayBe(list.copy(gateway = "AA:BB:CC:00:00:01")))
        assertFalse(CheckupNetwork().mayBe(CheckupNetwork()))
    }

    @Test
    fun hiddenIsComparedDeviceByDevice() {
        val a = listOf("mac:AA:BB:CC:00:00:0A", "ip:192.0.2.10")
        val b = listOf("mac:AA:BB:CC:00:00:0B", "ip:192.0.2.11")
        fun subject(prints: List<String>, weight: String) = CheckupSubject(prints = prints, weight = weight)
        fun covered(hidden: List<CheckupHidden>, vararg subjects: CheckupSubject) =
            CheckupRules.isCovered(CheckupAction("telnet", subjects.minBy { CheckupWeight.of(it.weight)!! }.weight, subjects.toList()), home, hidden)
        val both = CheckupRules.hiding(CheckupHidden("telnet", "soon", home, b, 2), listOf(CheckupHidden("telnet", "now", home, a, 1)))
        assertEquals(2, both.size)
        assertTrue(covered(both, subject(a, "now"), subject(b, "soon")))
        // The other one got more urgent, whatever is hidden of the first.
        assertFalse(covered(both, subject(a, "now"), subject(b, "now")))
    }

    @Test
    fun hidingAgainLosesNothing() {
        val a = listOf("mac:AA:BB:CC:00:00:0A", "ip:192.0.2.10")
        fun kept(old: CheckupHidden, new: CheckupHidden) = old in CheckupRules.hiding(new, listOf(old))
        val old = CheckupHidden("ftp", "soon", home, a, 1)
        assertFalse(kept(old, old.copy(at = 2)))
        assertFalse(kept(old, old.copy(weight = "now", prints = listOf("ip:192.0.2.9") + a, at = 2)))
        assertTrue(kept(old, old.copy(weight = "tip", at = 2)))
        // Only the address was seen this time: the older one still knows the device under another.
        assertTrue(kept(old, old.copy(prints = listOf("ip:192.0.2.10"), at = 2)))
        assertTrue(kept(old, old.copy(rule = "telnet", at = 2)))
        assertTrue(kept(old, old.copy(network = CheckupNetwork("Example Cafe"), at = 2)))
    }

    @Test
    fun tagsAndPhoneAreHiddenEverywhere() {
        val hidden = listOf(CheckupHidden("trackerNearby", "tip", null, listOf("kind:tile"), 1), CheckupHidden("usbDebugging", "tip", null, emptyList(), 1))
        val tile = subject("kind:tile").copy(weight = "tip")
        assertTrue(CheckupRules.isCovered(CheckupAction("trackerNearby", "tip", listOf(tile)), null, hidden))
        assertFalse(CheckupRules.isCovered(CheckupAction("trackerNearby", "tip", listOf(tile, subject("kind:chipolo").copy(weight = "tip"))), null, hidden))
        assertFalse(CheckupRules.isCovered(CheckupAction("trackerLost", "soon", listOf(subject("kind:tile"))), null, hidden))
        assertTrue(CheckupRules.isCovered(CheckupAction("usbDebugging", "tip"), CheckupNetwork("Example Cafe"), hidden))
    }
}
