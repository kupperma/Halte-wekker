package nl.haltewekker.ui.ds

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import nl.haltewekker.ui.HoldButton
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType
import nl.haltewekker.ui.theme.HWTokens

// (0.11.0, iOS 0.44.0, overhaul phase 1) The DS library: one set of parts with the same names and props as iOS
// (ios/App/DS), called as DS.Button, DS.LineChip… Every part: a hit area of at least 44 dp, AA text in light and dark,
// font scaling without cutting numbers, and the TalkBack words from `DSWords` (docs/ds-label-vectors.json).

enum class ButtonKind { PRIMARY, SECONDARY, TEXT, DANGER, ROUND }
enum class ButtonSize { REGULAR, SMALL }
enum class ButtonState { ENABLED, DISABLED, LOADING }

/** The token press: a short squash (0.97, 120 ms) while a finger is down. */
@Composable
fun Modifier.dsPress(source: MutableInteractionSource): Modifier {
    val pressed by source.collectIsPressedAsState()
    val s by animateFloatAsState(if (pressed) HWTokens.motion_press.scale else 1f, tween(HWTokens.motion_press.ms), label = "press")
    return this.graphicsLayer { scaleX = s; scaleY = s }
}

/**
 * Button(kind, size, icon, state, hold). One primary per screen: the trip's main action ("Take this trip"). Regular is
 * 56 dp tall, small 44; round is a 44 dp circle with only its icon (its title is what TalkBack says). `hold`: hold to
 * confirm for that many seconds. `fill`: another fill for a primary (kept for the old BigButton's callers).
 */
@Composable
fun DS.Button(
    title: String, modifier: Modifier = Modifier, kind: ButtonKind = ButtonKind.PRIMARY, size: ButtonSize = ButtonSize.REGULAR,
    icon: ImageVector? = null, state: ButtonState = ButtonState.ENABLED, hold: Float? = null, full: Boolean? = null, lines: Int = 1,
    tint: Color? = null, fill: Color? = null, onClick: () -> Unit,
) {
    if (hold != null && kind != ButtonKind.ROUND) {
        Box(modifier.semantics { contentDescription = DSWords.hold(title) }) { HoldButton(title, hold, onClick) }
        return
    }
    val c = this.t
    val enabled = state == ButtonState.ENABLED
    val fg = when {
        state == ButtonState.DISABLED -> c.secondary
        tint != null -> tint
        kind == ButtonKind.PRIMARY -> Color.White
        kind == ButtonKind.TEXT -> c.accentText
        kind == ButtonKind.DANGER -> c.danger
        else -> c.text
    }
    val bg = when {
        state == ButtonState.DISABLED -> if (kind == ButtonKind.TEXT) Color.Transparent else c.surface3
        kind == ButtonKind.PRIMARY -> fill ?: c.accent
        kind == ButtonKind.SECONDARY -> c.surface3
        kind == ButtonKind.DANGER -> c.dangerSoft
        kind == ButtonKind.ROUND -> c.surface
        else -> Color.Transparent
    }
    val source = remember { MutableInteractionSource() }
    if (kind == ButtonKind.ROUND) {
        Box(modifier.size(hit).dsPress(source).shadow(HWTokens.elevation_e1.dp.dp, CircleShape).clip(CircleShape).background(bg)
            .clickable(source, indication = androidx.compose.material3.ripple(), enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = title }, contentAlignment = Alignment.Center) {
            if (icon != null) Icon(icon, null, tint = fg, modifier = Modifier.size(iconM))
        }
        return
    }
    val small = size == ButtonSize.SMALL
    val fills = full ?: (!small && kind != ButtonKind.TEXT)
    Row(
        (if (fills) modifier.fillMaxWidth() else modifier).sizeIn(minWidth = hit, minHeight = if (small) hit else cta).dsPress(source)
            .then(if (kind == ButtonKind.PRIMARY && enabled) Modifier.shadow(6.dp, CircleShape, ambientColor = bg, spotColor = bg) else Modifier)
            .clip(CircleShape).background(bg)
            .clickable(source, indication = androidx.compose.material3.ripple(), enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { if (state == ButtonState.LOADING) stateDescription = "Loading" }
            .alpha(if (state == ButtonState.DISABLED) 0.55f else 1f)
            .padding(horizontal = if (small) s16 else s20, vertical = if (lines > 1) 6.dp else 0.dp),
        horizontalArrangement = Arrangement.spacedBy(s8, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (state == ButtonState.LOADING) CircularProgressIndicator(Modifier.size(16.dp), color = fg, strokeWidth = 2.5.dp)
        else if (icon != null) Icon(icon, null, tint = fg, modifier = Modifier.size(if (small) 18.dp else iconM))
        Text(title, color = fg, style = if (small) DSType.subStrong else DSType.bodyStrong, textAlign = TextAlign.Center,
            maxLines = lines, overflow = TextOverflow.Ellipsis)
    }
}
