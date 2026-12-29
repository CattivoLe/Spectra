package cattivole.spectra.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.BoxWithConstraintsScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.STAGE_TILT

/** The light the drawn devices stand in. */
object StageLight {
    val warm = rgb(0xFF4A52).copy(alpha = 0.34f)
    val amber = rgb(0xF0A83A).copy(alpha = 0.3f)
    val cool = rgb(0x7FCDE4).copy(alpha = 0.2f)
    val white = rgb(0xA9B8D8).copy(alpha = 0.13f)

    /** Lines and dots on the floor. */
    fun ink(dark: Boolean): Color = rgb(if (dark) 0xB4C6DA else 0x5C7C96)

    /** The line that leads to a problem, and to one that can wait. */
    fun red(dark: Boolean): Color = rgb(if (dark) 0xFF6A70 else 0xE0303A)
    fun amber(dark: Boolean): Color = rgb(if (dark) 0xE0B45C else 0xB87A00)
}

/** A pool of light, or of shadow, lying on the floor. */
fun DrawScope.floorGlow(center: Offset, rx: Float, ry: Float, color: Color) {
    withTransform({
        translate(center.x, center.y)
        scale(1f, ry / rx, Offset.Zero)
    }) {
        drawCircle(Brush.radialGradient(listOf(color, color.copy(alpha = 0f)), center = Offset.Zero, radius = rx), rx, Offset.Zero)
    }
}

fun DrawScope.floorRing(center: Offset, radius: Float, alpha: Float, dark: Boolean) {
    val flat = radius * STAGE_TILT
    drawOval(StageLight.ink(dark).copy(alpha = alpha), Offset(center.x - radius, center.y - flat), Size(radius * 2, flat * 2), style = Stroke(1f))
}

/** A device on the floor: light around it, a contact shadow, a fading reflection, then the device. */
fun DrawScope.standing(art: DeviceArt, at: Offset, scale: Float, light: Color?, dark: Boolean) {
    if (light != null) floorGlow(at, 46 * scale, 17 * scale, light)
    floorGlow(Offset(at.x, at.y + 1), 27 * scale, 6.4f * scale, Color.Black.copy(alpha = if (dark) 0.62f else 0.36f))

    val half = DeviceArt.SIDE / 2 * scale
    // Wider than the device on every side: an edge that crosses it would show as a thin line.
    val area = Rect(at.x - half - 20, at.y - 10, at.x + half + 20, at.y + DeviceArt.SIDE * scale + 20)
    val canvas = drawContext.canvas
    canvas.saveLayer(area, Paint())
    withTransform({
        translate(at.x - half, at.y + DeviceArt.FLOOR * scale)
        scale(scale, -scale, Offset.Zero)
    }) { deviceArt(art) }
    drawRect(
        Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.24f), Color.Transparent), startY = at.y, endY = at.y + 36 * scale),
        area.topLeft, area.size, blendMode = BlendMode.DstIn,
    )
    canvas.restore()

    withTransform({
        translate(at.x - half, at.y - DeviceArt.FLOOR * scale)
        scale(scale, scale, Offset.Zero)
    }) { deviceArt(art) }
}

/**
 * A stage [width] by [height] units, scaled to the room it gets. Rings run outwards from [center] while [scanning];
 * they stop when animations are turned off in the system settings. [draw] works in stage units.
 */
@Composable
fun Stage(
    width: Float,
    height: Float,
    center: Offset,
    scanning: Boolean,
    modifier: Modifier = Modifier,
    sweepFrom: Float = 40f,
    maxWidth: Dp = 520.dp,
    draw: DrawScope.() -> Unit,
    overlay: @Composable BoxWithConstraintsScope.(unit: Dp) -> Unit = {},
) {
    val dark = Spectra.colors.isDark
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
        BoxWithConstraints(Modifier.widthIn(max = maxWidth).fillMaxWidth().aspectRatio(width / height)) {
            if (scanning) Sweep(center, width, sweepFrom, dark)
            // A layer of its own, so that the running rings do not make every device draw itself again.
            Canvas(Modifier.fillMaxSize().graphicsLayer(compositingStrategy = CompositingStrategy.Offscreen)) {
                scale(size.width / width, Offset.Zero) { draw() }
            }
            overlay(this.maxWidth / width)
        }
    }
}

/** Two rings that run outwards while a scan is on. */
@Composable
private fun Sweep(center: Offset, width: Float, from: Float, dark: Boolean) {
    val run = rememberInfiniteTransition(label = "sweep")
    val time by run.animateFloat(0f, 1f, infiniteRepeatable(tween(2600, easing = LinearEasing)), label = "time")
    Canvas(Modifier.fillMaxSize().graphicsLayer()) {
        if (time >= 1f) return@Canvas
        scale(size.width / width, Offset.Zero) {
            for (shift in listOf(0f, 0.5f)) {
                val phase = (time + shift) % 1f
                floorRing(center, from + (190 - from) * phase, 0.6f * (1 - phase), dark)
            }
        }
    }
}

/** One device in the light, at the top of its own screen, with its name and what is known of it. */
@Composable
fun StageHeader(
    art: DeviceArt,
    /** How urgent the worst about it is. */
    weight: CheckupWeight?,
    scanning: Boolean,
    title: String,
    about: String,
    /** Words in capsules under the name, each with its urgency when it has one. */
    marks: List<Pair<String, CheckupWeight?>>,
    note: String? = null,
    modifier: Modifier = Modifier,
    /** Stands in for the stage when there is nothing to draw on it. */
    symbol: ImageVector? = null,
    actions: @Composable () -> Unit = {},
) {
    val dark = Spectra.colors.isDark
    val foot = Offset(195f, 118f)
    Column(modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        if (symbol != null) {
            Icon(symbol, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 24.dp, bottom = 28.dp).size(52.dp))
        } else Stage(390f, 190f, foot, scanning, sweepFrom = 50f, maxWidth = 460.dp, draw = {
            floorGlow(foot, 180f, 62f, StageLight.white)
            for ((radius, alpha) in listOf(84f to 0.3f, 132f to 0.18f, 182f to 0.1f)) floorRing(foot, radius, alpha, dark)
            // Flat devices are shown nearer, so that none looks lost on the stage.
            standing(art, foot, if (art.lift > 0) 2.5f else 2f, weight.light ?: StageLight.cool, dark)
        })
        Column(
            // Over the last of the reflection, which has all but faded by then.
            Modifier.offset(y = (-10).dp).padding(start = 24.dp, end = 24.dp, bottom = 6.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(title, style = MaterialTheme.typography.headlineMedium, textAlign = TextAlign.Center, modifier = Modifier.semantics { heading() })
            val quiet = MaterialTheme.colorScheme.onSurfaceVariant
            if (about.isNotEmpty() && about != title) Text(about, style = MaterialTheme.typography.bodyMedium, color = quiet, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 2.dp))
            if (marks.isNotEmpty()) Capsules(marks, Modifier.padding(top = 10.dp))
            if (note != null) Text(note, style = MaterialTheme.typography.bodyMedium, color = quiet, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 8.dp))
        }
        actions()
    }
}

/** Words in thin capsules, in the color of their urgency when they have one. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Capsules(words: List<Pair<String, CheckupWeight?>>, modifier: Modifier = Modifier) {
    FlowRow(
        modifier,
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        for ((word, weight) in words) {
            val ink = if (weight == null) MaterialTheme.colorScheme.primary else weight.color()
            val spoken = weight?.let { "${it.title()}: $word" } ?: word
            Text(
                word,
                Modifier.semantics { contentDescription = spoken }
                    .border(1.dp, ink.copy(alpha = if (weight == null) 0.35f else 0.5f), CircleShape).padding(horizontal = 9.dp, vertical = 4.dp),
                color = ink,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
            )
        }
    }
}

class BigButton(val title: String, val icon: ImageVector, val enabled: Boolean = true, val spoken: String = title, val onClick: () -> Unit)

/** The things most often wanted, side by side, or one under another when the text is too large for a third of the width. */
@Composable
fun BigButtons(buttons: List<BigButton>, modifier: Modifier = Modifier) {
    if (buttons.isEmpty()) return
    val stacked = rowLines() > 1
    val frame = modifier.fillMaxWidth().padding(horizontal = 16.dp)
    if (stacked) {
        Column(frame, verticalArrangement = Arrangement.spacedBy(8.dp)) { for (button in buttons) BigButtonFace(button, stacked, Modifier.fillMaxWidth()) }
    } else {
        Row(frame, horizontalArrangement = Arrangement.spacedBy(8.dp)) { for (button in buttons) BigButtonFace(button, stacked, Modifier.weight(1f)) }
    }
}

@Composable
private fun BigButtonFace(button: BigButton, stacked: Boolean, modifier: Modifier) {
    val shape = RoundedCornerShape(20.dp)
    val face = modifier
        .graphicsLayer { alpha = if (button.enabled) 1f else 0.45f }
        .clip(shape)
        .background(MaterialTheme.colorScheme.surfaceContainer)
        .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape)
        .clickable(enabled = button.enabled, role = Role.Button, onClick = button.onClick)
        .semantics { contentDescription = button.spoken }
        .heightIn(min = 64.dp)
        .padding(horizontal = if (stacked) 18.dp else 6.dp, vertical = 9.dp)
    val icon = @Composable { Icon(button.icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(24.dp)) }
    val title = @Composable {
        Text(
            button.title,
            Modifier.clearAndSetSemantics {},
            style = MaterialTheme.typography.labelLarge,
            maxLines = if (stacked) 2 else 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
    if (stacked) {
        Row(face, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            icon()
            title()
        }
    } else {
        Column(face, verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally) {
            icon()
            title()
        }
    }
}

/** Tiles in as many equal columns as fit at [minWidth], which grows with the text. */
@Composable
fun TileGrid(minWidth: Dp, tiles: List<@Composable () -> Unit>, modifier: Modifier = Modifier) {
    val gap = 8.dp
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val least = minWidth * LocalDensity.current.fontScale
        val columns = ((maxWidth + gap) / (least + gap)).toInt().coerceIn(1, maxOf(1, minOf(8, maxOf(tiles.size, 4))))
        Column(verticalArrangement = Arrangement.spacedBy(gap)) {
            for (line in tiles.chunked(columns)) {
                Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
                    for (tile in line) Box(Modifier.weight(1f)) { tile() }
                    repeat(columns - line.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}
