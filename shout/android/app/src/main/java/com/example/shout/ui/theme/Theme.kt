package com.example.shout.ui.theme

import android.app.Activity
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
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat

/** DESIGN.md "Visual language" tokens. */
@Immutable
data class ShoutColors(
    val bg: Color,
    val surface: Color,
    val surface2: Color,
    val text: Color,
    val muted: Color,
    val border: Color,
    val accent: Color,
    val accentText: Color,
    val good: Color,
    val bad: Color,
    val amber: Color,
    val isDark: Boolean,
)

val LightTokens = ShoutColors(
    bg = Color(0xFFF7F4EF),
    surface = Color(0xFFFFFFFF),
    surface2 = Color(0xFFEFEAE2),
    text = Color(0xFF1B1712),
    muted = Color(0xFF7A7065),
    border = Color(0xFFE4DDD2),
    accent = Color(0xFFFF5A1F),
    accentText = Color(0xFFFFFFFF),
    good = Color(0xFF1E8E5A),
    bad = Color(0xFFD93B3B),
    amber = Color(0xFFFFB020),
    isDark = false,
)

val DarkTokens = ShoutColors(
    bg = Color(0xFF12100E),
    surface = Color(0xFF1C1916),
    surface2 = Color(0xFF26221E),
    text = Color(0xFFF4EFE8),
    muted = Color(0xFFA0968A),
    border = Color(0xFF2F2A25),
    accent = Color(0xFFFF6A33),
    accentText = Color(0xFFFFFFFF),
    good = Color(0xFF3DBE7E),
    bad = Color(0xFFFF6B6B),
    amber = Color(0xFFFFC14D),
    isDark = true,
)

val LocalShoutColors = staticCompositionLocalOf { LightTokens }

/** Spacing scale 4 / 8 / 12 / 16 / 24 / 32. */
object Space {
    val xs = 4.dp
    val s = 8.dp
    val m = 12.dp
    val l = 16.dp
    val xl = 24.dp
    val xxl = 32.dp
}

/** Radius: 18 cards/tiles, 22 bubbles, 12 inputs, capsules for chips. */
object Radius {
    val card = RoundedCornerShape(18.dp)
    val bubble = RoundedCornerShape(22.dp)
    val input = RoundedCornerShape(12.dp)
    val capsule = RoundedCornerShape(percent = 50)
}

private fun typography(c: ShoutColors): Typography {
    val base = FontFamily.Default
    return Typography(
        displayLarge = TextStyle(fontFamily = base, fontWeight = FontWeight.Black, fontSize = 56.sp, letterSpacing = (-1.5).sp),
        headlineLarge = TextStyle(fontFamily = base, fontWeight = FontWeight.SemiBold, fontSize = 34.sp, lineHeight = 40.sp),
        headlineMedium = TextStyle(fontFamily = base, fontWeight = FontWeight.SemiBold, fontSize = 28.sp, lineHeight = 34.sp),
        titleLarge = TextStyle(fontFamily = base, fontWeight = FontWeight.SemiBold, fontSize = 22.sp, lineHeight = 28.sp),
        titleMedium = TextStyle(fontFamily = base, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, lineHeight = 22.sp),
        titleSmall = TextStyle(fontFamily = base, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, lineHeight = 20.sp),
        bodyLarge = TextStyle(fontFamily = base, fontWeight = FontWeight.Normal, fontSize = 17.sp, lineHeight = 23.sp),
        bodyMedium = TextStyle(fontFamily = base, fontWeight = FontWeight.Normal, fontSize = 16.sp, lineHeight = 22.sp),
        bodySmall = TextStyle(fontFamily = base, fontWeight = FontWeight.Normal, fontSize = 13.sp, lineHeight = 17.sp, color = c.muted),
        labelLarge = TextStyle(fontFamily = base, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, lineHeight = 20.sp),
        labelMedium = TextStyle(fontFamily = base, fontWeight = FontWeight.Medium, fontSize = 13.sp, lineHeight = 16.sp),
        labelSmall = TextStyle(fontFamily = base, fontWeight = FontWeight.Medium, fontSize = 11.sp, lineHeight = 14.sp),
    )
}

@Composable
fun ShoutTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val c = if (dark) DarkTokens else LightTokens
    val scheme = if (dark) {
        darkColorScheme(
            primary = c.accent, onPrimary = c.accentText,
            primaryContainer = c.accent.copy(alpha = 0.18f), onPrimaryContainer = c.text,
            secondary = c.accent, onSecondary = c.accentText,
            secondaryContainer = c.surface2, onSecondaryContainer = c.text,
            tertiary = c.amber,
            background = c.bg, onBackground = c.text,
            surface = c.surface, onSurface = c.text,
            surfaceVariant = c.surface2, onSurfaceVariant = c.muted,
            surfaceContainerLowest = c.bg, surfaceContainerLow = c.surface, surfaceContainer = c.surface,
            surfaceContainerHigh = c.surface, surfaceContainerHighest = c.surface2,
            surfaceBright = c.surface2, surfaceDim = c.bg,
            outline = c.border, outlineVariant = c.border,
            error = c.bad, onError = Color.White,
            inverseSurface = c.text, inverseOnSurface = c.bg,
        )
    } else {
        lightColorScheme(
            primary = c.accent, onPrimary = c.accentText,
            primaryContainer = c.accent.copy(alpha = 0.12f), onPrimaryContainer = c.text,
            secondary = c.accent, onSecondary = c.accentText,
            secondaryContainer = c.surface2, onSecondaryContainer = c.text,
            tertiary = c.amber,
            background = c.bg, onBackground = c.text,
            surface = c.surface, onSurface = c.text,
            surfaceVariant = c.surface2, onSurfaceVariant = c.muted,
            surfaceContainerLowest = c.surface, surfaceContainerLow = c.surface, surfaceContainer = c.surface,
            surfaceContainerHigh = c.surface, surfaceContainerHighest = c.surface2,
            surfaceBright = c.surface, surfaceDim = c.surface2,
            outline = c.border, outlineVariant = c.border,
            error = c.bad, onError = Color.White,
            inverseSurface = c.text, inverseOnSurface = c.bg,
        )
    }

    val view = LocalView.current
    if (!view.isInEditMode) {
        SideEffect {
            val window = (view.context as? Activity)?.window ?: return@SideEffect
            WindowCompat.getInsetsController(window, view).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = !dark
            }
        }
    }

    CompositionLocalProvider(LocalShoutColors provides c) {
        MaterialTheme(
            colorScheme = scheme,
            typography = typography(c),
            shapes = Shapes(
                extraSmall = Radius.input, small = Radius.input, medium = Radius.card,
                large = Radius.card, extraLarge = RoundedCornerShape(28.dp),
            ),
            content = content,
        )
    }
}

/** Shorthand: `Tokens.accent` inside composables. */
val Tokens: ShoutColors
    @Composable get() = LocalShoutColors.current
