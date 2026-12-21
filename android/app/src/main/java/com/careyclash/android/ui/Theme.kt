package com.careyclash.android.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

// 1:1 Windows MainWindow.cs Color Palette
val CareyIosBlue = Color(0xFF007AFF)
val CareyAiIndigoLight = Color(0xFF4F46E5)
val CareyAiIndigoDark = Color(0xFFA5B4FC)
val CareyDlTealLight = Color(0xFF0F766E)
val CareyDlTealDark = Color(0xFF34D399)
val CareyEmerald = Color(0xFF10B981)
val CareyAmber = Color(0xFFF59E0B)
val CareyRose = Color(0xFFF43F5E)

val CareyBgLight = Color(0xFFF2F4F8)
val CareyCardLight = Color(0xFFFFFFFF)
val CareyTextPrimaryLight = Color(0xFF171B26)
val CareyTextSubLight = Color(0xFF7E889A)
val CareyDividerLight = Color(0xFFEEF0F5)
val CareyPillBgLight = Color(0xFFF1F5F9)
val CareySegTrackLight = Color(0xFFE2E8F0)

val CareyBgDark = Color(0xFF18181C)
val CareyCardDark = Color(0xFF24242A)
val CareyTextPrimaryDark = Color(0xFFF3F4F6)
val CareyTextSubDark = Color(0xFF9CA3AF)
val CareyDividerDark = Color(0xFF373740)
val CareyPillBgDark = Color(0xFF2E2E36)
val CareySegTrackDark = Color(0xFF2E2E36)

private val LightColors = lightColorScheme(
    primary = CareyIosBlue,
    onPrimary = Color.White,
    secondary = CareyAiIndigoLight,
    onSecondary = Color.White,
    background = CareyBgLight,
    onBackground = CareyTextPrimaryLight,
    surface = CareyCardLight,
    onSurface = CareyTextPrimaryLight,
    surfaceVariant = CareyPillBgLight,
    onSurfaceVariant = CareyTextSubLight,
    outlineVariant = CareyDividerLight
)

private val DarkColors = darkColorScheme(
    primary = CareyIosBlue,
    onPrimary = Color.White,
    secondary = CareyAiIndigoDark,
    onSecondary = Color(0xFF18181C),
    background = CareyBgDark,
    onBackground = CareyTextPrimaryDark,
    surface = CareyCardDark,
    onSurface = CareyTextPrimaryDark,
    surfaceVariant = CareyPillBgDark,
    onSurfaceVariant = CareyTextSubDark,
    outlineVariant = CareyDividerDark
)

private val CareyTypography = Typography(
    displaySmall = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Bold, fontSize = 26.sp),
    headlineMedium = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Bold, fontSize = 24.sp),
    headlineSmall = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Bold, fontSize = 20.sp),
    titleLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Bold, fontSize = 18.sp),
    titleMedium = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.SemiBold, fontSize = 15.sp),
    titleSmall = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.SemiBold, fontSize = 13.sp),
    bodyLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Normal, fontSize = 15.sp),
    bodyMedium = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Normal, fontSize = 13.5.sp),
    bodySmall = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Normal, fontSize = 12.sp),
    labelLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.SemiBold, fontSize = 13.sp),
    labelMedium = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Medium, fontSize = 11.5.sp),
    labelSmall = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Medium, fontSize = 10.5.sp)
)

@Composable
fun CareyClashTheme(
    themeMode: String,
    content: @Composable (isDark: Boolean) -> Unit
) {
    val darkTheme = when (themeMode) {
        "dark" -> true
        "light" -> false
        else -> isSystemInDarkTheme()
    }
    MaterialTheme(
        colorScheme = if (darkTheme) DarkColors else LightColors,
        typography = CareyTypography
    ) {
        content(darkTheme)
    }
}
