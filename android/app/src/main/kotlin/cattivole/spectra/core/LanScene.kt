package cattivole.spectra.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** How flat the floor of every scene is seen. */
const val STAGE_TILT = 0.36f

/**
 * Which hosts stand around the router and where. The list below the scene has every host; the scene has room for seven.
 * [hosts] come without the router, in list order. Mirrors the iOS `LANSceneLayout`.
 */
class LanSceneLayout(hosts: List<Host>) {
    data class Host(
        val ip: String,
        val art: DeviceArt,
        /** How urgent the worst about it is. */
        val weight: CheckupWeight? = null,
        val isLocal: Boolean = false,
        val isNew: Boolean = false,
    )

    /** A spot on the floor: the point a device stands on and its size. */
    data class Slot(val x: Float, val y: Float, val scale: Float)

    data class Place(val host: Host, val slot: Slot) {
        val needsAttention: Boolean get() = host.weight.asksForAction
    }

    val places: List<Place>

    /** Hosts that did not fit, the router not counted. */
    val left: Int

    init {
        val local = hosts.firstOrNull { it.isLocal }
        // The sort is stable: equals keep the order of the list.
        val ranked = hosts.filter { it.ip != local?.ip }.sortedByDescending(::rank)
        val free = if (local == null) slots + localSlot else slots
        places = ranked.zip(free) { host, slot -> Place(host, slot) } + listOfNotNull(local?.let { Place(it, localSlot) })
        left = hosts.size - places.size
    }

    companion object {
        /** The scene is laid out in this space and scaled to the width it gets. */
        const val WIDTH = 390f
        const val HEIGHT = 200f
        const val CENTER_X = 195f
        const val CENTER_Y = 96f
        const val CAPACITY = 7

        private fun slot(angle: Double, radius: Float, scale: Float) = Slot(
            CENTER_X + radius * cos(angle * PI / 180).toFloat(),
            CENTER_Y + radius * STAGE_TILT * sin(angle * PI / 180).toFloat(),
            scale,
        )

        /** Either side of the router first: that is where a problem is seen best. */
        private val slots = listOf(
            slot(-8.0, 146f, 1.06f),
            slot(178.0, 150f, 0.98f),
            slot(57.0, 170f, 0.92f),
            slot(-62.0, 150f, 0.8f),
            slot(-128.0, 166f, 0.86f),
            slot(101.0, 204f, 0.7f),
        )

        /** This phone always stands in the same place, nearest to the person holding it. */
        private val localSlot = slot(126.0, 158f, 1f)

        /** Riskier hosts come first, then new ones, then those recognised. */
        private fun rank(host: Host): Int = when {
            host.weight == CheckupWeight.NOW -> 11
            host.weight == CheckupWeight.SOON -> 10
            host.isNew -> 5
            host.art == DeviceArt.UNKNOWN -> 0
            else -> 1
        }
    }
}
