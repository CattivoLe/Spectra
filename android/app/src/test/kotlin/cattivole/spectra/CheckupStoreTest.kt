package cattivole.spectra

import cattivole.spectra.core.CheckupAction
import cattivole.spectra.core.CheckupBlock
import cattivole.spectra.core.CheckupBlockState
import cattivole.spectra.core.CheckupChecklist
import cattivole.spectra.core.CheckupCodec
import cattivole.spectra.core.CheckupDocument
import cattivole.spectra.core.CheckupHost
import cattivole.spectra.core.CheckupKnownDevice
import cattivole.spectra.core.CheckupMark
import cattivole.spectra.core.CheckupNetwork
import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.CheckupRecord
import cattivole.spectra.core.CheckupRule
import cattivole.spectra.core.CheckupRules
import cattivole.spectra.core.CheckupStore
import cattivole.spectra.core.CheckupSubject
import cattivole.spectra.core.CheckupVerdict
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.TextStore
import cattivole.spectra.platform.FileTextStore
import cattivole.spectra.ui.HideQuestion
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.Callable
import java.util.concurrent.Executors

/** The file of the checkups. Mirrors the iOS `CheckupStoreTests`; the sample is the same text on both platforms. */
class CheckupStoreTest {
    private val home = CheckupNetwork("Example Home", "AA:BB:CC:00:00:01", "192.0.2.0/24")

    private fun record(id: String, at: Long, network: CheckupNetwork? = home, blocks: Set<CheckupBlock> = CheckupBlock.entries.toSet()) =
        CheckupRecord(
            id, at, at + 10, 1, "own", network,
            CheckupBlock.entries.associate { it.code to if (it in blocks) CheckupBlockState.done else CheckupBlockState.missed(CheckupReason.STOPPED) },
        )

    /** For comparing two files: neither the order of keys nor spaces matter. */
    private fun plain(json: Any): Any = when (json) {
        is JSONObject -> json.keys().asSequence().associateWith { plain(json.get(it)) }
        is JSONArray -> (0 until json.length()).map { plain(json.get(it)) }
        else -> json.toString()
    }

    private fun storeWith(text: String): Pair<CheckupStore, MemoryTextStore> {
        val files = MemoryTextStore()
        files.write(CheckupStore.FILE, text)
        return CheckupStore(files, clock = { 5 }) to files
    }

    @Test
    fun sharedSampleReadsTheSame() {
        val document = CheckupCodec.decode(SAMPLE)!!
        val expected = listOf(
            Triple(CheckupVerdict.ACT, 6, 3), Triple(CheckupVerdict.ACT, 5, 2),
            Triple(CheckupVerdict.ACT, 7, 2), Triple(CheckupVerdict.INCOMPLETE, 2, 0),
        )
        assertEquals(
            expected,
            document.checkups.map { checkup ->
                Triple(CheckupRules.verdict(checkup), checkup.doneCount, CheckupRules.visible(checkup).count { it.weight != CheckupWeight.TIP.code })
            },
        )
        assertEquals(5, document.networks[0].devices.size)
        assertFalse(document.networks[1].own)
        assertNull(document.networks[1].baselineAt)
        assertNull(document.hidden[1].network)
        assertEquals(setOf("router.password", "ios.stolenDevice"), document.checklist.keys)
    }

    @Test
    fun sharedSampleComparesTheSame() {
        val (store, _) = storeWith(SAMPLE)
        val change = store.comparison(store.latest!!)!!
        assertEquals(listOf(CheckupRule.TELNET), change.fixed.map { it.rule })
        assertEquals(setOf(CheckupRule.INTERNET_DANGER, CheckupRule.NEW_DEVICE), change.new.map { it.rule }.toSet())
        assertTrue(change.gone.isEmpty())
        assertEquals(1795201580000, change.since)
    }

    @Test
    fun roundTripKeepsEverything() {
        val document = CheckupCodec.decode(SAMPLE)!!
        val written = CheckupCodec.encode(document)
        assertEquals(document, CheckupCodec.decode(written))
        // The fields too, not only what this version reads of them.
        assertEquals(plain(JSONObject(SAMPLE)), plain(JSONObject(written)))
    }

    @Test
    fun unknownCodesAreKeptAndNotShown() {
        val text = SAMPLE.replace("\"rule\": \"internetDanger\"", "\"rule\": \"fromTheFuture\"")
            .replace("\"reason\": \"bluetoothOff\"", "\"reason\": \"solarStorm\"")
        val document = CheckupCodec.decode(text)!!
        val latest = document.checkups[0]
        assertTrue(latest.actions.any { it.rule == "fromTheFuture" })
        assertEquals(CheckupVerdict.IMPROVE, CheckupRules.verdict(latest))
        assertNull(latest.reason(CheckupBlock.TRACKERS))
        assertEquals(plain(JSONObject(text)), plain(JSONObject(CheckupCodec.encode(document))))
    }

    @Test
    fun brokenEntryIsSkippedAlone() {
        val text = SAMPLE.replaceFirst("\"startedAt\": 1796410800000", "\"startedAt\": \"yesterday\"")
        val (store, files) = storeWith(text)
        assertEquals(3, store.document.checkups.size)
        assertEquals(2, store.document.networks.size)
        assertNull(files.read("spectra-checkups.5.bak"))
    }

    @Test
    fun newerVersionIsSetAside() {
        for (text in listOf(SAMPLE.replace("\"version\": 1", "\"version\": 2"), "not json", "{}")) {
            val (store, files) = storeWith(text)
            assertTrue(store.document.checkups.isEmpty())
            assertEquals(text, files.read("spectra-checkups.5.bak"))
            store.mark(CheckupChecklist.THEFT, CheckupMark.DONE)
            assertEquals(text, files.read("spectra-checkups.5.bak"))
            assertEquals(1, CheckupCodec.decode(files.read(CheckupStore.FILE)!!)!!.checklist.size)
        }
    }

    @Test
    fun fileThatCannotBeSetAsideIsNotOverwritten() {
        val newer = SAMPLE.replace("\"version\": 1", "\"version\": 2")
        var written = 0
        val files = object : TextStore {
            override fun read(key: String): String? = newer.takeIf { key == CheckupStore.FILE }
            override fun write(key: String, value: String) {
                if (key != CheckupStore.FILE) throw IOException("full")
                written += 1
            }
        }
        val store = CheckupStore(files)
        store.mark(CheckupChecklist.THEFT, CheckupMark.DONE)
        assertEquals(CheckupMark.DONE, store.document.checklist["android.theft"]?.state)
        assertEquals(0, written)
    }

    /** A disk that can refuse to read the file for a while. */
    private class Moody(text: String?) : TextStore {
        val kept = HashMap<String, String>().apply { text?.let { put(CheckupStore.FILE, it) } }
        var refuses = true
        override fun read(key: String): String? = if (refuses && key == CheckupStore.FILE) throw IOException("busy") else kept[key]
        override fun write(key: String, value: String) {
            kept[key] = value
        }
        val file get() = CheckupCodec.decode(kept[CheckupStore.FILE]!!)!!
    }

    @Test
    fun fileWithSomethingElseInPlaceOfAListIsBroken() {
        val head = """"format": "spectra-checkups", "version": 1"""
        for (bad in listOf(""""checkups": {}""", """"networks": "none"""", """"hidden": 5""", """"checklist": []""")) {
            val text = "{$head, $bad}"
            assertNull(bad, CheckupCodec.decode(text))
            val files = MemoryTextStore().apply { write(CheckupStore.FILE, text) }
            val store = CheckupStore(files, clock = { 7 })
            assertEquals(CheckupDocument(), store.document)
            assertEquals(text, files.read("spectra-checkups.7.bak"))
        }
        // What is absent is empty, and a broken entry is skipped alone.
        assertEquals(CheckupDocument(), CheckupCodec.decode("{$head}"))
        assertEquals(CheckupDocument(), CheckupCodec.decode("""{$head, "checkups": [5], "checklist": {"a": 1}}"""))
    }

    @Test
    fun failedTriesToSetTheFileAsideLeaveNoCopies() {
        val folder = Files.createTempDirectory("checkups").toFile()
        try {
            val files = FileTextStore(folder)
            files.write(CheckupStore.FILE, "not json")
            var full = true
            val disk = object : TextStore {
                override fun read(key: String) = files.read(key)
                override fun write(key: String, value: String) =
                    if (full && key == CheckupStore.FILE) throw IOException("full") else files.write(key, value)
            }
            var now = 0L
            val store = CheckupStore(disk, clock = { ++now }, eraseCopies = files::erase)
            repeat(3) { store.readAgain() }
            assertEquals(listOf(CheckupStore.FILE), folder.list()!!.toList())
            assertEquals("not json", files.read(CheckupStore.FILE))
            full = false
            store.readAgain()
            assertEquals(2, folder.list()!!.size)
            assertEquals("not json", folder.listFiles()!!.single { it.name.endsWith(".bak") }.readText())
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test
    fun failedWriteLeavesNothingBehind() {
        val folder = Files.createTempDirectory("checkups").toFile()
        try {
            // A folder of that name cannot be replaced by a file.
            java.io.File(folder, "a.json/inside").mkdirs()
            assertTrue(runCatching { FileTextStore(folder).write("a.json", "text") }.isFailure)
            assertEquals(listOf("a.json"), folder.list()!!.toList())
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test
    fun fileThatCouldNotBeReadIsReadAgain() {
        val files = Moody(SAMPLE)
        val saved = CheckupCodec.decode(SAMPLE)!!
        val store = CheckupStore(files, clock = { 5 })
        store.mark(CheckupChecklist.ROUTER_PASSWORD, CheckupMark.DONE)
        store.add(record("new", 9_000_000_000_000).copy(actions = listOf(CheckupAction("routerHttp", "tip"))), emptyList())
        store.hide(CheckupRule.ROUTER_HTTP)
        store.readAgain()
        // Nothing is written over what could not be read.
        assertEquals(SAMPLE, files.kept[CheckupStore.FILE])
        assertEquals("new", store.latest?.id)

        files.refuses = false
        store.readAgain()
        assertEquals(listOf("new") + saved.checkups.map { it.id }, store.document.checkups.map { it.id })
        assertTrue(store.latest!!.actions.single().hidden)
        assertEquals(saved.hidden.size + 1, store.document.hidden.size)
        assertEquals(saved.checklist + ("router.password" to CheckupMark("done", 5)), store.document.checklist)
        assertEquals(store.document, files.file)
        store.mark(CheckupChecklist.ROUTER_PASSWORD, null)
        assertEquals(store.document, files.file)
    }

    @Test
    fun deletingAllReachesAFileThatCouldNotBeRead() {
        val saved = CheckupCodec.decode(SAMPLE)!!
        // Readable again while the app is open, and only after a restart.
        for (restart in listOf(false, true)) {
            val files = Moody(SAMPLE)
            var store = CheckupStore(files)
            store.add(record("old", 100), emptyList())
            store.deleteAll()
            assertNull(store.latest)
            assertEquals(SAMPLE, files.kept[CheckupStore.FILE])
            if (!restart) store.add(record("new", 200), emptyList())
            files.refuses = false
            if (restart) store = CheckupStore(files) else store.readAgain()
            assertEquals(if (restart) emptyList<String>() else listOf("new"), store.document.checkups.map { it.id })
            assertEquals(saved.hidden, store.document.hidden)
            assertEquals(saved.checklist, store.document.checklist)
            assertEquals(store.document, files.file)
            // Done once: what comes later stays.
            store.add(record("later", 300), emptyList())
            assertEquals("later", CheckupStore(files).latest?.id)
        }
    }

    @Test
    fun deletingAllAtOnceWhenTheFileIsReadableAgain() {
        val files = Moody(SAMPLE)
        val store = CheckupStore(files)
        store.add(record("old", 100), emptyList())
        files.refuses = false
        store.deleteAll()
        assertTrue(store.document.checkups.isEmpty() && files.file.checkups.isEmpty() && files.file.networks.isEmpty())
        assertEquals(CheckupCodec.decode(SAMPLE)!!.checklist, files.file.checklist)
    }

    @Test
    fun deletingAllDuringTheReadingDoesNotEraseWhatComesLater() {
        val files = Moody(SAMPLE)
        val tasks = ArrayDeque<Runnable>()
        val answers = ArrayDeque<Runnable>()
        fun run(queue: ArrayDeque<Runnable>) {
            while (queue.isNotEmpty()) queue.removeFirst().run()
        }
        val store = CheckupStore(files, disk = { tasks.add(it) }, main = { answers.add(it) })
        run(tasks)
        run(answers)
        store.add(record("old", 100), emptyList())
        files.refuses = false
        store.readAgain()
        run(tasks)
        store.deleteAll()
        run(answers)
        run(tasks)
        assertTrue(store.document.checkups.isEmpty())
        store.add(record("later", 300), emptyList())
        run(tasks)
        assertEquals("later", CheckupStore(files).latest?.id)
        assertEquals(1, CheckupStore(files).document.checkups.size)
    }

    @Test
    fun aNewStoreReadsWhatTheOldOneWasWriting() {
        val folder = Files.createTempDirectory("checkups").toFile()
        val main = Executors.newSingleThreadExecutor()
        fun <T> onMain(work: () -> T): T = main.submit(Callable { work() }).get()
        fun settle() = repeat(2) {
            FileTextStore.disk.submit {}.get()
            onMain {}
        }
        try {
            repeat(30) { round ->
                val files = FileTextStore(folder)
                val old = onMain { CheckupStore(files, disk = FileTextStore.disk, main = main) }
                settle()
                val new = onMain {
                    old.add(record("$round", 100L + round), emptyList())
                    CheckupStore(FileTextStore(folder), disk = FileTextStore.disk, main = main)
                }
                settle()
                assertEquals("$round", onMain { new.latest?.id })
            }
            assertEquals(listOf(CheckupStore.FILE), folder.list()!!.toList())
        } finally {
            main.shutdown()
            folder.deleteRecursively()
        }
    }

    @Test
    fun limits() {
        val store = CheckupStore()
        repeat(CheckupStore.LIMIT + 5) { store.add(record("$it", it * 100L), emptyList()) }
        assertEquals(CheckupStore.LIMIT, store.document.checkups.size)
        assertEquals("104", store.document.checkups.first().id)

        val old = (0 until 400).map { CheckupKnownDevice(listOf("name:old-$it"), 1, 1) }
        val hosts = (0 until 200).map { CheckupHost("192.0.2.$it", prints = listOf("name:new-$it", "ip:192.0.2.$it")) }
        val kept = CheckupRules.devices(old, hosts, 9)
        assertEquals(CheckupRules.DEVICE_LIMIT, kept.size)
        assertEquals(200, kept.count { it.lastSeen == 9L })
    }

    @Test
    fun onlyThePhoneIsNotSaved() {
        val files = MemoryTextStore()
        val store = CheckupStore(files)
        store.add(record("1", 100, null, setOf(CheckupBlock.PHONE)), emptyList())
        assertEquals("1", store.latest?.id)
        assertTrue(store.document.checkups.isEmpty())
        assertNull(CheckupStore(files).latest)
    }

    @Test
    fun devicesOfANetworkAreRemembered() {
        val store = CheckupStore()
        store.answer(home, own = true)
        val nas = CheckupHost("192.0.2.30", prints = listOf("name:example-nas", "ip:192.0.2.30"))
        store.add(record("1", 100), listOf(nas))
        // The same device under another address and with a hardware address it did not have before.
        store.add(record("2", 200), listOf(nas.copy(ip = "192.0.2.31", prints = listOf("mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.31"))))
        val known = store.known(home)!!
        assertEquals(110L, known.baselineAt)
        assertEquals(
            listOf(CheckupKnownDevice(listOf("mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.31"), 110, 210)),
            known.devices,
        )
    }

    @Test
    fun aNetworkIsOwnOnlyAfterThePersonSaidSo() {
        val store = CheckupStore()
        assertFalse(store.isOwn("Example Home"))
        store.answer(CheckupNetwork("Example Home", "AA:BB:CC:00:00:01"), own = true)
        store.answer(CheckupNetwork("Example Cafe", "AA:BB:CC:00:00:02"), own = false)
        assertTrue(store.isOwn("Example Home"))
        assertFalse(store.isOwn("Example Cafe") || store.isOwn("Example") || store.isOwn(null))
    }

    @Test
    fun answerIsKeptOnlyForANetworkThatCanBeRecognised() {
        val store = CheckupStore()
        store.answer(CheckupNetwork(subnet = "192.0.2.0/24"), own = true)
        assertTrue(store.document.networks.isEmpty())
        store.answer(home, own = true)
        store.answer(CheckupNetwork(ssid = "Example Home"), own = false)
        assertEquals(listOf(home to false), store.document.networks.map { it.network to it.own })
    }

    @Test
    fun hidingIsWrittenAndTakenBack() {
        val files = MemoryTextStore()
        val store = CheckupStore(files, clock = { 7 })
        val action = CheckupAction(CheckupRule.ROUTER_HTTP.code, "tip")
        store.add(record("1", 100).copy(actions = listOf(action)), emptyList())
        store.hide(CheckupRule.ROUTER_HTTP)
        val again = CheckupStore(files)
        assertTrue(again.latest!!.actions.single().hidden)
        assertEquals(home, again.document.hidden.single().network)
        // A new checkup finds it hidden already.
        again.add(record("2", 200).copy(actions = listOf(action)), emptyList())
        assertTrue(again.latest!!.actions.single().hidden)
        again.restore(CheckupRule.ROUTER_HTTP)
        assertFalse(again.latest!!.actions.single().hidden)
        assertTrue(again.document.hidden.isEmpty())
        // The mark in the older one stays as it was.
        assertTrue(again.document.checkups[1].actions.single().hidden)
    }

    @Test
    fun hiddenOnDifferentDaysAddsUp() {
        val store = CheckupStore()
        fun action(weight: String, vararg last: Int) = CheckupAction(
            "ftp", weight, last.map { CheckupSubject(ip = "192.0.2.$it", prints = listOf("name:nas-$it", "ip:192.0.2.$it"), weight = weight) },
        )
        var at = 0L
        fun found(action: CheckupAction): Boolean {
            at += 100
            store.add(record("$at", at).copy(actions = listOf(action)), emptyList())
            return store.latest!!.actions.single().hidden
        }
        assertFalse(found(action("soon", 30)))
        store.hide(CheckupRule.FTP)
        assertFalse(found(action("soon", 31)))
        store.hide(CheckupRule.FTP)
        // Both are hidden now, together and apart.
        assertTrue(found(action("soon", 30, 31)))
        assertTrue(found(action("soon", 30)))
        assertEquals(2, store.document.hidden.size)
        assertFalse(found(action("soon", 30, 31, 32)))
        // What covers the older ones whole takes their place.
        store.hide(CheckupRule.FTP)
        assertEquals(1, store.document.hidden.size)
        // Hidden as a tip, it does not undo what was hidden while more urgent.
        store.restore(CheckupRule.FTP)
        assertTrue(store.document.hidden.isEmpty())
        assertFalse(found(action("soon", 30)))
        store.hide(CheckupRule.FTP)
        assertFalse(found(action("tip", 30, 31)))
        store.hide(CheckupRule.FTP)
        assertTrue(found(action("soon", 30)))
        assertFalse(found(action("soon", 31)))
    }

    @Test
    fun hidingIsOfTheCheckupThatWasAskedAbout() {
        val store = CheckupStore()
        store.add(record("1", 100).copy(actions = listOf(http)), emptyList())
        val question = HideQuestion("1", CheckupRule.ROUTER_HTTP.code)
        assertEquals(CheckupRule.ROUTER_HTTP, question.rule(store))
        // Another one ends while the question is open: it closes, and a late "Hide" does not reach the new one.
        store.add(record("2", 200).copy(actions = listOf(http)), emptyList())
        val before = store.document
        assertNull(question.rule(store))
        store.hide(CheckupRule.ROUTER_HTTP, question.id)
        assertEquals(before, store.document)
        assertFalse(store.latest!!.actions.single().hidden)
    }

    @Test
    fun theAnswerIsOfTheNetworkThatWasAskedAbout() {
        val office = CheckupNetwork("Example Office", "AA:BB:CC:00:00:09", "198.51.100.0/24")
        val store = CheckupStore()
        store.add(record("1", 100), emptyList())
        val asked = store.latest!!.network!!
        // The next one ends in another network while the question is open.
        store.add(record("2", 200, office), emptyList())
        store.answer(asked, own = false)
        assertFalse(store.known(home)!!.own)
        assertTrue(store.known(office)!!.own)
    }

    @Test
    fun theQuestionsAreSavedWithTheScreen() {
        for (question in listOf(HideQuestion("1", "telnet"), home, CheckupNetwork())) {
            val bytes = java.io.ByteArrayOutputStream().also { java.io.ObjectOutputStream(it).writeObject(question) }.toByteArray()
            assertEquals(question, java.io.ObjectInputStream(bytes.inputStream()).readObject())
        }
    }

    @Test
    fun hidingInAnUnrecognisableNetworkLastsOneCheckup() {
        val store = CheckupStore()
        store.add(record("1", 100, CheckupNetwork(subnet = "192.0.2.0/24")).copy(actions = listOf(CheckupAction("routerHttp", "tip"))), emptyList())
        store.hide(CheckupRule.ROUTER_HTTP)
        assertTrue(store.latest!!.actions.single().hidden)
        assertTrue(store.document.hidden.isEmpty())
    }

    @Test
    fun deletingAllKeepsTheChecklistAndWhatIsHidden() {
        val (store, files) = storeWith(SAMPLE)
        store.deleteAll()
        val kept = CheckupCodec.decode(files.read(CheckupStore.FILE)!!)!!
        assertTrue(kept.checkups.isEmpty() && kept.networks.isEmpty())
        assertEquals(2, kept.hidden.size)
        assertEquals(2, kept.checklist.size)
        assertNull(store.latest)
    }

    @Test
    fun deletingAllErasesTheCopiesSetAside() {
        val directory = Files.createTempDirectory("checkups").toFile()
        try {
            val files = FileTextStore(directory)
            files.write(CheckupStore.FILE, "not json")
            files.write("spectra-history.json", "other")
            val store = CheckupStore(files, clock = { 5 }, eraseCopies = files::erase)
            assertEquals("not json", files.read("spectra-checkups.5.bak"))
            store.add(record("1", 100), emptyList())
            store.deleteAll()
            assertEquals(setOf(CheckupStore.FILE, "spectra-history.json"), directory.list()!!.toSet())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun aCopySetAsideCanBeDeleted() {
        val directory = Files.createTempDirectory("checkups").toFile()
        try {
            val files = FileTextStore(directory)
            fun open() = CheckupStore(files, clock = { 5 }, eraseCopies = files::erase, findCopies = files::has)
            assertFalse(open().hasSomethingToDelete)
            files.write(CheckupStore.FILE, "not json")
            assertTrue(open().hasSomethingToDelete)
            // Only the copy is left, also after a restart.
            val store = open()
            assertNull(store.latest)
            assertTrue(store.document.networks.isEmpty())
            assertTrue(store.hasSomethingToDelete)
            var told = 0
            store.observe { told += 1 }
            store.deleteAll()
            assertFalse(store.hasSomethingToDelete)
            assertTrue(told > 0)
            assertEquals(listOf(CheckupStore.FILE), directory.list()!!.toList())
            assertFalse(open().hasSomethingToDelete)
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun aFileThatCannotBeReadCanBeDeleted() {
        val files = Moody(SAMPLE)
        val store = CheckupStore(files)
        assertNull(store.latest)
        assertTrue(store.hasSomethingToDelete)
        store.deleteAll()
        files.refuses = false
        store.readAgain()
        assertNull(store.latest)
        assertFalse(store.hasSomethingToDelete)
        assertTrue(files.file.checkups.isEmpty() && files.file.networks.isEmpty())
    }

    // Past checkups

    private val http = CheckupAction(CheckupRule.ROUTER_HTTP.code, "soon")
    private val upnp = CheckupAction(CheckupRule.ROUTER_UPNP.code, "soon")

    @Test
    fun olderCheckupKeepsItsVerdictWhenAnActionIsHiddenLater() {
        val files = MemoryTextStore()
        val store = CheckupStore(files, clock = { 7 })
        store.add(record("1", 100).copy(actions = listOf(http)), emptyList())
        store.add(record("2", 200).copy(actions = listOf(http)), emptyList())
        val old = store.find("1")!!
        store.hide(CheckupRule.ROUTER_HTTP)
        assertEquals(CheckupVerdict.CLEAR, CheckupRules.verdict(store.find("2")!!))
        assertEquals(old, store.find("1"))
        assertEquals(CheckupVerdict.IMPROVE, CheckupRules.verdict(CheckupStore(files).find("1")!!))
        // The older one is only for reading, whatever is asked of it.
        store.hide(CheckupRule.ROUTER_HTTP, "1")
        assertEquals(old, store.find("1"))
        store.add(record("3", 300), emptyList())
        store.restore(CheckupRule.ROUTER_HTTP, "2")
        assertTrue(store.find("2")!!.actions.single().hidden)
        assertEquals(CheckupVerdict.CLEAR, CheckupRules.verdict(store.find("2")!!))
    }

    @Test
    fun deletingOneErasesOnlyItsRecord() {
        val (store, files) = storeWith(SAMPLE)
        val before = store.document
        val ids = before.checkups.map { it.id }
        // One from the middle: the last stays the last.
        store.delete(ids[1])
        assertEquals(ids[0], store.latest?.id)
        assertEquals(before.copy(checkups = before.checkups.filter { it.id != ids[1] }), CheckupStore(files).document)
    }

    @Test
    fun deletingTheNewestShowsTheNextOne() {
        val (store, files) = storeWith(SAMPLE)
        val before = store.document
        val ids = before.checkups.map { it.id }
        store.delete(ids[0])
        store.delete(ids[1])
        val again = CheckupStore(files)
        assertEquals(ids[2], again.latest?.id)
        assertEquals(ids.drop(2), again.document.checkups.map { it.id })
        assertEquals(before.networks, again.document.networks)
        assertEquals(before.hidden, again.document.hidden)
        assertEquals(before.checklist, again.document.checklist)
        ids.drop(2).forEach(again::delete)
        assertNull(again.latest)
        // The devices and the answers are left, and can still be erased.
        assertTrue(again.hasSomethingToDelete)
        assertNull(CheckupStore(files).latest)
        assertEquals(before.networks, CheckupStore(files).document.networks)
        // The format is the one of the first stage.
        assertEquals(1, JSONObject(files.read(CheckupStore.FILE)!!).getInt("version"))
        again.deleteAll()
        assertFalse(again.hasSomethingToDelete)
        assertFalse(CheckupStore(files).hasSomethingToDelete)
    }

    @Test
    fun comparisonAfterDeletingUsesWhatIsLeft() {
        val store = CheckupStore()
        store.add(record("1", 100).copy(actions = listOf(http)), emptyList())
        store.add(record("2", 200).copy(actions = listOf(http, upnp)), emptyList())
        store.add(record("3", 300).copy(actions = listOf(upnp)), emptyList())
        fun changes(id: String) = store.comparison(store.find(id)!!)!!.let { change ->
            Triple(change.since, change.fixed.map { it.rule }, change.new.map { it.rule })
        }
        assertEquals(Triple(210L, listOf(CheckupRule.ROUTER_HTTP), emptyList<CheckupRule>()), changes("3"))
        // An old one is compared with the one before it, not with what came later.
        assertEquals(Triple(110L, emptyList<CheckupRule>(), listOf(CheckupRule.ROUTER_UPNP)), changes("2"))
        assertEquals(Triple(null, emptyList<CheckupRule>(), emptyList<CheckupRule>()), changes("1"))
        store.delete("2")
        assertEquals(Triple(110L, listOf(CheckupRule.ROUTER_HTTP), listOf(CheckupRule.ROUTER_UPNP)), changes("3"))
        store.delete("1")
        assertEquals(Triple(null, emptyList<CheckupRule>(), emptyList<CheckupRule>()), changes("3"))
    }

    private val nas = CheckupHost("192.0.2.30", prints = listOf("mac:AA:BB:CC:00:00:03", "ip:192.0.2.30"))
    private val camera = CheckupHost("192.0.2.20", prints = listOf("mac:AA:BB:CC:00:00:02", "ip:192.0.2.20"))

    private fun ftp(vararg hosts: CheckupHost) =
        CheckupAction(CheckupRule.FTP.code, "soon", hosts.map { CheckupSubject(ip = it.ip, prints = it.prints, weight = "soon") })

    /** The devices that are fixed and those that are gone. */
    private fun CheckupStore.leftBehind(id: String) =
        comparison(find(id)!!)!!.let { change -> change.fixed.map { it.subject?.ip } to change.gone.map { it.subject?.ip } }

    @Test
    fun aDeviceThatCameBackDoesNotTurnGoneIntoFixed() {
        val files = MemoryTextStore()
        val store = CheckupStore(files)
        store.add(record("1", 100).copy(actions = listOf(ftp(nas, camera))), listOf(nas, camera))
        store.add(record("2", 200), listOf(camera))
        val then = listOf("192.0.2.20") to listOf("192.0.2.30")
        assertEquals(then, store.leftBehind("2"))
        store.add(record("3", 300), listOf(nas, camera))
        assertEquals(then, store.leftBehind("2"))
        assertEquals(then, CheckupStore(files).leftBehind("2"))
        assertEquals(listOf(emptyList(), listOf(nas.prints), emptyList()), store.document.checkups.map { it.unseen })
    }

    @Test
    fun aDeviceThatCameBackStaysGoneAfterTheCheckupBetweenIsDeleted() {
        val store = CheckupStore()
        store.add(record("1", 100).copy(actions = listOf(ftp(nas))), listOf(nas))
        store.add(record("2", 200), listOf(nas))
        store.add(record("3", 300), listOf(camera))
        store.add(record("4", 400), listOf(nas))
        assertEquals(emptyList<String>() to emptyList<String>(), store.leftBehind("3"))
        // Now it is compared with the first one, where the device had its problem.
        store.delete("2")
        assertEquals(emptyList<String>() to listOf("192.0.2.30"), store.leftBehind("3"))
    }

    @Test
    fun aRecordWithoutUnseenIsComparedByLastSeen() {
        val files = MemoryTextStore()
        CheckupStore(files).apply {
            add(record("1", 100).copy(actions = listOf(ftp(nas))), listOf(nas))
            add(record("2", 200), listOf(camera))
        }
        val file = JSONObject(files.read(CheckupStore.FILE)!!)
        for (at in 0..1) file.getJSONArray("checkups").getJSONObject(at).remove("unseen")
        val (store, kept) = storeWith(file.toString())
        assertNull(store.find("2")!!.unseen)
        assertEquals(emptyList<String>() to listOf("192.0.2.30"), store.leftBehind("2"))
        store.add(record("3", 300), listOf(nas))
        assertEquals(listOf("192.0.2.30") to emptyList<String>(), store.leftBehind("2"))
        // It stays without: what was not kept then is not made up now.
        assertFalse(JSONObject(kept.read(CheckupStore.FILE)!!).getJSONArray("checkups").getJSONObject(1).has("unseen"))
    }

    @Test
    fun anEmptyUnseenIsWrittenAndRead() {
        val files = MemoryTextStore()
        val store = CheckupStore(files)
        store.add(record("1", 100), listOf(nas))
        store.add(record("2", 200, CheckupNetwork(subnet = "192.0.2.0/24")), emptyList())
        val written = JSONObject(files.read(CheckupStore.FILE)!!).getJSONArray("checkups")
        assertEquals(0, written.getJSONObject(1).getJSONArray("unseen").length())
        // The network cannot be recognised: nothing to say.
        assertFalse(written.getJSONObject(0).has("unseen"))
        assertEquals(listOf(null, emptyList<List<String>>()), CheckupStore(files).document.checkups.map { it.unseen })
    }

    @Test
    fun unseenIsOfAllTheCheckupsOfThisNetworkAndOfNoTags() {
        val store = CheckupStore()
        val tag = CheckupAction(CheckupRule.TRACKER_NEARBY.code, "tip", listOf(CheckupSubject("Tile", kind = "tag", prints = listOf("kind:tile"), weight = "tip")))
        val other = CheckupHost("192.0.2.50", prints = listOf("ip:192.0.2.50"))
        store.add(record("1", 100).copy(actions = listOf(ftp(nas), tag)), listOf(nas))
        store.add(record("2", 200, CheckupNetwork(ssid = "Example Office")).copy(actions = listOf(ftp(other))), listOf(other))
        store.add(record("3", 300).copy(actions = listOf(ftp(nas, camera))), listOf(nas, camera))
        store.add(record("4", 400), emptyList())
        assertEquals(listOf(camera.prints, nas.prints), store.find("4")!!.unseen!!.sortedBy { it.first() })
        // A tag is told by its print, also under a rule that is not known here.
        val later = CheckupStore()
        later.add(record("1", 100).copy(actions = listOf(tag.copy(rule = "fromTheFuture"), ftp(nas).copy(rule = "fromTheFuture"))), emptyList())
        later.add(record("2", 200), emptyList())
        assertEquals(listOf(nas.prints), later.find("2")!!.unseen)
    }

    @Test
    fun anAddressTakenByAnotherDeviceCountsAsSeen() {
        val address = "192.0.2.31"
        val store = CheckupStore()
        val tv = CheckupHost(address, prints = listOf("name:example tv", "ip:$address"))
        // Found by its address alone in the action, by its name on the network.
        store.add(record("1", 100).copy(actions = listOf(ftp(CheckupHost(address)))), listOf(tv))
        store.add(record("2", 200), listOf(CheckupHost(address, prints = listOf("name:example lamp", "ip:$address"))))
        val now = store.find("2")!!
        assertEquals(emptyList<List<String>>(), now.unseen)
        assertEquals(listOf(address) to emptyList<String>(), store.leftBehind("2"))
        // The same for a record that does not keep who was away.
        assertEquals(listOf(CheckupRule.FTP), store.comparison(now.copy(unseen = null))!!.fixed.map { it.rule })
    }

    @Test
    fun whoWasNotLookedForIsNotFixed() {
        val store = CheckupStore()
        val open = ftp(nas).copy(rule = CheckupRule.INTERNET_DANGER.code, weight = "now")
        store.add(record("1", 100).copy(actions = listOf(open)), listOf(nas))
        store.add(record("2", 200, blocks = CheckupBlock.entries.toSet() - CheckupBlock.DEVICES), emptyList())
        assertEquals(listOf(nas.prints), store.find("2")!!.unseen)
        val before = store.comparison(store.find("2")!!)!!
        assertEquals(listOf(CheckupRule.INTERNET_DANGER), before.gone.map { it.rule })
        assertTrue(before.fixed.isEmpty())
        store.add(record("3", 300), listOf(nas))
        assertEquals(before, store.comparison(store.find("2")!!))
    }

    @Test
    fun aClockSetBackKeepsTheLastCheckupCurrent() {
        val files = MemoryTextStore()
        CheckupStore(files).apply {
            add(record("1", 9_000), emptyList())
            add(record("2", 100), emptyList())
        }
        val store = CheckupStore(files)
        assertEquals(listOf("2", "1"), store.document.checkups.map { it.id })
        assertEquals("2", store.latest?.id)
        assertTrue(store.isCurrent("2"))
        assertFalse(store.isCurrent("1"))
    }

    @Test
    fun unseenIsCountedAgainOnTopOfAFileThatWasRead() {
        val saved = MemoryTextStore()
        CheckupStore(saved).add(record("1", 100).copy(actions = listOf(ftp(nas))), listOf(nas))
        val files = Moody(saved.read(CheckupStore.FILE)!!)
        val store = CheckupStore(files)
        store.add(record("2", 200), listOf(camera))
        assertEquals(emptyList<List<String>>(), store.find("2")!!.unseen)
        files.refuses = false
        store.readAgain()
        assertEquals(listOf(nas.prints), store.find("2")!!.unseen)
        assertEquals(store.document, files.file)
    }

    @Test
    fun aNetworkThatCannotBeRecognisedIsNotCompared() {
        val store = CheckupStore()
        store.add(record("1", 100, null).copy(actions = listOf(http)), emptyList())
        store.add(record("2", 200, null), emptyList())
        store.add(record("3", 300, CheckupNetwork(subnet = "192.0.2.0/24")), emptyList())
        assertNull(store.comparison(store.find("2")!!))
        assertNull(store.comparison(store.find("3")!!))
    }

    @Test
    fun deletingOneReachesTheSealedFile() {
        val files = Moody(SAMPLE)
        val store = CheckupStore(files)
        store.add(record("1", 1_900_000_000_000), emptyList())
        store.add(record("2", 1_900_000_100_000), emptyList())
        store.delete("2")
        assertEquals(listOf("1"), store.document.checkups.map { it.id })
        assertEquals(SAMPLE, files.kept[CheckupStore.FILE])
        files.refuses = false
        store.readAgain()
        assertEquals(listOf("1") + CheckupCodec.decode(SAMPLE)!!.checkups.map { it.id }, store.document.checkups.map { it.id })
        assertEquals(store.document, files.file)
    }

    @Test
    fun deletingDuringACheckupDoesNotTouchIt() {
        val store = CheckupStore()
        store.add(record("1", 100), emptyList())
        store.delete("1")
        store.add(record("2", 200), emptyList())
        assertEquals(listOf("2"), store.document.checkups.map { it.id })
        store.deleteAll()
        store.add(record("3", 300), emptyList())
        assertEquals("3", store.latest?.id)
    }

    @Test
    fun theNewestSavedOneIsCurrentBesideOneThatWasNotSaved() {
        val store = CheckupStore(clock = { 7 })
        store.add(record("1", 100).copy(actions = listOf(http)), emptyList())
        store.add(record("2", 200).copy(actions = listOf(http)), emptyList())
        store.add(record("3", 300, null, setOf(CheckupBlock.PHONE)), emptyList())
        assertEquals("3", store.latest?.id)
        assertEquals(listOf("2", "1"), store.document.checkups.map { it.id })
        assertEquals(listOf(false, true, true), listOf("1", "2", "3").map(store::isCurrent))
        assertEquals(listOf(true, true, false), listOf("1", "2", "3").map(store::isSaved))
        // What is hidden on the screen of the saved one is hidden there.
        store.hide(CheckupRule.ROUTER_HTTP, "2")
        assertTrue(store.find("2")!!.actions.single().hidden)
        assertFalse(store.find("1")!!.actions.single().hidden)
        assertEquals(1, store.document.hidden.size)
        store.restore(CheckupRule.ROUTER_HTTP, "2")
        assertFalse(store.find("2")!!.actions.single().hidden)
        // Deleted, it leaves the one on the card alone.
        store.delete("2")
        assertEquals("3", store.latest?.id)
        assertTrue(store.isCurrent("1"))
    }

    @Test
    fun marksSurviveARestart() {
        val files = MemoryTextStore()
        CheckupStore(files, clock = { 7 }).mark(CheckupChecklist.ROUTER_PASSWORD, CheckupMark.SKIP)
        val store = CheckupStore(files)
        assertEquals(CheckupMark("skip", 7), store.document.checklist["router.password"])
        store.mark(CheckupChecklist.ROUTER_PASSWORD, null)
        assertTrue(CheckupStore(files).document.checklist.isEmpty())
    }

    @Test
    fun whatIsAskedBeforeTheFileIsReadWaits() {
        val files = MemoryTextStore().also { it.write(CheckupStore.FILE, SAMPLE) }
        val waiting = mutableListOf<Runnable>()
        val store = CheckupStore(files, disk = { waiting.add(it) })
        store.mark(CheckupChecklist.THEFT, CheckupMark.DONE)
        assertFalse(store.loaded)
        while (waiting.isNotEmpty()) waiting.removeAt(0).run()
        assertEquals(4, store.document.checkups.size)
        assertEquals(3, CheckupStore(files).document.checklist.size)
    }

    @Test
    fun fileIsReplacedWhole() {
        val folder = Files.createTempDirectory("checkups").toFile()
        try {
            val files = FileTextStore(folder)
            assertNull(files.read("a.json"))
            files.write("a.json", "first")
            files.write("a.json", "Камера")
            assertEquals("Камера", files.read("a.json"))
            assertEquals(listOf("a.json"), folder.list()!!.toList())
        } finally {
            folder.deleteRecursively()
        }
    }

    internal companion object {
        val SAMPLE = """
{
  "format": "spectra-checkups",
  "version": 1,
  "checkups": [
    {
      "id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
      "startedAt": 1797793500000,
      "finishedAt": 1797793572000,
      "rules": 1,
      "place": "own",
      "network": {
        "ssid": "Example Home",
        "gateway": "AA:BB:CC:00:00:01",
        "subnet": "192.0.2.0/24"
      },
      "blocks": {
        "wifi": { "state": "done" },
        "devices": { "state": "done" },
        "forwarding": { "state": "done" },
        "connection": { "state": "done" },
        "dns": { "state": "done" },
        "trackers": { "state": "unchecked", "reason": "bluetoothOff" },
        "phone": { "state": "done" }
      },
      "unseen": [],
      "actions": [
        {
          "rule": "internetDanger",
          "weight": "now",
          "subjects": [
            {
              "name": "Камера у двери",
              "ip": "192.0.2.20",
              "kind": "camera",
              "prints": ["mac:AA:BB:CC:00:00:02", "name:камера у двери", "ip:192.0.2.20"],
              "weight": "now"
            }
          ]
        },
        {
          "rule": "newDevice",
          "weight": "soon",
          "subjects": [
            {
              "name": "Example Console",
              "ip": "192.0.2.40",
              "kind": "console",
              "prints": ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
              "weight": "soon"
            }
          ]
        },
        {
          "rule": "internetOpen",
          "weight": "soon",
          "subjects": [
            {
              "name": "Example Console",
              "ip": "192.0.2.40",
              "kind": "console",
              "prints": ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
              "weight": "soon"
            }
          ],
          "hidden": true
        },
        {
          "rule": "dataServices",
          "weight": "soon",
          "subjects": [
            {
              "name": "Example NAS",
              "ip": "192.0.2.30",
              "kind": "storage",
              "ports": [445],
              "prints": ["mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.30"],
              "weight": "soon"
            },
            {
              "ip": "192.0.2.31",
              "ports": [1883],
              "prints": ["ip:192.0.2.31"],
              "weight": "tip"
            }
          ]
        }
      ]
    },
    {
      "id": "3F2504E0-4F89-41D3-9A0C-0305E82C3302",
      "startedAt": 1796410800000,
      "finishedAt": 1796410835000,
      "rules": 1,
      "place": "foreign",
      "network": {
        "ssid": "Example Cafe"
      },
      "blocks": {
        "wifi": { "state": "done" },
        "devices": { "state": "unchecked", "reason": "foreignNetwork" },
        "forwarding": { "state": "unchecked", "reason": "foreignNetwork" },
        "connection": { "state": "done" },
        "dns": { "state": "done" },
        "trackers": { "state": "done" },
        "phone": { "state": "done" }
      },
      "actions": [
        {
          "rule": "trackerFollows",
          "weight": "now",
          "subjects": [
            {
              "name": "Tile",
              "kind": "tag",
              "prints": ["kind:tile"],
              "weight": "now"
            }
          ],
          "value": "14"
        },
        {
          "rule": "wifiOpenForeign",
          "weight": "soon",
          "subjects": []
        }
      ]
    },
    {
      "id": "3F2504E0-4F89-41D3-9A0C-0305E82C3303",
      "startedAt": 1795201500000,
      "finishedAt": 1795201580000,
      "rules": 1,
      "place": "own",
      "network": {
        "ssid": "Example Home",
        "gateway": "AA:BB:CC:00:00:01",
        "subnet": "192.0.2.0/24"
      },
      "blocks": {
        "wifi": { "state": "done" },
        "devices": { "state": "done" },
        "forwarding": { "state": "done" },
        "connection": { "state": "done" },
        "dns": { "state": "done" },
        "trackers": { "state": "done" },
        "phone": { "state": "done" }
      },
      "unseen": [
        ["mac:AA:BB:CC:00:00:05", "name:example printer", "ip:192.0.2.50"]
      ],
      "actions": [
        {
          "rule": "telnet",
          "weight": "now",
          "subjects": [
            {
              "name": "Камера у двери",
              "ip": "192.0.2.20",
              "kind": "camera",
              "prints": ["mac:AA:BB:CC:00:00:02", "name:камера у двери", "ip:192.0.2.20"],
              "weight": "now"
            }
          ]
        },
        {
          "rule": "dataServices",
          "weight": "soon",
          "subjects": [
            {
              "name": "Example NAS",
              "ip": "192.0.2.30",
              "kind": "storage",
              "ports": [445],
              "prints": ["mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.30"],
              "weight": "soon"
            },
            {
              "ip": "192.0.2.31",
              "ports": [1883],
              "prints": ["ip:192.0.2.31"],
              "weight": "tip"
            }
          ]
        },
        {
          "rule": "trackerNearby",
          "weight": "tip",
          "subjects": [
            {
              "name": "Tile",
              "kind": "tag",
              "prints": ["kind:tile"],
              "weight": "tip"
            }
          ],
          "hidden": true,
          "value": "tile"
        },
        {
          "rule": "reviewDevices",
          "weight": "tip",
          "subjects": []
        }
      ]
    },
    {
      "id": "3F2504E0-4F89-41D3-9A0C-0305E82C3304",
      "startedAt": 1795115100000,
      "finishedAt": 1795115131000,
      "rules": 1,
      "place": "none",
      "blocks": {
        "wifi": { "state": "unchecked", "reason": "noWifi" },
        "devices": { "state": "unchecked", "reason": "noWifi" },
        "forwarding": { "state": "unchecked", "reason": "noWifi" },
        "connection": { "state": "unchecked", "reason": "noWifi" },
        "dns": { "state": "unchecked", "reason": "noWifi" },
        "trackers": { "state": "done" },
        "phone": { "state": "done" }
      },
      "actions": []
    }
  ],
  "networks": [
    {
      "ssid": "Example Home",
      "gateway": "AA:BB:CC:00:00:01",
      "subnet": "192.0.2.0/24",
      "own": true,
      "baselineAt": 1795201580000,
      "devices": [
        {
          "prints": ["mac:AA:BB:CC:00:00:01", "name:example-router", "ip:192.0.2.1"],
          "firstSeen": 1795201580000,
          "lastSeen": 1797793572000
        },
        {
          "prints": ["mac:AA:BB:CC:00:00:02", "name:камера у двери", "ip:192.0.2.20"],
          "firstSeen": 1795201580000,
          "lastSeen": 1797793572000
        },
        {
          "prints": ["mac:AA:BB:CC:00:00:03", "name:example-nas", "ip:192.0.2.30"],
          "firstSeen": 1795201580000,
          "lastSeen": 1797793572000
        },
        {
          "prints": ["ip:192.0.2.31"],
          "firstSeen": 1795201580000,
          "lastSeen": 1797793572000
        },
        {
          "prints": ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
          "firstSeen": 1797793572000,
          "lastSeen": 1797793572000
        }
      ]
    },
    {
      "ssid": "Example Cafe",
      "own": false,
      "devices": []
    }
  ],
  "hidden": [
    {
      "rule": "internetOpen",
      "weight": "soon",
      "network": {
        "ssid": "Example Home",
        "gateway": "AA:BB:CC:00:00:01",
        "subnet": "192.0.2.0/24"
      },
      "prints": ["mac:AA:BB:CC:00:00:04", "name:example console", "ip:192.0.2.40"],
      "at": 1797793800000
    },
    {
      "rule": "trackerNearby",
      "weight": "tip",
      "prints": ["kind:tile"],
      "at": 1795201700000
    }
  ],
  "checklist": {
    "router.password": { "state": "done", "at": 1795202000000 },
    "ios.stolenDevice": { "state": "skip", "at": 1795202060000 }
  }
}
""".trimIndent()
    }
}
