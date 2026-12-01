package nl.haltewekker.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import nl.haltewekker.core.NavCore
import nl.haltewekker.friends.FriendStore
import nl.haltewekker.ui.theme.DS

/**
 * (0.13.0, iOS 0.46.0 `MainTabs`) The three tabs at the bottom, Trips, Friends and You, the same on both phones. The dock
 * sits above this bar on every tab. Tapping the tab you're on goes back to its top (`NavCore`).
 */
@Composable
fun MainTabBar(selected: NavCore.Tab, onSelect: (NavCore.Tab) -> Unit) {
    val book by FriendStore.book.collectAsState()
    val unread by FriendStore.unread.collectAsState()
    val waiting = FriendStore.badge(book, unread)
    NavigationBar(containerColor = DS.t.surface) {
        for (t in NavCore.Tab.values()) {
            val title = when (t) { NavCore.Tab.TRIPS -> "Trips"; NavCore.Tab.FRIENDS -> "Friends"; NavCore.Tab.YOU -> "You" }
            val label = if (t == NavCore.Tab.FRIENDS && waiting > 0) "Friends, $waiting new" else title
            NavigationBarItem(selected = t == selected, onClick = { onSelect(t) },
                icon = {
                    BadgedBox(badge = { if (t == NavCore.Tab.FRIENDS && waiting > 0) Badge { Text("$waiting") } }) {
                        Icon(icon(t), null)
                    }
                },
                label = { Text(title, maxLines = 1) },
                modifier = Modifier.semantics { contentDescription = label },
                colors = NavigationBarItemDefaults.colors(selectedIconColor = DS.t.accentText, selectedTextColor = DS.t.accentText,
                    indicatorColor = DS.t.accentSoft, unselectedIconColor = DS.t.secondary, unselectedTextColor = DS.t.secondary))
        }
    }
}

private fun icon(t: NavCore.Tab): ImageVector = when (t) {
    NavCore.Tab.TRIPS -> SettingsIcons.map
    NavCore.Tab.FRIENDS -> SettingsIcons.friends
    NavCore.Tab.YOU -> Icons.Outlined.AccountCircle
}
