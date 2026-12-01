package nl.haltewekker.ui.ds

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType
import nl.haltewekker.ui.theme.HWTokens

/** A button inside a part: its words, an icon, what it does. */
data class DSAction(val title: String, val icon: ImageVector? = null, val run: () -> Unit)

enum class TagKind { FASTEST, SUREST, FULL, TIGHT, CANCELLED }
enum class TripRole { HERO, OPTION }

/** Tag(kind): one shape, five words ("Fastest", "Surest", "Often full", "Tight change", "Cancelled"). */
@Composable
fun DS.Tag(text: String, kind: TagKind = TagKind.FASTEST) {
    val c = this.t
    val good = kind == TagKind.FASTEST || kind == TagKind.SUREST
    val fg = if (good) c.accentSoftText else if (kind == TagKind.CANCELLED) c.danger else c.warning
    val bg = if (good) c.accentSoft else if (kind == TagKind.CANCELLED) c.dangerSoft else c.warningSoft
    Text(text, Modifier.background(bg, RoundedCornerShape(8.dp)).padding(horizontal = 7.dp, vertical = 3.dp), color = fg,
        style = DSType.caption, maxLines = 1, softWrap = false)
}

/** The legs of a trip as chips: walk › 306 › IC › walk. Wraps at large text. */
@Composable
fun DS.Legs(legs: List<DSWords.Leg>, size: ChipSize = ChipSize.M) {
    val c = this.t
    FlowRow(Modifier.clearAndSetSemantics {}, horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        legs.forEachIndexed { i, l ->
            Row(Modifier.align(Alignment.CenterVertically), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                if (i > 0) Text("›", color = c.secondary, style = DSType.footnote)
                if (l.walk) Text("Walk", color = c.secondary, style = DSType.footnote)
                else LineChip(l.line, mode = l.mode, size = size)
            }
        }
    }
}

/**
 * TripCard(trip, role, selected, tag, action). Hero: the big leave time with the main button under it ("Take this
 * trip"); option: the times, the legs and a note. TalkBack reads it in one go; the button stays its own element.
 */
@Composable
fun DS.TripCard(
    leave: String, arrive: String, modifier: Modifier = Modifier, legs: List<DSWords.Leg> = emptyList(), role: TripRole = TripRole.OPTION,
    header: String? = null, inText: String? = null, duration: String? = null, note: String? = null, change: String? = null,
    changeMinutes: Int? = null, selected: Boolean = false, tag: Pair<String, TagKind>? = null, action: DSAction? = null, onTap: (() -> Unit)? = null,
) {
    val c = this.t
    val shape = RoundedCornerShape(cardRadius)
    val words = DSWords.trip(leave, arrive, legs, change, changeMinutes, tag?.first)
    Column(modifier.fillMaxWidth().shadow(HWTokens.elevation_e2.dp.dp, shape).clip(shape).background(c.surface)
        .then(if (selected) Modifier.border(2.5.dp, c.accent, shape) else Modifier).padding(s16), verticalArrangement = Arrangement.spacedBy(s12)) {
        Column(Modifier.fillMaxWidth().then(if (onTap != null) Modifier.clickable(role = Role.Button, onClick = onTap) else Modifier)
            .clearAndSetSemantics { contentDescription = words; this.selected = selected },
            verticalArrangement = Arrangement.spacedBy(if (role == TripRole.HERO) 6.dp else s8)) {
            if (role == TripRole.HERO) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (header != null) Text(header, color = c.secondary, style = DSType.footnoteStrong, modifier = Modifier.weight(1f))
                    else Spacer(Modifier.weight(1f))
                    tag?.let { Tag(it.first, it.second) }
                }
                Text("Leave $leave", color = c.text, style = DSType.number)
                Text(listOfNotNull(inText, "there $arrive", duration).joinToString(" · "), color = c.secondary, style = DSType.sub)
                if (legs.isNotEmpty()) Box(Modifier.padding(top = 6.dp)) { Legs(legs) }
            } else {
                Row(verticalAlignment = Alignment.Bottom) {
                    Text("$leave → $arrive", color = c.text, style = DSType.title, modifier = Modifier.weight(1f))
                    duration?.let { Text(it, color = c.secondary, style = DSType.sub) }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { Legs(legs) }
                    tag?.let { Tag(it.first, it.second) }
                }
                note?.let { Text(it, color = c.secondary, style = DSType.footnote) }
            }
        }
        action?.let { Button(it.title, icon = it.icon, onClick = it.run) }
    }
}

/** TripRow(trip, selected, note, warn): one row, one button, at least 60 dp tall; a check when it's the one picked. */
@Composable
fun DS.TripRow(
    leave: String, arrive: String, modifier: Modifier = Modifier, legs: List<DSWords.Leg> = emptyList(), duration: String? = null,
    note: String? = null, warn: Boolean = false, change: String? = null, changeMinutes: Int? = null, selected: Boolean = false,
    onClick: () -> Unit = {},
) {
    val c = this.t
    Row(modifier.fillMaxWidth().heightIn(min = 60.dp).background(c.surface).clickable(role = Role.Button, onClick = onClick)
        .clearAndSetSemantics {
            contentDescription = DSWords.trip(leave, arrive, legs, change, changeMinutes) + (note?.let { ". $it" } ?: "")
            this.selected = selected; role = Role.Button
        }
        .padding(horizontal = s16, vertical = s8), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(s12)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.Bottom) {
                Text("$leave → $arrive", color = c.text, style = DSType.bodyStrong, modifier = Modifier.weight(1f))
                duration?.let { Text(it, color = c.secondary, style = DSType.sub) }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(s8), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Box(Modifier.align(Alignment.CenterVertically)) { Legs(legs, ChipSize.S) }
                note?.let { Text(it, color = if (warn) c.warning else c.secondary, style = DSType.footnote, modifier = Modifier.align(Alignment.CenterVertically)) }
            }
        }
        if (selected) Icon(Icons.Rounded.Check, null, tint = c.accentText, modifier = Modifier.size(iconM))
    }
}

/** StopRow(stop, walk, lines, when, tag): "Veghel, Bolkenplein · 305 306 · 5 min walk · leave 07:12 ›". */
@Composable
fun DS.StopRow(
    name: String, modifier: Modifier = Modifier, walk: String? = null, lines: List<DSWords.Leg> = emptyList(), leave: String? = null,
    tag: Pair<String, TagKind>? = null, onClick: () -> Unit = {},
) {
    val c = this.t
    Row(modifier.fillMaxWidth().heightIn(min = 60.dp).background(c.surface).clickable(role = Role.Button, onClick = onClick)
        .clearAndSetSemantics { contentDescription = DSWords.stop(name, walk, lines.map { it.line }, leave, tag?.first); role = Role.Button }
        .padding(horizontal = s16, vertical = s8), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(s12)) {
        Box(Modifier.size(32.dp).clip(CircleShape).background(c.surface3), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.LocationOn, null, tint = c.secondary, modifier = Modifier.size(18.dp))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(s8)) {
                Text(name, color = c.text, style = DSType.bodyStrong, maxLines = 2, modifier = Modifier.weight(1f, fill = false))
                tag?.let { Tag(it.first, it.second) }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                lines.forEach { LineChip(it.line, Modifier.align(Alignment.CenterVertically), mode = it.mode, size = ChipSize.S) }
                Text(listOfNotNull(walk, leave?.let { "leave $it" }).joinToString(" · "), color = c.secondary, style = DSType.footnote,
                    modifier = Modifier.align(Alignment.CenterVertically))
            }
        }
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = c.secondary, modifier = Modifier.size(iconM))
    }
}

/** Rows in a group: radius 20, hairline dividers between them. */
@Composable
fun DS.RowGroup(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(groupRadius)
    Column(modifier.fillMaxWidth().shadow(HWTokens.elevation_e1.dp.dp, shape).clip(shape).background(t.surface), content = content)
}

/** The hairline between two rows of a group. */
@Composable
fun DS.Divider() {
    Box(Modifier.fillMaxWidth().padding(start = s16).height(1.dp).background(t.divider))
}

