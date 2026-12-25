package cattivole.spectra.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * The Spectra look: a near black or near white page, plain cards and one quiet accent, the same as on iOS.
 * Red is for a problem, amber for something worth a look, the accent for what is fine. Colours are the
 * app's own rather than the wallpaper's, so they always mean the same.
 */
private val Dark = darkColorScheme(
    primary = Color(0xFF8ED6EA),
    onPrimary = Color(0xFF00313F),
    primaryContainer = Color(0xFF1E3640),
    onPrimaryContainer = Color(0xFFC2EAF5),
    secondary = Color(0xFFB4C6DA),
    onSecondary = Color(0xFF1B2733),
    secondaryContainer = Color(0xFF262C34),
    onSecondaryContainer = Color(0xFFDCE5EF),
    tertiary = Color(0xFFA9B8D8),
    onTertiary = Color(0xFF1B2436),
    tertiaryContainer = Color(0xFF262B38),
    onTertiaryContainer = Color(0xFFDEE5F4),
    error = Color(0xFFF27C80),
    onError = Color(0xFF4A0A0D),
    errorContainer = Color(0xFF3A1B1D),
    onErrorContainer = Color(0xFFFFDADA),
    background = Color(0xFF08090B),
    onBackground = Color(0xFFF1F2F5),
    surface = Color(0xFF08090B),
    onSurface = Color(0xFFF1F2F5),
    surfaceVariant = Color(0xFF26272B),
    onSurfaceVariant = Color(0xFF9DA0AA),
    surfaceTint = Color(0xFF8ED6EA),
    outline = Color(0xFF6A6D77),
    outlineVariant = Color(0xFF2B2C31),
    inverseSurface = Color(0xFFF1F2F5),
    inverseOnSurface = Color(0xFF18191C),
    inversePrimary = Color(0xFF00708F),
    surfaceBright = Color(0xFF2F3036),
    surfaceDim = Color(0xFF08090B),
    surfaceContainerLowest = Color(0xFF050607),
    surfaceContainerLow = Color(0xFF0F1012),
    surfaceContainer = Color(0xFF18191C),
    surfaceContainerHigh = Color(0xFF202125),
    surfaceContainerHighest = Color(0xFF2A2B30),
    scrim = Color.Black,
)

private val Light = lightColorScheme(
    primary = Color(0xFF00708F),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFD5EAF1),
    onPrimaryContainer = Color(0xFF00303E),
    secondary = Color(0xFF4A6076),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFE1E7EE),
    onSecondaryContainer = Color(0xFF1B2733),
    tertiary = Color(0xFF55678C),
    onTertiary = Color.White,
    tertiaryContainer = Color(0xFFE3E8F2),
    onTertiaryContainer = Color(0xFF1B2436),
    error = Color(0xFFC9202B),
    onError = Color.White,
    errorContainer = Color(0xFFFBE3E4),
    onErrorContainer = Color(0xFF5C0A0E),
    background = Color(0xFFF6F6F9),
    onBackground = Color(0xFF15161A),
    surface = Color(0xFFF6F6F9),
    onSurface = Color(0xFF15161A),
    surfaceVariant = Color(0xFFE9E9EE),
    onSurfaceVariant = Color(0xFF62656F),
    surfaceTint = Color(0xFF00708F),
    outline = Color(0xFFA3A6B0),
    outlineVariant = Color(0xFFE3E3E9),
    inverseSurface = Color(0xFF222327),
    inverseOnSurface = Color(0xFFF1F2F5),
    inversePrimary = Color(0xFF8ED6EA),
    surfaceBright = Color.White,
    surfaceDim = Color(0xFFDEDEE4),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFFBFBFD),
    surfaceContainer = Color.White,
    surfaceContainerHigh = Color(0xFFEEEEF3),
    surfaceContainerHighest = Color(0xFFE6E6EC),
    scrim = Color.Black,
)

/** Colours outside Material's roles: signal levels and warnings. */
@Immutable
data class SpectraColors(
    val excellent: Color,
    val good: Color,
    val fair: Color,
    val weak: Color,
    val poor: Color,
    val warning: Color,
    /** Red words. */
    val danger: Color,
    /** The red dot beside them. */
    val alert: Color,
    val success: Color,
    val info: Color,
    val revealed: Color,
    val random: Color,
    val isDark: Boolean,
)

private val DarkExtras = SpectraColors(
    excellent = Color(0xFF34D399),
    good = Color(0xFF2DD4BF),
    fair = Color(0xFFFACC15),
    weak = Color(0xFFFB923C),
    poor = Color(0xFFF87171),
    warning = Color(0xFFE0B45C),
    danger = Color(0xFFF27C80),
    alert = Color(0xFFF04A50),
    success = Color(0xFF8ED6EA),
    info = Color(0xFFA9B8D8),
    revealed = Color(0xFFB4C6DA),
    random = Color(0xFF9DA0AA),
    isDark = true,
)

private val LightExtras = SpectraColors(
    excellent = Color(0xFF16A34A),
    good = Color(0xFF0D9488),
    fair = Color(0xFFCA8A04),
    weak = Color(0xFFEA580C),
    poor = Color(0xFFDC2626),
    warning = Color(0xFF8A5A00),
    danger = Color(0xFFC9202B),
    alert = Color(0xFFF04A50),
    success = Color(0xFF00708F),
    info = Color(0xFF55678C),
    revealed = Color(0xFF4A6076),
    random = Color(0xFF62656F),
    isDark = false,
)

val LocalSpectraColors = staticCompositionLocalOf { DarkExtras }

object Spectra {
    val colors: SpectraColors
        @Composable get() = LocalSpectraColors.current
}

private val SpectraShapes = Shapes(
    extraSmall = RoundedCornerShape(8.dp),
    small = RoundedCornerShape(12.dp),
    medium = RoundedCornerShape(18.dp),
    large = RoundedCornerShape(24.dp),
    extraLarge = RoundedCornerShape(32.dp),
)

private fun spectraTypography(): Typography {
    val base = Typography()
    return base.copy(
        displaySmall = base.displaySmall.copy(fontWeight = FontWeight.SemiBold, letterSpacing = (-0.5).sp),
        headlineLarge = base.headlineLarge.copy(fontWeight = FontWeight.SemiBold, letterSpacing = (-0.5).sp),
        headlineMedium = base.headlineMedium.copy(fontWeight = FontWeight.SemiBold, letterSpacing = (-0.25).sp),
        headlineSmall = base.headlineSmall.copy(fontWeight = FontWeight.SemiBold),
        titleLarge = base.titleLarge.copy(fontWeight = FontWeight.SemiBold),
        titleMedium = base.titleMedium.copy(fontWeight = FontWeight.SemiBold),
        titleSmall = base.titleSmall.copy(fontWeight = FontWeight.SemiBold),
        labelLarge = base.labelLarge.copy(fontWeight = FontWeight.SemiBold),
        labelMedium = base.labelMedium.copy(fontWeight = FontWeight.Medium),
    )
}

/** The page behind the cards: near black or near white, with two faint pools of light. */
@Composable
fun Modifier.spectraBackground(): Modifier {
    val dark = Spectra.colors.isDark
    val page = MaterialTheme.colorScheme.background
    return drawBehind {
        drawRect(page)
        val reach = size.width * 0.8f
        val flat = 260.dp.toPx()
        floorGlow(Offset(size.width * 0.88f, 220.dp.toPx()), reach, flat, rgb(if (dark) 0x467891 else 0x82AFC8).copy(alpha = if (dark) 0.17f else 0.24f))
        floorGlow(Offset(size.width * 0.02f, 360.dp.toPx()), reach, flat, rgb(if (dark) 0x465082 else 0x8C96C8).copy(alpha = if (dark) 0.15f else 0.18f))
    }
}

/** Digits that line up in columns. */
val Tabular = TextStyle(fontFeatureSettings = "tnum")

@Composable
fun SpectraTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    CompositionLocalProvider(LocalSpectraColors provides if (dark) DarkExtras else LightExtras) {
        MaterialTheme(
            colorScheme = if (dark) Dark else Light,
            typography = spectraTypography(),
            shapes = SpectraShapes,
            content = content,
        )
    }
}
