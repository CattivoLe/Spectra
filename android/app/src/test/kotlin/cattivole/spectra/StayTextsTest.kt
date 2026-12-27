package cattivole.spectra

import cattivole.spectra.core.CheckupReason
import cattivole.spectra.core.StayAdvice
import cattivole.spectra.core.StayBlock
import cattivole.spectra.core.StayFinding
import cattivole.spectra.core.StayReason
import cattivole.spectra.core.StayRoom
import cattivole.spectra.core.StaySign
import cattivole.spectra.core.StayVerdict
import cattivole.spectra.core.StayWeight
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.code
import cattivole.spectra.platform.StayStep
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The words of a hotel check, in both languages. Mirrors the iOS `StayTextsTests`. */
class StayTextsTest {
    private val russian: Map<String, String> by lazy {
        javaClass.classLoader!!.getResourceAsStream("spectra/strings-ru.tsv")!!.bufferedReader().readLines()
            .filter { '\t' in it && !it.startsWith("#") }.associate { it.substringBefore('\t') to it.substringAfter('\t') }
    }

    private fun finding(sign: StaySign, kind: String? = null, rssi: Int? = null) =
        StayFinding("1", listOf(sign.code), "check", kind = kind, rssi = rssi, value = TrackerAssessment.Kind.FIND_MY.code)

    private val kinds = listOf("tv", "box", "console", "phone", "tablet", "laptop", "desktop", "storage", "router")

    private fun lines() = StaySign.entries.flatMap { StayAdvice.about(finding(it)) } + kinds.flatMap { StayAdvice.about(finding(StaySign.RTSP, it)) } +
        listOf(-72, -73).flatMap { StayAdvice.about(finding(StaySign.STREAM, rssi = it)) }

    /** Everything the screens of the mode say of their own. */
    private fun everything(): Set<String> = buildSet {
        StayAdvice.run {
            addAll(
                listOf(
                    TITLE, ROW, INTRO, AGREE, AGREE_WHY, ONLY, ONLY_SENSOR, SENSOR, JOIN, VERDICT_REST, SEEN, PART, MANY, EXPLAINED, DO, ROOM,
                    LOOKED, ODD, LIMITS, AGAIN, NEW_PLACE, CHECKUP, DELETE,
                ),
            )
        }
        addAll(StayBlock.entries.map { it.text } + StayReason.entries.map { it.text } + StayVerdict.entries.map { it.text })
        addAll(StayWeight.entries.map { it.text } + StayRoom.entries.map { it.text } + StayStep.entries.map { it.text })
        addAll(StayAdvice.limits(hearsOnly24 = true, hidesGoogleTags = true) + lines().map { it.text })
        addAll(StaySign.entries.flatMap { StayAdvice.steps(finding(it)) } + StayRoom.entries.flatMap(StayAdvice::steps))
        addAll(listOf("A device keeps sending data", "Delete this check?", "The result and the marks of the room are erased."))
        add("The check of a hotel or a rental is erased too.")
        add(CheckupReason.FOREIGN_NETWORK.text)
    }

    /** AC-17. The names of the makers of tags are the same in both. */
    @Test
    fun everythingIsTranslated() {
        val labels = lines().mapNotNull { it.label } + TrackerAssessment.Kind.entries.map { it.label }
        val brands = setOf("Tile", "Samsung SmartTag", "Chipolo", "Pebblebee")
        assertEquals(emptyList<String>(), (everything() + labels - brands).filter { it !in russian })
    }

    /** AC-12. */
    @Test
    fun noPromises() {
        val english = Regex("""\b(no cameras|all clear|clean|safe|safely|secure|detector|guarantee\w*)\b""", RegexOption.IGNORE_CASE)
        val inRussian = Regex("камер нет|нет камер|чисто|безопасн|детектор|гарантир", RegexOption.IGNORE_CASE)
        assertEquals(emptyList<String>(), everything().filter { english.containsMatchIn(it) })
        assertEquals(emptyList<String>(), everything().mapNotNull { russian[it] }.filter { inRussian.containsMatchIn(it) })
    }

    /** AC-12. */
    @Test
    fun whatCannotBeFoundIsAlwaysSaid() {
        assertEquals(3, StayAdvice.limits(hearsOnly24 = false, hidesGoogleTags = false).size)
        assertEquals(4, StayAdvice.limits(hearsOnly24 = true, hidesGoogleTags = false).size)
        assertEquals(5, StayAdvice.limits(hearsOnly24 = true, hidesGoogleTags = true).size)
    }

    /** Android 12 to 14. */
    @Test
    fun googleTagsMayBeHidden() {
        assertEquals((31..34).toList(), (26..36).filter(StayAdvice::hidesGoogleTags))
        val line = StayAdvice.limits(hearsOnly24 = false, hidesGoogleTags = true).last()
        assertEquals("Google tags: this version of Android may hide them from apps", line)
        assertEquals("Метки Google: эта версия Android может скрывать их от приложений", russian[line])
    }

    @Test
    fun placeholdersMatch() {
        val holder = Regex("%[sd]")
        for (key in everything()) {
            assertEquals(key, holder.findAll(key).map { it.value }.toList(), holder.findAll(russian[key].orEmpty()).map { it.value }.toList())
        }
    }

    @Test
    fun aFindingSaysWhatElseItMayBe() {
        val television = StayAdvice.about(finding(StaySign.RTSP, "tv"))
        assertEquals(listOf(null, "TV"), television.map { it.label })
        assertEquals(1, StayAdvice.about(finding(StaySign.RTSP, "camera")).size)
        // A name alone calls nothing into question.
        assertEquals(1, StayAdvice.about(finding(StaySign.CAMERA_NAME, "tv")).size)
        assertTrue(StayAdvice.about(finding(StaySign.STREAM, rssi = -72)).last().text.startsWith("Probably not far"))
        assertTrue(StayAdvice.about(finding(StaySign.STREAM, rssi = -73)).last().text.startsWith("Probably not in this room"))
    }

    @Test
    fun aTagHasStepsOfItsOwn() {
        val aboutThing = StayAdvice.steps(finding(StaySign.RTSP))
        assertEquals(4, aboutThing.size)
        val aboutTag = StayAdvice.steps(finding(StaySign.TRACKER_LOST))
        assertTrue(aboutTag.isNotEmpty())
        assertFalse(aboutTag.any { it in aboutThing })
        assertEquals(aboutTag, StayAdvice.steps(StayRoom.BELONGINGS))
        assertEquals(aboutThing, StayAdvice.steps(StayRoom.LENS))
    }

    /** AC-18: the usual checkup speaks for itself alone. */
    @Test
    fun theCheckupPointsToThisMode() {
        assertTrue("usual checkup" in CheckupReason.FOREIGN_NETWORK.text)
        assertFalse("Other people's networks are not scanned" in russian)
    }

    @Test
    fun codesAreThoseOfTheFile() {
        assertEquals(listOf("network", "air", "trackers"), StayBlock.entries.map { it.code })
        assertEquals(listOf("rtsp", "upnpCamera", "cameraName", "cameraMaker", "stream", "trackerLost", "trackerNearby"), StaySign.entries.map { it.code })
        assertEquals(listOf("look", "check", "partial", "quiet"), StayVerdict.entries.map { it.code })
        assertEquals(listOf("room.listing", "room.facing", "room.sockets", "room.lens", "room.belongings"), StayRoom.entries.map { it.code })
        assertEquals(
            listOf("notAgreed", "noNeighbours", "answersForAll", "noSensor", "sensorOld"),
            StayReason.entries.map { it.code }.filter { code -> CheckupReason.entries.none { it.code == code } },
        )
    }
}
