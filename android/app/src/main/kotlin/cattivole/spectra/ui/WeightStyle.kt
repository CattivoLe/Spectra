package cattivole.spectra.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.Report
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import cattivole.spectra.core.CheckupWeight

/*
 * One look for one scale: every finding takes its color, sign and word from here, whatever the screen. The word is
 * [title]; what weighs how much is in `DangerScale`.
 */

/** For words and signs. Nothing found is as quiet as what is only good to know. */
@Composable
internal fun CheckupWeight?.color(): Color = when (this) {
    CheckupWeight.NOW -> Spectra.colors.danger
    CheckupWeight.SOON -> Spectra.colors.warning
    CheckupWeight.TIP, null -> MaterialTheme.colorScheme.onSurfaceVariant
}

/** For dots and outlines, which bear a brighter red than words do. */
@Composable
internal fun CheckupWeight?.markColor(): Color = if (this == CheckupWeight.NOW) Spectra.colors.alert else color()

internal val CheckupWeight.icon: ImageVector
    get() = when (this) {
        CheckupWeight.NOW -> Icons.Rounded.Report
        CheckupWeight.SOON -> Icons.Rounded.Warning
        CheckupWeight.TIP -> Icons.Rounded.Lightbulb
    }

/** A line on a stage to what needs attention; null where nothing does. */
internal fun CheckupWeight?.ink(dark: Boolean): Color? = when (this) {
    CheckupWeight.NOW -> StageLight.red(dark)
    CheckupWeight.SOON -> StageLight.amber(dark)
    CheckupWeight.TIP, null -> null
}

/** The light under it. */
internal val CheckupWeight?.light: Color?
    get() = when (this) {
        CheckupWeight.NOW -> StageLight.warm
        CheckupWeight.SOON -> StageLight.amber
        CheckupWeight.TIP, null -> null
    }
