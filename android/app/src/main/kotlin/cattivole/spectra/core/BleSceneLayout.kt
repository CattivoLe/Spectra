package cattivole.spectra.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Who stands around this phone on the Bluetooth tab, and where: the louder a device, the nearer it stands.
 * Where a ring is full, the next one out takes the rest. Devices nothing is known about are dots on the floor;
 * the list below the scene has every one.
 */
class BleSceneLayout(devices: List<Device>) {
    data class Device(
        val address: String,
        val art: DeviceArt,
        val rssi: Int,
        val hasName: Boolean = false,
        /** How urgent it is, for a tag. */
        val tracker: CheckupWeight? = null,
    ) {
        /** Which devices get a drawing first, or null for one that stays a dot. */
        val rank: Int?
            get() = when {
                tracker == CheckupWeight.NOW -> 12
                tracker == CheckupWeight.SOON -> 11
                art != DeviceArt.UNKNOWN -> if (hasName) 3 else 2
                else -> if (hasName) 1 else null
            }
    }

    data class Place(val device: Device, val x: Float, val y: Float, val scale: Float)

    data class Dot(val x: Float, val y: Float)

    val places: List<Place>
    val dots: List<Dot>

    init {
        val free = ANGLES.map { it.indices.toMutableList() }
        val places = mutableListOf<Place>()
        val dots = mutableListOf<Dot>()
        // Near ones first: a device pushed out by them goes no nearer than a louder one.
        // The address settles ties, so a few dB of noise does not make devices trade places.
        val order = compareByDescending<Device> { it.rank ?: 0 }.thenBy { ring(it.rssi) }.thenBy { it.address }
        for (device in devices.sortedWith(order)) {
            val ring = (ring(device.rssi)..free.lastIndex).firstOrNull { free[it].isNotEmpty() }
            val seed = seed(device.address)
            if (device.rank != null && ring != null) {
                val slot = free[ring].removeAt(seed % free[ring].size)
                val (x, y) = point(ANGLES[ring][slot], RADII[ring])
                // Farther back on the floor is smaller.
                places += Place(device, x, y, SCALES[ring] + (y - CENTER_Y) / HEIGHT * 0.5f)
            } else if (dots.size < 40) {
                val share = ((-45 - device.rssi) / 50f).coerceIn(0f, 1f)
                val (x, y) = point(seed % 360, 60 + share * 122)
                dots += Dot(x, y)
            }
        }
        this.places = places
        this.dots = dots
    }

    companion object {
        /** The scene is laid out in this space and scaled to the width it gets. */
        const val WIDTH = 390f
        const val HEIGHT = 206f
        const val CENTER_X = 195f
        const val CENTER_Y = 100f

        val RADII = listOf(84f, 126f, 172f)
        private val SCALES = listOf(0.86f, 0.8f, 0.68f)
        private val ANGLES = listOf(listOf(10, 170), listOf(64, 116, -66, -114), listOf(-24, 204, 22, 158))

        fun ring(rssi: Int): Int = if (rssi >= -60) 0 else if (rssi >= -75) 1 else 2

        private fun point(angle: Int, radius: Float): Pair<Float, Float> {
            val turn = angle * PI / 180
            return CENTER_X + radius * cos(turn).toFloat() to CENTER_Y + radius * STAGE_TILT * sin(turn).toFloat()
        }

        /** The same number for the same device every time. */
        private fun seed(address: String): Int = address.fold(0) { sum, char -> (sum * 31 + char.code) % 1_000_003 }
    }
}
