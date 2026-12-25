package cattivole.spectra.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cattivole.spectra.core.DeviceArt
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/** One drawn device with its contact shadow, sized for a list row. */
@Composable
fun DeviceArtView(art: DeviceArt, modifier: Modifier = Modifier, size: Dp = 44.dp) {
    Canvas(modifier.size(size)) {
        val unit = this.size.width / DeviceArt.SIDE
        withTransform({
            scale(unit, unit, Offset.Zero)
            translate(0f, -art.lift)
        }) {
            floorGlow(Offset(32f, 59.2f), 22f, 3.6f, Color.Black.copy(alpha = 0.5f))
            deviceArt(art)
        }
    }
}

/** Draws [art] in a square of [DeviceArt.SIDE] units with its feet on [DeviceArt.FLOOR]. Mirrors the iOS drawings. */
fun DrawScope.deviceArt(art: DeviceArt) {
    val pen = ArtPen(this)
    when (art) {
        DeviceArt.ROUTER -> {
            for ((x, y) in listOf(11f to 20f, 24f to 15f, 37.6f to 15f, 51f to 20f)) pen.box(x, y, 2.4f, 48 - y, 1.2f, Graphite, rim = true)
            pen.shape(Flat(0x767D8C), 8f, 46f, 56f, 46f, 60f, 52f, 4f, 52f)
            pen.box(4f, 51.4f, 56f, 6.6f, 2f, Graphite, rim = true)
            pen.dot(10f, 54.8f, 0.9f, Light)
            pen.dot(13.5f, 54.8f, 0.9f, Flat(0x7E8696))
        }
        DeviceArt.PHONE -> {
            pen.box(20f, 6f, 25f, 52f, 5.4f, Aluminium)
            pen.box(21f, 7f, 23f, 50f, 4.6f, Glass)
            pen.screen(22f, 8f, 21f, 48f, 3.8f)
            pen.box(29f, 10f, 7f, 2f, 1f, Flat(0x000000))
        }
        DeviceArt.TABLET -> {
            pen.box(12f, 8f, 40f, 50f, 4f, Aluminium)
            pen.box(13f, 9f, 38f, 48f, 3.2f, Glass)
            pen.screen(15f, 11f, 34f, 44f, 1.6f)
        }
        DeviceArt.WATCH -> {
            pen.box(24f, 7f, 16f, 51f, 4f, Graphite, rim = true)
            pen.box(18f, 19f, 28f, 28f, 8f, Aluminium)
            pen.box(19f, 20f, 26f, 26f, 7f, Glass)
            pen.screen(20.5f, 21.5f, 23f, 23f, 5.8f)
            pen.box(46f, 28f, 2f, 6f, 0.8f, Aluminium)
        }
        DeviceArt.LAPTOP -> {
            pen.box(10f, 16f, 44f, 31f, 2f, Flat(0x0A0B0F), edge = 0x8D94A3)
            pen.screen(11.6f, 17.6f, 40.8f, 27.4f, 0.8f)
            pen.shape(Aluminium, 10f, 47f, 54f, 47f, 61f, 55.6f, 3f, 55.6f)
            pen.box(3f, 55.4f, 58f, 2.4f, 1f, Flat(0x737A89))
            pen.shape(Flat(0x4A505D), 15f, 48.6f, 49f, 48.6f, 51.2f, 51.6f, 12.8f, 51.6f)
        }
        DeviceArt.DESKTOP -> {
            pen.box(5f, 11f, 54f, 35f, 2f, Flat(0x08090C), edge = 0x8D94A3)
            pen.screen(6.8f, 12.8f, 50.4f, 31.4f, 0.8f)
            pen.shape(Aluminium, 28.5f, 46f, 35.5f, 46f, 37f, 56f, 27f, 56f)
            pen.oval(32f, 56.2f, 11f, 1.8f, Graphite, rim = true)
        }
        DeviceArt.TV -> {
            pen.box(1f, 11f, 62f, 38f, 1.2f, Flat(0x08090C), edge = 0x7C8392)
            pen.screen(2.4f, 12.4f, 59.2f, 35f, 0.5f)
            pen.line(13f, 49f, 10f, 57.4f, 1.6f, Flat(0x8D94A3))
            pen.line(51f, 49f, 54f, 57.4f, 1.6f, Flat(0x8D94A3))
        }
        DeviceArt.BOX -> {
            pen.box(12f, 38f, 40f, 20f, 4.5f, Graphite, rim = true)
            pen.box(12.6f, 38.6f, 38.8f, 4f, 3.6f, Flat(0x767D8C))
            pen.dot(32f, 53f, 0.9f, Light)
        }
        DeviceArt.CAMERA -> {
            pen.box(30.5f, 44f, 3f, 12f, 1f, Aluminium)
            pen.oval(32f, 56f, 11f, 2.2f, Graphite, rim = true)
            pen.box(16f, 16f, 32f, 30f, 7f, Pale)
            pen.box(18.5f, 18.5f, 27f, 25f, 5f, Flat(0x0D0F14), edge = 0x565D6C)
            pen.dot(32f, 31f, 7.5f, Flat(0x1A1E28), edge = 0x4A5160)
            pen.dot(32f, 31f, 4.2f, Lens)
            pen.dot(30.7f, 29.6f, 0.9f, Flat(0xD8DEE8))
            pen.dot(42f, 22f, 0.9f, Flat(0xFF5A60))
        }
        DeviceArt.SPEAKER -> {
            pen.box(19f, 12f, 26f, 46f, 6f, Fabric)
            pen.oval(32f, 14f, 13f, 4f, Flat(0x555B69), rim = true)
            pen.oval(32f, 14f, 9f, 2.4f, Flat(0x2A2D36))
        }
        DeviceArt.STORAGE -> {
            pen.box(14f, 13f, 36f, 45f, 2.6f, Graphite, rim = true)
            for (x in listOf(18f, 32.6f)) {
                pen.box(x, 17f, 13.4f, 32f, 1.2f, Flat(0x0F1116), rim = true)
                pen.box(x + 4, 45f, 5.4f, 1f, 0.5f, Flat(0x6A7080))
            }
            pen.dot(19.5f, 53.5f, 0.9f, Light)
            pen.dot(43.8f, 53.5f, 1.2f, Flat(0x5B6272))
        }
        DeviceArt.PRINTER -> {
            pen.shape(Pale, 18f, 14f, 46f, 14f, 48f, 32f, 16f, 32f)
            pen.box(7f, 30f, 50f, 25f, 4f, Graphite, rim = true)
            pen.box(13f, 44f, 38f, 3f, 1.2f, Flat(0x0D0F14))
            pen.shape(Pale, 16f, 46f, 48f, 46f, 51f, 57.6f, 13f, 57.6f)
            pen.dot(50.5f, 36f, 0.9f, Light)
        }
        DeviceArt.CONSOLE -> {
            pen.box(21f, 8f, 22f, 50f, 3f, Graphite, rim = true)
            pen.box(24f, 13f, 1.6f, 30f, 0.8f, Flat(0x0F1116))
            pen.dot(38f, 14f, 1.2f, Light)
            pen.box(28f, 48f, 11f, 1.4f, 0.7f, Flat(0x0F1116))
        }
        DeviceArt.BOARD -> {
            pen.shape(Flat(0x3D4A52), 12f, 34f, 52f, 34f, 60f, 54f, 4f, 54f)
            pen.box(4f, 54f, 56f, 4f, 1f, Flat(0x232B30), rim = true)
            pen.shape(Flat(0x14171C), 25f, 39f, 39f, 39f, 41.5f, 48f, 22.5f, 48f)
            pen.box(9f, 49f, 11f, 7f, 1f, Aluminium)
            pen.box(44f, 49f, 11f, 7f, 1f, Aluminium)
            pen.dot(47f, 38.5f, 0.9f, Light)
        }
        DeviceArt.PLUG -> {
            pen.box(14f, 18f, 36f, 40f, 6f, Pale)
            pen.dot(32f, 38f, 12.5f, Flat(0x8F96A4))
            pen.dot(32f, 38f, 11.7f, Flat(0xC3C8D2))
            pen.dot(27.2f, 38f, 1.7f, Flat(0x2A2D36))
            pen.dot(36.8f, 38f, 1.7f, Flat(0x2A2D36))
            pen.dot(32f, 22.3f, 0.9f, Flat(0x3E95AE))
        }
        DeviceArt.HUB -> {
            pen.box(12f, 44f, 40f, 14f, 6f, Pale)
            pen.oval(32f, 45.5f, 20f, 6.5f, Flat(0xD3D7DF), rim = true)
            pen.oval(32f, 45.5f, 6f, 2f, Flat(0x9DA4B1))
            pen.dot(32f, 54f, 0.9f, Flat(0x3E95AE))
        }
        DeviceArt.GLOBE -> {
            pen.oval(32f, 32f, 26f, 26f, Globe, rim = true)
            for (width in listOf(9f, 19f)) pen.ring(32f, 32f, width, 26f)
            for ((y, half) in listOf(20f to 23f, 32f to 26f, 44f to 23f)) pen.arc(32f, y, half, sag = 4f)
        }
        DeviceArt.EARBUDS -> for ((x, stem) in listOf(16f to 21.4f, 35f to 37.2f)) {
            pen.box(stem, 28f, 5.4f, 30f, 2.7f, Pale)
            pen.oval(x + 6.5f, 27f, 8.5f, 9.5f, Pale, rim = true)
            pen.oval(x + 6.5f, 26f, 2.6f, 4f, Flat(0x2A2D36))
        }
        DeviceArt.HEADPHONES -> {
            pen.band(32f, 34f, 21f, 24f, 3.4f, Aluminium)
            pen.box(6f, 32f, 13f, 26f, 6f, Graphite, rim = true)
            pen.box(45f, 32f, 13f, 26f, 6f, Graphite, rim = true)
            pen.box(17f, 34f, 4f, 22f, 2f, Fabric)
            pen.box(43f, 34f, 4f, 22f, 2f, Fabric)
        }
        DeviceArt.TAG -> {
            pen.oval(32f, 40f, 18f, 18f, Aluminium)
            pen.oval(32f, 40f, 16.4f, 16.4f, Pale, rim = true)
            pen.oval(32f, 40f, 10f, 10f, Flat(0xC3C8D2), edge = 0x9DA4B1)
        }
        DeviceArt.BAND -> {
            pen.box(25f, 6f, 14f, 52f, 5f, Graphite, rim = true)
            pen.box(22.5f, 16f, 19f, 32f, 8f, Aluminium)
            pen.box(23.5f, 17f, 17f, 30f, 7f, Glass)
            pen.screen(25f, 18.5f, 14f, 27f, 5.6f)
        }
        DeviceArt.KEYBOARD -> {
            pen.shape(Aluminium, 8f, 40f, 56f, 40f, 62f, 55f, 2f, 55f)
            pen.box(2f, 54.6f, 60f, 3.4f, 1.4f, Flat(0x656C7A))
            for ((row, y) in listOf(42f, 46f, 50f).withIndex()) {
                val inset = 10 - row * 1.7f
                val step = (64 - inset * 2) / 9
                for (key in 0 until 9) pen.box(inset + key * step + 0.4f, y, step - 0.9f, 2.9f, 0.7f, Flat(0x2A2D36))
            }
        }
        DeviceArt.MOUSE -> {
            pen.box(17f, 34f, 30f, 24f, 12f, Graphite, rim = true)
            pen.line(32f, 35f, 32f, 45f, 0.8f, Flat(0x14161C))
            pen.box(30.6f, 37f, 2.8f, 6f, 1.4f, Aluminium)
        }
        DeviceArt.GAMEPAD -> {
            pen.oval(15f, 47f, 11f, 11f, Graphite, rim = true)
            pen.oval(49f, 47f, 11f, 11f, Graphite, rim = true)
            pen.box(10f, 30f, 44f, 20f, 9f, Graphite)
            pen.box(16f, 38.8f, 9f, 2.6f, 0.8f, Flat(0x0F1116))
            pen.box(19.2f, 35.6f, 2.6f, 9f, 0.8f, Flat(0x0F1116))
            for ((x, y) in listOf(44f to 36f, 48f to 40f, 44f to 44f, 40f to 40f)) pen.dot(x, y, 1.6f, Aluminium)
            pen.dot(32f, 36f, 1.2f, Light)
        }
        DeviceArt.BULB -> {
            pen.oval(32f, 25f, 16f, 16f, Pale, rim = true)
            pen.shape(Flat(0xB9BEC9), 22f, 36f, 42f, 36f, 38.5f, 46f, 25.5f, 46f)
            pen.box(25.5f, 45f, 13f, 11f, 2f, Aluminium)
            for (y in listOf(48f, 51.5f)) pen.box(25f, y, 14f, 1.2f, 0.6f, Flat(0x565D6C))
            pen.box(29f, 55.6f, 6f, 2.4f, 1f, Flat(0x2A2D36))
        }
        DeviceArt.UNKNOWN -> {
            pen.shape(Flat(0x7A8090), 32f, 20f, 54f, 28.5f, 32f, 37f, 10f, 28.5f)
            pen.shape(Flat(0x434854), 10f, 28.5f, 32f, 37f, 32f, 58f, 10f, 49.5f)
            pen.shape(Flat(0x2A2D36), 54f, 28.5f, 32f, 37f, 32f, 58f, 54f, 49.5f)
            pen.line(10f, 28.5f, 32f, 37f, 0.7f, Flat(0x9AA0AE))
            pen.line(54f, 28.5f, 32f, 37f, 0.7f, Flat(0x9AA0AE))
        }
    }
}

/** An opaque colour from 0xRRGGBB. */
internal fun rgb(hex: Int): Color = Color(hex or (0xFF shl 24))

/** The few materials every drawing is made of. */
private sealed interface ArtMaterial {
    fun brush(r: Rect): Brush
}

private class Ramp(private vararg val stops: Pair<Float, Color>, private val ends: (Rect) -> Pair<Offset, Offset>) : ArtMaterial {
    override fun brush(r: Rect): Brush = ends(r).let { (from, to) -> Brush.linearGradient(*stops, start = from, end = to) }
}

private class Ball(private vararg val stops: Pair<Float, Color>, private val at: Offset, private val reach: Float) : ArtMaterial {
    override fun brush(r: Rect): Brush =
        Brush.radialGradient(*stops, center = Offset(r.left + r.width * at.x, r.top + r.height * at.y), radius = r.width * reach)
}

private class Flat(hex: Int) : ArtMaterial {
    private val fill = SolidColor(rgb(hex))
    override fun brush(r: Rect): Brush = fill
}

private val Graphite = Ramp(0f to rgb(0x7A8090), 0.3f to rgb(0x434854), 1f to rgb(0x1D1F26)) { it.topLeft to Offset(it.left + it.width * 0.4f, it.bottom) }
private val Aluminium = Ramp(0f to rgb(0xD3D7DF), 0.5f to rgb(0x9DA4B1), 1f to rgb(0x656C7A)) { it.topLeft to it.bottomLeft }
private val Pale = Ramp(0f to rgb(0xE8EAEF), 0.5f to rgb(0xB9BEC9), 1f to rgb(0x767D8B)) { it.topLeft to it.bottomCenter }
private val Fabric = Ramp(0f to rgb(0x262932), 0.28f to rgb(0x5C6170), 0.6f to rgb(0x333641), 1f to rgb(0x15161B)) { it.topLeft to it.topRight }
private val Lens = Ball(0f to rgb(0x5B6FA8), 0.35f to rgb(0x1B2136), 1f to rgb(0x05060A), at = Offset(0.4f, 0.35f), reach = 0.7f)
private val Globe = Ball(0f to rgb(0x8A94A8), 0.4f to rgb(0x3A4152), 1f to rgb(0x12141B), at = Offset(0.36f, 0.26f), reach = 0.85f)
private val Light = Flat(0xBFEFFA)
private val Glass = Flat(0x06070A)

private val GridInk = rgb(0xB4C6DA).copy(alpha = 0.42f)
private val RimInk = Color.White.copy(alpha = 0.28f)

private class ArtPen(private val scope: DrawScope) {
    fun box(x: Float, y: Float, w: Float, h: Float, radius: Float, material: ArtMaterial, rim: Boolean = false, edge: Int? = null) {
        val rect = Rect(x, y, x + w, y + h)
        paint(rounded(rect, min(radius, min(w, h) / 2)), rect, material, rim, edge)
    }

    fun oval(x: Float, y: Float, rx: Float, ry: Float, material: ArtMaterial, rim: Boolean = false, edge: Int? = null) {
        val rect = Rect(x - rx, y - ry, x + rx, y + ry)
        paint(Path().apply { addOval(rect) }, rect, material, rim, edge)
    }

    fun dot(x: Float, y: Float, radius: Float, material: ArtMaterial, edge: Int? = null) = oval(x, y, radius, radius, material, edge = edge)

    /** A closed shape through [points], given as x and y in turn. */
    fun shape(material: ArtMaterial, vararg points: Float) {
        val path = polygon(*points)
        paint(path, path.getBounds(), material, rim = false, edge = null)
    }

    fun line(x1: Float, y1: Float, x2: Float, y2: Float, width: Float, material: ArtMaterial) {
        val bounds = Rect(min(x1, x2), min(y1, y2), maxOf(x1, x2), maxOf(y1, y2))
        scope.drawLine(material.brush(bounds), Offset(x1, y1), Offset(x2, y2), width, StrokeCap.Round)
    }

    /** Half an oval standing on its ends, like a headband. */
    fun band(x: Float, y: Float, rx: Float, ry: Float, width: Float, material: ArtMaterial) {
        val path = Path()
        for (step in 0..32) {
            val angle = PI * (1 + step / 32.0)
            val px = x + rx * cos(angle).toFloat()
            val py = y + ry * sin(angle).toFloat()
            if (step == 0) path.moveTo(px, py) else path.lineTo(px, py)
        }
        scope.drawPath(path, material.brush(path.getBounds()), style = Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }

    /** The lines of a globe: a meridian and a parallel. */
    fun ring(x: Float, y: Float, rx: Float, ry: Float) =
        scope.drawOval(GridInk, Offset(x - rx, y - ry), Size(rx * 2, ry * 2), style = Stroke(0.7f))

    fun arc(x: Float, y: Float, half: Float, sag: Float) {
        val path = Path().apply {
            moveTo(x - half, y)
            quadraticTo(x, y + sag, x + half, y)
        }
        scope.drawPath(path, GridInk, style = Stroke(0.7f))
    }

    /** Dark glass, switched off, with one slanted reflection. */
    fun screen(x: Float, y: Float, w: Float, h: Float, radius: Float) {
        val rect = Rect(x, y, x + w, y + h)
        val glass = rounded(rect, radius)
        scope.drawPath(
            glass,
            Brush.linearGradient(0f to rgb(0x46506A), 0.45f to rgb(0x1C2130), 1f to rgb(0x0C0E15), start = rect.topLeft, end = rect.bottomRight),
        )
        scope.clipPath(glass) {
            drawPath(polygon(x, y, x + w * 0.62f, y, x + w * 0.28f, y + h, x, y + h), Color.White.copy(alpha = 0.07f))
        }
    }

    private fun rounded(rect: Rect, radius: Float) = Path().apply { addRoundRect(RoundRect(rect, CornerRadius(radius))) }

    private fun polygon(vararg points: Float) = Path().apply {
        moveTo(points[0], points[1])
        for (i in 2 until points.size step 2) lineTo(points[i], points[i + 1])
        close()
    }

    private fun paint(path: Path, rect: Rect, material: ArtMaterial, rim: Boolean, edge: Int?) {
        scope.drawPath(path, material.brush(rect))
        if (rim) scope.drawPath(path, RimInk, style = Stroke(0.8f))
        if (edge != null) scope.drawPath(path, rgb(edge), style = Stroke(0.8f))
    }
}
