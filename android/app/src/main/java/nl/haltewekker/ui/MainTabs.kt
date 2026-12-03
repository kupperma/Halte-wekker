package nl.haltewekker.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.tappableElement
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import nl.haltewekker.core.NavCore
import nl.haltewekker.friends.FriendStore
import nl.haltewekker.ui.ds.Symbol
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType

/**
 * (0.13.0, iOS 0.46.0 `MainTabs`) The three tabs at the bottom, Trips, Friends and You, the same on both phones. The dock
 * sits above this bar on every tab. Tapping the tab you're on goes back to its top (`NavCore`).
 *
 * (0.20.0) Drawn like iOS's tab bar, not Material's: 49 dp high, the surface with a hairline on top, the SF icons
 * (map, person.2, person.crop.circle; filled when picked) over a small label, the picked one in the accent, no pill.
 * Its surface runs down under Android's own bar (the gesture pill or the back, home and recents buttons), as iOS's
 * runs under the home indicator; the items stay above it.
 */
@Composable
fun MainTabBar(selected: NavCore.Tab, onSelect: (NavCore.Tab) -> Unit) {
    val book by FriendStore.book.collectAsState()
    val unread by FriendStore.unread.collectAsState()
    val waiting = FriendStore.badge(book, unread)
    val c = DS.t
    val off = if (c.isDark) c.secondary else c.legQuiet
    Column(Modifier.fillMaxWidth().background(c.surface)) {
        Box(Modifier.fillMaxWidth().height(0.5.dp).background(c.divider))
        // Android's own bar: its inset, and never less than the buttons' 48 dp with the back, home and recents buttons
        // (some phones and emulators report the gesture pill's inset there for a moment after the mode changes)
        val ctx = androidx.compose.ui.platform.LocalContext.current
        val buttons = androidx.compose.runtime.remember {
            try { android.provider.Settings.Secure.getInt(ctx.contentResolver, "navigation_mode", 2) != 2 } catch (_: Exception) { false }
        }
        val d = androidx.compose.ui.platform.LocalDensity.current
        val inset = with(d) { WindowInsets.navigationBars.union(WindowInsets.tappableElement).getBottom(d).toDp() }
        val bottom = if (buttons) maxOf(inset, 48.dp) else inset
        Row(Modifier.fillMaxWidth().padding(bottom = bottom).heightIn(min = 49.dp),
            verticalAlignment = Alignment.CenterVertically) {
            for (t in NavCore.Tab.values()) {
                val title = when (t) { NavCore.Tab.TRIPS -> "Trips"; NavCore.Tab.FRIENDS -> "Friends"; NavCore.Tab.YOU -> "You" }
                val label = if (t == NavCore.Tab.FRIENDS && waiting > 0) "Friends, $waiting new" else title
                val on = t == selected
                val tint = if (on) c.accentText else off
                Column(Modifier.weight(1f).heightIn(min = 49.dp)
                    .clickable(remember { MutableInteractionSource() }, indication = null, role = Role.Tab) { onSelect(t) }
                    .semantics { contentDescription = label; this.selected = on; role = Role.Tab }
                    .padding(top = 6.dp, bottom = 4.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically)) {
                    Box {
                        DS.Symbol(icon(t), size = 26.dp, tint = tint, fill = on)
                        if (t == NavCore.Tab.FRIENDS && waiting > 0) Box(Modifier.align(Alignment.TopEnd).offset(x = 10.dp, y = (-4).dp)
                            .sizeIn(minWidth = 18.dp, minHeight = 18.dp).clip(CircleShape).background(c.danger).padding(horizontal = 5.dp),
                            contentAlignment = Alignment.Center) {
                            Text("$waiting", color = Color.White, style = DSType.caption.copy(fontSize = 12.sp, lineHeight = 14.sp))
                        }
                    }
                    Text(title, color = tint, maxLines = 1, textAlign = TextAlign.Center,
                        style = DSType.caption.copy(fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.1.sp))
                }
            }
        }
    }
}

private fun icon(t: NavCore.Tab): String = when (t) {
    NavCore.Tab.TRIPS -> "map"
    NavCore.Tab.FRIENDS -> "person.2"
    NavCore.Tab.YOU -> "person.crop.circle"
}
