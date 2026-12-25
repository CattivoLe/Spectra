package cattivole.spectra.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.BoxWithConstraintsScope
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.STAGE_TILT

/** The light the drawn devices stand in. */
object StageLight {
    val warm = rgb(0xFF4A52).copy(alpha = 0.34f)
    val cool = rgb(0x7FCDE4).copy(alpha = 0.2f)
    val white = rgb(0xA9B8D8).copy(alpha = 0.13f)

    /** Lines and dots on the floor. */
    fun ink(dark: Boolean): Color = rgb(if (dark) 0xB4C6DA else 0x5C7C96)

    /** The line that leads to a problem. */
    fun red(dark: Boolean): Color = rgb(if (dark) 0xFF6A70 else 0xE0303A)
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
