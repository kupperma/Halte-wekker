package nl.haltewekker.ui.ds

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.ScrollState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType
import nl.haltewekker.ui.theme.tracking

// (0.20.0) A page the way iOS's NavigationStack draws one, so a tab's top and every page pushed in it look the same on
// both phones: a 44 dp bar with "‹ Back" in the accent and the title in its middle once the large title has scrolled
// away, the large title (34, bold) at the top of what scrolls, then the page's groups on the page colour.

/** (0.20.0) Inside a page (`NavPage`): cards draw flat, as iOS's grouped lists. */
val LocalOnPage = androidx.compose.runtime.staticCompositionLocalOf { false }

/** iOS's navigation large title (34 bold), a little larger than the DS large title (28) used inside cards. */
val navLargeTitle = DSType.largeTitle.copy(fontSize = 34.sp, lineHeight = 41.sp, letterSpacing = tracking(34f))

/**
 * NavPage(title, back): a tab's top (no `onBack`) or a page pushed in it. `backTitle`: the page it goes back to ("You").
 * `large`: the large title (iOS `.large`); off for pages iOS draws with an inline title only. `actions`: the bar's right
 * side (a text button, an icon). `scroll`: off for a page that scrolls itself (a list, a map). Android back goes back.
 */
@Composable
fun DS.NavPage(
    title: String, modifier: Modifier = Modifier, onBack: (() -> Unit)? = null, backTitle: String = "Back", large: Boolean = true,
    actions: (@Composable RowScope.() -> Unit)? = null, scroll: Boolean = true, scrollState: ScrollState = rememberScrollState(),
    bottom: Dp = 24.dp, content: @Composable ColumnScope.() -> Unit,
) {
    val c = this.t
    onBack?.let { BackHandler(onBack = it) }
    // the inline title shows once the large one is under the bar (about its own height)
    val inline by remember(large) { derivedStateOf { !large || scrollState.value > 90 } }
    Column(modifier.fillMaxSize().background(c.page)
        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))) {
        if (onBack != null || actions != null || !large) {
            Box(Modifier.fillMaxWidth().heightIn(min = hit).background(c.page)) {
                Text(title, Modifier.align(Alignment.Center).padding(horizontal = 96.dp).alpha(if (inline) 1f else 0f)
                    .semantics { if (!large) heading() }, color = c.text, style = DSType.bodyStrong, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center)
                onBack?.let { back ->
                    Row(Modifier.align(Alignment.CenterStart).heightIn(min = hit).widthIn(max = 160.dp).clickable(role = Role.Button, onClick = back)
                        .semantics(mergeDescendants = true) { contentDescription = "Back to $backTitle" }.padding(start = 6.dp, end = 10.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Symbol("chevron.left", size = 24.dp, tint = c.accentText)
                        Text(backTitle, color = c.accentText, style = DSType.body, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                actions?.let { a ->
                    Row(Modifier.align(Alignment.CenterEnd).padding(end = 8.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp), content = a)
                }
            }
        } else Spacer(Modifier.height(8.dp))
        val body = Modifier.fillMaxWidth().weight(1f)
        Column((if (scroll) body.verticalScroll(scrollState) else body).padding(horizontal = edge),
            verticalArrangement = Arrangement.spacedBy(s16)) {
            if (large) Text(title, Modifier.padding(top = 2.dp, start = 4.dp).semantics { heading() }, color = c.text, style = navLargeTitle)
            androidx.compose.runtime.CompositionLocalProvider(LocalOnPage provides true) { content() }
            if (scroll) Spacer(Modifier.height(bottom))
        }
    }
}

/**
 * ListRow: a row of a group (iOS's list row): an SF icon in the secondary colour, the title (body, semibold when it has a
 * line under it), its line, a value on the right, and a chevron when it opens something. At least 44 dp; `content`
 * for what sits on the right instead (a switch).
 */
@Composable
fun DS.ListRow(
    title: String, modifier: Modifier = Modifier, icon: String? = null, sub: String? = null, value: String? = null,
    chevron: Boolean = false, danger: Boolean = false, trailing: (@Composable () -> Unit)? = null, onClick: (() -> Unit)? = null,
) {
    val c = this.t
    Row(modifier.fillMaxWidth().heightIn(min = hit).then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier)
        .semantics(mergeDescendants = true) {}.padding(horizontal = s16, vertical = if (sub != null) 10.dp else 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(s12)) {
        icon?.let { Symbol(it, size = 22.dp, tint = if (danger) c.danger else c.secondary, modifier = Modifier.widthIn(min = 28.dp)) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = if (danger) c.danger else c.text, style = if (sub != null) DSType.bodyStrong else DSType.body)
            sub?.let { Text(it, color = c.secondary, style = DSType.footnote) }
        }
        value?.let { Text(it, color = c.secondary, style = DSType.body, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 160.dp)) }
        trailing?.invoke()
        if (chevron) Symbol("chevron.right", size = 16.dp, tint = c.legQuiet)
    }
}

/** The hairline between a group's rows, from the text's edge (iOS's inset separator). */
@Composable
fun DS.RowDivider(inset: Dp = 56.dp) {
    Box(Modifier.fillMaxWidth().padding(start = inset).height(0.5.dp).background(t.divider))
}

/** A group's caption above it (iOS's section header: small capitals, secondary). */
@Composable
fun DS.GroupHeader(text: String, modifier: Modifier = Modifier) {
    Text(text.uppercase(), modifier.padding(start = 16.dp, top = 4.dp), color = t.secondary, style = DSType.footnote.copy(fontWeight = FontWeight.Normal))
}
