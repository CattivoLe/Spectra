package cattivole.spectra

import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupMark
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.StayBlock
import cattivole.spectra.core.StayCodec
import cattivole.spectra.core.StayFacts
import cattivole.spectra.core.StayFinding
import cattivole.spectra.core.StayHost
import cattivole.spectra.core.StayNetwork
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayRecord
import cattivole.spectra.core.StayRoom
import cattivole.spectra.core.StayRules
import cattivole.spectra.core.StayStore
import cattivole.spectra.core.StayVerdict
import cattivole.spectra.core.TextStore
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

/** The file of the hotel checks. Mirrors the iOS `StayStoreTests`; the sample is the one of the specification. */
class StayStoreTest {
    private fun record(id: String, done: Boolean = true, findings: List<StayFinding> = emptyList()) = StayRecord(
        id, 1, 2, 1, StayNetwork("Guest Example", "192.0.2.0/24"),
        StayBlock.entries.associate { it.code to if (done) CheckupBlockState.done else StayReason.STOPPED.missed }, 254, 254, 3, findings,
    )

    private val camera = StayFinding("1", listOf("rtsp"), "look", ip = "192.0.2.20", kind = "camera")

    private fun plain(json: Any): Any = when (json) {
        is JSONObject -> json.keys().asSequence().associateWith { plain(json.get(it)) }
        is JSONArray -> (0 until json.length()).map { plain(json.get(it)) }
        else -> json.toString()
    }

    /** Files with everything a real folder can do, and the names of those that were touched. */
    private class Files(vararg start: Pair<String, String>) : TextStore {
        val all = linkedMapOf(*start)
        val written = mutableSetOf<String>()
        var locked = false
        override fun read(key: String): String? = if (locked) throw IOException("locked") else all[key]
        override fun write(key: String, value: String) {
            if (locked) throw IOException("locked")
            written += key
            all[key] = value
        }
        fun erase(start: String, end: String) {
            all.keys.removeAll { it.startsWith(start) && it.endsWith(end) }
        }
        fun has(start: String, end: String) = all.keys.any { it.startsWith(start) && it.endsWith(end) }
    }

    private fun store(files: Files) = StayStore(files, clock = { 5 }, eraseCopies = files::erase, findCopies = files::has)

    @Test
    fun theSampleOfTheSpecification() {
        val record = StayCodec.decode(SAMPLE)!!.stays.single()
        assertEquals(StayVerdict.LOOK, StayRules.verdict(record))
        assertEquals(StayNetwork("Guest Example", "192.0.2.0/24"), record.network)
        assertEquals(StayReason.BLUETOOTH_OFF, record.reason(StayBlock.TRACKERS))
        assertEquals(listOf(StayBlock.AIR, StayBlock.TRACKERS), record.missed)
        assertEquals(CheckupMark("ok", 1798380050000), record.room[StayRoom.LENS.code])
        assertEquals("IPCAM Example", record.findings.single().name)
        assertFalse(record.findings.single().explained)
        assertEquals(plain(JSONObject(SAMPLE)), plain(JSONObject(StayCodec.encode(StayCodec.decode(SAMPLE)!!))))
    }

    @Test
    fun everyFieldSurvives() {
        val full = record("1").copy(
            findings = listOf(
                StayFinding("1", listOf("stream"), "note", maker = "Ring", rssi = -60, rate = 5_000_000_000, explained = true),
                StayFinding("2", listOf("trackerLost"), "check", rssi = -50, kind = "tag", value = "tile", count = 2),
            ),
            room = mapOf("room.facing" to CheckupMark("odd", 7)),
        )
        val document = StayCodec.decode(StayCodec.encode(cattivole.spectra.core.StayDocument(listOf(full))))!!
        assertEquals(full, document.stays.single())
    }

    /** What this version does not know is kept and not shown. */
    @Test
    fun unknownCodesAreKept() {
        val text = SAMPLE.replace("bluetoothOff", "solarStorm").replace("\"cameraName\"", "\"smell\"").replace("\"look\"", "\"panic\"")
        val record = StayCodec.decode(text)!!.stays.single()
        assertNull(record.reason(StayBlock.TRACKERS))
        assertEquals(StayVerdict.PARTIAL, StayRules.verdict(record))
        assertEquals(plain(JSONObject(text)), plain(JSONObject(StayCodec.encode(StayCodec.decode(text)!!))))
    }

    /** AC-15. */
    @Test
    fun survivesARestart() {
        val files = Files()
        store(files).apply {
            begin(newPlace = true)
            add(record("1", findings = listOf(camera)))
            explain("1", true)
            mark(StayRoom.LENS, StayRoom.OK)
        }
        val again = store(files).latest!!
        assertTrue(again.findings.single().explained)
        assertEquals(StayVerdict.QUIET, StayRules.verdict(again))
        assertEquals(CheckupMark("ok", 5), again.room["room.lens"])
    }

    /** AC-15. */
    @Test
    fun aBrokenOrNewerFileIsSetAside() {
        val without = listOf("id", "startedAt", "finishedAt", "rules", "blocks", "findings", "room").map { field ->
            JSONObject(SAMPLE).also { it.getJSONArray("stays").getJSONObject(0).remove(field) }.toString()
        }
        val noSigns = JSONObject(SAMPLE).also { it.getJSONArray("stays").getJSONObject(0).getJSONArray("findings").getJSONObject(0).remove("signs") }.toString()
        val noStays = JSONObject(SAMPLE).also { it.remove("stays") }.toString()
        for (text in listOf(SAMPLE.replace("\"version\":1", "\"version\":2"), "not json", "{}", noSigns, noStays) + without) {
            val files = Files(StayStore.FILE to text)
            val store = store(files)
            assertNull(store.latest)
            assertEquals(text, files.all["spectra-stays.5.bak"])
            assertTrue(store.hasSomethingToDelete)
            store.add(record("1"))
            assertEquals(1, StayCodec.decode(files.all[StayStore.FILE]!!)!!.stays.size)
            store.deleteAll()
            assertFalse(store.hasSomethingToDelete)
            assertEquals(setOf(StayStore.FILE), files.all.keys)
        }
    }

    /** Before the phone is unlocked for the first time the file is there but cannot be read. */
    @Test
    fun aFileThatCannotBeReadIsNotOverwritten() {
        val files = Files(StayStore.FILE to SAMPLE).apply { locked = true }
        val store = store(files)
        assertNull(store.latest)
        files.locked = false
        store.begin(newPlace = true)
        assertEquals(SAMPLE, files.all[StayStore.FILE])
        store.readAgain()
        assertEquals("IPCAM Example", store.latest!!.findings.single().name)
    }

    @Test
    fun onlyTheLastOneIsKept() {
        val store = store(Files())
        store.add(record("1"))
        store.add(record("2"))
        assertEquals(listOf("2"), store.document.stays.map { it.id })
    }

    @Test
    fun aCheckThatCameToNothingIsShownButNotSaved() {
        val files = Files()
        val store = store(files)
        store.add(record("1"))
        store.begin(newPlace = false)
        store.add(record("2", done = false))
        assertEquals("2", store.latest!!.id)
        assertEquals("1", store(files).latest!!.id)
        // It is not in the file, so its deletion is not offered.
        assertEquals(listOf(false, true), listOf(store, store(files)).map { it.isLatestSaved })
        // With a finding it is worth keeping, however little was checked.
        store.add(record("3", done = false, findings = listOf(camera)))
        assertEquals("3", store(files).latest!!.id)
        assertTrue(store.isLatestSaved)
        store.delete()
        assertFalse(store.isLatestSaved)
    }

    @Test
    fun marksOfTheRoom() {
        val store = store(Files())
        store.begin(newPlace = true)
        store.mark(StayRoom.LENS, StayRoom.OK)
        store.add(record("1"))
        assertEquals(setOf("room.lens"), store.latest!!.room.keys)
        // "Check again" keeps them, "New place" does not.
        store.begin(newPlace = false)
        store.mark(StayRoom.SOCKETS, StayRoom.ODD)
        store.add(record("2"))
        assertEquals(setOf("room.lens", "room.sockets"), store.latest!!.room.keys)
        store.mark(StayRoom.LENS, null)
        assertEquals(setOf("room.sockets"), store.latest!!.room.keys)
        store.begin(newPlace = true)
        assertTrue(store.room.isEmpty())
        store.add(record("3"))
        assertTrue(store.latest!!.room.isEmpty())
    }

    /** Without hardware addresses it cannot be told that the device is the same one. */
    @Test
    fun whatIsSortedOutIsNotCarriedOver() {
        val store = store(Files())
        store.add(record("1", findings = listOf(camera)))
        store.explain("1", true)
        store.begin(newPlace = false)
        store.add(record("2", findings = listOf(camera)))
        assertFalse(store.latest!!.findings.single().explained)
    }

    /** AC-15. */
    @Test
    fun deletion() {
        val files = Files(StayStore.FILE to SAMPLE)
        val store = store(files)
        store.delete()
        assertNull(store.latest)
        assertFalse(store.hasSomethingToDelete)
        assertNull(store(files).latest)
        assertFalse("IPCAM" in files.all.values.joinToString())
    }

    @Test
    fun deletionOfAFileThatCannotBeRead() {
        val files = Files(StayStore.FILE to SAMPLE).apply { locked = true }
        val store = store(files)
        assertTrue(store.hasSomethingToDelete)
        files.locked = false
        store.deleteAll()
        assertNull(store(files).latest)
    }

    /** AC-7: the checkups, from which the reminder counts, are another file and stay as they are. */
    @Test
    fun theCheckupsStayAsTheyAre() {
        val files = Files(CheckupStore.FILE to "{\"format\":\"spectra-checkups\",\"version\":1}")
        val before = files.all[CheckupStore.FILE]
        val checkups = CheckupStore(files)
        val store = store(files)
        files.written.clear()
        store.begin(newPlace = true)
        store.mark(StayRoom.LENS, StayRoom.OK)
        store.add(record("1", findings = listOf(camera)))
        store.explain("1", true)
        store.delete()
        store.deleteAll()
        assertEquals(setOf(StayStore.FILE), files.written)
        assertEquals(before, files.all[CheckupStore.FILE])
        assertNull(checkups.latest)
    }

    /** AC-7, AC-15: no hardware address, and nobody that nothing speaks against. */
    @Test
    fun noHardwareAddressIsKept() {
        val names = listOf("IPCAM-AABBCC000001", "Camera AA:BB:CC:00:00:01", "aa-bb-cc-00-00-01 camera", "AABBCC000001", "CamAABBCC000001", "CameraAABBCC000001")
        val hosts = names.mapIndexed { index, name -> StayHost("192.0.2.${index + 20}", name = name, words = listOf("camera")) } +
            StayHost("192.0.2.9", name = "Quiet Neighbour")
        val files = Files()
        store(files).add(record("1", findings = StayRules.findings(StayFacts(hosts))))
        val text = files.all[StayStore.FILE]!!
        assertFalse(Regex("(?i)([0-9a-f]{2}[:-]?){5}[0-9a-f]{2}").containsMatchIn(text.replace(Regex("\"(startedAt|finishedAt|at)\":\\d+"), "")))
        assertFalse("Quiet" in text || "192.0.2.9\"" in text)
        assertEquals(listOf("camera", "Camera", "IPCAM", "Cam", "Camer", null).map { it }.toSet(), StayCodec.decode(text)!!.stays[0].findings.map { it.name }.toSet())
    }

    @Test
    fun memoryAloneIsEnough() {
        val store = StayStore(MemoryTextStore())
        assertTrue(store.loaded)
        assertNull(store.latest)
    }

    private companion object {
        val SAMPLE = """
            {"format":"spectra-stays","version":1,"stays":[{
             "id":"00000000-0000-4000-8000-000000000001","startedAt":1798380000000,"finishedAt":1798380062000,"rules":1,
             "network":{"ssid":"Guest Example","subnet":"192.0.2.0/24"},
             "blocks":{"network":{"state":"done"},"trackers":{"state":"unchecked","reason":"bluetoothOff"}},
             "swept":254,"total":254,"seen":3,
             "findings":[{"id":"1","signs":["rtsp","cameraName"],"weight":"look","name":"IPCAM Example","ip":"192.0.2.20","kind":"camera"}],
             "room":{"room.lens":{"state":"ok","at":1798380050000}}}]}
        """.trimIndent()
    }
}
