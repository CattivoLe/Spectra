package cattivole.spectra

import cattivole.spectra.core.DeviceLabel
import cattivole.spectra.core.DeviceLabels
import cattivole.spectra.core.DeviceTrust
import cattivole.spectra.core.KnownHosts
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanIdentity
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.SensorProtocol
import cattivole.spectra.core.TrapAlertPlanner
import cattivole.spectra.core.TrapBait
import cattivole.spectra.core.TrapCheck
import cattivole.spectra.core.TrapFind
import cattivole.spectra.core.TrapGuest
import cattivole.spectra.core.TrapJournal
import cattivole.spectra.core.TrapLevel
import cattivole.spectra.core.TrapMask
import cattivole.spectra.core.TrapNames
import cattivole.spectra.core.TrapNtfy
import cattivole.spectra.core.TrapProtocol
import cattivole.spectra.core.TrapRequest
import cattivole.spectra.core.TrapScan
import cattivole.spectra.core.TrapServiceKind
import cattivole.spectra.core.TrapSecrets
import cattivole.spectra.core.TrapSetup
import cattivole.spectra.core.TrapStatus
import cattivole.spectra.core.TrapTry
import cattivole.spectra.core.TrapVisit
import cattivole.spectra.platform.TrapKnock
import cattivole.spectra.ui.TrapTexts
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import kotlin.concurrent.thread

/** Mirrors TrapTests.swift. The messages are those of the firmware's own tests. */
class TrapTest {
    private val now = 1_800_000_000_000L

    private fun data(hex: String): ByteArray =
        hex.filterNot { it.isWhitespace() }.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    private val login = """
        29 04030201 05 3C000000 0A000000 C0A80132 3C22FB112233 901F 03 03 01 0200 0100
        05 61646D696E 05 474554202F 06 6375726C2F38 0E 61646D696E 09 7365637265742D31
    """
    private val state = "2A 01 01 02 C0A80132 0F00 0200 03 43616D 04 686F6D65"

    private fun guest(
        seq: Int = 1, revision: Int = 1, ip: Int = 50, port: Int = 22, level: Int = 0, knocks: Int = 1, logins: Int = 0,
        age: Int = 0, mac: String = "3C22FB112233", tries: String = "",
    ): TrapGuest {
        val head = listOf(0x29, seq, 0, 0, 0, revision, age, 0, 0, 0, age, 0, 0, 0, 192, 168, 1, ip)
        val tail = listOf(port and 0xFF, port shr 8, 0, level, 0, knocks, 0, logins, 0, 0, 0, 0, tries.encodeToByteArray().size)
        return TrapGuest.decode(head.map(Int::toByte).toByteArray() + data(mac) + tail.map(Int::toByte).toByteArray() + tries.encodeToByteArray())!!
    }

    // Messages

    @Test
    fun aGuestIsRead() {
        val guest = TrapGuest.decode(data(login))!!
        assertEquals(0x0102_0304L, guest.seq)
        assertEquals(5, guest.revision)
        assertEquals(60L, guest.firstAge)
        assertEquals(10L, guest.lastAge)
        assertEquals("192.168.1.50", guest.ip)
        assertEquals("3C:22:FB:11:22:33", guest.mac)
        assertEquals(8080, guest.port)
        assertEquals(TrapServiceKind.HTTP, TrapServiceKind.of(guest.service))
        assertEquals(TrapLevel.LOGIN, guest.level)
        assertTrue(guest.sentPassword)
        assertEquals(2, guest.knocks)
        assertEquals(1, guest.logins)
        assertEquals("admin", guest.users)
        assertEquals("GET /", guest.request)
        assertEquals("curl/8", guest.client)
        assertEquals(listOf(TrapTry("admin", "secret-1")), guest.tries)
        assertFalse("secret-1" in guest.toString())
        assertArrayEquals(data("13 04030201 05"), TrapProtocol.ack(guest))
    }

    @Test
    fun aGuestMayLackTheTimeAndTheAddress() {
        val guest = TrapGuest.decode(data("29 01000000 01 FFFFFFFF FFFFFFFF 0A000005 000000000000 1600 00 00 00 0100 0000 00 00 00 00"))!!
        assertNull(guest.firstAge)
        assertNull(guest.lastAge)
        assertNull(guest.mac)
        assertEquals(TrapLevel.TOUCH, guest.level)
    }

    @Test
    fun aBrokenGuestIsNone() {
        val whole = data(login)
        for (length in whole.indices) assertNull(TrapGuest.decode(whole.copyOf(length)))
        assertNull(TrapGuest.decode(data("2A") + whole.drop(1)))
    }

    @Test
    fun theStateIsRead() {
        val whole = data(state)
        assertEquals(
            TrapStatus(
                isTrap = true, mask = TrapMask.CAMERA, state = TrapStatus.State.ON_GUARD, ip = "192.168.1.50",
                ports = listOf(23, 80, 554, 8080), dropped = 2, name = "Cam", ssid = "home",
            ),
            TrapStatus.decode(whole),
        )
        for (length in whole.indices) assertNull(TrapStatus.decode(whole.copyOf(length)))
    }

    @Test
    fun settingsAreWritten() {
        assertArrayEquals(
            data("12 01 01 03 43616D 04 686F6D65 06 736563726574"),
            TrapSetup(TrapMask.CAMERA, name = " Cam ", ssid = "home", password = "secret").command,
        )
        // The network stays: no password goes out without a name.
        assertArrayEquals(data("12 01 02 00 00 00"), TrapSetup(TrapMask.LINUX, name = "", ssid = "", password = "secret").command)
        assertArrayEquals(data("12 00"), SensorProtocol.backToScanning)
        assertArrayEquals(data("14 04030201"), TrapProtocol.clock(0x0102_0304L * 1000))
    }

    @Test
    fun settingsThatDoNotFitAreRefused() {
        assertNull(TrapSetup(TrapMask.STORAGE, name = "", ssid = "я".repeat(17), password = "").command)
        assertNull(TrapSetup(TrapMask.STORAGE, name = "", ssid = "home", password = "x".repeat(65)).command)
        // A long name is cut between letters: 24 bytes are 12 Cyrillic ones.
        assertEquals("я".repeat(12), TrapSetup.fitted("я".repeat(20)))
        assertEquals("x" + "я".repeat(11), TrapSetup.fitted("x" + "я".repeat(20)))
    }

    /** Settings end up in logs and crash reports by way of toString. */
    @Test
    fun settingsDoNotShowThePassword() {
        assertFalse("secret" in TrapSetup(TrapMask.CAMERA, name = "", ssid = "home", password = "secret").toString())
    }

    // Journal

    @Test
    fun aGuestOfferedAgainIsNoNews() {
        val journal = TrapJournal()
        assertNotNull(journal.receive(guest(), "a", now = now))
        assertNull(journal.receive(guest(), "a", now = now))
        assertNotNull(journal.receive(guest(), "b", now = now))
        assertEquals(2, journal.document.visits.size)
    }

    @Test
    fun aNewerRevisionReplacesTheVisit() {
        val journal = TrapJournal()
        journal.receive(guest(), "a", now = now)
        val more = journal.receive(guest(revision = 2, level = 3, knocks = 2, logins = 1), "a", now = now + 20_000)
        assertEquals(TrapLevel.LOGIN, more?.level)
        assertEquals(1, journal.document.visits.size)
        assertEquals(2, journal.document.visits[0].knocks)
        assertEquals(now, journal.document.visits[0].first)
        assertEquals(now, journal.document.visits[0].heard)
        // Only words were learned: kept, not told.
        assertNull(journal.receive(guest(revision = 3, level = 3, knocks = 2, logins = 1), "a", now = now))
        assertEquals(3, journal.document.visits[0].revision)
    }

    @Test
    fun passwordsAreGatheredAndNotToldTwice() {
        val files = MemoryTextStore()
        val journal = TrapJournal(files)
        journal.receive(guest(level = 3, logins = 2, tries = "root\tsecret-1\n\tpa ss:я"), "a", now = now)
        // The rest of them comes under a newer revision, and is no news by itself.
        assertNull(journal.receive(guest(revision = 2, level = 3, logins = 2, tries = "root\tsecret-1\nroot\tsecret-2"), "a", now = now))
        // The same message over a wider link holds more.
        assertNull(journal.receive(guest(revision = 2, level = 3, logins = 2, tries = "root\tsecret-3"), "a", now = now))
        // Once confirmed they come no more, and what is known stays.
        journal.receive(guest(revision = 3, level = 3, logins = 2), "a", now = now)
        val all = listOf(TrapTry("root", "secret-1"), TrapTry("", "pa ss:я"), TrapTry("root", "secret-2"), TrapTry("root", "secret-3"))
        assertEquals(all, journal.visitors("a").first().tries)
        assertEquals(journal.document, TrapJournal(files).document)
        journal.clear("a")
        assertFalse("secret" in files.read(TrapJournal.FILE)!!)
    }

    @Test
    fun anErasedSensorCountsAnew() {
        val journal = TrapJournal()
        journal.receive(guest(ip = 50), "a", now = now)
        assertNotNull(journal.receive(guest(ip = 51), "a", now = now))
        assertEquals(listOf("192.168.1.51"), journal.document.visits.map { it.ip })
    }

    @Test
    fun clearedGuestsDoNotComeBack() {
        val journal = TrapJournal()
        journal.receive(guest(seq = 1), "a", now = now)
        journal.receive(guest(seq = 2, port = 80), "a", now = now)
        journal.receive(guest(seq = 1), "b", now = now)
        journal.clear("a")
        assertEquals(listOf("b"), journal.document.visits.map { it.sensor })
        assertNull(journal.receive(guest(seq = 1), "a", now = now))
        assertTrue(journal.visitors("a").isEmpty())
        // It has knocked again since.
        assertNotNull(journal.receive(guest(seq = 1, revision = 2, knocks = 2), "a", now = now))
    }

    @Test
    fun visitsAreGroupedByDevice() {
        val journal = TrapJournal()
        journal.receive(guest(seq = 1, ip = 50, port = 80, age = 90), "a", now = now)
        journal.receive(guest(seq = 2, ip = 51, port = 23, level = 2, age = 30), "a", now = now)
        journal.receive(guest(seq = 3, ip = 60, age = 60, mac = "000000000000"), "a", now = now)
        val visitors = journal.visitors("a")
        assertEquals(listOf("3C:22:FB:11:22:33", "192.168.1.60"), visitors.map { it.id })
        assertEquals("192.168.1.51", visitors[0].ip)
        assertEquals(listOf(23, 80), visitors[0].ports)
        assertEquals(TrapLevel.SCAN, visitors[0].level)
    }

    @Test
    fun theJournalIsBounded() {
        val journal = TrapJournal()
        for (index in 0 until TrapJournal.LIMIT + 5) {
            journal.receive(guest(seq = index % 250, ip = 50, port = index / 250 + 1), "s${index / 250}", now = now + index * 1000L)
        }
        assertEquals(TrapJournal.LIMIT, journal.document.visits.size)
        // The oldest went.
        assertFalse(journal.document.visits.any { it.time < now + 5000 })
    }

    @Test
    fun theJournalIsKept() {
        val files = MemoryTextStore()
        val journal = TrapJournal(files)
        journal.receive(guest(), "a", isOwn = true, now = now)
        // Without a time and an address too.
        journal.receive(TrapGuest.decode(data("29 02000000 01 FFFFFFFF FFFFFFFF 0A000005 000000000000 1600 00 00 00 0100 0000 00 00 00 00"))!!, "b", now = now)
        journal.mute("3C:22:FB:11:22:33", true)
        journal.setStatus("a", TrapStatus.decode(data(state))!!)
        val read = TrapJournal(files)
        assertEquals(journal.document, read.document)
        assertTrue(read.isMuted("3C:22:FB:11:22:33"))
        assertEquals(true, read.visitors("a").firstOrNull()?.isOwn)
        read.remove("b")
        read.clear("a")
        assertEquals(read.document, TrapJournal(files).document)
        assertNull(TrapJournal(files).receive(guest(), "a", now = now))
        read.remove("a")
        assertTrue(read.document.visits.isEmpty() && read.status("a") == null)
    }

    @Test
    fun aFileThatIsNotReadIsPutAside() {
        val files = MemoryTextStore()
        files.write(TrapJournal.FILE, """{"version":99}""")
        val journal = TrapJournal(files, clock = { 7L })
        assertTrue(journal.document.visits.isEmpty())
        assertEquals("""{"version":99}""", files.read("spectra-trap.7.bak"))
    }

    // Alerts

    @Test
    fun aScanIsOneNotice() {
        val planner = TrapAlertPlanner()
        val first = planner.note("g", TrapLevel.TOUCH, port = 22, now = now)
        assertEquals(now + 2_000, first.due)
        val second = planner.note("g", TrapLevel.TOUCH, port = 80, now = now + 1_000)
        assertEquals(first.due, second.due)
        assertEquals(setOf(22, 80), second.news.ports)
    }

    @Test
    fun theSameDeedsWaitAMinuteAndWorseOnesDoNot() {
        val planner = TrapAlertPlanner()
        planner.note("g", TrapLevel.TALK, port = 22, now = now)
        val same = planner.note("g", TrapLevel.TALK, port = 80, now = now + 10_000)
        assertEquals(now + 62_000, same.due)
        // Told already, so not told again.
        assertEquals(setOf(80), same.news.ports)
        val worse = planner.note("g", TrapLevel.LOGIN, port = 21, users = setOf("admin"), now = now + 20_000)
        assertEquals(now + 22_000, worse.due)
        assertEquals(TrapAlertPlanner.News(TrapLevel.LOGIN, setOf(21, 80), setOf("admin")), worse.news)
        // Not as bad as before, but the pause is over.
        val later = planner.note("g", TrapLevel.TOUCH, port = 22, now = now + 200_000)
        assertEquals(now + 202_000, later.due)
        assertEquals(TrapAlertPlanner.News(TrapLevel.TOUCH, setOf(22)), later.news)
    }

    @Test
    fun aPasswordOfOnesOwnDoesNotWait() {
        val planner = TrapAlertPlanner()
        val home = TrapFind.Network("home")
        val bait = TrapFind.Bait("1", "Laptop")
        planner.note("g", TrapLevel.LOGIN, port = 23, now = now)
        val found = planner.note("g", TrapLevel.LOGIN, port = 23, finds = setOf(home), now = now + 10_000)
        assertEquals(now + 12_000, found.due)
        assertEquals(setOf<TrapFind>(home), found.news.finds)
        // The same one again waits, another does not.
        assertEquals(now + 72_000, planner.note("g", TrapLevel.LOGIN, port = 23, finds = setOf(home), now = now + 20_000).due)
        assertEquals(now + 32_000, planner.note("g", TrapLevel.LOGIN, port = 23, finds = setOf(bait), now = now + 30_000).due)
        assertEquals(bait, TrapTexts.sorted(listOf(home, bait)).first())
    }

    // Passwords of one's own

    @Test
    fun passwordsAreCompared() {
        val bait = TrapBait("1", "Laptop", "admin", "Bait-1", now)
        val secrets = TrapSecrets(listOf(bait), listOf("open" to "", "home" to "secret-1"))
        assertEquals(TrapFind.Network("home"), secrets.find("secret-1"))
        assertNull(secrets.find("Secret-1"))
        assertNull(secrets.find(""))
        val tries = listOf("x", "Bait-1", "secret-1", "Bait-1").map { TrapTry("root", it) }
        assertEquals(listOf(TrapFind.Bait("1", "Laptop"), TrapFind.Network("home")), secrets.finds(tries))
    }

    @Test
    fun aBaitIsMadeKeptAndTaken() {
        val files = MemoryTextStore()
        val journal = TrapJournal(files)
        val bait = journal.addBait("Laptop", now)
        val other = journal.addBait("Cloud", now)
        assertFalse(bait.password == other.password)
        // The sensor keeps 64 bytes of a password, and the web page's form changes nothing in these letters.
        assertTrue(Regex("[A-Za-z]+-\\d{4}-[A-Za-z]+-\\d{2}").matches(bait.password) && bait.password.length <= 64)
        journal.takeBait(bait.id, now)
        journal.takeBait(bait.id, now + 60_000)
        journal.remove("a")
        val read = TrapJournal(files)
        assertEquals(listOf("Cloud", "Laptop"), read.baits.map { it.place })
        assertEquals(listOf(null, now), read.baits.map { it.taken })
        read.removeBait(other.id)
        assertEquals(listOf(bait.id), read.baits.map { it.id })
        val status = TrapStatus(true, TrapMask.CAMERA, TrapStatus.State.ON_GUARD, "192.168.1.77", listOf(80), 0, "Cam", "home")
        assertEquals(TrapBait.File("camera.txt", "Cam\nhttp://192.168.1.77\nlogin: admin\npassword: ${bait.password}\n"), bait.file(status))
    }

    @Test
    fun onlyNewAttemptsAreCompared() {
        val journal = TrapJournal()
        val first = guest(level = 3, logins = 1, tries = "root\ta")
        assertEquals(1, journal.fresh(first, "a").size)
        journal.receive(first, "a", now = now)
        assertTrue(journal.fresh(first, "a").isEmpty())
        assertEquals(listOf(TrapTry("root", "b")), journal.fresh(guest(revision = 2, level = 3, logins = 2, tries = "root\ta\nroot\tb"), "a"))
        journal.clear("a")
        assertTrue(journal.fresh(first, "a").isEmpty())
    }

    // Check

    @Test
    fun theCheckKnocksAtTheWebPage() {
        val status = TrapStatus(true, TrapMask.CAMERA, TrapStatus.State.ON_GUARD, null, listOf(23, 8080), 0, "", "")
        assertEquals(8080, TrapCheck.port(status))
        // The sensor keeps 48 letters of a request.
        assertTrue("GET ${TrapCheck.newPath()}".length <= 48)
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { server ->
            var request = ""
            val trap = thread {
                server.accept().use { guest ->
                    request = guest.getInputStream().bufferedReader().readLine()
                    guest.getOutputStream().write("HTTP/1.1 200 OK\r\n\r\n".toByteArray())
                }
            }
            assertTrue(TrapKnock.knock(null, "127.0.0.1", server.localPort, "/spectra-check-1", 5_000))
            trap.join()
            assertEquals("GET /spectra-check-1 HTTP/1.1", request)
        }
        // Nobody listens on the discard port.
        assertFalse(TrapKnock.knock(null, "127.0.0.1", 9, "/", 1_000))
    }

    // Passwords in an address

    @Test
    fun aPasswordInAnAddressIsNotShown() {
        val cases = listOf(
            "GET /" to "GET /",
            "OPTIONS *" to "OPTIONS *",
            "DESCRIBE rtsp://192.0.2.50:554/live" to "DESCRIBE rtsp://192.0.2.50:554/live",
            "OPTIONS rtsp://192.0.2.50:554" to "OPTIONS rtsp://192.0.2.50:554",
            "OPTIONS rtsp://guest@192.0.2.50:554/live" to "OPTIONS rtsp://guest@192.0.2.50:554/live",
            "DESCRIBE rtsp://guest:Attic-2019@192.0.2.50/live" to "DESCRIBE rtsp://guest:•••@192.0.2.50/live",
            "OPTIONS rtsp://guest:a@b/c:d@192.0.2.50/" to "OPTIONS rtsp://guest:•••@192.0.2.50/",
            "DESCRIBE rtsp://guest:12345678901234567890123456" to "DESCRIBE rtsp://guest:•••",
            "DESCRIBE rtsp://a-guest-with-a-very-long-na:1234" to "DESCRIBE rtsp://a-guest-with-a-very-long-na:•••",
            "OPTIONS rtsp://guest:Attic" to "OPTIONS rtsp://guest:•••",
            "DESCRIBE /user=admin&password=Attic&channel=1" to "DESCRIBE /user=admin&password=•••&channel=1",
            "GET /login;PWD=Attic-2019/x" to "GET /login;PWD=•••/x",
            "GET /user=admin&password=&channel=1" to "GET /user=admin&password=&channel=1",
        )
        for ((request, shown) in cases) assertEquals(shown, TrapRequest.hidingPassword(request))
    }

    // Scanners

    private fun visit(port: Int, seconds: Int? = 0, level: TrapLevel = TrapLevel.TOUCH, request: String = "", client: String = "") =
        TrapVisit(guest(seq = port % 251, port = port), "a", now, isOwn = false)
            .copy(first = seconds?.let { now + it * 1000 }, level = level, request = request, client = client)

    private fun scan(vararg visits: TrapVisit) = TrapScan.of(visits.toList())

    @Test
    fun aScannerIsKnownByItsTraces() {
        assertEquals("Nmap", scan(visit(80, client = "Mozilla/5.0 (compatible; Nmap Scripting Engine;"))?.tool)
        assertEquals("Nmap", scan(visit(22, client = "SSH-2.0-Nmap-SSH2-Hostkey"))?.tool)
        assertEquals("Nmap", scan(visit(80, request = "GET /nice%20ports%2C/Tri%6Eity.txt%2ebak"))?.tool)
        assertEquals("masscan", scan(visit(80, client = "masscan/1.3 (https://github.com/robertdavidgr"))?.tool)
        assertEquals("ZGrab", scan(visit(80, client = "Mozilla/5.0 zgrab/0.x"))?.tool)
        assertNull(scan(visit(80, request = "GET /", client = "curl/8.7.1")))
        assertNull(scan())
    }

    @Test
    fun severalPortsWithinSecondsAreAScan() {
        assertNotNull(scan(visit(22), visit(80, 4), visit(445, 10)))
        assertNull(scan(visit(22), visit(80, 4), visit(445, 11)))
        assertNull(scan(visit(22), visit(80, 4), visit(80, 5)))
        // An hour later, after somebody else's knock.
        assertEquals(TrapScan(null), scan(visit(21, -3600), visit(22), visit(80, 4), visit(445, 9)))
        // Without times nothing is known; the sensor's own word is enough.
        assertNull(scan(visit(22, null), visit(80, null), visit(445, null)))
        assertNotNull(scan(visit(22, null, TrapLevel.SCAN)))
        // It signs in later: a scan still.
        assertNotNull(scan(visit(22, level = TrapLevel.LOGIN), visit(80, level = TrapLevel.LOGIN), visit(445, level = TrapLevel.LOGIN)))
    }

    @Test
    fun thisAppIsAScannerOnlyWhenItScans() {
        assertNull(scan(visit(80, client = "Spectra")))
        assertEquals("Spectra", scan(visit(80, level = TrapLevel.SCAN, client = "Spectra"))?.tool)
    }

    // Names

    private val mac = "3C:22:FB:11:22:33"

    @Test
    fun aGuestIsNamedAfterAnEarlierScan() {
        val names = TrapNames(
            hosts = listOf(
                listOf("mac:3C:22:FB:11:22:33", "name:office-pc", "ip:192.168.1.7"), listOf("name:printer", "ip:192.168.1.50"),
                listOf("name:tv", "ip:192.168.1.60"), listOf("name:tablet", "ip:192.168.1.60"), listOf("ip:192.168.1.61"),
                listOf("mac:00:11:22:33:44:55", "name:nas", "ip:192.168.1.62"),
            ),
        )
        // The hardware address is surer than the one on the network.
        assertEquals("office-pc", names.host("192.168.1.50", mac))
        assertEquals("printer", names.host("192.168.1.50", null))
        assertEquals("printer", names.host("192.168.1.50", "AA:BB:CC:00:00:01"))
        // Two devices had it, one has no name, one is another device.
        assertNull(names.host("192.168.1.60", null))
        assertNull(names.host("192.168.1.61", null))
        assertNull(names.host("192.168.1.62", "AA:BB:CC:00:00:01"))
        assertEquals("nas", names.host("192.168.1.62", null))
    }

    @Test
    fun thePersonsLabelIsFound() {
        val names = TrapNames(
            labels = mapOf(
                "mac:3C:22:FB:11:22:33" to DeviceLabel("My laptop"), "name:printer" to DeviceLabel("Printer in the hall"),
                "name:office-pc" to DeviceLabel("Work", prints = listOf("mac:00:11:22:33:44:55", "name:office-pc")),
                "name:tv" to DeviceLabel(trust = DeviceTrust.TRUSTED),
            ),
            hosts = listOf(listOf("name:printer", "ip:192.168.1.50"), listOf("name:tv", "ip:192.168.1.60")),
        )
        assertEquals("My laptop", names.label("192.168.1.9", mac, null))
        assertEquals("Printer in the hall", names.label("192.168.1.50", null, null))
        assertEquals("Printer in the hall", names.label("192.168.1.9", null, "Printer.local"))
        // The same name on another card is another device.
        assertNull(names.label("192.168.1.9", "AA:BB:CC:00:00:01", "Office-PC"))
        assertEquals("Work", names.label("192.168.1.9", null, "Office-PC"))
        assertNull(names.label("192.168.1.60", null, null))
    }

    @Test
    fun namesAreReadFromWhatTheScansLeft() {
        val store = MemoryTextStore()
        val device = LanDevice("192.168.1.50").apply { hostnames = listOf("Office-PC.local") }
        KnownHosts(store).classify(listOf(device), "home")
        DeviceLabels(store).set(DeviceLabel("Work"), device)
        val names = TrapNames(DeviceLabels(store), KnownHosts(store))
        assertEquals("office-pc", names.host("192.168.1.50", null))
        assertEquals("Work", names.label("192.168.1.50", null, null))
    }

    @Test
    fun namesAreKeptAsLongAsTheirGuests() {
        val files = MemoryTextStore()
        val journal = TrapJournal(files)
        journal.setName(mac, "Nobody")
        assertNull(journal.name(mac))
        journal.receive(guest(), "a", now = now)
        journal.receive(guest(), "b", now = now)
        journal.setName(mac, "Office-PC")
        assertEquals("Office-PC", TrapJournal(files).name(mac))
        journal.clear("a")
        assertEquals("Office-PC", journal.name(mac))
        journal.remove("b")
        assertNull(journal.name(mac))
    }

    @Test
    fun aReverseLookupReadsTheRoutersDhcpName() {
        val query = LanIdentity.ptrQuery("192.168.1.57", 0x1234)!!
        assertEquals(43, query.size)
        assertArrayEquals(byteArrayOf(0x12, 0x34), query.copyOf(2))
        assertNull(LanIdentity.ptrQuery("not an ip", 1))

        val head = query.copyOf().also { it[2] = 0x81.toByte(); it[3] = 0x80.toByte(); it[7] = 1 }
        val target = byteArrayOf(14) + "Galaxy-Z-Fold4".encodeToByteArray() + byteArrayOf(3) + "lan".encodeToByteArray() + byteArrayOf(0)
        val reply = head + byteArrayOf(0xC0.toByte(), 0x0C, 0, 0x0C, 0, 1, 0, 0, 0x0E, 0x10, 0, target.size.toByte()) + target
        assertEquals("Galaxy-Z-Fold4.lan", LanIdentity.parsePtr(reply, 0x1234))
        assertNull(LanIdentity.parsePtr(reply, 0x9999))
        // Cut short, or no answer at all.
        for (size in 0 until reply.size) assertNull(LanIdentity.parsePtr(reply.copyOf(size)))
        assertNull(LanIdentity.parsePtr(query))
    }

    @Test
    fun guestsDoNotHoldEachOther() {
        val planner = TrapAlertPlanner()
        planner.note("g", TrapLevel.LOGIN, port = 22, now = now)
        assertEquals(now + 12_000, planner.note("h", TrapLevel.TOUCH, port = 22, now = now + 10_000).due)
    }

    // ntfy

    private val ntfyState = "2E 05 04 AD01 3D000000 03 08 687474703A2F2F61 02 7431"

    @Test
    fun theStateOfNtfyIsRead() {
        val whole = data(ntfyState)
        assertEquals(
            TrapNtfy(
                isOn = true, hasToken = true, result = TrapNtfy.Result.REFUSED, http = 429, lastSent = now - 61_000, waiting = 3,
                server = "http://a", topic = "t1",
            ),
            TrapNtfy.decode(whole, now),
        )
        for (length in whole.indices) assertNull(TrapNtfy.decode(whole.copyOf(length)))
        assertEquals(TrapNtfy(), TrapNtfy.decode(data("2E 00 00 0000 FFFFFFFF 00 00 00"), now))
    }

    @Test
    fun theSettingsOfNtfyAreWritten() {
        val setup = TrapNtfy(isOn = true, isAlways = true, hasToken = true, server = "http://a", topic = "t1").setup()
        // The sensor keeps its token.
        assertArrayEquals(data("19 07 08 687474703A2F2F61 02 7431 00"), setup.command)
        val changed = setup.copy(token = "tk")
        assertArrayEquals(data("19 03 08 687474703A2F2F61 02 7431 02 746B"), changed.command)
        assertFalse("tk" in changed.toString())
        assertNull(setup.copy(token = "a".repeat(65)).command)
        val fresh = TrapNtfy().setup()
        assertEquals("https://ntfy.sh", fresh.server)
        assertTrue(Regex("spectra-[a-z0-9]{24}").matches(fresh.topic))
        assertFalse(fresh.topic == TrapNtfy().setup().topic)
    }

    @Test
    fun anAddressOfAServerIsTidied() {
        assertEquals("https://ntfy.example.com", TrapNtfy.server(" ntfy.example.com/ "))
        assertEquals("http://192.168.1.5:8080", TrapNtfy.server("http://192.168.1.5:8080"))
        for (wrong in listOf("", "https://", "ftp://a", "https://a?b", "https://u:p@a", "https://a b", "https://" + "a".repeat(60))) {
            assertNull(wrong, TrapNtfy.server(wrong))
        }
        assertEquals("ntfy://ntfy.sh/t1", TrapNtfy(server = "https://ntfy.sh", topic = "t1").appLink)
        assertEquals("ntfy://192.168.1.5:8080/t1?secure=false", TrapNtfy(server = "http://192.168.1.5:8080", topic = "t1").appLink)
    }

    @Test
    fun wordsAndQuietDevicesAreWritten() {
        assertArrayEquals(data("1A 01 61 02 D18F"), TrapNtfy.words(listOf("a", "я")))
        assertEquals(82, TrapNtfy.words(listOf("я".repeat(60))).size)
        assertArrayEquals(data("1B 02 00 0A000009 0000 01 3C22FB112233"), TrapNtfy.quiet(setOf("3C:22:FB:11:22:33", "10.0.0.9", "?")))
        assertEquals(2 + 32 * 7, TrapNtfy.quiet((0 until 40).map { "10.0.0.$it" }.toSet()).size)
        assertEquals(6, TrapTexts.ntfyWords().size)
        // In Russian too they fit: the sensor takes 80 bytes of each.
        val english = listOf("Knocked at a port", "Talked to a service", "Scans the ports", "Tries to sign in", "Test: notices get here", "This was a while ago")
        val russian = File("src/main/resources/spectra/strings-ru.tsv").readLines().associate { it.substringBefore('\t') to it.substringAfter('\t') }
        (english + english.map(russian::getValue)).forEach { assertTrue(it, it.encodeToByteArray().size <= 80) }
    }

    @Test
    fun namesTriedAreSplit() {
        assertEquals(setOf("admin", "root", "pi"), TrapTexts.names("admin, root,,  pi"))
        assertTrue(TrapTexts.names("").isEmpty())
    }
}
