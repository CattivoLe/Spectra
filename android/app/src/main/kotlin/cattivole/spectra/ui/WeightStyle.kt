package cattivole.spectra.ui

import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Help
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Report
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cattivole.spectra.core.CheckupWeight
import cattivole.spectra.core.FindingSign
import cattivole.spectra.core.sign

/*
 * One look for one scale: every finding takes its color, sign and word from here, whatever the screen. The word is
 * [title]; what weighs how much is in `DangerScale`.
 */

internal val FindingSign.icon: ImageVector
    get() = when (this) {
        FindingSign.NOW -> Icons.Rounded.Report
        FindingSign.SOON -> Icons.Rounded.Warning
        FindingSign.TIP -> Icons.Rounded.Info
        FindingSign.FINE -> Icons.Rounded.CheckCircle
        FindingSign.UNKNOWN -> Icons.AutoMirrored.Rounded.Help
    }

@Composable
internal fun FindingSign.color(): Color = when (this) {
    FindingSign.NOW -> Spectra.colors.danger
    FindingSign.SOON -> Spectra.colors.warning
    FindingSign.TIP, FindingSign.UNKNOWN -> MaterialTheme.colorScheme.onSurfaceVariant
    FindingSign.FINE -> Spectra.colors.success
}

/** The sign in its color. The words beside it say the same, so it is silent unless [label] is given. */
@Composable
internal fun FindingMark(sign: FindingSign, modifier: Modifier = Modifier, size: Dp = 20.dp, label: String? = null) {
    Icon(sign.icon, contentDescription = label, tint = sign.color(), modifier = modifier.size(size))
}

/** For words. Nothing found is as quiet as what is only good to know. */
@Composable
internal fun CheckupWeight?.color(): Color = (this ?: CheckupWeight.TIP).sign.color()

/** For outlines, which bear a brighter red than words do. */
@Composable
internal fun CheckupWeight?.markColor(): Color = if (this == CheckupWeight.NOW) Spectra.colors.alert else color()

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
