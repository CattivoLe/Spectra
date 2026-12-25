package cattivole.spectra

import cattivole.spectra.core.BleDevice
import cattivole.spectra.core.BleKind
import cattivole.spectra.core.BleSceneLayout
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.STAGE_TILT
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.art
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.hypot

class BleSceneTest {
    private fun address(number: Int) = "AA:BB:CC:00:00:%02X".format(number)

    private fun device(number: Int, art: DeviceArt, rssi: Int, hasName: Boolean = false, tracker: TrackerAssessment.Level? = null) =
        BleSceneLayout.Device(address(number), art, rssi, hasName, tracker)

    private fun distance(place: BleSceneLayout.Place) =
        hypot(place.x - BleSceneLayout.CENTER_X, (place.y - BleSceneLayout.CENTER_Y) / STAGE_TILT)

    @Test fun aLouderDeviceStandsNearer() {
        val layout = BleSceneLayout(listOf(device(1, DeviceArt.WATCH, -90), device(2, DeviceArt.PHONE, -45), device(3, DeviceArt.TV, -70)))
        assertEquals(listOf(address(2), address(3), address(1)), layout.places.sortedBy(::distance).map { it.device.address })
        assertTrue(layout.dots.isEmpty())
    }

    @Test fun aDeviceNothingIsKnownAboutIsADot() {
        val layout = BleSceneLayout(listOf(device(1, DeviceArt.UNKNOWN, -50), device(2, DeviceArt.UNKNOWN, -50, hasName = true)))
        assertEquals(listOf(address(2)), layout.places.map { it.device.address })
        assertEquals(1, layout.dots.size)
    }

    @Test fun aTagThatFollowsIsShownEvenInACrowd() {
        val crowd = (1..30).map { device(it, DeviceArt.PHONE, -50, hasName = true) }
        val layout = BleSceneLayout(crowd + device(99, DeviceArt.TAG, -50, tracker = TrackerAssessment.Level.ALERT))
        assertTrue(layout.places.any { it.device.address == address(99) })
        // No two on one spot, and nobody is lost without a trace.
        assertEquals(layout.places.size, layout.places.map { it.x to it.y }.toSet().size)
        assertEquals(31, layout.places.size + layout.dots.size)
    }

    @Test fun whoDoesNotFitOnARingStandsOnTheNextOne() {
        val near = (1..4).map { device(it, DeviceArt.EARBUDS, -50, hasName = true) }
        val middle = (5..7).map { device(it, DeviceArt.WATCH, -70, hasName = true) }
        val far = (8..9).map { device(it, DeviceArt.TV, -90, hasName = true) }
        val layout = BleSceneLayout(far + middle + near)
        assertEquals(9, layout.places.size)
        assertTrue(layout.dots.isEmpty())
        val distances = { devices: List<BleSceneLayout.Device> -> layout.places.filter { it.device in devices }.map(::distance) }
        assertTrue(distances(near).max() <= distances(middle).min() + 0.01f)
        assertTrue(distances(middle).max() <= distances(far).min() + 0.01f)
    }

    @Test fun noiseAndOrderDoNotMoveAnyone() {
        val devices = (1..6).map { device(it, DeviceArt.PHONE, -65) }
        val spots = { layout: BleSceneLayout -> layout.places.associate { it.device.address to it.x } }
        assertEquals(spots(BleSceneLayout(devices)), spots(BleSceneLayout(devices.map { it.copy(rssi = it.rssi + 3) }.reversed())))
    }

    @Test fun everyoneFitsTheStage() {
        for (rssi in listOf(-40, -70, -95)) {
            for (place in BleSceneLayout((1..12).map { device(it, DeviceArt.LAPTOP, rssi) }).places) {
                assertTrue(place.x > 20 && place.x < BleSceneLayout.WIDTH - 20)
                assertTrue(place.y - DeviceArt.FLOOR * place.scale > 0 && place.y < BleSceneLayout.HEIGHT - 20)
            }
        }
    }

    @Test fun theNameTells() {
        val told = mapOf(
            "Mi Smart Band 8" to DeviceArt.BAND, "Galaxy Watch6 (3F2A)" to DeviceArt.WATCH, "Galaxy Buds2 Pro" to DeviceArt.EARBUDS,
            "Galaxy S24" to DeviceArt.PHONE, "Galaxy Fit3 (0A1B)" to DeviceArt.BAND, "Galaxy Book4" to DeviceArt.LAPTOP,
            "JBL Flip 6" to DeviceArt.SPEAKER, "JBL Tune 520BT" to DeviceArt.HEADPHONES, "[TV] Samsung 7 Series" to DeviceArt.TV,
            "MX Master 3S" to DeviceArt.MOUSE, "Keychron K2" to DeviceArt.KEYBOARD, "DualSense Wireless Controller" to DeviceArt.GAMEPAD,
            "ELK-BLEDOM" to DeviceArt.BULB, "MacBook Air — Анна" to DeviceArt.LAPTOP, "WH-1000XM5" to DeviceArt.HEADPHONES,
            "Apple TV" to DeviceArt.BOX, "Polar H10 7A1B2C3D" to DeviceArt.BAND, "Яндекс Станция" to DeviceArt.SPEAKER,
        )
        for ((name, art) in told) assertEquals(name, art, BleKind.ofName(name))
    }

    @Test fun aWordInsideAnotherTellsNothing() {
        for (name in listOf("Matvey", "Bandwidth", "LE_123456", "Watchman's gate", "N0CTX", "")) assertNull(name, BleKind.ofName(name))
    }

    @Test fun servicesTellForTheNameless() {
        assertEquals(DeviceArt.BAND, BleKind.ofServices(listOf("180F", "180D")))
        assertEquals(DeviceArt.KEYBOARD, BleKind.ofServices(listOf("1812")))
        assertNull(BleKind.ofServices(listOf("180F", "180A")))
    }

    @Test fun windowsNamesItsMachine() {
        assertEquals(DeviceArt.LAPTOP, BleKind.ofMicrosoftBeacon(byteArrayOf(0x01, 0x0F, 0x22)))
        assertEquals(DeviceArt.DESKTOP, BleKind.ofMicrosoftBeacon(byteArrayOf(0x01, 0x29, 0x22)))
        assertNull(BleKind.ofMicrosoftBeacon(byteArrayOf(0x03, 0x00)))
        assertNull(BleKind.ofMicrosoftBeacon(byteArrayOf(0x01)))
    }

    @Test fun onlyAMakerOfOneThingTells() {
        assertEquals(DeviceArt.WATCH, BleKind.ofCompany("Garmin International, Inc."))
        assertNull(BleKind.ofCompany("Samsung Electronics Co. Ltd."))
    }

    @Test fun theDevicePutsItTogether() {
        val device = BleDevice(address(1), "Random", -60, 0)
        device.companyName = "Xiaomi Inc."
        assertEquals(DeviceArt.UNKNOWN, device.art)
        device.localName = "Mi Smart Band 8"
        assertEquals(DeviceArt.BAND, device.art)
        device.localName = "Spectra-1A2B"
        assertEquals(DeviceArt.BOARD, device.art)
    }
}
