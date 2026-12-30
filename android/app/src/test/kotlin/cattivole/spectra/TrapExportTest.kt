package cattivole.spectra

import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.TrapBait
import cattivole.spectra.core.TrapExport
import cattivole.spectra.core.TrapGuest
import cattivole.spectra.core.TrapJournal
import cattivole.spectra.core.TrapLevel
import cattivole.spectra.core.TrapMask
import cattivole.spectra.core.TrapRequest
import cattivole.spectra.core.TrapSecrets
import cattivole.spectra.core.TrapStatus
import cattivole.spectra.core.TrapTry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

/** Mirrors TrapExportTests.swift: the same guests, the same text. Plexis Graph keeps that text as its `trap.json`. */
class TrapExportTest {
    private val sensor = "MARK-SENSOR-1"
    private val now = 1_767_000_000_000L
    private val secrets = TrapSecrets(
        baits = listOf(TrapBait("MARK-BAIT-ID", "MARK-PLACE-1", "admin", "MARK-BAIT-1", 0)),
        networks = listOf("MARK-SSID-1" to "MARK-NETWORK-1"),
    )

    /** A message of the sensor. [at], [first] and [last] are seconds after 1 766 990 000. */
    private fun TrapJournal.receive(
        seq: Long, ip: Int, mac: String? = null, port: Int, service: Int, level: TrapLevel, at: Long, first: Long?, last: Long? = first,
        knocks: Int = 1, logins: Int = 0, users: String = "", request: String = "", client: String = "", tries: List<TrapTry> = emptyList(), isOwn: Boolean = false,
    ) {
        val guest = TrapGuest(
            seq, 1, first?.let { at - it }, last?.let { at - it }, "192.0.2.$ip", mac?.let { "02:00:00:00:00:$it" }, port, service, level,
            logins > 0, knocks, logins, users, request, client, tries,
        )
        receive(guest, sensor, isOwn, 1_766_990_000_000L + at * 1000)
    }

    private fun status(ip: String?) = TrapStatus(
        isTrap = true, mask = TrapMask.CAMERA, state = if (ip == null) TrapStatus.State.JOINING else TrapStatus.State.ON_GUARD, ip = ip,
        ports = listOf(23, 80, 554, 8080), dropped = 0, name = "IPCamera-02", ssid = "HomeNet",
    )

    private fun TrapJournal.own() =
        receive(60, ip = 60, port = 80, service = 3, level = TrapLevel.TALK, at = 9000, first = 9000, request = "GET /spectra-check-0a1b2c3d", client = "Spectra", isOwn = true)

    private fun TrapJournal.guests() {
        // Goes through the ports, then signs in with the bait among others.
        receive(
            1, ip = 21, mac = "21", port = 80, service = 3, level = TrapLevel.TALK, at = 75, first = 0,
            request = "GET /nice%20ports%2C/Tri%6Eity.txt%2ebak", client = "Mozilla/5.0 (compatible; Nmap Scripting Engine;",
        )
        receive(2, ip = 21, mac = "21", port = 554, service = 6, level = TrapLevel.TOUCH, at = 75, first = 2)
        receive(3, ip = 21, mac = "21", port = 8080, service = 3, level = TrapLevel.TOUCH, at = 75, first = 4)
        receive(
            4, ip = 21, mac = "21", port = 23, service = 1, level = TrapLevel.LOGIN, at = 75, first = 10, last = 70, knocks = 2, logins = 3,
            users = "admin, root", tries = listOf(TrapTry("admin", "MARK-GUEST-1"), TrapTry("root", "MARK-BAIT-1"), TrapTry("admin", "12345")),
        )
        // No address of the board, no time, a service of later firmware.
        receive(5, ip = 22, port = 8080, service = 42, level = TrapLevel.TOUCH, at = 2000, first = null)
        // One device under two addresses.
        receive(6, ip = 23, mac = "23", port = 554, service = 6, level = TrapLevel.TOUCH, at = 3000, first = 3000)
        receive(7, ip = 33, mac = "23", port = 80, service = 3, level = TrapLevel.TALK, at = 4000, first = 4000, request = "GET /")
        receive(
            8, ip = 25, port = 554, service = 6, level = TrapLevel.LOGIN, at = 5000, first = 5000, logins = 1, users = "guest",
            request = "DESCRIBE rtsp://guest:MARK-GUEST-2@192.0.2.50/live", client = "player MARK-GUEST-2", tries = listOf(TrapTry("guest", "MARK-GUEST-2")),
        )
        // One name had no room in the line, another is a password typed into the wrong field.
        receive(
            9, ip = 24, port = 8080, service = 3, level = TrapLevel.LOGIN, at = 6040, first = 6000, last = 6040, logins = 3, users = "guest, admin, MARK-NETWORK-1",
            request = "GET /user=admin&password=MARK-GUEST-3", client = "curl/8.7.1",
            tries = listOf(TrapTry("a-login-the-line-had-no-room-for", "MARK-GUEST-3"), TrapTry("guest", "MARK-NETWORK-1"), TrapTry("MARK-NETWORK-1", "MARK-GUEST-4")),
        )
    }

    private fun file(journal: TrapJournal, id: String? = null): TrapExport.File? {
        val trap = journal.exported(sensor)
        val guests = journal.visitors(sensor).map { TrapExport.Guest(it, if (it.mac == "02:00:00:00:00:21") "test-laptop" else null) }
        return TrapExport.file(if (id == null) trap else trap.copy(id = id), guests, secrets, "Test Phone", "Test source", now)
    }

    /** Maps and lists, which compare by value. */
    private fun plain(value: Any): Any = when (value) {
        is JSONObject -> value.keys().asSequence().associateWith { plain(value.get(it)) }
        is JSONArray -> List(value.length()) { plain(value.get(it)) }
        is Number -> value.toLong()
        else -> value
    }

    @Test
    fun theFileIsTheSameOnBothPhones() {
        val journal = TrapJournal()
        journal.setStatus(sensor, status("192.0.2.50"))
        journal.guests()
        journal.own()
        // The sensor joins its network anew: the address is remembered.
        journal.setStatus(sensor, status(null))
        val file = file(journal, "5e0f7a52-3c1b-4d8e-9a60-0c2d4e6f8a10")!!
        assertEquals(plain(JSONObject(EXPECTED)), plain(JSONObject(file.text)))
        assertTrue(file.name, Regex("spectra-trap-\\d{8}-\\d{4}\\.json").matches(file.name))
    }

    @Test
    fun noPasswordBaitOrSensorIsInTheFile() {
        val store = MemoryTextStore()
        val journal = TrapJournal(store)
        journal.guests()
        journal.own()
        // They are in what the export is made of.
        val kept = store.read(TrapJournal.FILE)!!
        listOf("MARK-GUEST-1", "MARK-GUEST-2", "MARK-GUEST-3", "MARK-GUEST-4", "MARK-BAIT-1", "MARK-NETWORK-1", "MARK-SENSOR-1").forEach { assertTrue(it, it in kept) }
        val text = file(journal)!!.text
        assertFalse("MARK-" in text)
        assertFalse("12345\"" in text)
        // Nor is this phone.
        assertFalse("192.0.2.60" in text || "spectra-check" in text)
    }

    @Test
    fun thisPhoneAloneIsNotExported() {
        val journal = TrapJournal()
        assertNull(file(journal))
        journal.own()
        assertNull(file(journal))
    }

    @Test
    fun theTrapKeepsItsIdAndAddress() {
        val store = MemoryTextStore()
        val journal = TrapJournal(store)
        journal.setStatus(sensor, status("192.0.2.50"))
        journal.setStatus(sensor, status(null))
        journal.guests()
        val first = journal.exported(sensor)
        assertEquals(first.id, UUID.fromString(first.id).toString())
        assertEquals("192.0.2.50", first.ip)
        assertNotEquals(first.id, journal.exported("another").id)
        journal.clear(sensor)
        assertEquals(first.id, journal.exported(sensor).id)
        val again = TrapJournal(store)
        assertEquals(journal.document, again.document)
        assertEquals(first.id, again.exported(sensor).id)
        assertEquals("192.0.2.50", again.exported(sensor).ip)
        again.remove(sensor)
        assertNull(again.document.exports[sensor])
        assertNotEquals(first.id, again.exported(sensor).id)
    }

    /** Written by 2.4.0, with the address only in the status. */
    @Test
    fun aJournalWithoutExportsIsRead() {
        val store = MemoryTextStore()
        TrapJournal(store).setStatus(sensor, status("192.0.2.50"))
        store.write(TrapJournal.FILE, JSONObject(store.read(TrapJournal.FILE)!!).apply { remove("exports") }.toString())
        val journal = TrapJournal(store)
        assertEquals(status("192.0.2.50"), journal.status(sensor))
        assertTrue(journal.document.exports.isEmpty())
        journal.setStatus(sensor, status(null))
        assertEquals("192.0.2.50", journal.exported(sensor).ip)
    }

    @Test
    fun aSignInIsCutOutOfAnAddress() {
        listOf(
            "GET /" to "GET /",
            "DESCRIBE rtsp://192.0.2.50:554/live" to "DESCRIBE rtsp://192.0.2.50:554/live",
            "DESCRIBE rtsp://192.0.2.50/live@2x" to "DESCRIBE rtsp://192.0.2.50/live@2x",
            "OPTIONS rtsp://guest@192.0.2.50:554/live" to "OPTIONS rtsp://192.0.2.50:554/live",
            "DESCRIBE rtsp://guest:Attic-2019@192.0.2.50/live" to "DESCRIBE rtsp://192.0.2.50/live",
            "OPTIONS rtsp://guest:a@b/c:d@192.0.2.50/" to "OPTIONS rtsp://192.0.2.50/",
            "OPTIONS rtsp://guest:Attic" to "OPTIONS rtsp://",
            "DESCRIBE /user=admin&password=Attic&channel=1" to "DESCRIBE /user=admin&password=•••&channel=1",
        ).forEach { (request, left) -> assertEquals(left, TrapRequest.withoutSignIn(TrapRequest.hidingPassword(request))) }
    }

    private companion object {
        val EXPECTED = """
            {
              "from": "Test Phone",
              "entries": [{
                "id": "5e0f7a52-3c1b-4d8e-9a60-0c2d4e6f8a10",
                "kind": "trap",
                "savedAt": 1767000000000,
                "source": "Test source",
                "placeKey": "lan:ssid:HomeNet",
                "trap": {
                  "version": 1,
                  "mask": "camera",
                  "name": "IPCamera-02",
                  "ip": "192.0.2.50",
                  "guests": [
                    {
                      "ip": "192.0.2.24",
                      "matches": ["network"],
                      "visits": [
                        {"ip": "192.0.2.24", "port": 8080, "service": "http", "level": "login",
                         "firstSeen": 1766996000000, "lastSeen": 1766996040000, "heardAt": 1766996040000,
                         "knocks": 1, "logins": 3, "users": ["a-login-the-line-had-no-room-for", "guest", "admin"], "sentPassword": true,
                         "request": "GET /user=admin&password=•••", "client": "curl/8.7.1"}
                      ]
                    },
                    {
                      "ip": "192.0.2.25",
                      "visits": [
                        {"ip": "192.0.2.25", "port": 554, "service": "rtsp", "level": "login",
                         "firstSeen": 1766995000000, "lastSeen": 1766995000000, "heardAt": 1766995000000,
                         "knocks": 1, "logins": 1, "users": ["guest"], "sentPassword": true,
                         "request": "DESCRIBE rtsp://192.0.2.50/live", "client": "player •••"}
                      ]
                    },
                    {
                      "ip": "192.0.2.33",
                      "mac": "02:00:00:00:00:23",
                      "visits": [
                        {"ip": "192.0.2.33", "port": 80, "service": "http", "level": "talk",
                         "firstSeen": 1766994000000, "lastSeen": 1766994000000, "heardAt": 1766994000000,
                         "knocks": 1, "logins": 0, "sentPassword": false, "request": "GET /"},
                        {"ip": "192.0.2.23", "port": 554, "service": "rtsp", "level": "touch",
                         "firstSeen": 1766993000000, "lastSeen": 1766993000000, "heardAt": 1766993000000,
                         "knocks": 1, "logins": 0, "sentPassword": false}
                      ]
                    },
                    {
                      "ip": "192.0.2.22",
                      "visits": [
                        {"ip": "192.0.2.22", "port": 8080, "level": "touch", "heardAt": 1766992000000,
                         "knocks": 1, "logins": 0, "sentPassword": false}
                      ]
                    },
                    {
                      "ip": "192.0.2.21",
                      "mac": "02:00:00:00:00:21",
                      "name": "test-laptop",
                      "scan": {"tool": "Nmap"},
                      "matches": ["bait"],
                      "visits": [
                        {"ip": "192.0.2.21", "port": 23, "service": "telnet", "level": "login",
                         "firstSeen": 1766990010000, "lastSeen": 1766990070000, "heardAt": 1766990075000,
                         "knocks": 2, "logins": 3, "users": ["admin", "root"], "sentPassword": true},
                        {"ip": "192.0.2.21", "port": 8080, "service": "http", "level": "touch",
                         "firstSeen": 1766990004000, "lastSeen": 1766990004000, "heardAt": 1766990075000,
                         "knocks": 1, "logins": 0, "sentPassword": false},
                        {"ip": "192.0.2.21", "port": 554, "service": "rtsp", "level": "touch",
                         "firstSeen": 1766990002000, "lastSeen": 1766990002000, "heardAt": 1766990075000,
                         "knocks": 1, "logins": 0, "sentPassword": false},
                        {"ip": "192.0.2.21", "port": 80, "service": "http", "level": "talk",
                         "firstSeen": 1766990000000, "lastSeen": 1766990000000, "heardAt": 1766990075000,
                         "knocks": 1, "logins": 0, "sentPassword": false,
                         "request": "GET /nice%20ports%2C/Tri%6Eity.txt%2ebak", "client": "Mozilla/5.0 (compatible; Nmap Scripting Engine;"}
                      ]
                    }
                  ]
                }
              }]
            }
        """
    }
}
