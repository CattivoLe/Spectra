package cattivole.spectra.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import cattivole.spectra.core.BleDevice
import cattivole.spectra.core.BleSceneLayout
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.TrackerAssessment
import cattivole.spectra.core.TrackerDetector
import cattivole.spectra.core.art

private val Center = Offset(BleSceneLayout.CENTER_X, BleSceneLayout.CENTER_Y)

/** The Bluetooth devices around this phone as a small lit stage. */
@Composable
fun BleScene(devices: List<BleDevice>, now: Long, scanning: Boolean, modifier: Modifier = Modifier, onOpen: (String) -> Unit) {
    val layout = BleSceneLayout(
        devices.map { BleSceneLayout.Device(it.address, it.art, it.orderRssi, it.hasOwnName, TrackerDetector.assess(it, now)?.level) },
    )
    val dark = Spectra.colors.isDark
    val label = tr("Bluetooth devices around this phone")
    val state = tr("%d nearby", devices.size)
    Stage(
        width = BleSceneLayout.WIDTH,
        height = BleSceneLayout.HEIGHT,
        center = Center,
        scanning = scanning,
        // The list below reads out the same devices one by one.
        modifier = modifier.clearAndSetSemantics {
            contentDescription = label
            stateDescription = state
        },
        draw = { bleScene(layout, dark) },
    ) { unit ->
        // Far ones first, so a nearer device wins where two overlap.
        for (place in layout.places.sortedBy { it.y }) {
            key(place.device.address) { SceneTarget(place.x, place.y, place.scale, unit) { onOpen(place.device.address) } }
        }
    }
}

private fun DrawScope.bleScene(layout: BleSceneLayout, dark: Boolean) {
    floorGlow(Center, 190f, 72f, StageLight.white)
    BleSceneLayout.RADII.zip(listOf(0.34f, 0.22f, 0.14f)).forEach { (radius, alpha) -> floorRing(Center, radius, alpha, dark) }
    for (dot in layout.dots) drawOval(StageLight.ink(dark).copy(alpha = 0.6f), Offset(dot.x - 2.6f, dot.y - 1.5f), Size(5.2f, 3f))

    val alarming = { place: BleSceneLayout.Place -> place.device.tracker == TrackerAssessment.Level.ALERT }
    for (place in layout.places.filter(alarming)) {
        drawLine(StageLight.red(dark).copy(alpha = 0.9f), Center, Offset(place.x, place.y), 1.3f, StrokeCap.Round)
    }

    val figures = layout.places.map { Figure(it.device.art, it.x, it.y, it.scale, if (alarming(it)) StageLight.warm else null) } +
        Figure(DeviceArt.PHONE, Center.x, Center.y + 6, 1.1f, StageLight.cool)
    for (figure in figures.sortedBy { it.y }) standing(figure.art, Offset(figure.x, figure.y), figure.scale, figure.light, dark)
}
