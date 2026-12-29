package cattivole.spectra

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupChange
import cattivole.spectra.core.CheckupCodec
import cattivole.spectra.core.CheckupComparison
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupReport
import cattivole.spectra.core.CheckupReport.Style
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupVerdict
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.ui.ReportWords
import cattivole.spectra.ui.eraseReports
import cattivole.spectra.ui.reported
import cattivole.spectra.ui.whileClosing
import cattivole.spectra.ui.writeReport
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.FilterOutputStream
import java.io.IOException
import java.text.Normalizer
import java.text.SimpleDateFormat
import java.time.ZoneId
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.coroutines.CoroutineContext

/** What the report of a checkup says, before it is drawn. Mirrors the iOS `CheckupReportTests`. */
class CheckupReportTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val usual = Locale.getDefault()

    @Before
    fun english() = Locale.setDefault(Locale.US)

    @After
    fun restore() = Locale.setDefault(usual)

    private fun russian() = Locale.setDefault(Locale.forLanguageTag("ru-RU"))

    private val words
        get() = if (Locale.getDefault().language == "ru") words("d MMMM y 'г.'", " 'в' HH:mm") else words("MMMM d, y", " 'at' HH:mm")

    private fun words(day: String, time: String): ReportWords {
        fun format(pattern: String) = { millis: Long ->
            SimpleDateFormat(pattern, Locale.getDefault()).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(millis))
        }
        return ReportWords(format(day), format(day + time))
    }

    private val sample = CheckupStore(MemoryTextStore().apply { write(CheckupStore.FILE, CheckupStoreTest.SAMPLE) })

    private fun CheckupStore.report(id: String, names: Boolean): CheckupReport =
        document.checkups.first { it.id.endsWith(id) }.let { CheckupReport.of(it, comparison(it), names, ABOUT, words) }

    /** One line of the report a line, marked by what it is: the same text on both platforms. */
    private val CheckupReport.lines: List<String>
        get() = sections.flatMap { section -> listOfNotNull(section.heading) + section.blocks.flatten() }.map {
            when (it.style) {
                Style.TITLE, Style.HEADING -> "# ${it.text}"
                Style.ACTION -> "## ${it.lead} ${it.text}"
                Style.STEP -> "- ${it.text}"
                Style.ITEM -> "* ${it.text}"
                else -> it.text
            }
        }

    /** Everything that may be read in the file, its name too. */
    private fun CheckupReport.everything() = title + "\n" + day + "\n" + lines.joinToString("\n")

    private val home = CheckupNetwork("Example Home", "AA:BB:CC:00:00:01", "192.0.2.0/24")

    private fun device(last: Int, name: String? = null, kind: String? = null, prints: List<String>? = null) = CheckupSubject(
        name, "192.0.2.$last", kind, prints = prints ?: listOfNotNull("mac:AA:BB:CC:00:00:%02X".format(last), name?.let { "name:${it.lowercase()}" }, "ip:192.0.2.$last"),
        weight = "soon",
    )

    private fun action(rule: CheckupRule, vararg devices: CheckupSubject, hidden: Boolean = false, value: String? = null) =
        CheckupAction(rule.code, rule.weight.code, devices.toList(), hidden, value)

    private fun record(vararg actions: CheckupAction, missed: Map<CheckupBlock, CheckupReason> = emptyMap(), network: CheckupNetwork? = home, place: String = "own") =
        CheckupRecord(
            "1", 1_797_793_500_000, 1_797_793_572_000, 1, place, network,
            CheckupBlock.entries.associate { it.code to (missed[it]?.let(CheckupBlockState::missed) ?: CheckupBlockState.done) },
            actions.toList(),
        )

    private fun report(record: CheckupRecord, comparison: CheckupComparison? = null, names: Boolean = false) =
        CheckupReport.of(record, comparison, names, ABOUT, words)

    private fun CheckupReport.titles() = lines.filter { it.startsWith("## ") }

    private fun CheckupReport.headings() = lines.filter { it.startsWith("# ") }.map { it.drop(2) }

    // Order and composition

    @Test
    fun sectionsGoInOrder() {
        val change = CheckupChange(CheckupRule.USB_DEBUGGING)
        val record = record(
            action(CheckupRule.WIFI_OPEN), action(CheckupRule.ROUTER_UPNP, hidden = true),
            missed = mapOf(CheckupBlock.TRACKERS to CheckupReason.BLUETOOTH_OFF, CheckupBlock.DNS to CheckupReason.TIMED_OUT),
        )
        val lines = report(record, CheckupComparison(since = 1_795_201_580_000, fixed = listOf(change))).lines
        assertEquals(
            listOf(
                "# Network and phone checkup", "December 20, 2026 at 19:06", "Home network", ABOUT,
                "Something needs fixing now", "Checked 5 of 7",
                "# What to fix", "## Now: Set a Wi‑Fi password", "Why it matters",
            ),
            lines.take(9),
        )
        assertEquals("How to fix", lines[10])
        assertEquals(
            listOf(
                "# Since the last checkup", "Since the last checkup (November 20, 2026): 1 fixed, 0 new",
                "Fixed", "* Turn off USB debugging if you do not use it",
                "# What was checked", "* Wi‑Fi protection", "* Devices on the network", "* Ports open to the internet",
                "Only the forwards the router reports by itself are visible. Ones added by hand may be missing.",
                "* Internet connection", "* The phone itself",
                "# Not checked", "* Site addresses (DNS): Ran out of time", "* Tracking tags: Bluetooth is off",
                "Hidden by you: 1",
                "Made by the app on this phone from what it can see. It is not a professional assessment.",
            ),
            lines.dropWhile { it != "# Since the last checkup" },
        )
    }

    @Test
    fun emptySectionsAreNotWritten() {
        val clear = report(record())
        assertEquals(listOf("Network and phone checkup", "What was checked"), clear.headings())
        assertFalse(clear.lines.any { "Hidden" in it })
        assertTrue(clear.sections.all { section -> section.blocks.isNotEmpty() && section.blocks.all { it.isNotEmpty() } })
        val nothing = record(missed = CheckupBlock.entries.associateWith { CheckupReason.STOPPED })
        assertEquals(listOf("Network and phone checkup", "Not checked"), report(nothing).headings())
    }

    /** What its colour is chosen by; "No problems" must not look like "Nothing to fix". */
    @Test
    fun theVerdictIsMarkedAsWhatItIs() {
        val missed = mapOf(CheckupBlock.DNS to CheckupReason.TIMED_OUT)
        val records = listOf(record(action(CheckupRule.WIFI_OPEN)), record(action(CheckupRule.TR069)), record(missed = missed), record())
        assertEquals(CheckupVerdict.entries, records.map(CheckupRules::verdict))
        for (record in records) {
            val lines = report(record).sections.flatMap { it.blocks.flatten() }
            assertEquals(listOf(CheckupRules.verdict(record)), lines.mapNotNull { it.verdict })
            assertEquals(CheckupRules.verdict(record).text, lines.single { it.style == Style.VERDICT }.text)
        }
    }

    @Test
    fun allVisibleActionsAreThereAndNotOnlyFive() {
        val rules = listOf(
            CheckupRule.HTTPS_INTERCEPTED, CheckupRule.DNS_SUBSTITUTED, CheckupRule.WIFI_OPEN, CheckupRule.SCREEN_LOCK_OFF, CheckupRule.PORT_FORWARDS,
            CheckupRule.TR069, CheckupRule.USB_DEBUGGING, CheckupRule.ROUTER_UPNP,
        )
        val report = report(record(*rules.reversed().map { action(it) }.toTypedArray()))
        // Most urgent first, as on the screen, and each says how urgent in a word.
        assertEquals(rules.map { it.title }, report.titles().map { it.substringAfter(": ") })
        assertEquals(List(4) { "Now" } + List(2) { "Soon" } + List(2) { "Good to know" }, report.titles().map { it.drop(3).substringBefore(":") })
        // An action is one block: a page has to know what not to tear.
        assertEquals(rules.size, report.sections.first { it.heading?.text == "What to fix" }.blocks.size)
    }

    @Test
    fun unknownCodesAreLeftOut() {
        val known = record(action(CheckupRule.WIFI_OPEN), missed = mapOf(CheckupBlock.DNS to CheckupReason.TIMED_OUT))
        val record = known.copy(
            actions = known.actions + CheckupAction("fromTheFuture", "now") + CheckupAction("ftp", "someday"),
            blocks = known.blocks + ("dns" to CheckupBlockState("unchecked", "solarStorm")) + ("aura" to CheckupBlockState.done),
        )
        val report = report(record)
        assertEquals(1, report.titles().size)
        assertTrue("* Site addresses (DNS)" in report.lines)
        assertFalse(listOf("fromTheFuture", "solarStorm", "aura", "someday").any { it in report.everything() })
    }

    // Comparison

    @Test
    fun nothingToCompareWith() {
        assertFalse("Since the last checkup" in report(record(), CheckupComparison()).headings())
        // A network that cannot be recognised.
        assertFalse("Since the last checkup" in report(record(), null).headings())
        // The first checkup of a network, but the phone has changed.
        val phone = report(record(), CheckupComparison(new = listOf(CheckupChange(CheckupRule.SCREEN_LOCK_OFF)))).lines
        val at = phone.indexOf("# Since the last checkup")
        assertEquals(
            listOf("First checkup of this network. Apart from it: 0 fixed, 1 new", "New", "* Set a passcode on this phone"),
            phone.subList(at + 1, at + 4),
        )
    }

    @Test
    fun noChangesIsOneLine() {
        val section = report(record(), CheckupComparison(since = 1_795_201_580_000)).sections.single { it.heading?.text == "Since the last checkup" }
        assertEquals(listOf("No changes since November 20, 2026"), section.blocks.flatten().map { it.text })
    }

    @Test
    fun whatWasAwayIsToldOfThatDay() {
        val gone = CheckupChange(CheckupRule.TELNET, device(20, "Hall camera", "camera"))
        val lines = report(record(), CheckupComparison(since = 1, gone = listOf(gone))).lines
        assertEquals("* Turn off Telnet on “Camera 1”", lines[lines.indexOf("Not on the network then") + 1])
        assertFalse("Fixed" in lines || "New" in lines)
    }

    // Without names

    /** Every name and address there is in [record] and [comparison], and in what they are recognised by. */
    private fun secrets(document: List<CheckupRecord>, networks: List<List<String>> = emptyList()): Set<String> = buildSet {
        for (record in document) {
            record.network?.let { addAll(listOfNotNull(it.ssid, it.gateway, it.subnet)) }
            // What a tag is called is its kind, and not anybody's name.
            val devices = record.actions.flatMap { it.subjects }.filter { device -> device.prints.none { it.startsWith("kind:") } }
            for (device in devices) {
                addAll(listOfNotNull(device.name, device.ip))
                addAll(device.prints.map { it.substringAfter(':') })
            }
            addAll(record.unseen.orEmpty().flatten().map { it.substringAfter(':') })
        }
        addAll(networks.flatten().map { it.substringAfter(':') })
    }

    private fun hex(text: String) = text.filter { it.isLetterOrDigit() }.lowercase()

    @Test
    fun withoutNamesNothingOfTheDataIsThere() {
        val document = sample.document
        val secrets = secrets(document.checkups, document.networks.flatMap { known -> known.devices.map { it.prints } })
        assertTrue(secrets.containsAll(listOf("Example Home", "Example Cafe", "Камера у двери", "Example NAS", "example-nas", "192.0.2.31", "AA:BB:CC:00:00:02", "192.0.2.0/24", "example printer")))
        for (language in listOf(Locale.US, Locale.forLanguageTag("ru-RU"))) {
            Locale.setDefault(language)
            for (record in document.checkups) {
                val text = sample.report(record.id, names = false).everything()
                assertEquals(emptyList<String>(), secrets.filter { text.contains(it, ignoreCase = true) })
                assertFalse(hex("AA:BB:CC:00") in hex(text))
                assertFalse(text, Regex("""\d+\.\d+\.\d+\.\d+""").containsMatchIn(text.replace("Spectra 0.0.0", "")))
            }
        }
    }

    /** Every rule, with every kind of device, now and in the comparison. */
    @Test
    fun withoutNamesNoRuleGivesADeviceAway() {
        val devices = listOf("camera", "router", "tv", "storage", "printer", "console", "laptop", "desktop", "phone", "tablet", "speaker", null)
            .mapIndexed { index, kind -> device(100 + index, "Secret$index", kind).copy(ports = listOf(445)) }.toTypedArray()
        val old = devices.map { it.copy(name = "Former${it.name}") }
        val actions = CheckupRule.entries.map { action(it, *devices, value = "2026-01-05") }
        val changes = CheckupRule.entries.flatMap { rule -> old.map { CheckupChange(rule, it, "2026-01-05") } }
        val record = record(*actions.toTypedArray(), network = CheckupNetwork("SecretNet", "AA:BB:CC:00:00:01", "192.0.2.0/24")).copy(unseen = old.map { it.prints })
        val text = report(record, CheckupComparison(1, changes, changes, changes)).everything()
        assertFalse(text, text.contains("secret", ignoreCase = true) || text.contains("former", ignoreCase = true))
        assertFalse(text, "192.0" in text || "AA:BB" in text || "445" in text)
        // The same twelve all the way: every kind counts for itself.
        assertEquals(setOf(1, 2), Regex("""(?:Camera|Computer|Phone or tablet|Device|Router) (\d+)""").findAll(text).map { it.groupValues[1].toInt() }.toSet())
    }

    @Test
    fun aDeviceHasOneNumberThroughout() {
        val camera = device(20, "Hall camera", "camera")
        val second = device(21, "Yard camera", "camera")
        val nas = device(30, "Example NAS", "storage")
        // Another address and name by then, and not known to be a camera: the hardware is the same.
        val before = camera.copy(name = "ipcam", ip = "192.0.2.77", kind = null, prints = listOf(camera.prints[0], camera.prints[1], "ip:192.0.2.77"))
        val report = report(
            record(action(CheckupRule.TELNET, second), action(CheckupRule.CAMERA, camera, second), action(CheckupRule.DATA_SERVICES, nas)),
            CheckupComparison(1, fixed = listOf(CheckupChange(CheckupRule.FTP, before)), new = listOf(CheckupChange(CheckupRule.TELNET, second)), gone = listOf(CheckupChange(CheckupRule.FTP, device(40)))),
        )
        assertEquals(
            listOf(
                "## Now: Turn off Telnet on “Camera 1”",
                "## Soon: Make sure “Storage 1” asks for a password before sharing data",
                "## Soon: Change the factory password of the camera “Camera 2 and Camera 1”",
            ),
            report.titles(),
        )
        assertEquals(
            listOf("* Replace FTP on “Camera 2”: its password is sent in the clear", "* Turn off Telnet on “Camera 1”", "* Replace FTP on “Device 1”: its password is sent in the clear"),
            report.lines.dropWhile { it != "Fixed" }.filter { it.startsWith("* ") }.take(3),
        )
    }

    @Test
    fun twoDevicesOfOneActionAreTwo() {
        // Both came with the maker's name.
        val one = device(20, "IPCamera", "camera")
        val two = device(21, "IPCamera", "camera")
        val report = report(record(action(CheckupRule.TELNET, one, two), action(CheckupRule.CAMERA, two)))
        assertEquals(
            listOf("## Now: Turn off Telnet on “Camera 1 and Camera 2”", "## Soon: Change the factory password of the camera “Camera 2”"),
            report.titles(),
        )
    }

    /** Two cameras the maker gave one name, and the user two. */
    private val hall = device(20, "Hall camera", "camera", listOf("mac:AA:BB:CC:00:00:14", "name:ipcam", "ip:192.0.2.20"))
    private val yard = device(21, "Yard camera", "camera", listOf("mac:AA:BB:CC:00:00:15", "name:ipcam", "ip:192.0.2.21"))

    @Test
    fun aDeviceDoesNotTakeTheNameOfAnother() {
        fun titles(names: Boolean, vararg actions: CheckupAction) = report(record(*actions), names = names).titles().map { it.substringAfter('“').substringBefore('”') }
        for (both in listOf(listOf(hall, yard), listOf(yard, hall))) for (one in both) {
            val other = both.single { it != one }
            val telnet = action(CheckupRule.TELNET, one)
            val camera = action(CheckupRule.CAMERA, *both.toTypedArray())
            assertEquals(listOf(one.name, "${both[0].name} and ${both[1].name}"), titles(true, telnet, camera))
            val number = if (both[0] == one) "Camera 1 and Camera 2" else "Camera 2 and Camera 1"
            assertEquals(listOf("Camera 1", number), titles(false, telnet, camera))
            // Each of them alone.
            assertEquals(listOf(one.name, other.name), titles(true, telnet, action(CheckupRule.CAMERA, other)))
            assertEquals(listOf("Camera 1", "Camera 2"), titles(false, telnet, action(CheckupRule.CAMERA, other)))
        }
    }

    private fun CheckupReport.changes() = lines.dropWhile { it != "Fixed" && it != "New" && it != "Not on the network then" }
        .takeWhile { !it.startsWith("# ") }.filter { it.startsWith("* ") }.map { it.substringAfter('“').substringBefore('”') }

    @Test
    fun aDeviceOfTheLastCheckupDoesNotTakeTheNameOfAnother() {
        // By now one is told only by what the two have in common, and the other one exactly.
        val before = hall.copy(name = "Old camera", prints = listOf("name:ipcam", "ip:192.0.2.20"))
        val record = record(action(CheckupRule.CAMERA, hall, yard))
        for (last in listOf(listOf(before, yard), listOf(yard, before))) {
            val changes = last.map { CheckupChange(CheckupRule.FTP, it) }
            for (comparison in listOf(CheckupComparison(1, fixed = changes), CheckupComparison(1, gone = changes))) {
                assertEquals(last.map { if (it == yard) "Yard camera" else "Hall camera" }, report(record, comparison, names = true).changes())
                assertEquals(last.map { if (it == yard) "Camera 2" else "Camera 1" }, report(record, comparison).changes())
            }
        }
        // What is new is of this checkup: a name in common is not enough.
        val new = CheckupComparison(1, new = listOf(CheckupChange(CheckupRule.FTP, yard)))
        assertEquals(listOf("Yard camera"), report(record(action(CheckupRule.TELNET, hall)), new, names = true).changes())
    }

    /** What [last] is called in the comparison when [now] are in the checkup, with names and without. */
    private fun called(now: List<CheckupSubject>, vararg last: CheckupSubject): List<List<String>> = listOf(true, false).map { names ->
        val changes = last.map { CheckupChange(CheckupRule.FTP, it) }
        report(record(action(CheckupRule.CAMERA, *now.toTypedArray())), CheckupComparison(1, fixed = changes), names).changes()
    }

    /** The maker's name in common, no hardware address, and the one that was fixed is not in the report by itself. */
    @Test
    fun aFixedDeviceIsNotTakenForItsNeighbour() {
        val fixed = hall.copy(prints = listOf("name:ipcam", "ip:192.0.2.20"))
        val left = yard.copy(prints = listOf("name:ipcam", "ip:192.0.2.21"))
        assertEquals(listOf(listOf("Hall camera"), listOf("Camera 2")), called(listOf(left), fixed))
        // The same whichever comes first, and next to one that is known.
        assertEquals(listOf(listOf("Hall camera", "Yard camera"), listOf("Camera 2", "Camera 1")), called(listOf(left), fixed, left))
        assertEquals(listOf(listOf("Yard camera", "Hall camera"), listOf("Camera 1", "Camera 2")), called(listOf(left), left, fixed))
        // At another address it is not guessed even when there is only one to choose.
        val moved = left.copy(name = "Old camera", prints = listOf("name:ipcam", "ip:192.0.2.99"))
        assertEquals(listOf(listOf("Old camera"), listOf("Camera 2")), called(listOf(left), moved))
        // Its hardware was not known then: the name and the address together are enough.
        assertEquals(listOf(listOf("Yard camera"), listOf("Camera 1")), called(listOf(yard), left.copy(name = "Old camera")))
        // The address alone is, when the other one has nothing else, as in the comparison.
        assertEquals(listOf(listOf("Yard camera"), listOf("Camera 1")), called(listOf(yard), left.copy(name = null, prints = listOf("ip:192.0.2.21"))))
    }

    @Test
    fun aDeviceOfTheLastCheckupIsKnownByItsHardware() {
        val both = listOf(hall, yard)
        // The second one had another address and name; what the maker called them is the same.
        val moved = yard.copy(name = "Old yard", prints = listOf("mac:AA:BB:CC:00:00:15", "name:ipcam", "ip:192.0.2.99"))
        assertEquals(listOf(listOf("Yard camera"), listOf("Camera 2")), called(both, moved))
        // One that can only be guessed does not take it first.
        val guessed = hall.copy(name = "Old hall", prints = listOf("name:ipcam", "ip:192.0.2.20"))
        assertEquals(listOf(listOf("Hall camera", "Yard camera"), listOf("Camera 1", "Camera 2")), called(both, guessed, moved))
        assertEquals(listOf(listOf("Yard camera", "Hall camera"), listOf("Camera 2", "Camera 1")), called(both, moved, guessed))
        // Two that answer with one hardware address: it does not tell which.
        val twins = listOf(hall, yard.copy(prints = listOf(hall.prints[0], "name:twin", "ip:192.0.2.21")))
        val old = hall.copy(name = "Old camera", prints = listOf(hall.prints[0], "ip:192.0.2.99"))
        assertEquals(listOf(listOf("Old camera"), listOf("Camera 3")), called(twins, old))
    }

    @Test
    fun otherHardwareIsAnotherDevice() {
        val third = hall.copy(name = "Attic camera", prints = listOf("mac:AA:BB:CC:00:00:16", "name:ipcam", "ip:192.0.2.20"))
        assertEquals(listOf(listOf("Attic camera"), listOf("Camera 2")), called(listOf(hall), third))
        // One of the two without hardware: only one can be meant.
        val bare = hall.copy(name = "Old hall", prints = listOf("name:ipcam", "ip:192.0.2.20"))
        assertEquals(listOf(listOf("Hall camera"), listOf("Camera 1")), called(listOf(hall), bare))
        assertEquals(listOf(listOf("Old hall"), listOf("Camera 1")), called(listOf(bare), third))
    }

    @Test
    fun aDeviceThatMayBeOneOfTwoIsNeither() {
        val bare = hall.copy(name = "Old camera", prints = listOf("name:ipcam", "ip:192.0.2.20"))
        // Two behind one address.
        val beside = yard.copy(prints = listOf("mac:AA:BB:CC:00:00:15", "name:ipcam", "ip:192.0.2.20"))
        for (now in listOf(listOf(hall, beside), listOf(beside, hall))) {
            assertEquals(listOf(listOf("Old camera"), listOf("Camera 3")), called(now, bare))
        }
        // Next to it, one that can only be the second.
        val second = yard.copy(name = "Old yard", prints = listOf("name:yard", "ip:192.0.2.20"))
        val now = listOf(hall, beside.copy(prints = beside.prints + "name:yard"))
        assertEquals(listOf("Old camera", "Yard camera"), called(now, bare, second)[0])
        assertEquals(listOf("Yard camera", "Old camera"), called(now, second, bare)[0])
    }

    /** Two of the last checkup that may both be the one of now: neither gets its name, whichever comes first. */
    @Test
    fun aDeviceThatTwoMayHaveBeenIsNeither() {
        fun old(name: String, last: Int, vararg prints: String) = device(last, name, "camera", prints.toList() + "ip:192.0.2.$last")
        val mac = hall.prints[0]
        val byHardware = listOf(old("Old A", 50, mac, "name:ipcam"), old("Old B", 51, mac, "name:ipcam"))
        val byName = listOf(old("Old A", 20, "name:ipcam"), old("Old B", 20, "name:ipcam", "name:b"))
        for (last in listOf(byHardware, byName).flatMap { listOf(it, it.reversed()) }) {
            assertEquals(listOf(last.map { it.name }, listOf("Camera 2", "Camera 3")), called(listOf(hall), *last.toTypedArray()))
        }
        // The hardware is the same, but only one of them had its address too.
        val near = old("Old C", 20, mac, "name:c")
        assertEquals(listOf(listOf("Hall camera", "Old B"), listOf("Camera 1", "Camera 2")), called(listOf(hall), near, byHardware[1]))
        assertEquals(listOf(listOf("Old B", "Hall camera"), listOf("Camera 2", "Camera 1")), called(listOf(hall), byHardware[1], near))
    }

    /** Two of now that answer with one hardware address are told apart by the other one. */
    @Test
    fun oneHardwareAddressOfTwoIsToldByTheOtherAddress() {
        val beside = yard.copy(prints = listOf(hall.prints[0], "name:yard", "ip:192.0.2.21"))
        val old = yard.copy(name = "Old camera", prints = listOf(hall.prints[0], "ip:192.0.2.21"))
        assertEquals(listOf(listOf("Yard camera"), listOf("Camera 2")), called(listOf(hall, beside), old))
        assertEquals(listOf(listOf("Yard camera"), listOf("Camera 1")), called(listOf(beside, hall), old))
    }

    /** All that are behind one Wi-Fi repeater have its hardware address. */
    @Test
    fun whatIsBehindOneRepeaterIsToldApart() {
        val mac = hall.prints[0]
        fun camera(name: String, last: Int, vararg prints: String) = device(last, name, "camera", listOf(mac, *prints, "ip:192.0.2.$last"))
        val now = camera("Hall camera", 20, "name:hall")
        val other = listOf(listOf("Yard camera"), listOf("Camera 2"))
        val same = listOf(listOf("Hall camera"), listOf("Camera 1"))
        assertEquals(other, called(listOf(now), camera("Yard camera", 21, "name:yard")))
        // Any one thing less, and it is the same device: a name in common, no name to tell by, the same address.
        assertEquals(same, called(listOf(now), camera("Yard camera", 21, "name:yard", "name:hall")))
        assertEquals(same, called(listOf(now), camera("Yard camera", 21)))
        assertEquals(same, called(listOf(camera("Hall camera", 20)), camera("Yard camera", 21, "name:yard")))
        assertEquals(same, called(listOf(now), camera("Yard camera", 20, "name:yard")))
        assertEquals(same, called(listOf(now), camera("Yard camera", 21).copy(prints = listOf(mac, "name:yard"))))
        // It is not in the way of the one that is meant.
        val yard = camera("Yard camera", 21, "name:yard")
        assertEquals(listOf(listOf("Yard camera"), listOf("Camera 2")), called(listOf(now, yard), camera("Old yard", 90, "name:yard")))
    }

    @Test
    fun everyKindHasItsWord() {
        val kinds = listOf("camera", "router", "tv", "storage", "printer", "console", "laptop", "desktop", "phone", "tablet", "speaker", null)
        fun words() = kinds.map { kind -> report(record(action(CheckupRule.TELNET, device(20, "Secret", kind)))).titles().single().substringAfterLast(if (Locale.getDefault() == Locale.US) '“' else '«').dropLast(1) }
        assertEquals(
            listOf("Camera 1", "Router 1", "TV 1", "Storage 1", "Printer 1", "Game console 1", "Computer 1", "Computer 1", "Phone or tablet 1", "Phone or tablet 1", "Device 1", "Device 1"),
            words(),
        )
        russian()
        assertEquals(
            listOf("Камера 1", "Роутер 1", "Телевизор 1", "Хранилище 1", "Принтер 1", "Приставка 1", "Компьютер 1", "Компьютер 1", "Телефон или планшет 1", "Телефон или планшет 1", "Устройство 1", "Устройство 1"),
            words(),
        )
    }

    @Test
    fun twoDevicesOfOneChangeAreTwo() {
        val one = device(20, "IPCamera", "camera")
        val two = device(21, "IPCamera", "camera")
        fun changes(vararg rules: CheckupRule) = rules.flatMap { rule -> listOf(CheckupChange(rule, one), CheckupChange(rule, two)) }
        for (comparison in listOf(CheckupComparison(1, fixed = changes(CheckupRule.TELNET)), CheckupComparison(1, new = changes(CheckupRule.TELNET)), CheckupComparison(1, gone = changes(CheckupRule.TELNET)))) {
            assertEquals(listOf("Camera 1", "Camera 2"), report(record(), comparison).changes())
        }
        // Another rule and another list are about the same two.
        val all = CheckupComparison(1, fixed = changes(CheckupRule.TELNET, CheckupRule.FTP), gone = changes(CheckupRule.CAMERA))
        assertEquals(List(3) { listOf("Camera 1", "Camera 2") }.flatten(), report(record(), all).changes())
    }

    @Test
    fun aNumberThatIsSomebodysNameIsPassedOver() {
        val record = record(action(CheckupRule.TELNET, device(20, kind = "camera"), device(21, " camera\u00A02", "tv")), action(CheckupRule.CAMERA, device(22, kind = "camera")))
        assertEquals(listOf("Camera 1 and camera 2", "Camera 3"), report(record, names = true).titles().map { it.substringAfter('“').substringBefore('”') })
        // Nobody's name is shown: there is nothing to be mixed up with.
        assertEquals(listOf("Camera 1 and TV 1", "Camera 2"), report(record).titles().map { it.substringAfter('“').substringBefore('”') })
        // The name comes only later in the report.
        val later = CheckupComparison(1, gone = listOf(CheckupChange(CheckupRule.FTP, device(30, "Device 1"))))
        val report = report(record(action(CheckupRule.FTP, device(20))), later, names = true)
        assertTrue(report.titles().single().contains("“Device 2”"))
        assertEquals(listOf("Device 1"), report.changes())
        // It only has to look the same.
        assertTrue(report(record(action(CheckupRule.FTP, device(20, kind = "camera"), device(21, "Ｃamera １"))), names = true).titles().single().contains("“Camera 2 and Ｃamera １”"))
        russian()
        for (name in listOf("Устройство 1", "УСТРОИ\u0306СТВО 1")) {
            assertTrue(report(record(action(CheckupRule.FTP, device(20), device(21, name))), names = true).titles().single().contains("«Устройство 2 и $name»"))
        }
    }

    @Test
    fun theListOfDevicesIsWrittenOnlyWhenTheTitleCutsIt() {
        val devices = listOf(device(20, "A", "camera"), device(30, "B", "storage"), device(40, "C"))
        val rule = CheckupRule.FTP
        assertFalse(report(record(action(rule, devices[0], devices[1]))).lines.any { it.startsWith("Devices:") })
        val three = report(record(action(rule, *devices.toTypedArray()))).lines
        assertTrue("## Soon: Replace FTP on “Camera 1, Storage 1 and 1 more”: its password is sent in the clear" in three)
        assertTrue("Devices: Camera 1, Storage 1, Device 1" in three)
        val named = report(record(action(rule, devices[0])), names = true).lines
        assertTrue("Devices: A (192.0.2.20)" in named)
        // Neither a rule without devices nor a tag has such a line.
        val tile = CheckupSubject("Tile", kind = "tag", prints = listOf("kind:tile"), weight = "tip")
        val others = report(record(action(CheckupRule.WIFI_OPEN), action(CheckupRule.TRACKER_NEARBY, tile, tile, tile)), names = true)
        assertFalse(others.lines.any { it.startsWith("Devices:") })
    }

    @Test
    fun aTagIsCalledByItsKind() {
        fun title(vararg tags: Pair<String, String>, names: Boolean = false) = report(
            record(action(CheckupRule.TRACKER_NEARBY, *tags.map { (print, name) -> CheckupSubject(name, "192.0.2.9", "tag", prints = listOf(print), weight = "tip") }.toTypedArray())),
            names = names,
        ).titles().single()
        assertEquals("## Good to know: Nearby: Tile and Samsung SmartTag. If it is not yours, listen for 10 minutes", title("kind:tile" to "Anna's keys", "kind:smartTag" to "x"))
        assertEquals("## Good to know: Nearby: Tag. If it is not yours, listen for 10 minutes", title("kind:fromTheFuture" to "Anna's keys", names = true))
        russian()
        assertEquals("## К сведению: Рядом: Метка. Если она не ваша, послушайте 10 минут", title("kind:fromTheFuture" to "Anna's keys"))
        assertEquals("## К сведению: Рядом: Метка Find My. Если она не ваша, послушайте 10 минут", title("kind:findMy" to "Anna's keys"))
    }

    @Test
    fun theNetworkIsCalledByItsPlace() {
        fun network(place: String, network: CheckupNetwork?, names: Boolean = false) = report(record(place = place, network = network), names = names).lines[2]
        assertEquals("Home network", network("own", home))
        assertEquals("Example Home", network("own", home, names = true))
        assertEquals("Someone else's network", network("foreign", CheckupNetwork("Example Cafe")))
        assertEquals("Someone else's network", network("foreign", CheckupNetwork(gateway = "AA:BB:CC:00:00:01"), names = true))
        assertEquals("No network", network("none", null, names = true))
        // A place this version does not know: the line is left out.
        assertEquals(ABOUT, network("somewhere", null))
    }

    // With names

    @Test
    fun withNamesTheyAreThere() {
        val lines = sample.report("3301", names = true).lines
        assertEquals("Example Home", lines[2])
        assertTrue("## Now: Close internet access to “Камера у двери”" in lines)
        assertTrue("Devices: Камера у двери (192.0.2.20)" in lines)
        assertTrue("Devices: Example NAS (192.0.2.30), Device 1 (192.0.2.31)" in lines)
        // What nobody asked about stays out.
        val text = lines.joinToString("\n")
        assertFalse("192.0.2.0/24" in text || "445" in text || "1883" in text || "example-nas" in text)
    }

    @Test
    fun aDeviceKeepsItsNumberWhenAnotherOneIsNamed() {
        val report = record(action(CheckupRule.FTP, device(20, "Example Box"), device(21)))
        assertTrue(report(report).titles().single().contains("“Device 1 and Device 2”"))
        assertTrue(report(report, names = true).titles().single().contains("“Example Box and Device 2”"))
        // Blank is no name.
        val blank = record(action(CheckupRule.FTP, device(20, " \n")))
        assertTrue(report(blank, names = true).titles().single().contains("“Device 1”"))
    }

    @Test
    fun aHardwareAddressIsNeverThere() {
        val written = listOf(
            "AA:BB:CC:00:00:02", "aa-bb-cc-00-00-02", "AABBCC000002", "aabb.cc00.0002", "AA.BB.CC.00.00.02", "aabbcc-000002",
            "AA_BB_CC_00_00_02", "AA BB CC 00 00 02", "aa\u2011bb\u2011cc\u201100\u201100\u201102",
            "AA: BB: CC: 00: 00: 02", "AA:\u200BBB:\u200BCC:\u200B00:\u200B00:\u200B02",
            // Wide letters and signs, Arabic and Adlam digits, letters like a colon, and zeros left out.
            "ＡＡ：ＢＢ：ＣＣ：００：００：０２", "AA:BB:CC:٠٠:٠٠:٠٢", "AA:BB:CC:\uD83A\uDD50\uD83A\uDD50:00:02", "AAꞏBBꞏCCꞏ00ꞏ00ꞏ02", "AAːBBːCCː00ː00ː02",
            "AA:BB:CC:0:0:2", "aa-bb-cc-0-0-2", "AAꞏBBꞏCCꞏ0ꞏ0ꞏ2", "AA: BB: CC: 0: 0: 2",
        )
        for (address in written) {
            for (name in listOf(address, "Camera $address", "$address@Hall", "cam_${address}_2", "Hall\n$address")) {
                val device = device(20, name, "camera")
                val record = record(action(CheckupRule.TELNET, device), network = CheckupNetwork(name, "AA:BB:CC:00:00:01"))
                val change = CheckupChange(CheckupRule.FTP, device(20, name, "camera"))
                for (names in listOf(true, false)) {
                    val report = report(record, CheckupComparison(1, listOf(change), listOf(change), listOf(change)), names)
                    assertFalse(name, "aabbcc" in hex(Normalizer.normalize(report.everything(), Normalizer.Form.NFKC)))
                    assertEquals("Home network", report.lines[2])
                    assertEquals(listOf("## Now: Turn off Telnet on “Camera 1”"), report.titles())
                }
            }
        }
        // The address of the device may have it inside too.
        val sixth = device(20, "Hall camera", "camera").copy(ip = "fe80::a8bb:ccff:fe00:2")
        assertTrue("Devices: Hall camera" in report(record(action(CheckupRule.TELNET, sixth)), names = true).lines)
        // Not every long word is one.
        for (name in listOf("Decade", "Example NAS 2026", "AA:BB:CC:00:00", "AA:BB:CC:0:0", "192.0.2.20", "1:2-3:4-5:6")) {
            assertTrue(name, "Devices: $name (192.0.2.20)" in report(record(action(CheckupRule.TELNET, device(20, name))), names = true).lines)
        }
    }

    @Test
    fun signsThatAreNotSeenAreLeftOut() {
        val names = mapOf(
            "\u200B" to null, " \u2060\n\u200D" to null, "\uFEFF" to null,
            // Turns the rest of the line round.
            "Hall\u202Ecamera" to "Hallcamera", "\u200F\u2067Hall\u2069" to "Hall",
            "Hall \u200B camera\u2028two\u0007" to "Hall camera two", "Ｈａｌｌ" to "Ｈａｌｌ", "Example™  №½" to "Example™ №½",
            // One picture made of several stays one; between letters there is nothing to join.
            "👩\u200D💻" to "👩\u200D💻", "👩🏽\u200D💻 Mac" to "👩🏽\u200D💻 Mac", "❤\uFE0F\u200D🔥" to "❤\uFE0F\u200D🔥", "a\u200Db👩\u200D" to "ab👩",
            "🙂\u200D↔\uFE0F" to "🙂\u200D↔\uFE0F", "🙂\u200D↕\uFE0F" to "🙂\u200D↕\uFE0F", "👁\uFE0F\u200D🗨\uFE0F" to "👁\uFE0F\u200D🗨\uFE0F", "⛹🏽\u200D♀\uFE0F" to "⛹🏽\u200D♀\uFE0F",
            "1\u200D+\u200D1" to "1+1",
            "Камера у двери й" to "Камера у двери й", "كاميرا" to "كاميرا",
        )
        for ((name, shown) in names) {
            val lines = report(record(action(CheckupRule.FTP, device(20, name)), network = CheckupNetwork(name)), names = true).lines
            assertEquals(name, shown ?: "Home network", lines[2])
            val apart = if (name == "كاميرا") "\u2068$name\u2069" else shown ?: "Device 1"
            assertTrue(name, "Devices: $apart (192.0.2.20)" in lines)
        }
    }

    /** Its address would go to the name before it. */
    @Test
    fun aNameFromRightToLeftIsKeptApartFromItsAddress() {
        val names = listOf("كاميرا", "מצלמה 2", "Hall كاميرا", "Hall ٢", "客厅", "Камера")
        val devices = names.mapIndexed { index, name -> device(20 + index, name, "camera") }
        val lines = report(record(action(CheckupRule.FTP, *devices.toTypedArray())), names = true).lines
        assertTrue(
            "Devices: \u2068كاميرا\u2069 (192.0.2.20), \u2068מצלמה 2\u2069 (192.0.2.21), \u2068Hall كاميرا\u2069 (192.0.2.22), " +
                "Hall ٢ (192.0.2.23), 客厅 (192.0.2.24), Камера (192.0.2.25)" in lines,
        )
        // Only there: no other line has an address after the name.
        assertEquals(1, lines.count { '\u2068' in it || '\u2069' in it })
        assertFalse(report(record(action(CheckupRule.FTP, devices[0].copy(ip = "fe80::1"))), names = true).lines.any { '\u2068' in it })
        assertFalse(report(record(action(CheckupRule.FTP, *devices.toTypedArray()))).everything().contains('\u2068'))
    }

    // An old checkup

    @Test
    fun anOldCheckupKeepsWhatWasHiddenInIt() {
        val lines = sample.report("3303", names = false).lines
        assertTrue("Something needs fixing now" in lines)
        assertTrue("Hidden by you: 1" in lines)
        // What was hidden is only counted.
        assertFalse(lines.any { "Tile" in it })
        assertFalse("# Since the last checkup" in lines)
    }

    @Test
    fun theReportIsWrittenInBothLanguages() {
        val rule = CheckupRule.entries.map { rule -> action(rule, device(20, null, "camera"), value = "2026-01-05") }.toTypedArray()
        val everything = { report(record(*rule, action(CheckupRule.ROUTER_HTTP, hidden = true)), CheckupComparison(since = 1, fixed = listOf(CheckupChange(CheckupRule.WIFI_OPEN)))) }
        val english = everything().lines
        russian()
        val translated = everything().lines
        assertEquals(english.size, translated.size)
        // Only what has no words in it is the same.
        assertEquals(listOf(ABOUT), english.filter { it in translated })
        assertEquals("Отчёт составлен приложением на телефоне по видимым ему признакам. Это не заключение специалиста.", translated.last())
        assertEquals("Осмотр сети и телефона", everything().title)
    }

    @Test
    fun noPromisesOfSafety() {
        val said = sample.document.checkups.flatMap { sample.report(it.id, names = false).lines }.joinToString("\n")
        assertFalse(Regex("""\b(you are safe|fully protected|100 ?%|guarantee)""", RegexOption.IGNORE_CASE).containsMatchIn(said))
    }

    // The file

    @Test
    fun theFileNameIsTheSameInAnyLanguage() {
        val record = record()
        for (tag in listOf("en-US", "ru-RU", "ar-EG-u-nu-arab", "ar-SA-u-ca-islamic-umalqura-nu-arab", "th-TH-u-ca-buddhist-nu-thai", "fa-IR-u-nu-arabext")) {
            Locale.setDefault(Locale.forLanguageTag(tag))
            assertEquals(tag, "spectra-checkup-20261220-1906.pdf", CheckupReport.fileName(record, ZoneId.of("UTC")))
        }
    }

    private val fileName = "spectra-checkup-20261220-1906.pdf"

    @Test
    fun onlyTheLastReportIsKept() = runBlocking {
        val dir = File(folder.root, "exports")
        val first = writeReport(dir, fileName) { byteArrayOf(1) }
        assertEquals(listOf<Byte>(1), first.readBytes().toList())
        // Other exports, and a report of the version that had no folders.
        File(dir, "spectra-20261220-1906.json").writeText("history")
        File(dir, "shared").mkdirs()
        File(dir, fileName).writeText("old")
        val second = writeReport(dir, "spectra-checkup-20261221-0900.pdf") { byteArrayOf(2) }
        assertEquals("spectra-checkup-20261221-0900.pdf", second.name)
        assertEquals(setOf("spectra-20261220-1906.json", "shared", second.parentFile!!.name), dir.list()!!.toSet())
        eraseReports(dir)
        assertEquals(setOf("spectra-20261220-1906.json", "shared"), dir.list()!!.toSet())
        // Nothing to erase is no trouble.
        eraseReports(File(dir, "none"))
    }

    /** An app that was given the one without names may still read its address. */
    @Test
    fun theNextReportIsNotWhereTheLastOneWas() = runBlocking {
        val without = writeReport(folder.root, fileName) { byteArrayOf(1) }
        val with = writeReport(folder.root, fileName) { byteArrayOf(2) }
        assertEquals(without.name, with.name)
        assertNotEquals(without.path, with.path)
        assertTrue(runCatching { without.readBytes() }.isFailure)
        assertEquals(listOf<Byte>(2), with.readBytes().toList())
    }

    @Test
    fun aReportThatFailedLeavesNothing() = runBlocking {
        val drawing = runCatching { writeReport(folder.root, fileName) { throw IOException("drawing") } }
        assertEquals("drawing", drawing.exceptionOrNull()?.message)
        // The disk is full half way.
        val writing = runCatching {
            writeReport(folder.root, fileName, open = { file ->
                object : FilterOutputStream(file.outputStream()) {
                    override fun write(bytes: ByteArray) {
                        out.write(bytes, 0, bytes.size / 2)
                        throw IOException("full")
                    }
                }
            }) { ByteArray(100) }
        }
        assertEquals("full", writing.exceptionOrNull()?.message)
        assertEquals(0, folder.root.list()!!.size)
    }

    @Test
    fun aReportNobodyWaitsForIsErased() = runBlocking {
        val begun = CompletableDeferred<Unit>()
        val goOn = CompletableDeferred<Unit>()
        val job = launch(Dispatchers.Default) {
            writeReport(folder.root, fileName) {
                begun.complete(Unit)
                runBlocking { goOn.await() }
                byteArrayOf(1)
            }
        }
        begun.await()
        job.cancel()
        goOn.complete(Unit)
        job.join()
        assertEquals(0, folder.root.list()!!.size)
    }

    /** The sheet is closed when the file is ready, but the main thread has not heard of it yet. */
    @Test
    fun aReportCancelledOnTheWayBackIsErased() {
        val main = LinkedBlockingQueue<Runnable>()
        val scope = CoroutineScope(object : CoroutineDispatcher() {
            override fun dispatch(context: CoroutineContext, block: Runnable) = main.put(block)
        })
        fun next() = checkNotNull(main.poll(10, TimeUnit.SECONDS)) { "nothing came back" }
        // A report made before the main thread begins to wait for it does not come back through the queue.
        val isAwaited = CountDownLatch(1)
        var shared = false
        val job = scope.launch {
            writeReport(folder.root, fileName) {
                check(isAwaited.await(10, TimeUnit.SECONDS))
                byteArrayOf(1)
            }
            shared = true
        }
        next().run()
        isAwaited.countDown()
        val back = next()
        assertEquals(1, folder.root.walk().count { it.name == fileName })
        job.cancel()
        back.run()
        while (!job.isCompleted) next().run()
        assertFalse(shared)
        assertEquals(0, folder.root.list()!!.size)
    }

    /** The sheet is on its way out when the report is ready: it goes with the sheet, unless the finger brings it back. */
    @Test
    fun aReportMadeWhileTheSheetClosesIsNotShared() = runBlocking {
        for (isBack in listOf(false, true)) {
            var isClosing by mutableStateOf(true)
            val written = CompletableDeferred<Unit>()
            var shared = false
            val job = launch(Dispatchers.Default) {
                writeReport(folder.root, fileName, whenWritten = { written.complete(Unit); whileClosing { isClosing } }) { byteArrayOf(1) }
                shared = true
            }
            withTimeout(10_000) { written.await() }
            delay(50)
            assertFalse(shared)
            if (isBack) {
                isClosing = false
                Snapshot.sendApplyNotifications()
            } else {
                job.cancel()
            }
            withTimeout(10_000) { job.join() }
            assertEquals(isBack, shared)
            assertEquals(if (isBack) 1 else 0, folder.root.list()!!.size)
        }
    }

    @Test
    fun theSheetIsOfTheCheckupThatWasAskedAbout() {
        val store = CheckupStore()
        val saved = record(network = CheckupNetwork("Example Home")).copy(id = "saved")
        store.add(saved, emptyList<CheckupHost>())
        val asked = store.find("saved")
        // A newer one does not take its place.
        store.add(saved.copy(id = "next", startedAt = saved.startedAt + 1), emptyList<CheckupHost>())
        assertEquals("saved", store.reported("saved", asked)?.id)
        store.delete("saved")
        assertNull(store.reported("saved", asked))
        // One that was not saved gives way in the store, but not on the sheet.
        val passing = record(missed = CheckupBlock.entries.filter { it != CheckupBlock.PHONE }.associateWith { CheckupReason.NO_WIFI }).copy(id = "passing")
        store.add(passing, emptyList<CheckupHost>())
        val kept = store.latest
        store.add(saved.copy(id = "last", startedAt = saved.startedAt + 2), emptyList<CheckupHost>())
        assertNull(store.find("passing"))
        assertNotNull(store.reported("passing", kept))
        assertNull(store.reported("other", kept))
    }

    companion object {
        private const val ABOUT = "OS 0 · Spectra 0.0.0"
    }
}
