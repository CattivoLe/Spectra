package cattivole.spectra.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cattivole.spectra.core.DeviceArt
import cattivole.spectra.core.LanDevice
import cattivole.spectra.core.LanSceneLayout
import cattivole.spectra.core.RiskLevel
import cattivole.spectra.core.art
import cattivole.spectra.core.needsAttention
import cattivole.spectra.core.riskLevel

private val Center = Offset(LanSceneLayout.CENTER_X, LanSceneLayout.CENTER_Y)
private const val ROUTER_SCALE = 1.14f

/** The network as a small lit stage: the router in the middle, the hosts around it, a red line to each that needs attention. */
@Composable
fun LanScene(devices: List<LanDevice>, scanning: Boolean, modifier: Modifier = Modifier, onOpen: (String) -> Unit) {
    val router = devices.firstOrNull { it.isGateway }
    val places = LanSceneLayout(
        devices.filter { it.ipAddress != router?.ipAddress }
            .map { LanSceneLayout.Host(it.ipAddress, it.art, it.riskLevel, it.isLocalDevice, it.isNew) },
    ).places
    val routerAtRisk = router?.needsAttention == true
    val dark = Spectra.colors.isDark
    val label = tr("Devices around the router")
    val risky = devices.count { it.needsAttention }
    val state = if (risky == 0) tr("Devices: %d", devices.size) else tr("%d devices need attention", risky)
    Stage(
        width = LanSceneLayout.WIDTH,
        height = LanSceneLayout.HEIGHT,
        center = Center,
        scanning = scanning,
        // The list below reads out the same devices one by one.
        modifier = modifier.clearAndSetSemantics {
            contentDescription = label
            stateDescription = state
        },
        draw = { lanScene(places, routerAtRisk, dark) },
    ) { unit ->
        // Far ones first, so a nearer device wins where two overlap.
        for (place in places.sortedBy { it.slot.y }) {
            key(place.host.ip) { SceneTarget(place.slot.x, place.slot.y, place.slot.scale, unit) { onOpen(place.host.ip) } }
        }
        if (router != null) SceneTarget(Center.x, Center.y + 8, ROUTER_SCALE, unit) { onOpen(router.ipAddress) }
    }
}

/** An invisible button over a drawn device that stands on ([x], [y]) in stage units. */
@Composable
internal fun SceneTarget(x: Float, y: Float, scale: Float, unit: Dp, onClick: () -> Unit) {
    val side = maxOf(48.dp, unit * (54 * scale))
    Box(
        Modifier
            .offset(unit * x - side / 2, unit * (y - 26 * scale) - side / 2)
            .size(side)
            .clickable(remember { MutableInteractionSource() }, indication = null, onClick = onClick),
    )
}

internal class Figure(val art: DeviceArt, val x: Float, val y: Float, val scale: Float, val light: Color?)

private fun DrawScope.lanScene(places: List<LanSceneLayout.Place>, routerAtRisk: Boolean, dark: Boolean) {
    floorGlow(Center, 190f, 72f, StageLight.white)
    for ((radius, alpha) in listOf(62f to 0.34f, 112f to 0.22f, 166f to 0.14f)) floorRing(Center, radius, alpha, dark)

    val red = StageLight.red(dark)
    for (place in places.filter { it.needsAttention }) {
        val end = Offset(place.slot.x, place.slot.y)
        val high = place.host.risk == RiskLevel.HIGH
        if (high) for (width in listOf(7f, 4f)) drawLine(red.copy(alpha = 0.12f), Center, end, width, StrokeCap.Round)
        drawLine(red.copy(alpha = if (high) 0.9f else 0.5f), Center, end, if (high) 1.3f else 1f, StrokeCap.Round)
    }

    val figures = places.map { place ->
        val light = if (place.needsAttention) StageLight.warm else if (place.host.isLocal) StageLight.cool else null
        Figure(place.host.art, place.slot.x, place.slot.y, place.slot.scale, light)
    } + Figure(DeviceArt.ROUTER, Center.x, Center.y + 8, ROUTER_SCALE, if (routerAtRisk) StageLight.warm else StageLight.cool)
    for (figure in figures.sortedBy { it.y }) standing(figure.art, Offset(figure.x, figure.y), figure.scale, figure.light, dark)
}
