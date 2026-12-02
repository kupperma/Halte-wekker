package nl.haltewekker.ui.ds

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.HWTokens
import nl.haltewekker.ui.theme.tokenColor

enum class ChipSize { S, M, L }
enum class ChipState { LIVE, PLANNED, CANCELLED }
/** How a widget draws it: full colour, tinted (an outline in the tint) or clear (a white outline). */
enum class ChipWidget { FULL, TINTED, CLEAR }

/** The token mode for a kind of vehicle (the same choice as the pill colour, `Tokens.kind`). */
fun DS.modeOf(k: VehicleKind): DSWords.Mode = when (k) {
    VehicleKind.BUS -> DSWords.Mode.BUS
    VehicleKind.SPRINTER -> DSWords.Mode.SPRINTER
    VehicleKind.TRAM, VehicleKind.METRO -> DSWords.Mode.TRAM
    else -> DSWords.Mode.INTERCITY
}

fun DS.tokens(m: DSWords.Mode): HWTokens.Mode = when (m) {
    DSWords.Mode.BUS -> HWTokens.bus
    DSWords.Mode.INTERCITY -> HWTokens.intercity
    DSWords.Mode.SPRINTER -> HWTokens.sprinter
    DSWords.Mode.TRAM -> HWTokens.tram
    DSWords.Mode.FERRY -> HWTokens.ferry
}

/**
 * LineChip(line, mode, size, state): "306" on the bus orange, "IC" on indigo. Filled when live, an outline when planned,
 * grey and struck through when cancelled. Dark text on the bus and the sprinter (5.1:1, 5.0:1), white on the rest. It
 * never shrinks below its number (one line, no ellipsis: at large text the row around it wraps).
 */
@Composable
fun DS.LineChip(line: String, modifier: Modifier = Modifier, mode: DSWords.Mode = DSWords.Mode.BUS, size: ChipSize = ChipSize.M,
                state: ChipState = ChipState.LIVE, widget: ChipWidget = ChipWidget.FULL) {
    val c = this.t
    val tk = tokens(mode)
    val fill = tokenColor(if (c.isDark) tk.fillDark else tk.fill)
    val (font, h, v, w) = when (size) {
        ChipSize.S -> listOf(11f, 5f, 1f, 26f)
        ChipSize.M -> listOf(13f, 7f, 3f, 34f)
        ChipSize.L -> listOf(17f, 8f, 4f, 44f)
    }
    val shape = RoundedCornerShape(pillRadius)
    val (fg, bgMod) = when {
        widget == ChipWidget.TINTED -> c.text to Modifier.border(1.5.dp, c.text, shape)
        widget == ChipWidget.CLEAR -> Color.White to Modifier.border(1.5.dp, Color.White, shape)
        state == ChipState.PLANNED -> c.text to Modifier.border(1.5.dp, fill, shape)
        state == ChipState.CANCELLED -> c.secondary to Modifier.background(c.surface3, shape)
        else -> tokenColor(tk.text) to Modifier.background(fill, shape)
    }
    Text(DSWords.chipText(line, mode),
        modifier.then(bgMod).defaultMinSize(minWidth = w.dp).padding(horizontal = h.dp, vertical = v.dp)
            .clearAndSetSemantics { contentDescription = DSWords.chip(line, mode, state.name.lowercase()) },
        color = fg, maxLines = 1, softWrap = false, textAlign = TextAlign.Center,
        style = TextStyle(fontSize = font.sp, fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum",
            textDecoration = if (state == ChipState.CANCELLED) TextDecoration.LineThrough else null))
}
