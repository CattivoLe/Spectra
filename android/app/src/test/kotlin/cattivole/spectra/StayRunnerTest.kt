package cattivole.spectra

import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.ClientTraffic
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.MacAddress
import cattivole.spectra.core.NetworkStore
import cattivole.spectra.core.SensorProtocol
import cattivole.spectra.core.StayBlock
import cattivole.spectra.core.StayHost
import cattivole.spectra.core.StayNetwork
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayRecord
import cattivole.spectra.core.StayRules
import cattivole.spectra.core.StayTag
import cattivole.spectra.core.StayVerdict
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.platform.CheckupLink
import cattivole.spectra.platform.StayProbes
import cattivole.spectra.platform.StayRunner
import cattivole.spectra.platform.StaySensor
import cattivole.spectra.platform.StayStep
import cattivole.spectra.platform.StaySweep
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** One hotel check with made-up probes and a clock that only the test moves. Mirrors the iOS `StayRunnerTests`. */
@OptIn(ExperimentalCoroutinesApi::class)
class StayRunnerTest {
    private val wifi = CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork("Guest Example", "AA:BB:CC:00:00:01", "192.0.2.0/24"), 1)
    private val elsewhere = CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork("Cafe Example", subnet = "198.51.100.0/24"), 2)
    private val router = StayHost("192.0.2.1", kind = DeviceArt.ROUTER, isRouter = true)
    private val neighbour = StayHost("192.0.2.9", name = "Lamp")
    private val camera = StayHost("192.0.2.20", hasRtsp = true)

    private fun whole(vararg hosts: StayHost) = StaySweep(hosts.toList(), 254, 254, 254)

    /** The sensor: a scan takes [length], and [sent] says what is heard in each. */
    private class Sensor(private val test: TestScope) : StaySensor {
        override var isConnected = false
        override var isScanning = false
        override var scans = 7
        override var traffic: List<ClientTraffic>? = emptyList()
        var asked = 0
        var length = 8000L
        var isOld = false
        var sent: (Int) -> List<ClientTraffic> = { emptyList() }

        /** Which of the scans are cut short. */
        var cut: (Int) -> Boolean = { false }

        override fun scan() {
            asked += 1
            val number = asked
            isScanning = true
            test.backgroundScope.launch {
                delay(length)
                isScanning = false
                if (!isConnected || cut(number)) return@launch
                traffic = if (isOld) null else sent(number)
                scans += 1
            }
        }
    }

    private inner class Probes(private val test: TestScope) : StayProbes {
        /** Everything that goes to the network, with the second. */
        val sent = mutableListOf<String>()
        var link: () -> CheckupLink? = { wifi }
        var vpn: (Long) -> Boolean = { false }
        var page: suspend () -> CheckupReason? = { delay(1000); null }
        var scan: suspend (suspend () -> Boolean?, (StaySweep) -> Unit) -> StayReason? = { _, found ->
            delay(10_000)
            found(whole(router, neighbour))
            null
        }
        var trouble: () -> CheckupReason? = { null }
        var tags: () -> List<StayTag> = { emptyList() }

        /** How long the phone thinks before it says where it is. */
        var linkTakes = 0L
        var listening = false
        override val sensor = Sensor(test)

        val now get() = test.testScheduler.currentTime

        override suspend fun link(): CheckupLink {
            delay(linkTakes)
            return link.invoke() ?: awaitCancellation()
        }
        override fun hasVpn() = vpn(now)
        override suspend fun page() = page.invoke().also { sent += "page" }
        override suspend fun scan(isSame: suspend () -> Boolean?, found: (StaySweep) -> Unit): StayReason? {
            sent += "scan ${now / 1000}"
            return scan.invoke(isSame, found)
        }
        override fun listen(on: Boolean) {
            listening = on
        }
        override fun bluetoothTrouble() = trouble()
        override fun tags(start: Long) = tags().withIndex().associate { (index, tag) -> "$index" to tag }
    }

    private class Outcome(val record: StayRecord, val probes: Probes, val took: Long)

    /** Runs a check to its end; [during] does something to it on the way. */
    private fun check(
        agreed: Boolean = true, asked: CheckupLink = wifi, during: suspend TestScope.(StayRunner, Probes) -> Unit = { _, _ -> }, set: Probes.() -> Unit = {},
    ): Outcome {
        var record: StayRecord? = null
        lateinit var probes: Probes
        var took = 0L
        runTest {
            probes = Probes(this).apply(set)
            val runner = StayRunner(
                backgroundScope, probes, clock = { 1_000_000 + testScheduler.currentTime }, time = { testScheduler.currentTime },
                finished = {
                    assertNull("ends once", record)
                    record = it
                    took = testScheduler.currentTime
                },
            )
            assertEquals(0, runner.current)
            runner.start(asked, agreed)
            assertTrue(runner.running)
            assertEquals(1, runner.current)
            during(runner, probes)
            advanceTimeBy(StayRunner.TOTAL + 1)
            assertFalse(runner.running)
        }
        assertFalse(probes.listening)
        return Outcome(record!!, probes, took)
    }

    private fun reasons(record: StayRecord) = record.missed.associateWith { record.reason(it) }

    @Test
    fun aWholeCheck() {
        val done = check()
        assertEquals(mapOf(StayBlock.AIR to StayReason.NO_SENSOR), reasons(done.record))
        assertEquals(StayVerdict.QUIET, StayRules.verdict(done.record))
        // 30 s of Bluetooth are the longest.
        assertEquals(30_000L, done.took)
        assertEquals(StayNetwork("Guest Example", "192.0.2.0/24"), done.record.network)
        assertEquals(listOf<Any?>(254, 254, 1, 1), done.record.let { listOf(it.swept, it.total, it.seen, it.rules) })
        assertEquals(listOf("page", "scan 1"), done.probes.sent)
    }

    // Consent

    /** AC-5. */
    @Test
    fun nothingIsSentWithoutConsent() {
        val done = check(agreed = false) { sensor.isConnected = true }
        assertTrue(done.probes.sent.isEmpty())
        assertEquals(mapOf(StayBlock.NETWORK to StayReason.NOT_AGREED), reasons(done.record))
        assertNull(done.record.network)
        assertEquals(StayVerdict.PARTIAL, StayRules.verdict(done.record))
    }

    /** AC-5. */
    @Test
    fun withoutWifiThereIsNothingToAgreeTo() {
        val none = check(asked = CheckupLink(CheckupLink.Kind.NONE))
        assertEquals(StayReason.NO_WIFI, none.record.reason(StayBlock.NETWORK))
        val mobile = check(agreed = false, asked = CheckupLink(CheckupLink.Kind.MOBILE))
        assertEquals(StayReason.MOBILE_ONLY, mobile.record.reason(StayBlock.NETWORK))
        assertTrue(none.probes.sent.isEmpty() && mobile.probes.sent.isEmpty())
    }

    /** A cable is no Wi‑Fi: nothing is sent there even with a yes. */
    @Test
    fun aCableIsNoWifi() {
        val cable = CheckupLink(CheckupLink.Kind.CABLE, CheckupNetwork(subnet = "192.0.2.0/24"), 3)
        for (agreed in listOf(true, false)) {
            val done = check(agreed, cable) { link = { cable } }
            assertEquals(StayReason.NO_WIFI, done.record.reason(StayBlock.NETWORK))
            assertTrue(done.probes.sent.isEmpty())
        }
        // It took the place of the Wi‑Fi that was agreed about.
        val instead = check { link = { cable } }
        assertEquals(StayReason.NETWORK_CHANGED, instead.record.reason(StayBlock.NETWORK))
        assertTrue(instead.probes.sent.isEmpty())
    }

    // The network changes

    /** AC-14, AC-5: consent was given about another network. */
    @Test
    fun anotherNetworkBeforeTheStart() {
        val done = check { link = { elsewhere } }
        assertTrue(done.probes.sent.isEmpty())
        assertEquals(StayReason.NETWORK_CHANGED, done.record.reason(StayBlock.NETWORK))
    }

    /** AC-14. */
    @Test
    fun theNetworkChangesDuringTheScan() {
        val done = check {
            tags = { listOf(StayTag(TrackerAssessment.Kind.TILE, null, -50)) }
            link = { if (now < 5000) wifi else elsewhere }
            scan = { isSame, found ->
                found(whole(router, camera))
                delay(8000)
                if (isSame() == true) null else StayReason.NETWORK_CHANGED
            }
        }
        assertEquals(StayReason.NETWORK_CHANGED, done.record.reason(StayBlock.NETWORK))
        // What was found there goes, what was heard stays.
        assertEquals(listOf("trackerNearby"), done.record.findings.flatMap { it.signs })
        assertEquals(listOf(null, null, null), done.record.let { listOf(it.swept, it.total, it.seen) })
    }

    /** AC-14: the scan has ended, and the last look says it is another network. */
    @Test
    fun theNetworkChangesAfterTheScan() {
        val done = check {
            link = { if (now < 20_000) wifi else elsewhere }
            scan = { _, found -> found(whole(router, camera)); null }
        }
        assertEquals(StayReason.NETWORK_CHANGED, done.record.reason(StayBlock.NETWORK))
        assertTrue(done.record.findings.isEmpty())
    }

    @Test
    fun theSameNetwork() {
        val unnamed = wifi.copy(network = CheckupNetwork(subnet = "192.0.2.0/24"), handle = null)
        // Without a name the subnet is enough; a reconnection to the same network is no change.
        for (later in listOf(unnamed, wifi.copy(handle = 9))) assertTrue(check { link = { later } }.record.isDone(StayBlock.NETWORK))
        val other = unnamed.copy(network = CheckupNetwork(subnet = "198.51.100.0/24"))
        assertEquals(StayReason.NETWORK_CHANGED, check(asked = unnamed) { link = { other } }.record.reason(StayBlock.NETWORK))
    }

    /** The name was known when the user was asked and is gone by the start: the same subnet is the same network. */
    @Test
    fun networkWithoutANameIsKnownByItsSubnet() {
        val unnamed = CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork(subnet = "192.0.2.0/24"), 5)
        val lost = check { link = { unnamed } }
        assertEquals(listOf("page", "scan 1"), lost.probes.sent)
        assertTrue(lost.record.isDone(StayBlock.NETWORK))
        // In the file it has the name the user was asked about.
        assertEquals(StayNetwork("Guest Example", "192.0.2.0/24"), lost.record.network)
        // The other way round, too.
        assertTrue(check(asked = unnamed).record.isDone(StayBlock.NETWORK))
        // Another subnet is another network.
        val other = check { link = { unnamed.copy(network = CheckupNetwork(subnet = "198.51.100.0/24")) } }
        assertEquals(StayReason.NETWORK_CHANGED, other.record.reason(StayBlock.NETWORK))
        assertTrue(other.probes.sent.isEmpty())
    }

    /** The phone's own answer is waited for 5 s, and without it nothing is sent. */
    @Test
    fun thePhoneIsWaitedForFiveSeconds() {
        assertTrue(check { linkTakes = 4900 }.record.isDone(StayBlock.NETWORK))
        val silent = check { linkTakes = 5100 }
        assertEquals(StayReason.NO_ANSWER, silent.record.reason(StayBlock.NETWORK))
        assertTrue(silent.probes.sent.isEmpty())
    }

    /** The system does not say where the phone is in the end: not checked, but nothing says that it has moved. */
    @Test
    fun noAnswerAtTheEndIsNoCheck() {
        val done = check {
            link = { wifi.takeIf { now < 20_000 } }
            scan = { _, found -> found(whole(router, camera)); null }
        }
        assertEquals(StayReason.NO_ANSWER, done.record.reason(StayBlock.NETWORK))
        assertEquals(listOf("192.0.2.20"), done.record.findings.map { it.ip })
        // What had stopped the scan already says more.
        val stopped = check { link = { wifi.takeIf { now < 20_000 } }; scan = { _, found -> found(whole(router, camera)); StayReason.VPN } }
        assertEquals(StayReason.VPN, stopped.record.reason(StayBlock.NETWORK))
    }

    /** On at the start or at the end: devices may have been out of sight, whoever else has answered. */
    @Test
    fun aVpnAtEitherEnd() {
        for (isOn in listOf<(Long) -> Boolean>({ it < 5000 }, { it >= 5000 })) {
            val done = check { vpn = isOn }
            assertEquals(StayReason.VPN, done.record.reason(StayBlock.NETWORK))
            assertEquals(1, done.record.seen)
            assertEquals(StayVerdict.PARTIAL, StayRules.verdict(done.record))
        }
    }

    /** Whatever else has stopped the scan or left it without an answer, only another network says more. */
    @Test
    fun aVpnSaysMoreThanTheRest() {
        val everybody = whole(*(1..200).map { StayHost("192.0.2.$it") }.toTypedArray())
        val scans = listOf<suspend (suspend () -> Boolean?, (StaySweep) -> Unit) -> StayReason?>(
            { _, found -> found(whole(router, camera)); awaitCancellation() },
            { _, found -> found(everybody); awaitCancellation() },
            { _, found -> found(everybody); null },
            { _, found -> found(whole(router, camera)); StayReason.NO_ANSWER },
        )
        for (isOn in listOf<(Long) -> Boolean>({ it < 5000 }, { it >= 1000 })) {
            for ((index, ended) in scans.withIndex()) {
                val done = check { vpn = isOn; scan = { isSame, found -> delay(5000); ended(isSame, found) } }
                assertEquals("$index", StayReason.VPN, done.record.reason(StayBlock.NETWORK))
            }
            val changed = check { vpn = isOn; scan = { _, _ -> delay(5000); StayReason.NETWORK_CHANGED } }
            assertEquals(StayReason.NETWORK_CHANGED, changed.record.reason(StayBlock.NETWORK))
        }
    }

    /** The file names the network of the consent even where not one packet went out. */
    @Test
    fun theNetworkOfTheConsentIsKept() {
        val agreed = StayNetwork("Guest Example", "192.0.2.0/24")
        val moved = check { link = { elsewhere } }.record
        assertEquals(StayReason.NETWORK_CHANGED to agreed, moved.reason(StayBlock.NETWORK) to moved.network)
        val silent = check { link = { null } }.record
        assertEquals(StayReason.NO_ANSWER to agreed, silent.reason(StayBlock.NETWORK) to silent.network)
        val stopped = check(during = { runner, _ -> advanceTimeBy(1000); runner.stop() }) { link = { null } }.record
        assertEquals(agreed, stopped.network)
    }

    /** Some routers name the network after their hardware address. */
    @Test
    fun theNameOfTheNetworkIsCleaned() {
        fun kept(ssid: String) = wifi.copy(network = CheckupNetwork(ssid, subnet = "192.0.2.0/24")).let { net -> check(asked = net) { link = { net } } }.record
        assertEquals(StayNetwork("Guest", "192.0.2.0/24"), kept("GuestAABBCC000001").network)
        assertEquals(StayNetwork(null, "192.0.2.0/24"), kept("AA:BB:CC:00:00:01").network)
        assertTrue(kept("GuestAABBCC000001").isDone(StayBlock.NETWORK))
    }

    // What is in the way

    /** AC-9. */
    @Test
    fun nobodyIsSeen() {
        val empty: Probes.() -> Unit = { scan = { _, found -> found(whole(router)); null } }
        fun reason(set: Probes.() -> Unit) = check { empty(); set() }.record.also {
            assertEquals(StayVerdict.PARTIAL, StayRules.verdict(it))
        }.reason(StayBlock.NETWORK)
        assertEquals(StayReason.NO_NEIGHBOURS, reason { })
        assertEquals(StayReason.VPN, reason { vpn = { true }; page = { CheckupReason.CAPTIVE_PORTAL } })
        assertEquals(StayReason.CAPTIVE_PORTAL, reason { page = { CheckupReason.CAPTIVE_PORTAL } })
        assertEquals(StayReason.NO_INTERNET, reason { page = { CheckupReason.NO_INTERNET } })
        assertEquals(StayReason.NO_INTERNET, reason { page = { awaitCancellation() } })
    }

    @Test
    fun aClosedInternetDoesNotStopTheScan() {
        val done = check { page = { CheckupReason.CAPTIVE_PORTAL } }
        assertTrue(done.record.isDone(StayBlock.NETWORK))
    }

    /** AC-9. */
    @Test
    fun everybodyAnswers() {
        val done = check { scan = { _, found -> found(whole(*(1..200).map { StayHost("192.0.2.$it") }.toTypedArray())); null } }
        assertEquals(StayReason.ANSWERS_FOR_ALL, done.record.reason(StayBlock.NETWORK))
        assertNull(done.record.seen)
        assertEquals(StayVerdict.PARTIAL, StayRules.verdict(done.record))
    }

    /** The questions to the few that stood out did not end in time: that everybody answers is known already. */
    @Test
    fun everybodyAnswersAndTheTimeRunsOut() {
        val everybody = (1..200).map { StayHost("192.0.2.$it") } + camera.copy(ip = "192.0.2.220")
        val done = check { scan = { _, found -> found(whole(*everybody.toTypedArray())); awaitCancellation() } }
        assertEquals(StayReason.ANSWERS_FOR_ALL, done.record.reason(StayBlock.NETWORK))
        assertNull(done.record.seen)
        assertEquals(listOf("192.0.2.220"), done.record.findings.map { it.ip })
        // Not all were asked yet: it cannot be told.
        val part = check { scan = { _, found -> found(StaySweep(everybody.take(60), 64, 254, 254)); awaitCancellation() } }
        assertEquals(StayReason.TIMED_OUT, part.record.reason(StayBlock.NETWORK))
    }

    @Test
    fun theScanSaysWhatStoppedIt() {
        assertEquals(StayReason.VPN, check { scan = { _, _ -> StayReason.VPN } }.record.reason(StayBlock.NETWORK))
        assertEquals(StayReason.IPV6_ONLY, check { link = { wifi.copy(ipv6Only = true) } }.record.reason(StayBlock.NETWORK))
    }

    /** The VPN came up while the devices were asked: what is found stays, but the network was not checked. */
    @Test
    fun aVpnDuringTheQuestionsIsNotAQuietNetwork() {
        val done = check { scan = { _, found -> found(whole(router, neighbour)); delay(5000); StayReason.VPN } }
        assertEquals(StayReason.VPN, done.record.reason(StayBlock.NETWORK))
        assertEquals(StayVerdict.PARTIAL, StayRules.verdict(done.record))
    }

    /** The connection was lost and came back during the scan: the network was not checked, but what was found stays. */
    @Test
    fun aConnectionThatCameBackKeepsTheFindings() {
        val lost: Probes.() -> Unit = { scan = { _, found -> found(whole(router, camera)); delay(5000); StayReason.NO_ANSWER } }
        val back = check { lost(); link = { if (now < 5000) wifi else wifi.copy(handle = 2) } }.record
        assertEquals(StayReason.NO_ANSWER, back.reason(StayBlock.NETWORK))
        assertEquals(listOf("192.0.2.20"), back.findings.map { it.ip })
        assertEquals(StayVerdict.LOOK, StayRules.verdict(back))
        // On another network by the end: that one's rules hold.
        val other = check { lost(); link = { if (now < 5000) wifi else elsewhere } }.record
        assertEquals(StayReason.NETWORK_CHANGED, other.reason(StayBlock.NETWORK))
        assertTrue(other.findings.isEmpty())
    }

    // It ends early

    /** AC-14: a camera that was noticed must not be hidden by a limit. */
    @Test
    fun aScanWithoutEnd() {
        val done = check { scan = { _, found -> found(whole(router, camera)); awaitCancellation() } }
        assertEquals(StayReason.TIMED_OUT, done.record.reason(StayBlock.NETWORK))
        assertEquals(StayVerdict.LOOK, StayRules.verdict(done.record))
        assertEquals(1, done.record.seen)
        assertTrue(done.took <= StayRunner.TOTAL)
    }

    /** AC-14. */
    @Test
    fun stoppedWithAFinding() {
        val done = check(during = { runner, _ -> advanceTimeBy(5000); runner.stop() }) {
            scan = { _, found -> found(whole(router, camera)); awaitCancellation() }
        }
        assertEquals(5000L, done.took)
        assertEquals(
            mapOf(StayBlock.NETWORK to StayReason.STOPPED, StayBlock.AIR to StayReason.NO_SENSOR, StayBlock.TRACKERS to StayReason.STOPPED),
            reasons(done.record),
        )
        assertEquals(listOf("192.0.2.20"), done.record.findings.map { it.ip })
        assertTrue(done.record.isWorthSaving)
    }

    /** AC-14. */
    @Test
    fun theAppGoesToTheBackground() {
        val done = check(during = { runner, _ -> advanceTimeBy(3000); runner.interrupt() }) { sensor.isConnected = true }
        assertEquals(StayBlock.entries.associateWith { StayReason.INTERRUPTED }, reasons(done.record))
        assertFalse(done.record.isWorthSaving)
    }

    /** One thing runs at a time: not a packet is sent while the usual checkup is on. */
    @Test
    fun notWhileTheCheckupIsOn() = runTest {
        val probes = Probes(this)
        var checkup = true
        var ended = 0
        val runner = StayRunner(backgroundScope, probes, time = { testScheduler.currentTime }, finished = { ended += 1 }, isBusy = { checkup })
        assertFalse(runner.start(wifi, agreed = true))
        advanceTimeBy(StayRunner.TOTAL + 1)
        assertFalse(runner.running || probes.listening)
        assertEquals(0 to 0, ended to probes.sent.size)
        checkup = false
        assertTrue(runner.start(wifi, agreed = true))
        assertFalse(runner.start(wifi, agreed = true))
        advanceTimeBy(StayRunner.TOTAL + 1)
        assertEquals(1, ended)
    }

    /** A rotation or a fold does not let go of the sensor that listens; leaving the app does, and so does everything else. */
    @Test
    fun theSensorStaysOverARotation() {
        assertTrue(keepsSensor(leaving = false, isStayRunning = true))
        assertFalse(keepsSensor(leaving = false, isStayRunning = false))
        assertFalse(keepsSensor(leaving = true, isStayRunning = true))
        assertFalse(keepsSensor(leaving = true, isStayRunning = false))
    }

    @Test
    fun aSecondStartChangesNothing() {
        val done = check(during = { runner, _ -> advanceTimeBy(1000); runner.start(elsewhere, true) })
        assertEquals("Guest Example", done.record.network?.ssid)
        assertEquals(1, done.probes.sent.count { it.startsWith("scan") })
    }

    // Bluetooth

    @Test
    fun bluetoothSaysWhyItIsNotHeard() {
        val reasons = mapOf(
            CheckupReason.BLUETOOTH_OFF to StayReason.BLUETOOTH_OFF, CheckupReason.NO_PERMISSION to StayReason.NO_PERMISSION,
            CheckupReason.UNSUPPORTED to StayReason.UNSUPPORTED, CheckupReason.NO_ANSWER to StayReason.NO_ANSWER,
        )
        for ((said, kept) in reasons) {
            val done = check(agreed = false) { trouble = { said } }
            assertEquals(kept, done.record.reason(StayBlock.TRACKERS))
            // There is nothing to wait for.
            assertTrue(done.took <= if (said == CheckupReason.NO_ANSWER) 5250 else 250)
        }
    }

    @Test
    fun bluetoothMayStartLate() {
        val done = check(agreed = false) { trouble = { CheckupReason.NO_ANSWER.takeIf { now <= 2000 } } }
        assertTrue(done.record.isDone(StayBlock.TRACKERS))
        assertEquals(32_000L, done.took)
    }

    /** It went off in the middle and came back: the count stops and goes on, it does not begin anew. */
    @Test
    fun bluetoothThatWentAwayAndCameBack() {
        val slow: Probes.() -> Unit = { scan = { _, found -> delay(59_000); found(whole(router, neighbour)); null } }
        fun off(from: Long, to: Long) = check { slow(); trouble = { CheckupReason.BLUETOOTH_OFF.takeIf { now > from && now <= to } } }
        val early = off(10_000, 20_000)
        assertTrue(early.record.isDone(StayBlock.TRACKERS))
        assertEquals(60_000L, early.took)
        // 10 s before and 20 s after: the rest is waited for.
        val late = off(10_000, 55_000)
        assertTrue(late.record.isDone(StayBlock.TRACKERS))
        assertEquals(75_000L, late.took)
        // It did not come back.
        assertEquals(StayReason.BLUETOOTH_OFF, off(10_000, 200_000).record.reason(StayBlock.TRACKERS))
        // With nothing else to do there is nothing to wait for.
        val alone = check(agreed = false) { trouble = { CheckupReason.BLUETOOTH_OFF.takeIf { now > 10_000 } } }
        assertEquals(StayReason.BLUETOOTH_OFF, alone.record.reason(StayBlock.TRACKERS))
        assertEquals(10_250L, alone.took)
    }

    /** Whoever walks about the room comes near a tag once: that signal counts, not the last one. */
    @Test
    fun theStrongestSignalOfATag() {
        val done = check(agreed = false) {
            tags = { listOf(StayTag(TrackerAssessment.Kind.TILE, null, if (now in 9_000..16_000) -50 else -80)).filter { now < 25_000 } }
        }
        // Gone from the air by the end, it is still a tag that was heard.
        assertEquals(listOf<Any?>("tile", -50, 1), done.record.findings.single().let { listOf(it.value?.lowercase(), it.rssi, it.count) })
    }

    // The sensor

    private fun mac(last: Int) = MacAddress.parse("AA:BB:CC:00:00:0$last")!!

    /** 1.25 s of listening: like a camera or, with [up] of nothing, not. */
    private fun client(up: Long = 78_000, rssi: Int = -50, last: Int = 2) = ClientTraffic(mac(last), mac(1), 6, rssi, 1250, up, 60, 4000, 40, 13)

    private fun streams(record: StayRecord) = record.findings.filter { "stream" in it.signs }

    /** AC-19, AC-20. */
    @Test
    fun threeScansOfASteadySender() {
        val done = check(agreed = false) { sensor.isConnected = true; sensor.sent = { listOf(client()) } }
        assertTrue(done.record.isDone(StayBlock.AIR))
        assertEquals(3, done.probes.sensor.asked)
        val found = streams(done.record).single()
        assertEquals(listOf<Any?>("note", -50, 62_400L), listOf(found.weight, found.rssi, found.rate))
        assertNull(found.ip)
    }

    /** AC-20: a scan in which the sender is silent takes one off. The two scans to spare are made only while they can help. */
    @Test
    fun aSenderThatMissesAScan() {
        fun heard(vararg silent: Int) = check(agreed = false) {
            sensor.isConnected = true
            sensor.sent = { if (it in silent) emptyList() else listOf(client()) }
        }
        val once = heard(2)
        assertEquals(5 to 1, once.probes.sensor.asked to streams(once.record).size)
        val twice = heard(2, 4)
        assertEquals(4 to 0, twice.probes.sensor.asked to streams(twice.record).size)
        assertTrue(twice.record.isDone(StayBlock.AIR))
    }

    @Test
    fun aSenderHeardFromTheSecondScanOn() {
        val done = check(agreed = false) { sensor.isConnected = true; sensor.sent = { if (it == 1) emptyList() else listOf(client()) } }
        assertEquals(4, done.probes.sensor.asked)
        assertEquals(1, streams(done.record).size)
    }

    @Test
    fun quietAirNeedsThreeScans() {
        val done = check(agreed = false) { sensor.isConnected = true }
        assertEquals(3, done.probes.sensor.asked)
        assertTrue(done.record.isDone(StayBlock.AIR))
    }

    /** AC-20. */
    @Test
    fun oldFirmware() {
        val done = check(agreed = false) { sensor.isConnected = true; sensor.isOld = true }
        assertEquals(StayReason.SENSOR_OLD, done.record.reason(StayBlock.AIR))
    }

    /** AC-20. */
    @Test
    fun theLinkIsLost() {
        val done = check(agreed = false, during = { _, probes -> advanceTimeBy(12_000); probes.sensor.isConnected = false }) { sensor.isConnected = true }
        assertEquals(StayReason.NO_ANSWER, done.record.reason(StayBlock.AIR))
        assertEquals(StayRules.verdict(check(agreed = false).record), StayRules.verdict(done.record))
    }

    @Test
    fun theSensorIsTooSlow() {
        val done = check(agreed = false) { sensor.isConnected = true; sensor.length = 60_000 }
        assertEquals(StayReason.TIMED_OUT, done.record.reason(StayBlock.AIR))
        assertEquals(StayRunner.SENSOR, done.took)
    }

    /** The ESP32-C5 needs 29 seconds for both bands, and its own scan may be on when the check begins. */
    @Test
    fun aSensorThatHearsBothBandsHasTheTime() {
        val done = check(agreed = false) {
            sensor.length = 29_000
            sensor.sent = { listOf(client()) }
            sensor.scan()
            sensor.isConnected = true
        }
        assertTrue(done.record.isDone(StayBlock.AIR))
        assertEquals(1, streams(done.record).size)
    }

    /** AC-20: one that was on already may have begun in another place. */
    @Test
    fun aScanFromBeforeTheCheckDoesNotCount() {
        val done = check(agreed = false) {
            sensor.sent = { listOf(client()) }
            sensor.scan()
            sensor.isConnected = true
        }
        assertEquals(4, done.probes.sensor.asked)
        assertEquals(1, streams(done.record).size)
    }

    @Test
    fun aScanCutShortIsAskedForAgain() {
        val done = check(agreed = false) { sensor.isConnected = true; sensor.cut = { it == 2 } }
        assertTrue(done.record.isDone(StayBlock.AIR))
        assertEquals(4, done.probes.sensor.asked)
        // Two more would not make three whole ones, so they are not asked for, nor is the limit waited for.
        val never = check(agreed = false) { sensor.isConnected = true; sensor.cut = { true } }
        assertEquals(3, never.probes.sensor.asked)
        assertEquals(StayReason.TIMED_OUT, never.record.reason(StayBlock.AIR))
        assertEquals(30_000L, never.took)
    }

    /** What is left is counted by the scans asked for, or a sender would be waited for who can no longer be named. */
    @Test
    fun scansCutShortAreNotLeftOver() {
        fun heard(silent: Int, vararg cut: Int) = check(agreed = false) {
            sensor.isConnected = true
            sensor.cut = { it in cut }
            sensor.sent = { if (it == silent) emptyList() else listOf(client()) }
        }
        // Heard, cut, silent, heard: one more would make two.
        val second = heard(3, 2)
        assertEquals(4 to 0, second.probes.sensor.asked to streams(second.record).size)
        assertTrue(second.record.isDone(StayBlock.AIR))
        // Silent, cut, heard, heard, and the last that could name it is cut: the end, not the limit.
        val both = heard(1, 2, 5)
        assertEquals(5 to 0, both.probes.sensor.asked to streams(both.record).size)
        assertTrue(both.record.isDone(StayBlock.AIR))
        assertTrue("${both.took}", both.took in 40_000..43_000)
        // Of the five three are cut: two whole ones are not enough.
        assertEquals(StayReason.TIMED_OUT, heard(0, 1, 3, 5).record.reason(StayBlock.AIR))
    }

    /** The strongest of all the scans of this check, whether it was sending in that one or not. */
    @Test
    fun theStrongestSignalOfTheSender() {
        val signals = listOf(-80, -50, -70)
        val done = check(agreed = false) { sensor.isConnected = true; sensor.sent = { listOf(client(rssi = signals[it - 1])) } }
        assertEquals(-50, streams(done.record).single().rssi)
        val quiet = check(agreed = false) {
            sensor.isConnected = true
            sensor.sent = { listOf(if (it == 2) client(up = 0, rssi = -40) else client(rssi = -70)) }
        }
        assertEquals(5 to -40, quiet.probes.sensor.asked to streams(quiet.record).single().rssi)
    }

    /** AC-19: near or far, it is only good to know. */
    @Test
    fun theSignalOfTheSender() {
        for (rssi in listOf(-72, -73)) {
            val done = check(agreed = false) { sensor.isConnected = true; sensor.sent = { listOf(client(rssi = rssi)) } }
            assertEquals(listOf<Any?>("note", rssi), streams(done.record).single().let { listOf(it.weight, it.rssi) })
        }
    }

    /** What the sensor's own messages make of a scan. */
    @Test
    fun wholeScansAreCounted() {
        val store = NetworkStore()
        fun finish(id: Int, clients: Int?) = store.handle(SensorProtocol.Message.ScanFinished(id, 0, 1000, 0, 0, clients))
        store.handle(SensorProtocol.Message.ScanStarted(1))
        finish(1, 0)
        assertEquals(1 to true, store.wholeScans to store.countsClients)
        // Heard from the middle: does not count.
        finish(2, 0)
        assertEquals(1, store.wholeScans)
        store.handle(SensorProtocol.Message.ScanStarted(3))
        finish(3, null)
        assertEquals(2 to false, store.wholeScans to store.countsClients)
    }

    // The bar

    @Test
    fun theBarOnlyGrows() {
        val seen = mutableListOf<Float>()
        val steps = mutableListOf<StayStep>()
        check(during = { runner, _ -> repeat(140) { advanceTimeBy(250); if (runner.running) { seen += runner.fraction; steps += runner.step } } }) {
            sensor.isConnected = true
            sensor.length = 5000
            scan = { _, found ->
                for (part in 1..10) {
                    delay(1000)
                    found(StaySweep(listOf(neighbour), part * 25, 254, 254))
                }
                null
            }
        }
        assertEquals(seen.sorted(), seen)
        assertTrue(seen.all { it in 0f..1f })
        assertEquals(listOf(StayStep.NETWORK, StayStep.AIR, StayStep.TAGS), steps.distinct())
    }
}
