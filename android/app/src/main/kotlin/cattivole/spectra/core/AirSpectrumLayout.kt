package cattivole.spectra.core

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.pow

/**
 * Where each network's hump stands in the picture of the air, and which one a finger is on.
 * Mirrors the iOS `AirSpectrumLayout`, with the 6 GHz band the sensor does not hear and a phone does.
 */
class AirSpectrumLayout(networks: List<Network>, private val band: Band, width: Float, height: Float) {
    data class Network(
        val id: String,
        val name: String,
        val rssi: Int,
        val channel: Int,
        /** The channels its signal covers. */
        val span: ClosedFloatingPointRange<Double>,
        /** The phone is on this access point. */
        val isCurrent: Boolean = false,
    )

    /** [half] is half the width the signal covers. */
    data class Hump(val network: Network, val x: Float, val half: Float, val height: Float) {
        val id: String get() = network.id
    }

    data class Tick(val channel: Int, val x: Float)

    /** A stretch of channels drawn without a gap. */
    private class Stretch(val channels: ClosedFloatingPointRange<Double>, val start: Float)

    /** Quiet ones first, so that the loudest is drawn on top. */
    val humps: List<Hump>
    val ticks: List<Tick>

    /** The network this phone is on, or the loudest. */
    val leader: String?

    private val stretches: List<Stretch>
    private val unit: Float

    init {
        val ranges = ranges(networks, band)
        unit = width / ranges.sumOf { it.endInclusive - it.start }.toFloat()
        var start = 0f
        stretches = ranges.map { range -> Stretch(range, start).also { start += (range.endInclusive - range.start).toFloat() * unit } }

        // The scale moves only for a network louder than usual, so the picture keeps still between scans.
        val top = maxOf(-50, networks.maxOfOrNull { it.rssi } ?: -50)
        val sorted = networks.sortedWith(compareBy<Network> { it.rssi }.thenByDescending { it.id })
        humps = sorted.map { network ->
            Hump(
                network,
                x = x((network.span.start + network.span.endInclusive) / 2, network.channel),
                half = ((network.span.endInclusive - network.span.start) / 2).toFloat() * unit,
                height = maxOf((network.rssi - FLOOR).toFloat() / (top - FLOOR), 0.04f) * height,
            )
        }
        leader = (sorted.lastOrNull { it.isCurrent } ?: sorted.lastOrNull())?.id
        ticks = when (band) {
            Band.TWO_FOUR -> (1..13).map { Tick(it, x(it.toDouble(), it)) }
            Band.FIVE -> ticksInUse(networks, listOf(36, 48, 64, 100, 116, 132, 144, 149, 157, 165))
            Band.SIX -> ticksInUse(networks, (5..229 step 16).toList())
        }
    }

    /** The network whose outline is the first one above the finger; null over empty air. */
    fun networkAt(x: Float, height: Float): String? = humps.mapNotNull { hump ->
        // A few points to spare: a quiet network is only that tall.
        val gap = outline(x - hump.x, hump.half, hump.height) + 6 - height
        if (gap >= 0 && abs(x - hump.x) < hump.half * REACH) hump.id to gap else null
    }.minByOrNull { it.second }?.first

    private fun x(position: Double, channel: Int): Float {
        val own = stretches.firstOrNull { channel.toDouble() in it.channels } ?: stretches.first()
        return own.start + (position - own.channels.start).toFloat() * unit
    }

    /** The channels in use, loudest first, then the band's landmarks where there is room. */
    private fun ticksInUse(networks: List<Network>, landmarks: List<Int>): List<Tick> {
        val near = landmarks.filter { mark -> stretches.any { it.channels.start + 4 < mark && mark < it.channels.endInclusive - 4 } }
        val placed = mutableListOf<Tick>()
        for (channel in networks.sortedByDescending { it.rssi }.map { it.channel } + near) {
            val tick = Tick(channel, x(channel.toDouble(), channel))
            if (placed.none { abs(it.x - tick.x) < TICK_SPACING }) placed += tick
        }
        return placed.sortedBy { it.x }
    }

    companion object {
        /** Below this nothing is heard. */
        const val FLOOR = -96
        const val TICK_SPACING = 26f

        /** The outline reaches past the covered channels, where it is all but on the floor. */
        const val REACH = 1.6f

        /** Height of the outline [distance] away from the middle of a hump: flat on top, steep at the sides. */
        fun outline(distance: Float, half: Float, height: Float): Float =
            height * exp(-(abs(distance) / (half * 0.875f)).pow(3.4f))

        /** A long name cut at a word, so that the picture has room for it: "Keenetic-4120" is "Keenetic". */
        fun shortName(name: String, limit: Int = 12): String {
            if (name.length <= limit) return name
            val cut = name.take(limit + 1).indexOfLast { it in " -_" }
            return if (cut >= 4) name.take(cut) else name.take(limit - 1) + "…"
        }

        /** 2.4 GHz is shown whole. The wider bands have holes in them, so only the parts in use are drawn. */
        private fun ranges(networks: List<Network>, band: Band): List<ClosedFloatingPointRange<Double>> = when (band) {
            Band.TWO_FOUR -> listOf(-2.2..16.2)
            Band.FIVE -> {
                val top = maxOf(171.0, (networks.maxOfOrNull { it.span.endInclusive } ?: 0.0) + 4)
                val parts = listOf(30.0..70.0, 94.0..150.0, 143.0..top)
                networks.map { part(it.channel) }.distinct().sorted().map { parts[it] }.ifEmpty { parts.take(1) }
            }
            Band.SIX -> {
                val low = (networks.minOfOrNull { it.span.start } ?: 1.0) - 8
                val high = (networks.maxOfOrNull { it.span.endInclusive } ?: 33.0) + 8
                listOf(low..maxOf(high, low + 60))
            }
        }

        private fun part(channel: Int): Int = if (channel <= 68) 0 else if (channel <= 144) 1 else 2
    }
}
