package cattivole.spectra

import cattivole.spectra.core.MemoryTextStore
import cattivole.spectra.core.RememberedSensor
import cattivole.spectra.core.SensorInfo
import cattivole.spectra.core.SensorRoster
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors SensorRosterTests.swift. */
class SensorRosterTest {
    @Test
    fun aSensorIsListedOnceAndLearnsItsBoard() {
        val roster = SensorRoster()
        roster.add("a", "")
        roster.add("a", "ESP32-C5")
        roster.add("a", "")
        assertEquals(listOf(RememberedSensor("a", "ESP32-C5")), roster.sensors)
    }

    @Test
    fun boardsOfAKindAreTold() {
        val roster = SensorRoster()
        val ids = listOf("a", "b", "c")
        ids.forEach { roster.add(it, "ESP32-C5") }
        assertEquals(listOf("ESP32-C5", "ESP32-C5 (2)", "ESP32-C5 (3)"), ids.map(roster::name))
        roster.rename("b", "  Hallway ")
        assertEquals(listOf("ESP32-C5", "Hallway", "ESP32-C5 (2)"), ids.map(roster::name))
        // No name of its own again.
        roster.rename("b", " ")
        assertEquals("ESP32-C5 (2)", roster.name("b"))
    }

    @Test
    fun rolesSplitTheList() {
        val roster = SensorRoster()
        roster.add("a", "M5Cardputer")
        roster.add("b", "ESP32-S3")
        roster.setTrap("b", true)
        assertEquals(listOf("a"), roster.scanners.map { it.id })
        assertEquals(listOf("b"), roster.traps.map { it.id })
        roster.setTrap("b", false)
        assertTrue(roster.traps.isEmpty())
    }

    @Test
    fun theListIsKept() {
        val store = MemoryTextStore()
        val roster = SensorRoster(store)
        roster.add("a", "ESP32-S3")
        roster.add("b", "ESP32-C5")
        roster.rename("b", "Attic")
        roster.setTrap("b", true)
        roster.remove("a")
        assertEquals(listOf(RememberedSensor("b", "ESP32-C5", title = "Attic", isTrap = true)), SensorRoster(store).sensors)
    }

    @Test
    fun theOneSensorOfOlderVersionsIsTakenOver() {
        val roster = SensorRoster()
        roster.migrate(null, "")
        assertTrue(roster.sensors.isEmpty())
        roster.migrate("a", "ESP32-C5")
        assertEquals(listOf(RememberedSensor("a", "ESP32-C5")), roster.sensors)
        // The list is what counts from then on.
        roster.migrate("b", "ESP32-S3")
        assertEquals(listOf("a"), roster.sensors.map { it.id })
    }

    @Test
    fun infoSaysTheRole() {
        fun info(role: String) =
            SensorInfo.decode("""{"proto":13,"fw":"0.15.0","chip":"ESP32-C5","bands":["2.4","5"],"interval":30$role}""")!!
        assertTrue(info(""","role":1""").isTrap)
        assertFalse(info(""","role":0""").isTrap)
        // Firmware before the trap says nothing.
        assertFalse(info("").isTrap)
    }
}
