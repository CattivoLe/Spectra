package cattivole.spectra.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.stateDescription
import cattivole.spectra.core.CheckupSceneLayout
import cattivole.spectra.core.CheckupSceneLayout.Line
import cattivole.spectra.core.DeviceArt

private val Floor = Offset(CheckupSceneLayout.FLOOR_X, CheckupSceneLayout.FLOOR_Y)
private val Phone = Offset(CheckupSceneLayout.FLOOR_X, CheckupSceneLayout.PHONE_Y)

/**
 * The phone in the middle, and around it what the checkup looks at: the router, the internet, the devices, the tags.
 * One element for a screen reader, which says [state]. [opens] names what a tap leads to.
 */
@Composable
fun CheckupScene(
    layout: CheckupSceneLayout,
    running: Boolean,
    state: String,
    opens: String,
    modifier: Modifier = Modifier,
    onOpen: (() -> Unit)?,
) {
    val dark = Spectra.colors.isDark
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    val phone = if (LocalConfiguration.current.smallestScreenWidthDp >= 600) DeviceArt.TABLET else DeviceArt.PHONE
    val name = tr("Checkup")
    val interaction = remember { MutableInteractionSource() }
    val tap = if (onOpen == null) Modifier else Modifier.clickable(interaction, indication = null, onClick = onOpen)
    Stage(
        CheckupSceneLayout.WIDTH, CheckupSceneLayout.HEIGHT, Floor, scanning = running,
        modifier = modifier.clearAndSetSemantics {
            contentDescription = name
            stateDescription = state
            if (onOpen != null) {
                role = Role.Button
                onClick(opens) {
                    onOpen()
                    true
                }
            }
        }.then(tap),
        draw = { checkupScene(layout, phone, quiet, dark) },
    )
}

private fun DrawScope.checkupScene(layout: CheckupSceneLayout, phone: DeviceArt, quiet: Color, dark: Boolean) {
    floorGlow(Floor, 190f, 72f, StageLight.white)
    for ((radius, alpha) in listOf(62f to 0.34f, 112f to 0.22f, 166f to 0.14f)) floorRing(Floor, radius, alpha, dark)

    val things = CheckupSceneLayout.THINGS.zip(layout.lines)
    val red = StageLight.red(dark)
    for ((thing, line) in things) {
        val end = Offset(thing.x, thing.y)
        when (line) {
            Line.NOW -> {
                for (width in listOf(7f, 4f)) drawLine(red.copy(alpha = 0.12f), Phone, end, width, StrokeCap.Round)
                drawLine(red.copy(alpha = 0.9f), Phone, end, 1.3f, StrokeCap.Round)
            }
            Line.SOON -> drawLine(StageLight.amber(dark).copy(alpha = 0.7f), Phone, end, 1f, StrokeCap.Round)
            Line.RUNNING, Line.UNCHECKED ->
                drawLine(quiet.copy(alpha = 0.45f), Phone, end, 1f, StrokeCap.Round, PathEffect.dashPathEffect(floatArrayOf(2f, 5f)))
            Line.CLEAN -> glowing(Phone, end, worksLine(dark))
        }
    }

    val figures = things.map { (thing, line) ->
        val light = when (line) {
            Line.NOW -> StageLight.warm
            Line.SOON -> StageLight.amber
            Line.RUNNING, Line.CLEAN -> StageLight.cool
            Line.UNCHECKED -> null
        }
        Figure(thing.art, thing.x, thing.y, thing.scale, light)
    } + Figure(phone, Phone.x, Phone.y, CheckupSceneLayout.PHONE_SCALE, layout.phone.light ?: StageLight.cool)
    // Far ones first, so a nearer thing covers them.
    for (figure in figures.sortedBy { it.y }) standing(figure.art, Offset(figure.x, figure.y), figure.scale, figure.light, dark)
}
