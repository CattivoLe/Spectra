package cattivole.spectra

import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupKnownNetwork
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.CheckupTag
import cattivole.spectra.core.DnsSubstitution
import cattivole.spectra.core.PhoneFacts
import cattivole.spectra.core.PortMapping
import cattivole.spectra.core.ScanPulse
import cattivole.spectra.core.TlsObservation
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.WifiProtection
import cattivole.spectra.platform.CheckupLink
import cattivole.spectra.platform.CheckupProbes
import cattivole.spectra.platform.CheckupRunner
import cattivole.spectra.platform.CheckupScan
import cattivole.spectra.platform.CheckupStep
import cattivole.spectra.platform.DeviceBleScanner
import cattivole.spectra.platform.PhoneSelfCheck
import cattivole.spectra.platform.silence
import cattivole.spectra.ui.AwaitedResult
import cattivole.spectra.ui.Preparation
import cattivole.spectra.ui.awaitedResult
import cattivole.spectra.ui.goesOn
import cattivole.spectra.ui.isRefused
import cattivole.spectra.ui.nameless
import cattivole.spectra.ui.preparation
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/** One checkup with made-up probes and a clock that only the test moves. Mirrors the iOS `CheckupRunnerTests`. */
@OptIn(ExperimentalCoroutinesApi::class)
class CheckupRunnerTest {
    private val home = CheckupNetwork("Example Home", subnet = "192.0.2.0/24")
    private val router = CheckupHost("192.0.2.1", prints = listOf("mac:AA:BB:CC:00:00:01", "ip:192.0.2.1"), isRouter = true)

    private inner class Probes(private val test: TestScope) : CheckupProbes {
        /** What was asked, with the second it was asked at. */
        val log = mutableListOf<String>()
        var link = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        var wifi: Pair<WifiProtection?, CheckupReason?> = WifiProtection.GOOD to null
        var page: suspend () -> CheckupReason? = { delay(1000); null }
        var certificates: suspend ((TlsObservation) -> Unit) -> Unit = { found -> repeat(4) { delay(500); found(certificate(it)) } }
        var names: suspend ((DnsSubstitution?) -> Unit) -> Unit = { found -> delay(3000); repeat(4) { found(null) } }
        var invents: suspend () -> Boolean? = { false }
        var scan: suspend () -> CheckupProbes.Scan = { delay(40_000); CheckupProbes.Scan.Done(listOf(router), emptyList()) }
        var trouble: CheckupReason? = null
        var listening = false
        var tags = emptyList<CheckupTag>()
        override val scanFraction = 0f
        override val askingRouter = false

        private fun note(what: String) {
            log.add("$what ${test.testScheduler.currentTime / 1000}")
        }

        var links: suspend () -> CheckupLink = { link }
        override suspend fun link() = links()
        override fun phone() = PhoneFacts().also { note("phone") }
        override fun wifi() = wifi.also { note("wifi") }
        override suspend fun page() = note("page").let { page.invoke() }
        override suspend fun certificates(found: (TlsObservation) -> Unit) = note("certificates").let { certificates.invoke(found) }
        override suspend fun names(found: (DnsSubstitution?) -> Unit) = note("names").let { names.invoke(found) }
        override suspend fun inventsNames() = invents()
        override suspend fun scan(link: CheckupLink) = note("scan").let { scan.invoke() }
        override fun stopScan() = note("stopScan")
        override fun listen(on: Boolean) {
            listening = on
            note(if (on) "listen" else "quiet")
        }
        override fun bluetoothTrouble() = trouble
        override fun tags() = tags
    }

    private fun certificate(index: Int, error: String? = null) =
        TlsObservation("site$index.example", "Issuer $index", trusted = true, expected = true, error = error)

    private class Result {
        var record: CheckupRecord? = null
        var hosts: List<CheckupHost> = emptyList()
    }

    private fun TestScope.runner(probes: Probes, result: Result, known: CheckupKnownNetwork? = null) = CheckupRunner(
        backgroundScope, probes, { known }, clock = { 1_000_000 + testScheduler.currentTime }, time = { testScheduler.currentTime },
        finished = { record, hosts ->
            result.record = record
            result.hosts = hosts
        },
    )

    /** Runs a checkup to its end and gives the record; [set] changes the probes first. */
    private fun checkup(place: CheckupPlace = CheckupPlace.OWN, set: Probes.() -> Unit = {}): Pair<CheckupRecord, Probes> {
        val result = Result()
        lateinit var probes: Probes
        runTest {
            probes = Probes(this).apply(set)
            val runner = runner(probes, result)
            runner.start(place)
            advanceTimeBy(CheckupRunner.TOTAL + 1)
            assertFalse(runner.running)
        }
        return result.record!! to probes
    }

    private fun reasons(record: CheckupRecord) =
        CheckupBlock.entries.filterNot(record::isDone).associate { it.code to record.blocks[it.code]?.reason }

    @Test
    fun orderOfTheSteps() {
        val (record, probes) = checkup()
        assertEquals(
            listOf("phone 0", "listen 0", "wifi 0", "page 0", "certificates 1", "names 1", "scan 4", "quiet 44"),
            probes.log,
        )
        assertEquals(emptyMap<String, String?>(), reasons(record))
        assertEquals(44_000L, record.finishedAt - record.startedAt)
        assertEquals("own", record.place)
        // The scan knew the router's address, the phone did not.
        assertEquals(home.copy(gateway = "AA:BB:CC:00:00:01"), record.network)
        assertEquals(1, record.rules)
        assertFalse(probes.listening)
    }

    @Test
    fun bluetoothIsHeardForThirtySeconds() {
        val tag = CheckupTag(TrackerAssessment.Kind.TILE, TrackerAssessment.Level.WATCH, null, 0)
        val (record, probes) = checkup(CheckupPlace.FOREIGN) { tags = listOf(tag) }
        assertEquals("quiet 30", probes.log.last())
        assertTrue(record.isDone(CheckupBlock.TRACKERS))
        assertTrue(record.actions.any { it.rule == "trackerNearby" })
    }

    @Test
    fun foreignNetworkIsNotScanned() {
        val (record, probes) = checkup(CheckupPlace.FOREIGN)
        assertFalse(probes.log.any { it.startsWith("scan") })
        assertEquals(mapOf("devices" to "foreignNetwork", "forwarding" to "foreignNetwork"), reasons(record))
        assertEquals("foreign", record.place)
    }

    @Test
    fun answerIsOnlyAboutTheNetworkAsked() = runTest {
        val probes = Probes(this)
        val result = Result()
        val runner = runner(probes, result)
        runner.start(CheckupPlace.OWN, probes.link.copy(network = CheckupNetwork("Example Cafe", subnet = "198.51.100.0/24"), handle = 2))
        advanceTimeBy(CheckupRunner.TOTAL)
        assertEquals("foreign", result.record!!.place)
        assertFalse(probes.log.any { it.startsWith("scan") })
        // Unless that one is known to be the user's too.
        val home = runner(probes, result, CheckupKnownNetwork(home, own = true))
        home.start(CheckupPlace.FOREIGN, probes.link.copy(network = CheckupNetwork("Example Cafe"), handle = 2))
        advanceTimeBy(CheckupRunner.TOTAL)
        assertEquals("own", result.record!!.place)
    }

    @Test
    fun withoutANetworkOnlyTagsAndThePhone() {
        for ((kind, reason) in listOf(CheckupLink.Kind.NONE to "noWifi", CheckupLink.Kind.MOBILE to "mobileOnly")) {
            val (record, probes) = checkup { link = CheckupLink(kind) }
            assertEquals(listOf("phone 0", "listen 0", "quiet 30"), probes.log)
            assertEquals(CheckupBlock.entries.filter { it.ofNetwork }.associate { it.code to reason }, reasons(record))
            assertEquals("none", record.place)
            assertNull(record.network)
        }
    }

    @Test
    fun cableAndIpv6() {
        assertEquals(mapOf("wifi" to "wired"), reasons(checkup { link = CheckupLink(CheckupLink.Kind.CABLE, CheckupNetwork(subnet = "192.0.2.0/24"), 1) }.first))
        val (record, probes) = checkup { link = link.copy(ipv6Only = true) }
        assertEquals(mapOf("devices" to "ipv6Only", "forwarding" to "ipv6Only"), reasons(record))
        assertFalse(probes.log.any { it.startsWith("scan") })
    }

    @Test
    fun refusedAccessDoesNotStopTheRest() {
        val (record, _) = checkup {
            wifi = null to CheckupReason.NO_PERMISSION
            trouble = CheckupReason.NO_PERMISSION
        }
        assertEquals(mapOf("wifi" to "noPermission", "trackers" to "noPermission"), reasons(record))
    }

    @Test
    fun hiddenNameIsReadAgainAtTheEnd() {
        val (record, _) = checkup {
            wifi = null to CheckupReason.NAME_HIDDEN
            val slow = scan
            scan = { slow().also { wifi = WifiProtection.OPEN to null } }
        }
        assertTrue(record.isDone(CheckupBlock.WIFI))
        assertEquals("wifiOpen", record.actions.first().rule)
        assertEquals(mapOf("wifi" to "nameHidden"), reasons(checkup { wifi = null to CheckupReason.NAME_HIDDEN }.first))
    }

    @Test
    fun signInPageAndNoInternet() {
        for (reason in listOf(CheckupReason.CAPTIVE_PORTAL, CheckupReason.NO_INTERNET, CheckupReason.VPN)) {
            val (record, probes) = checkup { page = { reason } }
            assertEquals(mapOf("connection" to reason.code, "dns" to reason.code), reasons(record))
            assertFalse(probes.log.any { it.startsWith("certificates") || it.startsWith("names") })
        }
    }

    @Test
    fun fewCertificatesAreNotAnAnswer() {
        // "Not intercepted" is also what a check that reached nobody says.
        val (none, _) = checkup { certificates = { found -> repeat(4) { found(certificate(it, "No reply")) } } }
        assertEquals("noAnswer", reasons(none)["connection"])
        val (one, _) = checkup { certificates = { found -> repeat(4) { found(certificate(it, if (it == 0) null else "No reply")) } } }
        assertEquals("noAnswer", reasons(one)["connection"])
        val (two, _) = checkup { certificates = { found -> repeat(4) { found(certificate(it, if (it < 2) null else "No reply")) } } }
        assertTrue(two.isDone(CheckupBlock.CONNECTION))
        assertEquals("noAnswer", reasons(checkup { names = {} }.first)["dns"])
    }

    @Test
    fun whatCameBeforeTheLimitCounts() {
        val (record, _) = checkup {
            certificates = { found -> repeat(4) { found(certificate(it)); delay(6000) } }
            names = { found -> found(DnsSubstitution("example.com", "203.0.113.9", false)); delay(60_000) }
        }
        assertEquals(emptyMap<String, String?>(), reasons(record))
        assertTrue(record.actions.any { it.rule == "dnsSubstituted" })
    }

    @Test
    fun failedProbeSaysNothing() {
        val (record, _) = checkup {
            page = { error("broken") }
            scan = { error("broken") }
        }
        assertEquals("noInternet", reasons(record)["connection"])
        assertFalse(record.isDone(CheckupBlock.DEVICES))
        assertTrue(record.isDone(CheckupBlock.TRACKERS))
    }

    @Test
    fun limitsHoldWhateverHangs() {
        // A blocked socket does not hear about being cancelled.
        suspend fun hang(): Nothing = withContext(NonCancellable) { delay(10_000_000); error("late") }
        val (silent, pageLog) = checkup { page = { hang() } }
        assertEquals("noInternet", reasons(silent)["connection"])
        assertTrue("scan 8" in pageLog.log)

        val (record, probes) = checkup {
            page = { delay(7900); null }
            certificates = { hang() }
            names = { hang() }
            scan = { hang() }
        }
        assertEquals(
            mapOf("devices" to "timedOut", "forwarding" to "timedOut", "connection" to "timedOut", "dns" to "timedOut"),
            reasons(record),
        )
        assertTrue("scan 22" in probes.log)
        assertTrue("stopScan 172" in probes.log)
        assertTrue(record.finishedAt - record.startedAt <= CheckupRunner.TOTAL)
    }

    @Test
    fun routerThatDoesNotTell() {
        val (record, _) = checkup { scan = { CheckupProbes.Scan.Done(listOf(router), null) } }
        assertEquals(mapOf("forwarding" to "routerSilent"), reasons(record))
        val (vpn, _) = checkup { scan = { CheckupProbes.Scan.Missed(CheckupReason.VPN) } }
        assertEquals(mapOf("devices" to "vpn", "forwarding" to "vpn"), reasons(vpn))
        val (open, _) = checkup { scan = { CheckupProbes.Scan.Done(listOf(router), listOf(PortMapping(80, 80, "192.0.2.9", "TCP"))) } }
        assertTrue(open.actions.any { it.rule == "portForwards" })
    }

    @Test
    fun stopKeepsWhatIsReady() = runTest {
        val probes = Probes(this)
        val result = Result()
        val runner = runner(probes, result)
        runner.start(CheckupPlace.OWN)
        advanceTimeBy(10_000)
        assertEquals(CheckupStep.DEVICES, runner.step)
        runner.stop()
        // At once, without waiting for anything.
        assertFalse(runner.running)
        val record = result.record!!
        assertEquals(mapOf("devices" to "stopped", "forwarding" to "stopped", "trackers" to "stopped"), reasons(record))
        // The devices of the scan that was broken off are not given for a result.
        assertTrue(result.hosts.isEmpty())
        assertTrue(probes.log.last().startsWith("stopScan"))
        assertFalse(probes.listening)
        result.record = null
        advanceTimeBy(200_000)
        assertNull(result.record)
    }

    @Test
    fun backgroundInterrupts() = runTest {
        val probes = Probes(this)
        val result = Result()
        val runner = runner(probes, result)
        runner.start(CheckupPlace.OWN)
        advanceTimeBy(35_000)
        runner.interrupt()
        assertEquals(mapOf("devices" to "interrupted", "forwarding" to "interrupted"), reasons(result.record!!))
        // Nothing but the phone was ready: shown all the same, though the store does not keep it.
        result.record = null
        probes.wifi = null to CheckupReason.NAME_HIDDEN
        runner.start(CheckupPlace.OWN)
        runCurrent()
        runner.interrupt()
        assertFalse(runner.running)
        assertFalse(result.record!!.isWorthSaving)
        assertTrue(result.record!!.isDone(CheckupBlock.PHONE))
    }

    @Test
    fun onlyAtHomeItSpeaksForTheScan() = runTest {
        val runner = runner(Probes(this), Result())
        assertFalse(runner.runsAtHome)
        for (place in listOf(CheckupPlace.OWN, CheckupPlace.FOREIGN)) {
            runner.start(place)
            advanceTimeBy(10_000)
            assertEquals(place == CheckupPlace.OWN, runner.runsAtHome)
            runner.stop()
        }
        assertFalse(runner.runsAtHome)
    }

    @Test
    fun networkThatChangedVoidsWhatWasLearned() {
        val void = CheckupBlock.entries.filter { it.ofNetwork }.associate { it.code to "networkChanged" }
        val (before, log) = checkup { names = { found -> found(null); link = CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork("Example Cafe"), 2) } }
        assertEquals(void, reasons(before))
        assertFalse(log.log.any { it.startsWith("scan") })
        val (during, _) = checkup {
            scan = { link = CheckupLink(CheckupLink.Kind.MOBILE); CheckupProbes.Scan.Done(listOf(router), emptyList()) }
        }
        assertEquals(void, reasons(during))
        assertTrue(during.actions.isEmpty())
    }

    @Test
    fun whatIsAndIsNotAChangeOfNetwork() {
        val named = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        val nameless = home.copy(ssid = null)
        fun check(match: CheckupLink.Match, now: CheckupLink?, was: CheckupLink = named) = assertEquals("$now", match, was.match(now))
        check(CheckupLink.Match.SAME, named.copy(handle = 2))
        // The name is gone, but Android says it is the same connection.
        check(CheckupLink.Match.SAME, named.copy(network = nameless))
        check(CheckupLink.Match.UNSURE, named.copy(network = nameless, handle = 2))
        check(CheckupLink.Match.UNSURE, null)
        val router = "AA:BB:CC:00:00:01"
        val known = named.copy(network = home.copy(gateway = router))
        check(CheckupLink.Match.SAME, named.copy(network = nameless.copy(gateway = router), handle = 2), known)
        check(CheckupLink.Match.OTHER, named.copy(network = nameless.copy(gateway = "AA:BB:CC:00:00:02"), handle = 2), known)
        check(CheckupLink.Match.OTHER, named.copy(network = home.copy(ssid = "Example Cafe")))
        check(CheckupLink.Match.OTHER, named.copy(network = home.copy(subnet = "198.51.100.0/24")))
        check(CheckupLink.Match.OTHER, CheckupLink(CheckupLink.Kind.NONE))
        check(CheckupLink.Match.OTHER, CheckupLink(CheckupLink.Kind.CABLE, nameless, 2), CheckupLink(CheckupLink.Kind.CABLE, nameless, 1))
    }

    private val nameless = CheckupLink(CheckupLink.Kind.WIFI, home.copy(ssid = null), 2)
    private val ofNetwork = CheckupBlock.entries.filter { it.ofNetwork }.associate { it.code to "noAnswer" }
    private val ofScan = mapOf("devices" to "noAnswer", "forwarding" to "noAnswer")

    /** The phone stops saying which network it is on: it hangs, fails, or names it no more. */
    @Test
    fun networkThatIsNotConfirmedIsNotScanned() {
        suspend fun hang(): Nothing = withContext(NonCancellable) { delay(10_000_000); error("late") }
        for (silence in listOf<suspend () -> CheckupLink>({ hang() }, { error("refused") }, { nameless })) {
            // Only just before the scan: the other checks were made on the network, and it is there again at the end.
            val (record, probes) = checkup {
                val fine = links
                var asked = 0
                links = { asked += 1; if (asked == 2) silence() else fine() }
            }
            assertEquals(ofScan, reasons(record))
            assertFalse(probes.log.any { it.startsWith("scan") })
        }
        // Never an answer at all.
        val (record, probes) = checkup { links = { hang() } }
        assertEquals(ofNetwork, reasons(record))
        assertFalse(probes.log.any { it.startsWith("scan") })
        assertTrue(record.finishedAt - record.startedAt <= CheckupRunner.TOTAL)
    }

    @Test
    fun answerAboutANetworkThatLostItsNameIsNotTakenOver() = runTest {
        val probes = Probes(this).apply { link = nameless }
        val result = Result()
        runner(probes, result).start(CheckupPlace.OWN, CheckupLink(CheckupLink.Kind.WIFI, home, 1))
        advanceTimeBy(CheckupRunner.TOTAL)
        // Nothing says that it is another one either, so the answer stands.
        assertEquals("own", result.record!!.place)
        assertEquals(ofNetwork, reasons(result.record!!))
        assertFalse(probes.log.any { it.startsWith("scan") })
    }

    /** The answer was about "Example Home"; the run begins with the name gone, and [later] sets what comes of it. */
    private fun checkupOfLostName(place: CheckupPlace = CheckupPlace.OWN, later: Probes.() -> Unit): Pair<CheckupRecord, Probes> {
        val result = Result()
        lateinit var probes: Probes
        runTest {
            probes = Probes(this).apply { link = nameless; wifi = null to CheckupReason.NAME_HIDDEN }.apply(later)
            runner(probes, result).start(place, CheckupLink(CheckupLink.Kind.WIFI, home, 1))
            advanceTimeBy(CheckupRunner.TOTAL + 1)
        }
        return result.record!! to probes
    }

    @Test
    fun nameThatCameBackAllowsTheScan() {
        // With the connection of the start, and with one more.
        for (handle in listOf(2L, 3L)) {
            val (record, probes) = checkupOfLostName {
                page = { link = CheckupLink(CheckupLink.Kind.WIFI, home, handle); wifi = WifiProtection.OPEN to null; null }
            }
            assertEquals(emptyMap<String, String?>(), reasons(record))
            assertEquals("own", record.place)
            assertEquals("Example Home", record.network?.ssid)
            assertEquals(1, probes.log.count { it.startsWith("scan") })
            assertTrue(record.actions.any { it.rule == "wifiOpen" })
        }
    }

    @Test
    fun nameThatCameBackAtTheEndKeepsWhatIsReady() {
        val (record, probes) = checkupOfLostName {
            var asked = 0
            links = {
                asked += 1
                if (asked == 3) CheckupLink(CheckupLink.Kind.WIFI, home, 3).also { wifi = WifiProtection.GOOD to null } else link
            }
        }
        assertEquals(ofScan, reasons(record))
        assertEquals("own", record.place)
        assertEquals("Example Home", record.network?.ssid)
        assertFalse(probes.log.any { it.startsWith("scan") })
    }

    @Test
    fun answerIsNotAboutTheNetworkThatShowedItsName() {
        val cafe = CheckupLink(CheckupLink.Kind.WIFI, home.copy(ssid = "Example Cafe"), 2)
        val changed = ofNetwork.mapValues { "networkChanged" }
        val (before, probes) = checkupOfLostName { page = { link = cafe; null } }
        assertEquals(changed, reasons(before))
        assertFalse(probes.log.any { it.startsWith("scan") })
        val (atTheEnd, _) = checkupOfLostName {
            var asked = 0
            links = { asked += 1; if (asked == 3) cafe else link }
        }
        assertEquals(changed, reasons(atTheEnd))
    }

    @Test
    fun nameThatCameBackAndWentAgainAfterTheScan() {
        // The same connection all along after the name came back.
        val back = CheckupLink(CheckupLink.Kind.WIFI, home, 3)
        val (record, _) = checkupOfLostName {
            page = { link = back; wifi = WifiProtection.GOOD to null; null }
            scan = { link = back.copy(network = home.copy(ssid = null)); CheckupProbes.Scan.Done(listOf(router), emptyList()) }
        }
        assertEquals(emptyMap<String, String?>(), reasons(record))
    }

    @Test
    fun silenceAtTheEndIsNotTheSameNetwork() {
        suspend fun hang(): Nothing = withContext(NonCancellable) { delay(10_000_000); error("late") }
        fun after(what: suspend () -> CheckupLink) = checkup {
            scan = { links = what; CheckupProbes.Scan.Done(listOf(router), emptyList()) }
        }.first
        assertEquals(ofNetwork, reasons(after { hang() }))
        assertEquals(ofNetwork, reasons(after { error("refused") }))
        // The name alone is gone, after the scan and on the same subnet.
        assertEquals(emptyMap<String, String?>(), reasons(after { nameless }))
        // Without a scan nothing speaks for it.
        val (unsure, _) = checkup { names = { found -> found(null); link = nameless } }
        assertEquals(ofNetwork, reasons(unsure))
        // Gone together with the subnet: nothing says that it is the same one.
        assertEquals(ofNetwork, reasons(after { nameless.copy(network = CheckupNetwork()) }))
    }

    @Test
    fun foreignNetworkIsForeignEvenUnconfirmed() {
        suspend fun hang(): Nothing = withContext(NonCancellable) { delay(10_000_000); error("late") }
        val notScanned = mapOf("devices" to "foreignNetwork", "forwarding" to "foreignNetwork")
        val (record, probes) = checkup(CheckupPlace.FOREIGN) {
            var asked = 0
            links = { asked += 1; if (asked == 2) hang() else link }
        }
        assertEquals(notScanned, reasons(record))
        assertFalse(probes.log.any { it.startsWith("scan") })
        // Not confirmed at the end either: only what was learned is in doubt.
        val (silent, _) = checkup(CheckupPlace.FOREIGN) { names = { found -> found(null); link = nameless } }
        assertEquals(ofNetwork + notScanned, reasons(silent))
        val (moved, _) = checkup(CheckupPlace.FOREIGN) { names = { found -> found(null); link = CheckupLink(CheckupLink.Kind.NONE) } }
        assertEquals(setOf("networkChanged"), reasons(moved).values.toSet())
    }

    /** Android tells the subnet a moment after the name. */
    @Test
    fun subnetThatIsNotKnownYetIsNoOtherNetwork() {
        val early = CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork("Example Home"), 1, ipv6Only = true)
        val full = CheckupLink(CheckupLink.Kind.WIFI, home, 2)
        assertEquals(CheckupLink.Match.SAME, early.match(full))
        assertEquals(CheckupLink.Match.SAME, full.match(early))
        assertEquals(CheckupLink.Match.OTHER, early.match(full.copy(network = CheckupNetwork("Example Cafe", subnet = "192.0.2.0/24"))))
        assertEquals(CheckupLink.Match.UNSURE, full.match(early.copy(network = CheckupNetwork())))
        assertEquals(CheckupLink.Match.UNSURE, nameless.match(CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork(), 3)))
        val (record, _) = checkup { link = early; page = { link = full; null } }
        assertEquals(emptyMap<String, String?>(), reasons(record))
        assertEquals("192.0.2.0/24", record.network?.subnet)
    }

    /** The name is enough to go on, but the scan itself keeps to the subnet of the checkup. */
    @Test
    fun unknownSubnetOpensNoScanElsewhere() = runTest {
        val here = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        val unclear = here.copy(network = CheckupNetwork("Example Home"))
        val cafe = LanTab(this) { "198.51.100.0/24" }
        assertEquals(CheckupReason.NETWORK_CHANGED, CheckupScan(cafe) { unclear }.run(here))
        assertEquals(1, cafe.stopped)
        // Not known at all: there is nothing to hold the scan to.
        val tab = LanTab(this) { "192.0.2.0/24" }
        assertEquals(CheckupReason.NO_ANSWER, CheckupScan(tab) { unclear }.run(unclear))
        assertEquals(0, tab.started)
    }

    @Test
    fun clearedListIsNoAnswer() = runTest {
        val here = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        // The checkup's own scan, and one the user had started.
        for (own in listOf(true, false)) {
            val tab = LanTab(this) { "192.0.2.0/24" }
            if (!own) tab.scan()
            val reason = async { CheckupScan(tab) { here }.run(here) }
            advanceTimeBy(5_050)
            tab.scanning = false
            tab.subnet = null
            tab.finishedAt = null
            advanceTimeBy(200)
            assertEquals(CheckupReason.NO_ANSWER, reason.await())
            assertEquals(1, tab.started)
        }
        // "Stop" of that tab is still a stop.
        val tab = LanTab(this) { "192.0.2.0/24" }
        val reason = async { CheckupScan(tab) { here }.run(here) }
        advanceTimeBy(5_050)
        tab.stop()
        assertEquals(CheckupReason.STOPPED, reason.await())
    }

    /** One thing runs at a time. */
    @Test
    fun notWhileAHotelCheckIsOn() = runTest {
        val store = CheckupStore()
        var stay = true
        val runner = CheckupRunner(
            backgroundScope, Probes(this), store::known, time = { testScheduler.currentTime }, finished = store::add, isBusy = { stay },
        )
        runner.start(CheckupPlace.OWN)
        assertFalse(runner.running)
        advanceTimeBy(CheckupRunner.TOTAL)
        assertNull(store.latest)
        stay = false
        runner.start(CheckupPlace.OWN)
        assertTrue(runner.running)
    }

    @Test
    fun theSecondCheckupComparesWithTheFirst() = runTest {
        val probes = Probes(this)
        val store = CheckupStore()
        val runner = CheckupRunner(backgroundScope, probes, store::known, { 1 + testScheduler.currentTime }, { testScheduler.currentTime }, store::add)
        store.answer(home, own = true)
        val nas = CheckupHost("192.0.2.30", "example-nas", prints = listOf("name:example-nas", "ip:192.0.2.30"), risks = mapOf("ftp" to listOf(21)))
        probes.scan = { CheckupProbes.Scan.Done(listOf(router, nas), emptyList()) }
        runner.start(CheckupPlace.OWN)
        advanceTimeBy(CheckupRunner.TOTAL)
        assertEquals(listOf("ftp", "routerUpnp", "reviewDevices"), store.latest!!.actions.map { it.rule })
        assertNull(store.comparison(store.latest!!)!!.since)
        val guest = CheckupHost("192.0.2.40", "guest", prints = listOf("name:guest", "ip:192.0.2.40"))
        probes.scan = { CheckupProbes.Scan.Done(listOf(router, nas.copy(risks = emptyMap()), guest), emptyList()) }
        runner.start(CheckupPlace.OWN)
        advanceTimeBy(CheckupRunner.TOTAL)
        assertEquals(listOf("newDevice", "routerUpnp"), store.latest!!.actions.map { it.rule })
        val change = store.comparison(store.latest!!)!!
        assertEquals(listOf("ftp"), change.fixed.map { it.rule.code })
        assertEquals(listOf("newDevice"), change.new.map { it.rule.code })
    }

    /** The scan of the LAN tab: [length] seconds long, of the network the phone was on when it began. */
    private class LanTab(private val test: TestScope, private val network: () -> String?) : CheckupScan.Scanner {
        var started = 0
        var stopped = 0
        /** How long it takes to begin after it was asked to. */
        var delay = 0L
        override var scanning = false
        override var finishedAt: Long? = null
        override var subnet: String? = null
        override fun scan() {
            started += 1
            fun begin() {
                scanning = true
                subnet = network()
            }
            if (delay == 0L) begin()
            test.backgroundScope.launch {
                if (delay > 0) delay(delay).also { begin() }
                delay(20_000)
                if (!scanning) return@launch
                scanning = false
                finishedAt = test.testScheduler.currentTime
            }
        }
        override fun stop() {
            stopped += 1
            scanning = false
        }
    }

    @Test
    fun waitedScanIsNotRepeatedOnAnotherNetwork() = runTest {
        val here = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        val cafe = CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork("Example Cafe", subnet = "198.51.100.0/24"), 2)
        // The scan is of the network the phone was on before the checkup, or of the checkup's own.
        for (scanned in listOf("203.0.113.0/24", "192.0.2.0/24")) {
            var link = here
            val tab = LanTab(this) { scanned }
            tab.scan()
            val scan = CheckupScan(tab) { link }
            val result = async { scan.run(here) }
            advanceTimeBy(10_000)
            link = cafe
            advanceTimeBy(30_000)
            assertEquals(CheckupReason.NETWORK_CHANGED, result.await())
            assertEquals(1, tab.started)
        }
    }

    @Test
    fun scanStartsOnlyOnTheNetworkOfTheCheckup() = runTest {
        val here = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        val tab = LanTab(this) { "192.0.2.0/24" }
        assertEquals(CheckupReason.NETWORK_CHANGED, CheckupScan(tab) { CheckupLink(CheckupLink.Kind.MOBILE) }.run(here))
        assertEquals(0, tab.started)
        assertNull(CheckupScan(tab) { here }.run(here))
        assertEquals(1, tab.started)
    }

    @Test
    fun scanThatBeganOnAnotherNetworkIsBrokenOff() = runTest {
        val here = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        // At once, or a moment after it was asked for.
        for (wait in listOf(0L, 90L)) {
            val tab = LanTab(this) { "198.51.100.0/24" }.apply { delay = wait }
            val began = testScheduler.currentTime
            assertEquals(CheckupReason.NETWORK_CHANGED, CheckupScan(tab) { here }.run(here))
            assertEquals(1, tab.started)
            assertEquals(1, tab.stopped)
            assertTrue(testScheduler.currentTime - began <= 200)
        }
    }

    @Test
    fun scanNeedsAnAnswerAboutTheNetwork() = runTest {
        val here = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        val tab = LanTab(this) { "192.0.2.0/24" }
        val hangs = CheckupScan(tab) { withContext(NonCancellable) { delay(10_000_000); here } }
        assertEquals(CheckupReason.NO_ANSWER, hangs.run(here))
        assertEquals(CheckupReason.NO_ANSWER, CheckupScan(tab) { nameless }.run(here))
        assertEquals(0, tab.started)
    }

    @Test
    fun waitedScanOfTheNetworkBeforeIsRepeatedAtHome() = runTest {
        val here = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        var subnet = "203.0.113.0/24"
        val tab = LanTab(this) { subnet }
        tab.scan()
        subnet = "192.0.2.0/24"
        val scan = CheckupScan(tab) { here }
        val result = async { scan.run(here) }
        advanceTimeBy(10_000)
        // Not the checkup's own yet: "Stop" leaves it alone.
        scan.stop()
        assertEquals(0, tab.stopped)
        advanceTimeBy(15_000)
        assertEquals(2, tab.started)
        // The own one is broken off, though the one before it had ended.
        scan.stop()
        assertEquals(1, tab.stopped)
        assertEquals(CheckupReason.STOPPED, result.await())
    }

    @Test
    fun scanRefusedByTheSystemIsNotListening() {
        val radio = ScanPulse()
        assertFalse(radio.isRunning)
        radio.started("first")
        assertTrue(radio.isRunning)
        radio.refused("first")
        assertFalse(radio.isRunning)
        radio.started("second")
        // Late news about the scan before.
        radio.refused("first")
        assertTrue(radio.isRunning)
        radio.stopped()
        assertFalse(radio.isRunning)

        assertEquals(CheckupReason.NO_ANSWER, silence(null, allowed = true, hears = false))
        assertNull(silence(null, allowed = true, hears = true))
        assertEquals(CheckupReason.NO_PERMISSION, silence(null, allowed = false, hears = false))
        assertEquals(CheckupReason.BLUETOOTH_OFF, silence(DeviceBleScanner.Availability.POWERED_OFF, allowed = true, hears = false))
        val (record, _) = checkup { trouble = silence(null, allowed = true, hears = false) }
        assertEquals(mapOf("trackers" to "noAnswer"), reasons(record))
    }

    @Test
    fun namelessNetworkSaysWhy() {
        val refused = nameless(hasLocation = false, isLocationOn = true)
        assertTrue("precise location" in refused)
        assertEquals(refused, nameless(hasLocation = false, isLocationOn = false))
        assertTrue("turned off on the phone" in nameless(hasLocation = true, isLocationOn = false))
        assertEquals("The system did not name this network, so Spectra will ask again next time.", nameless(hasLocation = true, isLocationOn = true))
    }

    @Test
    fun missingAccessIsCalledRefusedOnlyAfterTheQuestion() {
        assertFalse(isRefused(askedBefore = false, mayAskAgain = false))
        assertTrue(isRefused(askedBefore = false, mayAskAgain = true))
        assertTrue(isRefused(askedBefore = true, mayAskAgain = false))
    }

    @Test
    fun preparationWaitsForContinue() {
        val here = CheckupLink(CheckupLink.Kind.WIFI, home, 1)
        val none = CheckupLink(CheckupLink.Kind.NONE)
        fun step(link: CheckupLink?, own: Boolean?, asked: Boolean = true, agreed: Boolean = false, questioned: Boolean = false) =
            preparation(asked, agreed, questioned, link, own)
        // Opened by the scene with nothing to ask.
        assertEquals(Preparation.READY, step(here, own = true))
        assertEquals(Preparation.READY, step(none, own = null))
        assertEquals(Preparation.QUESTION, step(here, own = null))
        assertEquals(Preparation.WAIT, step(null, own = null))
        assertEquals(Preparation.ACCESS, step(here, own = true, asked = false))
        // After "Continue" and the system's question it goes on by itself.
        assertEquals(Preparation.START, step(here, own = true, agreed = true))
        assertEquals(Preparation.START, step(none, own = null, agreed = true))
        // The network was lost while the question about it was on the screen.
        assertEquals(Preparation.READY, step(none, own = null, agreed = true, questioned = true))
    }

    @Test
    fun aResultSeenToEndOpens() {
        val before = setOf("2", "1")
        assertEquals(AwaitedResult.WAIT, awaitedResult(before, underway = true, watched = true, latest = "2"))
        assertEquals(AwaitedResult.OPEN, awaitedResult(before, underway = false, watched = true, latest = "3"))
        // One started from the card was not asked for from an old result.
        assertEquals(AwaitedResult.WAIT, awaitedResult(null, underway = false, watched = true, latest = "3"))
    }

    @Test
    fun aResultThatCameWhileTheUserWasElsewhereDoesNotOpen() {
        // On another screen, or in a window of the tab. It is dropped for good: closing the window does not open it.
        assertEquals(AwaitedResult.DROP, awaitedResult(setOf("2", "1"), underway = false, watched = false, latest = "3"))
    }

    @Test
    fun goingBackFromThePreparationEndsTheWait() {
        val before = setOf("2", "1")
        // About to begin: the network is being looked at.
        assertEquals(AwaitedResult.WAIT, awaitedResult(before, underway = true, watched = false, latest = "2"))
        assertEquals(AwaitedResult.DROP, awaitedResult(before, underway = false, watched = false, latest = "2"))
        // The checkups were all deleted after that.
        assertEquals(AwaitedResult.DROP, awaitedResult(before, underway = false, watched = false, latest = null))
    }

    @Test
    fun theNewResultOpensWhenTheNewestWasDeletedMeanwhile() {
        val before = setOf("2", "1")
        assertEquals(AwaitedResult.WAIT, awaitedResult(before, underway = true, watched = true, latest = "1"))
        assertEquals(AwaitedResult.OPEN, awaitedResult(before, underway = false, watched = true, latest = "3"))
        // The one that is now on top is an old one, not what was asked for.
        assertEquals(AwaitedResult.DROP, awaitedResult(before, underway = false, watched = true, latest = "1"))
    }

    @Test
    fun preparationGoesOnOnceNothingIsMissing() {
        assertFalse(goesOn(asking = false, missing = listOf("location")))
        assertTrue(goesOn(asking = true, missing = listOf("location")))
        // Allowed in the settings, not by the system's question.
        assertTrue(goesOn(asking = false, missing = emptyList()))
    }

    @Test
    fun oldPatch() {
        val today = LocalDate.of(2026, 12, 26)
        assertFalse(PhoneSelfCheck.isOld("2026-06-26", today))
        assertTrue(PhoneSelfCheck.isOld("2026-06-25", today))
        assertFalse(PhoneSelfCheck.isOld("unknown", today))
    }
}
