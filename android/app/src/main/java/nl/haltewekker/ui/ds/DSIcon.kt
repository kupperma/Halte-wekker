package nl.haltewekker.ui.ds

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import nl.haltewekker.R
import nl.haltewekker.ui.theme.DS

/** (0.20.0) The bundled Material Symbols Rounded cut (weight 600, tools/fonts): outlined and filled. */
private val symbolsLine = FontFamily(Font(R.font.symbols_rounded_line))
private val symbolsFill = FontFamily(Font(R.font.symbols_rounded_fill))

/** True when the bundled cut has a glyph for this SF Symbol name (".fill" or not). */
fun DS.hasSymbol(name: String): Boolean = DSSymbols.codes.containsKey(name.removeSuffix(".fill"))

/**
 * Symbol(name): an icon by iOS's SF Symbol name ("bus.fill", "chevron.right"), drawn from Material Symbols Rounded at
 * weight 600, the same icon and the same place as on iOS (plan: one icon set, one weight). A name ending in ".fill"
 * draws the filled glyph. `label`: what TalkBack says (none: the icon is decoration and is skipped).
 */
@Composable
fun DS.Symbol(name: String, modifier: Modifier = Modifier, size: Dp = iconM, tint: Color = Color.Unspecified, fill: Boolean = false,
              label: String? = null) {
    val filled = fill || name.endsWith(".fill")
    val code = DSSymbols.codes[name.removeSuffix(".fill")] ?: DSSymbols.codes.getValue("questionmark.circle")
    val c = if (tint == Color.Unspecified) LocalContentColor.current.takeIf { it != Color.Unspecified } ?: t.text else tint
    // the glyph's em is the icon's size, whatever the font size setting (the text around it grows; the icon's box too,
    // a little, as SF Symbols do: up to 1.3×)
    val d = LocalDensity.current
    val grow = d.fontScale.coerceIn(1f, 1.3f)
    val px = size * grow
    val fs = (px.value / d.fontScale).sp
    Box(modifier.size(px).then(if (label != null) Modifier.semantics { contentDescription = label } else Modifier.clearAndSetSemantics {}),
        contentAlignment = Alignment.Center) {
        Text(String(Character.toChars(code)), color = c, style = TextStyle(fontFamily = if (filled) symbolsFill else symbolsLine,
            fontSize = fs, lineHeight = fs, platformStyle = PlatformTextStyle(includeFontPadding = false),
            lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.Both)))
    }
}
