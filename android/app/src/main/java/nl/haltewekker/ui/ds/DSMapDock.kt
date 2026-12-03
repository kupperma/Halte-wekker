package nl.haltewekker.ui.ds

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType
import nl.haltewekker.ui.theme.HWTokens

enum class MapCardKind { STOP, VEHICLE, FRIEND }

/** MapCard(stop | vehicle | friend, lines, leave, arrive): the small card beside a pin. A button, read before its pin. */
@Composable
fun DS.MapCard(main: String, modifier: Modifier = Modifier, kind: MapCardKind = MapCardKind.STOP, lines: List<DSWords.Leg> = emptyList(),
               title: String? = null, sub: String? = null, onClick: () -> Unit = {}) {
    val c = this.t
    val shape = RoundedCornerShape(14.dp)
    val words = listOfNotNull(if (lines.isEmpty()) null else DSWords.list(lines.map { DSWords.chip(it.line, it.mode) }), title, main, sub).joinToString(", ")
    Column(modifier.sizeIn(minWidth = hit, minHeight = hit).shadow(HWTokens.elevation_e1.dp.dp, shape).clip(shape).background(c.surface)
        .clickable(role = Role.Button, onClick = onClick).clearAndSetSemantics { contentDescription = words; role = Role.Button; traversalIndex = -1f }
        .padding(horizontal = 10.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
            lines.forEach { LineChip(it.line, mode = it.mode, size = ChipSize.S) }
            title?.let { Text(it, color = c.text, style = DSType.subStrong, maxLines = 1) }
        }
        Text(main, color = if (kind == MapCardKind.STOP) c.text else c.secondary, style = if (kind == MapCardKind.STOP) DSType.footnoteStrong else DSType.footnote)
        sub?.let { Text(it, color = c.secondary, style = DSType.footnote) }
    }
}

enum class DockTone { PLAIN, FILL }

/**
 * Dock(state, the trip; open, onIt, takeNext, clear): the bar the trip you picked lives in (0.10.26's trip dock,
 * `TripDockBar`, draws itself in this). Radius 22, a handle, × to clear, elevation e3. What it says and does stays the
 * dock's (`TripDock`); this is only its shape. `modifier` goes outside the card (its margins, its drag).
 */
@Composable
fun DS.Dock(
    modifier: Modifier = Modifier, tone: DockTone = DockTone.PLAIN, clearLabel: String = "Clear this trip. This stops the watching.",
    onClear: (() -> Unit)? = null, main: @Composable RowScope.() -> Unit, control: @Composable () -> Unit = {},
    extra: @Composable ColumnScope.() -> Unit = {},
) {
    val c = this.t
    val shape = RoundedCornerShape(dockRadius)
    val ink = if (tone == DockTone.FILL) Color.White else c.secondary
    Box(modifier.shadow(HWTokens.elevation_e3.dp.dp, shape).clip(shape).background(if (tone == DockTone.FILL) c.accent else c.surface)) {
        Column(Modifier.fillMaxWidth().padding(start = 14.dp, end = 2.dp, top = 8.dp, bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                main()
                control()
                onClear?.let {
                    IconButton(onClick = it, modifier = Modifier.size(hit)) { Symbol("xmark", size = 18.dp, tint = ink, label = clearLabel) }
                }
            }
            extra()
        }
        // the handle: over the card's top edge, not taking a line of its own
        Box(Modifier.align(Alignment.TopCenter).padding(top = 4.dp).width(36.dp).height(4.dp).clip(CircleShape).background(ink.copy(alpha = 0.4f))
            .clearAndSetSemantics {})
    }
}

/** The dock's own pill button ("I'm on it", "Take 07:42"): inside a 44 dp hit area. */
@Composable
fun DS.DockPill(title: String, tone: DockTone = DockTone.PLAIN, onClick: () -> Unit) {
    val c = this.t
    Text(title, Modifier.heightIn(min = hit).clip(CircleShape).background(if (tone == DockTone.FILL) Color.White else c.accent)
        .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp, vertical = 12.dp),
        color = if (tone == DockTone.FILL) c.accent else Color.White, style = DSType.subStrong, maxLines = 1)
}
