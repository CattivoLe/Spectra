package cattivole.spectra

import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupFacts
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupKnownDevice
import cattivole.spectra.core.CheckupKnownNetwork
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupPlace
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecheck
import cattivole.spectra.core.CheckupRecheck.Outcome
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupReport
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupTag
import cattivole.spectra.core.CheckupVerdict
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.DeviceTrust
import cattivole.spectra.core.DnsSubstitution
import cattivole.spectra.core.HttpBanner
import cattivole.spectra.core.LanProfile
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.PhoneFacts
import cattivole.spectra.core.PortMapping
import cattivole.spectra.core.RtspService
import cattivole.spectra.core.TlsObservation
import cattivole.spectra.core.UPnPIdentity
import cattivole.spectra.core.WifiProtection
import cattivole.spectra.core.WindowsHost
import cattivole.spectra.platform.CheckupLink
import cattivole.spectra.platform.CheckupProbes
import cattivole.spectra.platform.CheckupRechecker
import cattivole.spectra.ui.ReportWords
import cattivole.spectra.ui.tr
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private val home = CheckupNetwork("Example Home", "AA:BB:CC:00:00:01", "192.0.2.0/24")

/** [last] is the end of the address, of the MAC and of the name. */
private fun host(
    last: Int,
    vararg risks: Pair<String, Int>,
    trust: DeviceTrust = DeviceTrust.UNKNOWN,
    kind: DeviceArt = DeviceArt.LAPTOP,
) = CheckupHost(
    "192.0.2.$last", "Device $last", kind,
    prints = listOf("mac:AA:BB:CC:00:00:%02X".format(last), "name:device-$last", "ip:192.0.2.$last"),
    trust = trust, risks = risks.associate { (code, port) -> code to listOf(port) },
)

private fun forward(outside: Int, inside: Int) = PortMapping(outside, inside, "192.0.2.20", "TCP")

private fun known(vararg hosts: CheckupHost, since: Long = 1) =
    CheckupKnownNetwork(home, own = true, baselineAt = 1_000, devices = hosts.map { CheckupKnownDevice(it.prints, since, since) })

private fun facts(vararg hosts: CheckupHost) = CheckupFacts(
    network = home, blocks = CheckupBlock.entries.associateWith { CheckupBlockState.done }, protection = WifiProtection.GOOD, hosts = hosts.toList(),
)

private fun record(facts: CheckupFacts, known: CheckupKnownNetwork?, hidden: Set<CheckupRule> = emptySet(), id: String = "1") = CheckupRecord(
    id = id, startedAt = 10_000, finishedAt = 10_100, rules = 1, place = facts.place.code, network = facts.network,
    blocks = facts.blocks.mapKeys { it.key.code },
    actions = CheckupRules.actions(facts, known).map { it.copy(hidden = CheckupRule.of(it.rule) in hidden) },
)

/** Another look at one finding: what it settles and what it leaves alone. The same cases as the iOS `CheckupRecheckTests`. */
class CheckupRecheckTest {
    private fun look(vararg hosts: CheckupHost) = CheckupRecheck.Look(
        CheckupFacts(network = home, blocks = mapOf(CheckupBlock.DEVICES to CheckupBlockState.done), hosts = hosts.toList()),
        CheckupRecheck.rules(hosts.toList()), hosts.map { it.prints }.toSet(),
    )

    private fun forwarding(hosts: List<CheckupHost>, mappings: List<PortMapping>) = CheckupRecheck.Look(
        CheckupFacts(network = home, blocks = mapOf(CheckupBlock.FORWARDING to CheckupBlockState.done), hosts = hosts, forwardings = mappings),
        CheckupRecheck.rules(CheckupBlock.FORWARDING),
    )

    private fun rules(record: CheckupRecord) = record.actions.mapNotNull { CheckupRule.of(it.rule) }

    private fun ips(subjects: List<CheckupSubject>?) = subjects?.map { it.ip }

    @Test
    fun closedPortIsFixed() {
        val was = host(30, "telnet" to 23)
        val facts = facts(was)
        val before = record(facts.copy(blocks = facts.blocks + (CheckupBlock.FORWARDING to CheckupBlockState.missed(CheckupReason.ROUTER_SILENT))), known(was))
        val after = CheckupRecheck.settle(look(host(30)), before, known(was), 77)
        assertEquals(listOf(CheckupRule.TELNET), rules(before))
        assertTrue(rules(after).isEmpty())
        assertEquals(CheckupVerdict.ACT, CheckupRules.verdict(before))
        assertEquals(CheckupVerdict.CLEAR, CheckupRules.verdict(after))
        val fix = after.fixed.single()
        assertEquals("telnet", fix.rule)
        assertEquals(listOf("192.0.2.30"), ips(fix.subjects))
        assertEquals(77L, fix.at)
        assertEquals(Outcome.Fixed, CheckupRecheck.outcome(CheckupRule.TELNET, before, after))
    }

    @Test
    fun openPortIsStillThere() {
        val was = host(30, "telnet" to 23)
        val before = record(facts(was), known(was))
        val after = CheckupRecheck.settle(look(was), before, known(was), 77)
        assertEquals(before, after)
        assertEquals(Outcome.Still, CheckupRecheck.outcome(CheckupRule.TELNET, before, after))
    }

    @Test
    fun oneDeviceOfTwo() {
        val (one, two) = host(30, "telnet" to 23) to host(31, "telnet" to 23)
        val before = record(facts(one, two), known(one, two))
        // The second one did not answer: it is not looked at, so it stays.
        val after = CheckupRecheck.settle(look(host(30)), before, known(one, two), 77)
        assertEquals(listOf("192.0.2.31"), ips(CheckupRecheck.action(CheckupRule.TELNET, after)?.subjects))
        assertEquals(listOf("192.0.2.30"), ips(after.fixed.flatMap { it.subjects }))
        assertEquals(Outcome.Partly(1, 2), CheckupRecheck.outcome(CheckupRule.TELNET, before, after, silent = 1))
        // The other one, later: one entry for both.
        val last = CheckupRecheck.settle(look(host(31)), after, known(one, two), 99).fixed.single()
        assertEquals(listOf("192.0.2.30", "192.0.2.31"), ips(last.subjects))
        assertEquals(99L, last.at)
    }

    @Test
    fun aLookAtADeviceIsAboutAllOfIt() {
        val was = host(30, "telnet" to 23, "ftp" to 21)
        val other = host(31, "ftp" to 21)
        val before = record(facts(was, other), known(was, other))
        val after = CheckupRecheck.settle(look(host(30, "adb" to 5555)), before, known(was, other), 77)
        assertNull(CheckupRecheck.action(CheckupRule.TELNET, after))
        assertEquals(listOf("192.0.2.30"), ips(CheckupRecheck.action(CheckupRule.ADB, after)?.subjects))
        assertEquals(listOf("192.0.2.31"), ips(CheckupRecheck.action(CheckupRule.FTP, after)?.subjects))
        // The most urgent first, as in a checkup.
        assertEquals(CheckupRule.ADB, rules(after).first())
        // Nothing of the other blocks has moved.
        assertTrue(CheckupRule.ROUTER_UPNP in rules(after))
    }

    @Test
    fun theRouterIsSettledOnlyByALookAtIt() {
        val router = host(1, "tr069" to 7547, trust = DeviceTrust.TRUSTED).copy(isRouter = true)
        val device = host(30, "telnet" to 23)
        val before = record(facts(router, device), known(router, device))
        fun after(vararg hosts: CheckupHost) = rules(CheckupRecheck.settle(look(*hosts), before, known(router, device), 1))
        assertTrue(CheckupRule.TR069 in after(host(30)))
        assertFalse(CheckupRule.TR069 in after(router.copy(risks = emptyMap())))
    }

    @Test
    fun whatIsHiddenStaysHidden() {
        val was = host(30, "telnet" to 23, "ftp" to 21)
        val before = record(facts(was), known(was), hidden = setOf(CheckupRule.FTP))
        val same = CheckupRecheck.settle(look(host(30, "ftp" to 21)), before, known(was), 1)
        assertEquals(true, CheckupRecheck.action(CheckupRule.FTP, same)?.hidden)
        // Nobody asked about it, so nobody is told.
        val gone = CheckupRecheck.settle(look(host(30)), before, known(was), 1)
        assertEquals(listOf("telnet"), gone.fixed.map { it.rule })
    }

    @Test
    fun forwardingIsClosed() {
        val camera = host(20, kind = DeviceArt.CAMERA).copy(inbound = listOf(forward(8080, 80)))
        val before = record(facts(camera), known(camera))
        assertEquals(listOf(CheckupRule.INTERNET_DANGER, CheckupRule.ROUTER_UPNP), rules(before))
        val after = CheckupRecheck.settle(forwarding(listOf(camera.copy(inbound = emptyList())), emptyList()), before, known(camera), 1)
        assertEquals(listOf(CheckupRule.ROUTER_UPNP), rules(after))
        assertEquals(Outcome.Fixed, CheckupRecheck.outcome(CheckupRule.INTERNET_DANGER, before, after))
    }

    @Test
    fun fromAQuestionToADangerIsNoFix() {
        val device = host(20).copy(inbound = listOf(forward(32400, 32400)))
        val before = record(facts(device), known(device))
        assertTrue(CheckupRule.INTERNET_OPEN in rules(before))
        val worse = device.copy(inbound = device.inbound + forward(23, 23))
        val after = CheckupRecheck.settle(forwarding(listOf(worse), worse.inbound), before, known(device), 1)
        assertTrue(CheckupRule.INTERNET_DANGER in rules(after))
        assertTrue(after.fixed.isEmpty())
    }

    /** Folders open to guests hide the milder finding about the same port. */
    @Test
    fun guestsAreWorseThanAQuestionAboutAPassword() {
        val was = host(30, "smb" to 445)
        val before = record(facts(was), known(was))
        assertTrue(CheckupRule.DATA_SERVICES in rules(before))
        val after = CheckupRecheck.settle(look(host(30, "guestShares" to 445)), before, known(was), 1)
        assertTrue(CheckupRule.GUEST_SHARES in rules(after))
        assertTrue(after.fixed.isEmpty())
    }

    /** Without the list of devices nothing but the forwards is known: a danger stays one while anything leads there. */
    @Test
    fun forwardingsWithoutTheList() {
        val camera = host(20).copy(hasRtsp = true, inbound = listOf(forward(34567, 34567)))
        val before = record(facts(camera), known(camera))
        fun after(mappings: List<PortMapping>) =
            rules(CheckupRecheck.settle(forwarding(CheckupRecheck.reached(mappings, before), mappings), before, known(camera), 1))
        assertEquals(listOf(CheckupRule.INTERNET_DANGER, CheckupRule.ROUTER_UPNP), after(camera.inbound))
        assertEquals(listOf(CheckupRule.ROUTER_UPNP), after(emptyList()))
    }

    @Test
    fun routerUpnpAlone() {
        val camera = host(20, kind = DeviceArt.CAMERA).copy(inbound = listOf(forward(8080, 80)))
        val before = record(facts(camera), known(camera))
        val after = CheckupRecheck.settle(CheckupRecheck.Look(CheckupFacts(), setOf(CheckupRule.ROUTER_UPNP)), before, known(camera), 1)
        assertEquals(listOf(CheckupRule.INTERNET_DANGER), rules(after))
        assertEquals(Outcome.Fixed, CheckupRecheck.outcome(CheckupRule.ROUTER_UPNP, before, after))
    }

    @Test
    fun trustedDeviceIsNotNewAnyMore() {
        val was = host(30)
        val newcomer = known(was, since = 5_000)
        val before = record(facts(was), newcomer)
        val subject = CheckupRecheck.action(CheckupRule.NEW_DEVICE, before)!!.subjects.single()
        fun after(trust: DeviceTrust) = CheckupRecheck.settle(
            CheckupRecheck.Look(
                CheckupFacts(blocks = mapOf(CheckupBlock.DEVICES to CheckupBlockState.done), hosts = listOf(CheckupRecheck.host(subject, trust))),
                CheckupRecheck.byMark, setOf(subject.prints),
            ),
            before, newcomer, 1,
        )
        assertEquals(before, after(DeviceTrust.UNKNOWN))
        assertFalse(CheckupRule.NEW_DEVICE in rules(after(DeviceTrust.TRUSTED)))
        assertTrue(CheckupRule.SUSPICIOUS_DEVICE in rules(after(DeviceTrust.SUSPICIOUS)))
    }

    @Test
    fun whatCameBackIsNotFixed() {
        val was = host(30, "telnet" to 23, "ftp" to 21)
        val before = record(facts(was), known(was))
        val fixed = CheckupRecheck.settle(look(host(30, "ftp" to 21)), before, known(was), 1)
        assertEquals(listOf("telnet"), fixed.fixed.map { it.rule })
        val back = CheckupRecheck.settle(look(was), fixed, known(was), 2)
        assertTrue(back.fixed.isEmpty())
        assertEquals(rules(before), rules(back))
    }

    @Test
    fun silenceIsNoFix() {
        val was = host(30, "telnet" to 23)
        val before = record(facts(was), known(was))
        assertEquals(Outcome.Silent, CheckupRecheck.outcome(CheckupRule.TELNET, before, before, silent = 1))
    }

    @Test
    fun whichCanBeLookedAt() {
        assertEquals(
            setOf(CheckupRule.TRACKER_FOLLOWS, CheckupRule.TRACKER_LOST, CheckupRule.WIFI_OPEN_FOREIGN, CheckupRule.TRACKER_NEARBY, CheckupRule.REVIEW_DEVICES),
            CheckupRule.entries.filterNot(CheckupRecheck::isPossible).toSet(),
        )
    }

    @Test
    fun aDeviceKeepsItsPrintsAndName() {
        val subject = CheckupSubject("Printer", "192.0.2.30", prints = listOf("name:printer", "ip:192.0.2.30"), weight = "now")
        val hosts = CheckupRecheck.adopt(listOf(host(29), CheckupHost("192.0.2.30")), listOf(subject))
        assertEquals(host(29).prints, hosts[0].prints)
        assertEquals(subject.prints, hosts[1].prints)
        assertEquals("Printer", hosts[1].name)
    }

    // What a device is remembered by

    @Test
    fun closedPortsAreForgottenAndNamesAreNot() {
        val was = LanProfile(
            upnp = UPnPIdentity("Door", null, null, null, null),
            banners = listOf(HttpBanner(80, false, 200, null, null, null, null)), rtsp = listOf(RtspService(554, null, null)),
            windows = WindowsHost("OFFICE", shares = listOf("Public"), guestSession = true),
        )
        assertEquals(was, was.kept(setOf(80, 445, 554)))
        val kept = was.kept(emptySet())
        assertTrue(kept.banners.isEmpty() && kept.rtsp.isEmpty())
        assertEquals("Door", kept.upnp?.friendlyName)
        assertEquals(WindowsHost("OFFICE"), kept.windows)
    }

    @Test
    fun onlyAFullAnswerClosesTheShares() {
        val was = WindowsHost("OFFICE", shares = listOf("Public"), guestSession = true)
        // It said nothing of guests: the connection may have failed.
        assertTrue(WindowsHost("OFFICE").filled(was).guestSession)
        val refused = WindowsHost(certain = true).filled(was)
        assertTrue(!refused.guestSession && refused.shares.isEmpty())
        assertEquals("OFFICE", refused.computerName)
        // Guests may come in, but find nothing.
        assertTrue(WindowsHost(guestSession = true, certain = true).filled(was).shares.isEmpty())
    }
}

/** The look itself, with a made-up phone and a clock that only the test moves. */
@OptIn(ExperimentalCoroutinesApi::class)
class CheckupRecheckerTest {
    private val telnet = host(30, "telnet" to 23)

    private inner class Phone(private val test: TestScope) : CheckupProbes {
        val store = CheckupStore(MemoryTextStore())
        val log = mutableListOf<String>()
        var links = mutableListOf(CheckupLink(CheckupLink.Kind.WIFI, home, 1))
        var hosts = emptyList<CheckupHost?>()
        var router: CheckupHost? = null
        var forwardings: CheckupProbes.Forwardings? = null
        var trust = DeviceTrust.UNKNOWN
        var takes = 1_000L
        var page: CheckupReason? = null
        var trouble: CheckupReason? = null
        var facts = PhoneFacts()
        var wifi: Pair<WifiProtection?, CheckupReason?> = WifiProtection.GOOD to null

        val rechecker = CheckupRechecker(test.backgroundScope, store, this, clock = { 50_000 + test.testScheduler.currentTime }) { busy }
        var busy = false

        private suspend fun work(name: String) {
            log.add(name)
            delay(takes)
        }

        override suspend fun link() = if (links.size > 1) links.removeAt(0) else links[0]
        override fun phone() = facts
        override fun wifi() = wifi
        override suspend fun page() = page
        override suspend fun certificates(found: (TlsObservation) -> Unit) {
            work("certificates")
            repeat(4) { found(TlsObservation("site$it.example", "Issuer $it", trusted = true, expected = true, error = null)) }
        }
        override suspend fun names(found: (DnsSubstitution?) -> Unit) {
            work("names")
            repeat(4) { found(null) }
        }
        override suspend fun inventsNames() = false
        override suspend fun scan(link: CheckupLink): CheckupProbes.Scan {
            log.add("scan")
            return CheckupProbes.Scan.Missed(CheckupReason.NO_ANSWER)
        }
        override fun stopScan() = Unit
        override val scanFraction = 0f
        override val askingRouter = false
        override fun listen(on: Boolean) = Unit
        override fun bluetoothTrouble(): CheckupReason? = null
        override fun tags() = emptyList<CheckupTag>()
        override suspend fun localTrouble() = trouble
        override suspend fun look(subjects: List<CheckupSubject>, network: CheckupNetwork?): List<CheckupHost?> {
            work("look")
            return hosts.ifEmpty { subjects.map { null } }
        }
        override suspend fun router(network: CheckupNetwork?) = work("router").let { router }
        override suspend fun forwardings(network: CheckupNetwork?) = work("forwardings").let { forwardings }
        override fun trust(subject: CheckupSubject, network: CheckupNetwork?) = trust

        /** A checkup of the person's own network that has found this. */
        fun checkup(vararg hosts: CheckupHost, id: String = "1", change: (CheckupFacts) -> CheckupFacts = { it }): CheckupRecord {
            store.answer(home, own = true)
            val facts = change(facts(*hosts).copy(place = CheckupPlace.OWN))
            store.add(record(facts, known(*hosts), id = id), facts.hosts)
            return store.latest!!
        }

        fun check(rule: CheckupRule): Outcome? {
            val id = store.latest!!.id
            rechecker.check(rule, id)
            test.advanceTimeBy(CheckupRechecker.TOTAL + 1)
            assertNull(rechecker.running)
            return rechecker.note(rule, id)?.outcome
        }
    }

    private fun unchecked(reason: CheckupReason) = Outcome.Unchecked(reason)

    private fun phone(body: TestScope.(Phone) -> Unit) = runTest { body(Phone(this)) }

    @Test
    fun looksAtTheDeviceAndNothingElse() = phone { phone ->
        phone.checkup(telnet)
        phone.hosts = listOf(host(30))
        assertEquals(Outcome.Fixed, phone.check(CheckupRule.TELNET))
        assertEquals(listOf("look"), phone.log)
        assertEquals(1, phone.rechecker.fixes)
        assertEquals(1, phone.store.document.checkups.size)
        assertEquals(listOf("telnet"), phone.store.latest!!.fixed.map { it.rule })
        assertEquals(10_100L, phone.store.latest!!.finishedAt)
    }

    @Test
    fun aSilentDeviceStays() = phone { phone ->
        val before = phone.checkup(telnet)
        assertEquals(Outcome.Silent, phone.check(CheckupRule.TELNET))
        assertEquals(before, phone.store.latest)
    }

    @Test
    fun anotherNetworkSaysNothing() = phone { phone ->
        val before = phone.checkup(telnet)
        phone.hosts = listOf(host(30))
        val here = phone.links[0]
        val cafe = CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork("Example Cafe", subnet = "192.0.2.0/24"), 2)
        phone.links = mutableListOf(cafe)
        assertEquals(Outcome.OtherNetwork, phone.check(CheckupRule.TELNET))
        assertTrue(phone.log.isEmpty())
        // Moved while the device was looked at.
        phone.links = mutableListOf(here, cafe)
        assertEquals(Outcome.OtherNetwork, phone.check(CheckupRule.TELNET))
        // The name is silent now, and the subnet alone does not stand in for it.
        phone.links = mutableListOf(CheckupLink(CheckupLink.Kind.WIFI, CheckupNetwork(subnet = "192.0.2.0/24"), 3))
        phone.wifi = null to CheckupReason.NO_PERMISSION
        assertEquals(unchecked(CheckupReason.NO_PERMISSION), phone.check(CheckupRule.TELNET))
        phone.links = mutableListOf(CheckupLink(CheckupLink.Kind.MOBILE))
        assertEquals(unchecked(CheckupReason.MOBILE_ONLY), phone.check(CheckupRule.TELNET))
        assertEquals(before, phone.store.latest)
    }

    /** The computer answered, but not about guests: that is no proof that the folders are closed. */
    @Test
    fun aTalkThatBrokeOffClosesNoFolders() = phone { phone ->
        val before = phone.checkup(host(30, "guestShares" to 445))
        phone.hosts = listOf(host(30).copy(guestsUnknown = true))
        assertEquals(unchecked(CheckupReason.NO_ANSWER), phone.check(CheckupRule.GUEST_SHARES))
        assertEquals(before, phone.store.latest)
        phone.hosts = listOf(host(30))
        assertEquals(Outcome.Fixed, phone.check(CheckupRule.GUEST_SHARES))
    }

    @Test
    fun someoneElsesDevicesAreLeftAlone() = phone { phone ->
        phone.checkup(telnet)
        phone.store.answer(home, own = false)
        assertEquals(unchecked(CheckupReason.FOREIGN_NETWORK), phone.check(CheckupRule.TELNET))
        assertTrue(phone.log.isEmpty())
    }

    @Test
    fun behindAVpnSilenceIsNotTheDevices() = phone { phone ->
        phone.checkup(telnet)
        phone.trouble = CheckupReason.VPN
        assertEquals(unchecked(CheckupReason.VPN), phone.check(CheckupRule.TELNET))
    }

    @Test
    fun endsInTime() = phone { phone ->
        phone.checkup(telnet)
        phone.takes = 100_000
        phone.rechecker.check(CheckupRule.TELNET, "1")
        advanceTimeBy(CheckupRechecker.TOTAL - 1)
        assertEquals(CheckupRule.TELNET, phone.rechecker.running)
        advanceTimeBy(2)
        assertNull(phone.rechecker.running)
        assertEquals(unchecked(CheckupReason.TIMED_OUT), phone.rechecker.note(CheckupRule.TELNET, "1")?.outcome)
    }

    @Test
    fun routerThatNoLongerSpeaksUpnp() = phone { phone ->
        phone.checkup(host(20, kind = DeviceArt.CAMERA).copy(inbound = listOf(forward(8080, 80))))
        // Nobody tells what is still forwarded.
        assertEquals(unchecked(CheckupReason.ROUTER_SILENT), phone.check(CheckupRule.INTERNET_DANGER))
        assertEquals(Outcome.Silent, phone.check(CheckupRule.ROUTER_UPNP))
        phone.router = host(1)
        assertEquals(Outcome.Fixed, phone.check(CheckupRule.ROUTER_UPNP))
        assertTrue(phone.store.latest!!.actions.any { it.rule == CheckupRule.INTERNET_DANGER.code })
    }

    @Test
    fun theMarkNeedsNoNetwork() = phone { phone ->
        phone.checkup(host(30, trust = DeviceTrust.SUSPICIOUS))
        phone.trust = DeviceTrust.SUSPICIOUS
        assertEquals(Outcome.Silent, phone.check(CheckupRule.SUSPICIOUS_DEVICE))
        assertEquals(listOf("look"), phone.log)
        phone.trust = DeviceTrust.TRUSTED
        phone.links = mutableListOf(CheckupLink(CheckupLink.Kind.NONE))
        assertEquals(Outcome.Fixed, phone.check(CheckupRule.SUSPICIOUS_DEVICE))
        assertEquals(listOf("look"), phone.log)
    }

    @Test
    fun settings() = phone { phone ->
        phone.checkup {
            it.copy(
                protection = WifiProtection.OPEN, intercepted = true, phone = PhoneFacts(screenLock = false),
                substituted = listOf(DnsSubstitution("site.example", "203.0.113.9", local = false)),
            )
        }
        phone.facts = PhoneFacts(screenLock = false)
        assertEquals(Outcome.Still, phone.check(CheckupRule.SCREEN_LOCK_OFF))
        phone.facts = PhoneFacts()
        assertEquals(Outcome.Fixed, phone.check(CheckupRule.SCREEN_LOCK_OFF))
        assertEquals(Outcome.Fixed, phone.check(CheckupRule.WIFI_OPEN))
        phone.page = CheckupReason.NO_INTERNET
        assertEquals(unchecked(CheckupReason.NO_INTERNET), phone.check(CheckupRule.HTTPS_INTERCEPTED))
        phone.page = null
        assertEquals(Outcome.Fixed, phone.check(CheckupRule.HTTPS_INTERCEPTED))
        phone.page = CheckupReason.VPN
        assertEquals(unchecked(CheckupReason.VPN), phone.check(CheckupRule.DNS_SUBSTITUTED))
        phone.page = null
        assertEquals(Outcome.Fixed, phone.check(CheckupRule.DNS_SUBSTITUTED))
        assertFalse("scan" in phone.log)
    }

    @Test
    fun stopLeavesEverythingAsItWas() = phone { phone ->
        val before = phone.checkup(telnet)
        phone.hosts = listOf(host(30))
        phone.rechecker.check(CheckupRule.TELNET, before.id)
        runCurrent()
        assertTrue(phone.rechecker.isRunning(CheckupRule.TELNET, before.id))
        phone.rechecker.stop()
        advanceTimeBy(CheckupRechecker.TOTAL + 1)
        assertNull(phone.rechecker.running)
        assertNull(phone.rechecker.note(CheckupRule.TELNET, before.id))
        assertEquals(before, phone.store.latest)
    }

    @Test
    fun notDuringACheckupAndNotInAnOldOne() = phone { phone ->
        phone.checkup(telnet, id = "1")
        phone.checkup(telnet, id = "2")
        phone.rechecker.check(CheckupRule.TELNET, "1")
        assertNull(phone.rechecker.running)
        phone.busy = true
        phone.rechecker.check(CheckupRule.TELNET, "2")
        assertNull(phone.rechecker.running)
    }

    /** The file keeps it, and one made before this was known is read as it is. */
    @Test
    fun theFileKeepsWhatWasFixed() {
        val files = MemoryTextStore()
        val store = CheckupStore(files)
        store.answer(home, own = true)
        store.add(record(facts(telnet), known(telnet)), listOf(telnet))
        assertTrue(CheckupStore(files).latest!!.fixed.isEmpty())
        val looked = host(30)
        store.settle(
            CheckupRecheck.Look(
                CheckupFacts(network = home, blocks = mapOf(CheckupBlock.DEVICES to CheckupBlockState.done), hosts = listOf(looked)),
                CheckupRecheck.rules(listOf(looked)), setOf(looked.prints),
            ),
            "1", 77,
        )
        assertEquals(77L, store.latest!!.fixed.single().at)
        assertEquals(store.latest, CheckupStore(files).latest)
    }

    @Test
    fun theReportSaysWhatWasFixed() = phone { phone ->
        phone.checkup(telnet)
        phone.hosts = listOf(host(30))
        phone.check(CheckupRule.TELNET)
        for (names in listOf(true, false)) {
            val report = CheckupReport.of(phone.store.latest!!, null, names, "Android", ReportWords())
            val section = report.sections.single { it.heading?.text == tr("Fixed after the checkup") }
            assertEquals(names, "Device 30" in section.blocks.single().single().text)
        }
    }
}
