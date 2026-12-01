package nl.haltewekker.ui.ds

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType

/** Section(title, action): a heading with a quiet action on the right ("See all"). A heading for TalkBack. */
@Composable
fun DS.Section(title: String, modifier: Modifier = Modifier, action: DSAction? = null) {
    val c = this.t
    Row(modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = c.text, style = DSType.title, modifier = Modifier.weight(1f).semantics { heading() })
        action?.let {
            Box(Modifier.heightIn(min = hit).clickable(role = Role.Button, onClick = it.run).padding(horizontal = 4.dp), contentAlignment = Alignment.Center) {
                Text(it.title, color = c.accentText, style = DSType.subStrong)
            }
        }
    }
}

/**
 * Segmented(options, selected): a track of options, the picked one raised. Each option is a button with the selected
 * state; at large font sizes (1.5× and up) the options stack instead of cutting their words.
 */
@Composable
fun DS.Segmented(options: List<String>, selected: Int, modifier: Modifier = Modifier, onSelect: (Int) -> Unit) {
    val c = this.t
    val stack = LocalConfiguration.current.fontScale >= 1.5f
    val item: @Composable (Int, String, Modifier) -> Unit = { i, o, m ->
        val on = i == selected
        Box(m.heightIn(min = hit).then(if (on) Modifier.shadow(1.dp, RoundedCornerShape(9.dp)).clip(RoundedCornerShape(9.dp)).background(c.surface) else Modifier)
            .clickable(role = Role.Button) { onSelect(i) }
            .semantics { contentDescription = DSWords.segment(o, i, options.size); this.selected = on }
            .padding(horizontal = s8), contentAlignment = Alignment.Center) {
            Text(o, color = if (on) c.text else c.secondary, style = DSType.subStrong, textAlign = TextAlign.Center, maxLines = 2)
        }
    }
    val track = modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(c.surface3).padding(3.dp)
    if (stack) Column(track, verticalArrangement = Arrangement.spacedBy(2.dp)) { options.forEachIndexed { i, o -> item(i, o, Modifier.fillMaxWidth()) } }
    else Row(track, horizontalArrangement = Arrangement.spacedBy(2.dp)) { options.forEachIndexed { i, o -> item(i, o, Modifier.weight(1f)) } }
}

enum class SheetDetent { PEEK, HALF, LARGE }

/**
 * Sheet(detents, title, back, close, dock inset): what's inside a sheet. A sheet never opens a sheet: it pushes inside
 * itself with ‹ (`onBack`). The handle is hidden from TalkBack; close is a labelled ×; Android back goes back inside
 * the sheet first, then closes it. Keep the dock in its bottom inset with `dockInset`.
 */
@Composable
fun DS.Sheet(
    modifier: Modifier = Modifier, title: String? = null, onBack: (() -> Unit)? = null, onClose: (() -> Unit)? = null,
    dockInset: androidx.compose.ui.unit.Dp = 0.dp, content: @Composable ColumnScope.() -> Unit,
) {
    val c = this.t
    if (onBack != null || onClose != null) BackHandler { (onBack ?: onClose)?.invoke() }
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(topStart = sheetRadius, topEnd = sheetRadius)).background(c.surface)
        .padding(start = s16, end = s16, bottom = dockInset), verticalArrangement = Arrangement.spacedBy(s12)) {
        Box(Modifier.fillMaxWidth().padding(top = 6.dp).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
            Box(Modifier.width(36.dp).height(5.dp).clip(CircleShape).background(c.secondary.copy(alpha = 0.45f)))
        }
        if (title != null || onBack != null || onClose != null) Row(verticalAlignment = Alignment.CenterVertically) {
            onBack?.let {
                Box(Modifier.size(hit).clickable(role = Role.Button, onClick = it).semantics { contentDescription = "Back" }, contentAlignment = Alignment.Center) {
                    Icon(Icons.AutoMirrored.Rounded.ArrowBack, null, tint = c.text, modifier = Modifier.size(iconM))
                }
            }
            if (title != null) Text(title, color = c.text, style = DSType.title, modifier = Modifier.weight(1f).semantics { heading() })
            else Spacer(Modifier.weight(1f))
            onClose?.let {
                Box(Modifier.size(hit).clickable(role = Role.Button, onClick = it).semantics { contentDescription = "Close" }, contentAlignment = Alignment.Center) {
                    Box(Modifier.size(32.dp).clip(CircleShape).background(c.surface3), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.Close, null, tint = c.secondary, modifier = Modifier.size(iconS))
                    }
                }
            }
        }
        content()
    }
}
