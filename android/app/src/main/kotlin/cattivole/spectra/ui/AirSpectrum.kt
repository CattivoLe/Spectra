package cattivole.spectra.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.EaseOutCubic
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cattivole.spectra.core.AirSpectrumLayout
import cattivole.spectra.core.AirSpectrumLayout.Hump
import cattivole.spectra.core.Band

/** Colours of the air: a cool one per stretch of channels, so that neighbours on one channel look alike. */
fun airTint(channel: Int, dark: Boolean): Color {
    val tint = rgb(
        when (channel) {
            in 0..2 -> 0x8E98C4
            in 3..4 -> 0x879FC8
            in 5..7 -> 0x7CC6EA
            in 8..9 -> 0x7DB0C4
            in 10..11 -> 0x7DB8B8
            in 12..14 -> 0x93AEA4
            in 15..48 -> 0x8E98C4
            in 49..68 -> 0x879FC8
            in 69..144 -> 0x7CC6EA
            else -> 0x7DB8B8
        },
    )
    // The same colour, deep enough for a white page.
    return if (dark) tint else Color(tint.red * 0.76f, tint.green * 0.76f, tint.blue * 0.76f)
}

private const val HEIGHT = 216f

/** The line the humps stand on, and the room over the tallest for its name. */
private const val GROUND = 164f
private const val HEADROOM = 26f

/** The air of one band: every network a hump over the channels it covers, as tall as it is loud. A tap opens it. */
@Composable
fun AirSpectrum(
    networks: List<AirSpectrumLayout.Network>,
    band: Band,
    quietest: Int?,
    modifier: Modifier = Modifier,
    onOpen: (String) -> Unit,
) {
    val colors = Spectra.colors
    val look = Look(
        dark = colors.isDark,
        ink = MaterialTheme.colorScheme.onSurface,
        quiet = MaterialTheme.colorScheme.onSurfaceVariant,
        accent = MaterialTheme.colorScheme.primary,
        // The picture has a fixed height, so its words grow only a little.
        text = minOf(1f, 1.3f / LocalDensity.current.fontScale),
    )
    val measurer = rememberTextMeasurer()
    val loudest = networks.maxByOrNull { it.rssi }
    val label = tr("Networks on the air, %s", bandLabel(band))
    val state = listOfNotNull(
        loudest?.let { tr("Loudest: %s, channel %d.", it.name, it.channel) },
        quietest?.let { tr("Quietest channel: %d.", it) },
    ).joinToString(" ")
    // The list below reads out the same networks one by one.
    BoxWithConstraints(
        modifier.fillMaxWidth().height(HEIGHT.dp).clearAndSetSemantics {
            contentDescription = label
            stateDescription = state
        },
    ) {
        val width = maxWidth.value
        val layout = remember(networks, band, width) { AirSpectrumLayout(networks, band, width, GROUND - HEADROOM) }
        // After a scan the humps move from the height they had; a network that has just appeared rises from the floor.
        var shown by remember { mutableStateOf(layout) }
        var from by remember { mutableStateOf(emptyMap<String, Float>()) }
        val progress = remember { Animatable(1f) }
        LaunchedEffect(layout) {
            if (shown === layout) return@LaunchedEffect
            val heights = shown.humps.associate { it.id to it.heightAt(progress.value, from) }
            progress.snapTo(0f)
            from = heights
            shown = layout
            progress.animateTo(1f, tween(700, easing = EaseOutCubic))
        }
        val open by rememberUpdatedState(onOpen)
        val tapped by rememberUpdatedState(layout)
        Canvas(
            Modifier.fillMaxSize().pointerInput(Unit) {
                detectTapGestures { at -> tapped.networkAt(at.x / density, GROUND - at.y / density)?.let(open) }
            },
        ) {
            air(shown, shown.humps.associate { it.id to it.heightAt(progress.value, from) }, quietest, measurer, look)
        }
    }
}

private class Look(val dark: Boolean, val ink: Color, val quiet: Color, val accent: Color, val text: Float)

private fun Hump.heightAt(progress: Float, from: Map<String, Float>): Float {
    if (progress >= 1f) return height
    val start = from[id] ?: 0f
    return start + (height - start) * progress
}

/** The outline over a floor at [ground], closed for the fill or left open for the line. */
private fun Hump.path(ground: Float, height: Float, closed: Boolean): Path = Path().apply {
    val reach = half * AirSpectrumLayout.REACH
    val steps = 48
    for (step in 0..steps) {
        val distance = reach * (step.toFloat() / steps * 2 - 1)
        val y = ground - AirSpectrumLayout.outline(distance, half, height)
        if (step == 0) moveTo(x + distance, y) else lineTo(x + distance, y)
    }
    if (closed) close()
}

private fun DrawScope.air(layout: AirSpectrumLayout, heights: Map<String, Float>, quietest: Int?, measurer: TextMeasurer, look: Look) {
    scale(density, Offset.Zero) {
        // The reflection first: the humps and the channel numbers go over it.
        val pool = Rect(0f, GROUND, size.width / density, HEIGHT)
        clipRect(pool.left, pool.top, pool.right, pool.bottom) {
            drawContext.canvas.saveLayer(pool, Paint())
            scale(1f, -1f, Offset(0f, GROUND)) { humps(layout, heights, look) }
            drawRect(
                Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.26f), Color.Transparent), GROUND, HEIGHT),
                pool.topLeft, pool.size, blendMode = BlendMode.DstIn,
            )
            drawContext.canvas.restore()
        }
        humps(layout, heights, look)
    }
    ticks(layout, quietest, measurer, look)
    names(layout, heights, measurer, look)
}

private fun DrawScope.humps(layout: AirSpectrumLayout, heights: Map<String, Float>, look: Look) {
    // The leader last: its bright line must not be crossed out by a louder neighbour.
    for (hump in layout.humps.sortedBy { it.id == layout.leader }) {
        val leads = hump.id == layout.leader
        val height = heights[hump.id] ?: hump.height
        val tint = airTint(hump.network.channel, look.dark)
        drawPath(
            hump.path(GROUND, height, closed = true),
            Brush.verticalGradient(listOf(tint.copy(alpha = if (leads) 0.6f else 0.26f), tint.copy(alpha = 0.04f)), GROUND - height, GROUND),
            blendMode = if (look.dark) BlendMode.Screen else BlendMode.Multiply,
        )
        val line = hump.path(GROUND, height, closed = false)
        if (leads) for (width in listOf(9f, 6f, 3.6f)) drawPath(line, tint.copy(alpha = 0.12f), style = Stroke(width, join = StrokeJoin.Round))
        val ink = if (leads) rgb(if (look.dark) 0xD6F3FF else 0x0E7FA8) else tint.copy(alpha = 0.75f)
        drawPath(line, ink, style = Stroke(if (leads) 1.6f else 1f, join = StrokeJoin.Round))
    }
}

private fun DrawScope.ticks(layout: AirSpectrumLayout, quietest: Int?, measurer: TextMeasurer, look: Look) {
    val own = layout.humps.firstOrNull { it.id == layout.leader }?.network?.channel
    for (tick in layout.ticks) {
        val style = TextStyle(
            color = if (tick.channel == quietest) look.accent else if (tick.channel == own) look.ink else look.quiet,
            fontSize = 12.sp * look.text,
            fontWeight = if (tick.channel == own) FontWeight.Bold else FontWeight.Medium,
        ).merge(Tabular)
        val text = measurer.measure("${tick.channel}", style)
        drawText(text, topLeft = Offset(tick.x * density - text.size.width / 2, (GROUND + 14) * density - text.size.height / 2))
    }
}

/** Names over the humps, the leader's first; one that would land on another is left out. */
private fun DrawScope.names(layout: AirSpectrumLayout, heights: Map<String, Float>, measurer: TextMeasurer, look: Look) {
    val placed = mutableListOf<Rect>()
    val leader = layout.humps.firstOrNull { it.id == layout.leader }
    val gap = 4 * density
    for (hump in listOfNotNull(leader) + layout.humps.reversed().filter { it.id != layout.leader }) {
        if (placed.size == 6) break
        val leads = hump === leader
        val name = AirSpectrumLayout.shortName(hump.network.name, if (leads) 20 else 12)
        val style = TextStyle(
            color = if (leads) look.ink else look.quiet,
            fontSize = (if (leads) 15.sp else 12.sp) * look.text,
            fontWeight = if (leads) FontWeight.Bold else FontWeight.Medium,
        ).merge(Tabular)
        val text = measurer.measure(if (leads) "$name ${hump.network.rssi}" else name, style, softWrap = false, maxLines = 1)
        val half = text.size.width / 2 + gap
        val x = (hump.x * density).coerceIn(half, maxOf(size.width - half, half))
        val bottom = (GROUND - (heights[hump.id] ?: hump.height) - 6) * density
        val frame = Rect(x - half, bottom - text.size.height, x + half, bottom)
        // Not over another name, nor inside the leader's bright hump.
        val covered = !leads && leader != null && listOf(frame.left, frame.center.x, frame.right).any {
            AirSpectrumLayout.outline(it / density - leader.x, leader.half, heights[leader.id] ?: leader.height) > GROUND - frame.center.y / density
        }
        val spaced = Rect(frame.left, frame.top - 6 * density, frame.right, frame.bottom + 6 * density)
        if (covered || placed.any { it.overlaps(spaced) }) continue
        placed += frame
        drawText(text, topLeft = Offset(frame.left + gap, frame.top))
    }
}

/** One network's hump in a list row: as tall as the signal, in the colour it has in the picture above. */
@Composable
fun SignalHump(rssi: Int, channel: Int, modifier: Modifier = Modifier, inRange: Boolean = true) {
    val tint = if (inRange) airTint(channel, Spectra.colors.isDark) else MaterialTheme.colorScheme.outline
    Canvas(modifier.size(40.dp)) {
        scale(density, Offset.Zero) {
            val ground = 37f
            val share = ((rssi - AirSpectrumLayout.FLOOR) / 54f).coerceIn(0.08f, 1f)
            val network = AirSpectrumLayout.Network("", "", rssi, channel, 0.0..1.0)
            val hump = Hump(network, 20f, 20 / AirSpectrumLayout.REACH, share * (ground - 3))
            drawPath(
                hump.path(ground, hump.height, closed = true),
                Brush.verticalGradient(listOf(tint.copy(alpha = 0.55f), tint.copy(alpha = 0.05f)), ground - hump.height, ground),
            )
            drawPath(hump.path(ground, hump.height, closed = false), tint, style = Stroke(1.3f, cap = StrokeCap.Round, join = StrokeJoin.Round))
        }
    }
}
