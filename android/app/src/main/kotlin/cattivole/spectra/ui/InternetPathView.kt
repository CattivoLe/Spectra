package cattivole.spectra.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.InternetPath
import cattivole.spectra.core.InternetPath.Stretch
import cattivole.spectra.core.ProbeRoute
import kotlin.math.PI
import kotlin.math.sin

/** The scene is laid out in this space and scaled to the width it gets. */
private const val WIDTH = 390f
private const val HEIGHT = 176f
private const val FLOOR = 104f

private class Stop(val art: DeviceArt, val x: Float, val scale: Float, val name: String, val note: String) {
    val point: Offset get() = Offset(x, FLOOR)
}

internal fun ProbeRoute.title(): String = when (this) {
    ProbeRoute.WIFI -> "Wi-Fi"
    ProbeRoute.CELLULAR -> tr("Cellular")
    ProbeRoute.VPN -> "VPN"
}

/** The phone, the router and the internet on one lit floor, joined by a line that is red where the way is cut. */
@Composable
fun InternetPathView(path: InternetPath, routerName: String?, modifier: Modifier = Modifier) {
    val dark = Spectra.colors.isDark
    val tablet = LocalConfiguration.current.smallestScreenWidthDp >= 600
    val farNote = when (path.far) {
        Stretch.BROKEN -> tr("No reply")
        Stretch.RUNNING -> tr("Checking…")
        else -> path.webMillis?.let { tr("%d ms", it) }.orEmpty()
    }
    val nearNote = if (path.near == Stretch.BROKEN) tr("No reply") else path.routerMillis?.let { tr("%d ms", it) }.orEmpty()
    val stops = listOfNotNull(
        Stop(
            if (tablet) DeviceArt.TABLET else DeviceArt.PHONE, if (path.hasRouter) 58f else 88f, 1.12f,
            if (tablet) tr("Tablet") else tr("Phone"), path.route.title(),
        ),
        Stop(DeviceArt.ROUTER, 182f, 1.22f, routerName ?: tr("Router"), nearNote).takeIf { path.hasRouter },
        Stop(DeviceArt.GLOBE, if (path.hasRouter) 318f else 288f, 1.5f, tr("Internet"), farNote),
    )
    val label = tr("The way to the internet")
    val state = when {
        path.near == Stretch.RUNNING || path.far == Stretch.RUNNING -> tr("Checking…")
        path.near == Stretch.BROKEN && path.hasRouter -> tr("Cut before the router")
        path.far == Stretch.WORKS -> tr("Works")
        path.far == Stretch.PARTIAL -> tr("Some services blocked")
        path.far == Stretch.BROKEN -> if (path.hasRouter) tr("Cut after the router") else tr("No access")
        else -> tr("Not checked yet")
    }
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    Stage(
        WIDTH, HEIGHT, Offset(195f, FLOOR), scanning = false,
        modifier = modifier.clearAndSetSemantics {
            contentDescription = label
            stateDescription = state
        },
        draw = { way(stops, path, quiet, dark) },
    ) { unit ->
        if (path.far == Stretch.RUNNING) Spark(stops.first().x + 30, stops.last().x - 44, dark)
        // The words have a fixed place under the drawings, so they grow only a little.
        val density = LocalDensity.current
        CompositionLocalProvider(LocalDensity provides Density(density.density, density.fontScale.coerceAtMost(1.2f))) {
            for (stop in stops) {
                Column(
                    Modifier.offset(unit * (stop.x - 59), unit * (FLOOR + 32)).width(unit * 118),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(stop.name, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(stop.note, style = MaterialTheme.typography.bodySmall.merge(Tabular), color = quiet, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

/** The line of a way that works. */
internal fun worksLine(dark: Boolean): Color = rgb(if (dark) 0x9ADDF0 else 0x1E8FBA)

private fun DrawScope.way(stops: List<Stop>, path: InternetPath, quiet: Color, dark: Boolean) {
    floorGlow(Offset(195f, FLOOR + 6), 195f, 46f, StageLight.white)
    for (stop in stops) {
        val size = Size(92 * stop.scale, 26 * stop.scale)
        drawOval(StageLight.ink(dark).copy(alpha = 0.24f), Offset(stop.x - size.width / 2, FLOOR + 2 - size.height / 2), size, style = Stroke(1f))
    }
    stops.zipWithNext().forEachIndexed { index, (from, to) -> stretch(if (index == 0) path.near else path.far, from, to, quiet, dark) }
    stops.forEachIndexed { index, stop ->
        // No internet is a breakdown, not a danger: the light turns amber, not red, under what cannot be reached.
        val reached = if (index == 0) null else if (index == 1) path.near else path.far
        standing(stop.art, stop.point, stop.scale, if (reached == Stretch.BROKEN) StageLight.amber else StageLight.cool, dark)
    }
}

private fun DrawScope.stretch(state: Stretch, from: Stop, to: Stop, quiet: Color, dark: Boolean) {
    val amber = StageLight.amber(dark)
    when (state) {
        Stretch.IDLE, Stretch.RUNNING ->
            drawLine(quiet.copy(alpha = 0.45f), from.point, to.point, 1f, StrokeCap.Round, PathEffect.dashPathEffect(floatArrayOf(2f, 5f)))
        Stretch.WORKS -> glowing(from.point, to.point, worksLine(dark))
        Stretch.PARTIAL ->
            drawLine(amber.copy(alpha = 0.85f), from.point, to.point, 1.3f, StrokeCap.Round, PathEffect.dashPathEffect(floatArrayOf(7f, 5f)))
        Stretch.BROKEN -> {
            // Halfway between the drawings, not between their feet: the globe is wide.
            val left = from.x + 27 * from.scale
            val right = to.x - (if (to.art == DeviceArt.GLOBE) 26 else 28) * to.scale
            val middle = (left + right) / 2
            drawLine(amber.copy(alpha = 0.55f), from.point, Offset(middle - 9, FLOOR), 1.3f, StrokeCap.Round)
            drawLine(amber.copy(alpha = 0.55f), Offset(middle + 9, FLOOR), to.point, 1.3f, StrokeCap.Round)
            for (side in listOf(1, -1)) {
                drawLine(amber, Offset(middle - 4, FLOOR - 4 * side), Offset(middle + 4, FLOOR + 4 * side), 1.8f, StrokeCap.Round)
            }
        }
    }
}

internal fun DrawScope.glowing(from: Offset, to: Offset, color: Color, alpha: Float = 1f) {
    for (width in listOf(7f, 4f)) drawLine(color.copy(alpha = 0.16f * alpha), from, to, width, StrokeCap.Round)
    drawLine(color.copy(alpha = 0.9f * alpha), from, to, 1.3f, StrokeCap.Round)
}

/** A spark that runs from the phone outwards while the check is on. */
@Composable
private fun Spark(from: Float, to: Float, dark: Boolean) {
    val run = rememberInfiniteTransition(label = "spark")
    val phase by run.animateFloat(0f, 1f, infiniteRepeatable(tween(1600, easing = LinearEasing)), label = "phase")
    Canvas(Modifier.fillMaxSize()) {
        scale(size.width / WIDTH, Offset.Zero) {
            val head = from + (to - from) * phase
            glowing(Offset(maxOf(from, head - 34), FLOOR), Offset(head, FLOOR), worksLine(dark), sin(phase * PI).toFloat())
        }
    }
}
