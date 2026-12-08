package nl.haltewekker.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.material3.Typography
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.R
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily

/** A token colour (0xRRGGBB, from design/tokens.json via `HWTokens`), opaque. */
fun tokenColor(v: Long): Color = Color(0xFF000000L or v)

/**
 * The new look's tokens, light and dark: (0.11.0) built from the one token file (design/tokens.json → `HWTokens`,
 * Tokens.kt), the same values as iOS `DS`.
 */
@Immutable
data class Tokens(
    val text: Color, val secondary: Color, val surface: Color, val surface2: Color, val surface3: Color, val divider: Color,
    val accent: Color, val accentText: Color, val accentSoft: Color, val accentSoftText: Color, val warning: Color,
    val page: Color, val legQuiet: Color, val tram: Color,
    val warningSoft: Color = Color.Unspecified, val danger: Color = Color.Unspecified, val dangerSoft: Color = Color.Unspecified,
    val toast: Color = Color.Unspecified, val onToast: Color = Color.Unspecified, val toastAction: Color = Color.Unspecified,
    val ferry: Color = Color.Unspecified, val isDark: Boolean = false,
) {
    companion object {
        val bus = tokenColor(HWTokens.bus.fill)
        /** (0.21.23) Every NS train, intercity and sprinter alike: NS blue #0A93B5, the one train token
         *  (`HWTokens.train`). The intercity was indigo; NS's own blue is what people know trains by. */
        val train = tokenColor(HWTokens.train.fill)
        val onAccent = tokenColor(HWTokens.light.onAccent)

        private fun of(p: HWTokens.Palette, dark: Boolean) = Tokens(
            text = tokenColor(p.text), secondary = tokenColor(p.secondary), surface = tokenColor(p.surface), surface2 = tokenColor(p.surface2),
            surface3 = tokenColor(p.surface3), divider = tokenColor(p.divider), accent = tokenColor(p.accent), accentText = tokenColor(p.accentText),
            accentSoft = tokenColor(p.accentSoft), accentSoftText = tokenColor(p.accentSoftText), warning = tokenColor(p.warning),
            page = tokenColor(p.page), legQuiet = tokenColor(p.legQuiet),
            tram = tokenColor(if (dark) HWTokens.tram.fillDark else HWTokens.tram.fill),
            warningSoft = tokenColor(p.warningSoft), danger = tokenColor(p.danger), dangerSoft = tokenColor(p.dangerSoft),
            toast = tokenColor(p.toast), onToast = tokenColor(p.onToast), toastAction = tokenColor(p.toastAction),
            ferry = tokenColor(if (dark) HWTokens.ferry.fillDark else HWTokens.ferry.fill), isDark = dark,
        )
        /** (0.11.0) The text on a pill drawn in a mode's fill (an ARGB the map code passes): dark on bus and sprinter. */
        fun onFill(argb: Int): Color {
            val rgb = argb.toLong() and 0xFFFFFFL
            val m = HWTokens.modes.values.firstOrNull { it.fill == rgb || it.fillDark == rgb }
            return tokenColor(m?.text ?: HWTokens.light.onAccent)
        }
        val light = of(HWTokens.light, false)
        val dark = of(HWTokens.dark, true)
    }

    /** The pill colour for a kind of vehicle (set C1: the bus orange, every train NS blue, 0.21.23). */
    fun kind(k: VehicleKind): Color = when (k) {
        VehicleKind.BUS -> bus
        VehicleKind.TRAM, VehicleKind.METRO -> tram
        else -> train
    }

    /** (0.11.0) The text on a kind's pill: dark on the bus orange and the sprinter cyan (5.1:1, 5.0:1), white on the rest. */
    fun onKind(k: VehicleKind): Color = when (k) {
        VehicleKind.BUS -> tokenColor(HWTokens.bus.text)
        VehicleKind.TRAM, VehicleKind.METRO -> tokenColor(HWTokens.tram.text)
        else -> tokenColor(HWTokens.train.text)
    }
}

val LocalTokens = staticCompositionLocalOf { Tokens.light }

object DS {
    val cardRadius = HWTokens.radius_card.dp
    val chipRadius = HWTokens.radius_group.dp
    val groupRadius = HWTokens.radius_group.dp
    val dockRadius = HWTokens.radius_dock.dp
    val fieldRadius = HWTokens.radius_field.dp
    val pillRadius = HWTokens.radius_pill.dp
    val sheetRadius = HWTokens.radius_sheet.dp
    /** The side margin (0.11.0: 12 → 16). */
    val edge = HWTokens.space_edge.dp
    val hit = HWTokens.space_hit.dp
    val cta = HWTokens.space_cta.dp
    val s4 = HWTokens.space_s4.dp
    val s8 = HWTokens.space_s8.dp
    val s12 = HWTokens.space_s12.dp
    val s16 = HWTokens.space_s16.dp
    val s20 = HWTokens.space_s20.dp
    val s24 = HWTokens.space_s24.dp
    val s32 = HWTokens.space_s32.dp
    val iconS = HWTokens.icon_s.dp
    val iconM = HWTokens.icon_m.dp
    val iconL = HWTokens.icon_l.dp
    val t: Tokens @Composable get() = LocalTokens.current
}

/**
 * (0.20.0) The app's face: Inter (SIL OFL, bundled, tools/fonts), the closest free face to iOS's SF Pro, so the type
 * reads the same on both phones; Roboto's wider letters and Material's loose tracking made Android look like another app.
 */
val HWFont = FontFamily(
    Font(R.font.inter_400, FontWeight.Normal), Font(R.font.inter_500, FontWeight.Medium),
    Font(R.font.inter_600, FontWeight.SemiBold), Font(R.font.inter_700, FontWeight.Bold),
)

/** (0.20.0) Inter's own tracking by size (its "dynamic metrics"), the way SF tightens with size: -0.2 sp at 17, -0.6 at 28. */
fun tracking(size: Float): androidx.compose.ui.unit.TextUnit =
    ((-0.0223f + 0.185f * kotlin.math.exp(-0.1745f * size)) * size).sp

/** (0.11.0) A type token as a text style (sp, so it follows the font size setting; tabular numbers on). */
fun typeStyle(s: HWTokens.TypeStyle): TextStyle = TextStyle(
    fontFamily = HWFont, fontSize = s.size.sp, lineHeight = s.line.sp, letterSpacing = tracking(s.size),
    fontWeight = when (s.weight) { "bold" -> FontWeight.Bold; "semibold" -> FontWeight.SemiBold; else -> FontWeight.Normal },
    fontFeatureSettings = "tnum",
    platformStyle = androidx.compose.ui.text.PlatformTextStyle(includeFontPadding = false),
)

/** The type scale (design/tokens.json): the same names as iOS `DS`. */
object DSType {
    val largeTitle = typeStyle(HWTokens.type_largeTitle)
    val title = typeStyle(HWTokens.type_title)
    val headline = typeStyle(HWTokens.type_headline)
    val body = typeStyle(HWTokens.type_body)
    val bodyStrong = typeStyle(HWTokens.type_bodyStrong)
    val sub = typeStyle(HWTokens.type_sub)
    val subStrong = typeStyle(HWTokens.type_subStrong)
    val footnote = typeStyle(HWTokens.type_footnote)
    val footnoteStrong = typeStyle(HWTokens.type_footnoteStrong)
    val caption = typeStyle(HWTokens.type_caption)
    val number = typeStyle(HWTokens.type_number)
}

@Composable
fun HaltewekkerTheme(content: @Composable () -> Unit) {
    val darkMode = isSystemInDarkTheme()
    val t = if (darkMode) Tokens.dark else Tokens.light
    val scheme = if (darkMode) darkColorScheme(
        primary = t.accentText, onPrimary = Color(0xFF00281A), primaryContainer = t.accentSoft, onPrimaryContainer = t.accentSoftText,
        secondary = t.secondary, background = t.page, onBackground = t.text, surface = t.surface, onSurface = t.text,
        surfaceVariant = t.surface2, onSurfaceVariant = t.secondary, surfaceContainer = t.surface2, surfaceContainerHigh = t.surface3,
        outline = t.divider, outlineVariant = t.divider, error = t.danger, onError = Color.White, errorContainer = t.dangerSoft, onErrorContainer = t.danger,
        // (0.20.0) the roles Material's own parts read, all from the tokens (no Material lilac on a chip, no tonal tint
        // over a dialog): a picked chip is the accent's soft fill, dialogs and menus the surface
        secondaryContainer = t.accentSoft, onSecondaryContainer = t.accentSoftText, tertiary = t.accentText, onTertiary = Color.White,
        tertiaryContainer = t.accentSoft, onTertiaryContainer = t.accentSoftText, onSecondary = Color.White,
        surfaceContainerLowest = t.surface, surfaceContainerLow = t.surface, surfaceContainerHighest = t.surface3,
        surfaceBright = t.surface, surfaceDim = t.page, surfaceTint = Color.Transparent,
        inverseSurface = t.toast, inverseOnSurface = t.onToast, inversePrimary = t.toastAction, scrim = Color.Black,
    ) else lightColorScheme(
        primary = t.accent, onPrimary = Color.White, primaryContainer = t.accentSoft, onPrimaryContainer = t.accentSoftText,
        secondary = t.secondary, background = t.page, onBackground = t.text, surface = t.surface, onSurface = t.text,
        surfaceVariant = t.surface2, onSurfaceVariant = t.secondary, surfaceContainer = t.surface2, surfaceContainerHigh = t.surface3,
        outline = t.divider, outlineVariant = t.divider, error = t.danger, onError = Color.White, errorContainer = t.dangerSoft, onErrorContainer = t.danger,
        // (0.20.0) the roles Material's own parts read, all from the tokens (no Material lilac on a chip, no tonal tint
        // over a dialog): a picked chip is the accent's soft fill, dialogs and menus the surface
        secondaryContainer = t.accentSoft, onSecondaryContainer = t.accentSoftText, tertiary = t.accentText, onTertiary = Color.White,
        tertiaryContainer = t.accentSoft, onTertiaryContainer = t.accentSoftText, onSecondary = Color.White,
        surfaceContainerLowest = t.surface, surfaceContainerLow = t.surface, surfaceContainerHighest = t.surface3,
        surfaceBright = t.surface, surfaceDim = t.page, surfaceTint = Color.Transparent,
        inverseSurface = t.toast, inverseOnSurface = t.onToast, inversePrimary = t.toastAction, scrim = Color.Black,
    )
    // (0.20.0) every Material type role is an iOS text style (the same sizes and weights, Inter): a plain Text is body
    // 17, bodySmall the footnote 13, titleLarge the title 22, and so on (0.11.0 only moved bodySmall to 13)
    val typography = Typography(
        displayLarge = DSType.number, displayMedium = DSType.number, displaySmall = DSType.number,
        headlineLarge = DSType.largeTitle, headlineMedium = DSType.largeTitle, headlineSmall = DSType.title,
        titleLarge = DSType.title, titleMedium = DSType.headline, titleSmall = DSType.subStrong,
        bodyLarge = DSType.body, bodyMedium = DSType.sub, bodySmall = DSType.footnote,
        labelLarge = DSType.subStrong, labelMedium = DSType.footnoteStrong, labelSmall = DSType.caption,
    )
    val shapes = Shapes(
        extraSmall = RoundedCornerShape(10.dp), small = RoundedCornerShape(DS.fieldRadius), medium = RoundedCornerShape(DS.chipRadius),
        large = RoundedCornerShape(DS.cardRadius), extraLarge = RoundedCornerShape(DS.sheetRadius),
    )
    CompositionLocalProvider(LocalTokens provides t) {
        MaterialTheme(colorScheme = scheme, typography = typography, shapes = shapes, content = content)
    }
}
