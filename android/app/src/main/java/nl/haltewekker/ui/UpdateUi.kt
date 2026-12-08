package nl.haltewekker.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import nl.haltewekker.core.UpdateCheck
import nl.haltewekker.data.UpdateStore
import nl.haltewekker.ui.ds.Symbol
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType

private val tabular = TextStyle(fontFeatureSettings = "tnum")

/**
 * (0.21.12, iOS 0.54.10 `UpdateBanner`) The home's calm update banner: "New version 0.21.12", Update (Obtainium, or
 * the release page), × to hide it for that version. A row among the home's cards (as works on your route), never a
 * pop-up over what you're doing.
 */
@Composable
fun UpdateBanner() {
    val c = LocalContext.current
    val latest by UpdateStore.latest.collectAsState()
    val dismissed by UpdateStore.dismissed.collectAsState()
    val words = UpdateCheck.banner(UpdateStore.current, latest, dismissed) ?: return
    val shape = RoundedCornerShape(DS.chipRadius)
    Row(Modifier.fillMaxWidth().shadow(8.dp, shape).clip(shape).background(DS.t.surface).padding(start = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        DS.Symbol("arrow.clockwise", size = 22.dp, tint = DS.t.accentText)
        Text(words, Modifier.weight(1f).padding(vertical = 10.dp), color = DS.t.text, style = DSType.subStrong.merge(tabular))
        Box(Modifier.sizeIn(minWidth = DS.hit, minHeight = DS.hit).clickable(role = Role.Button) { UpdateStore.update(c) }
            .semantics { contentDescription = "Update to $latest" }.padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
            Text("Update", color = DS.t.accentText, style = DSType.subStrong)
        }
        Box(Modifier.size(DS.hit).clickable(role = Role.Button) { UpdateStore.dismiss(c) }.semantics { contentDescription = "Not now" },
            contentAlignment = Alignment.Center) {
            DS.Symbol("xmark", size = 14.dp, tint = DS.t.secondary)
        }
    }
}

/** (0.21.12) You › About: "You're on 0.21.11 · newest 0.21.12", and Update when there's a newer one. */
@Composable
fun UpdateAboutLine() {
    val c = LocalContext.current
    val latest by UpdateStore.latest.collectAsState()
    Text(UpdateCheck.aboutLine(UpdateStore.current, latest), color = DS.t.text, style = DSType.sub.merge(tabular))
    val l = latest
    if (l != null && UpdateCheck.newer(l, UpdateStore.current)) QuietButton("Update to $l") { UpdateStore.update(c) }
}
