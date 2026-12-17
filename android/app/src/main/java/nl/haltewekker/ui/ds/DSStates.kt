package nl.haltewekker.ui.ds

import android.view.accessibility.AccessibilityManager
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType
import nl.haltewekker.ui.theme.HWTokens
import androidx.compose.ui.graphics.graphicsLayer

/** EmptyState(icon, title, text, action): nothing here yet, and the one thing to do about it. */
@Composable
fun DS.EmptyState(title: String, modifier: Modifier = Modifier, icon: String = "info.circle", text: String? = null, action: DSAction? = null) {
    val c = this.t
    Column(modifier.fillMaxWidth().padding(s20), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(s12)) {
        Box(Modifier.size(48.dp).clip(CircleShape).background(c.surface3).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
            Symbol(icon, size = 32.dp, tint = c.secondary)
        }
        Text(title, color = c.text, style = DSType.headline, textAlign = TextAlign.Center, modifier = Modifier.semantics { heading() })
        text?.let { Text(it, color = c.secondary, style = DSType.sub, textAlign = TextAlign.Center) }
        action?.let { Button(it.title, kind = ButtonKind.SECONDARY, size = ButtonSize.SMALL, icon = it.icon, full = false, onClick = it.run) }
    }
}

/** A grey placeholder row while something loads. */
@Composable
fun DS.SkeletonRow() {
    val c = this.t
    // (0.23.2, power P3 2.8, D3) three pulses, then a still grey row (`CalmMotion`); none with animations off; in the draw
    // layer only
    val reduce = nl.haltewekker.ui.screens.reduceMotion()
    val a = androidx.compose.runtime.remember { androidx.compose.animation.core.Animatable(1f) }
    androidx.compose.runtime.LaunchedEffect(reduce) {
        a.snapTo(1f)
        if (reduce) return@LaunchedEffect
        repeat(nl.haltewekker.core.CalmMotion.SKELETON_PULSES) { a.animateTo(0.55f, tween(900)); a.animateTo(1f, tween(900)) }
    }
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp).graphicsLayer { alpha = a.value }, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(38.dp).height(18.dp).clip(RoundedCornerShape(pillRadius)).background(c.surface3))
        Box(Modifier.weight(1f).height(14.dp).clip(RoundedCornerShape(4.dp)).background(c.surface3))
        Box(Modifier.width(46.dp).height(14.dp).clip(RoundedCornerShape(4.dp)).background(c.surface3))
    }
}

/** LoadingState(rows, title): grey rows while it loads. TalkBack hears "Loading" once; the rows are hidden. */
@Composable
fun DS.LoadingState(modifier: Modifier = Modifier, rows: Int = 3, title: String? = null) {
    val c = this.t
    Column(modifier.fillMaxWidth().padding(s16).clearAndSetSemantics { contentDescription = title?.let { "Loading. $it" } ?: "Loading" },
        verticalArrangement = Arrangement.spacedBy(s8)) {
        title?.let { Text(it, color = c.text, style = DSType.subStrong) }
        repeat(maxOf(1, rows)) { SkeletonRow() }
    }
}

/** ErrorState(text, retry, age): what went wrong in plain words, how old the times still shown are, and Try again. */
@Composable
fun DS.ErrorState(text: String, modifier: Modifier = Modifier, age: String? = null, icon: String = "exclamationmark.triangle.fill", retry: (() -> Unit)? = null) {
    val c = this.t
    Column(modifier.fillMaxWidth().padding(s16), verticalArrangement = Arrangement.spacedBy(s12)) {
        Row(Modifier.clearAndSetSemantics { contentDescription = DSWords.error(text, age) }, horizontalArrangement = Arrangement.spacedBy(s12)) {
            Symbol(icon, size = iconM, tint = c.danger)
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(text, color = c.text, style = DSType.bodyStrong)
                age?.let { Text("Times from $it", color = c.secondary, style = DSType.footnote) }
            }
        }
        retry?.let { Button("Try again", kind = ButtonKind.SECONDARY, size = ButtonSize.SMALL, icon = "arrow.clockwise", full = false, onClick = it) }
    }
}

enum class BannerKind { INFO, WARNING, DANGER }

/** Banner(kind, text, action): a line over the page that matters now. Announced once when it appears (a live region). */
@Composable
fun DS.Banner(text: String, modifier: Modifier = Modifier, kind: BannerKind = BannerKind.INFO, action: DSAction? = null) {
    val c = this.t
    val tint = when (kind) { BannerKind.INFO -> c.text; BannerKind.WARNING -> c.warning; BannerKind.DANGER -> c.danger }
    val bg = when (kind) { BannerKind.INFO -> c.surface; BannerKind.WARNING -> c.warningSoft; BannerKind.DANGER -> c.dangerSoft }
    val shape = RoundedCornerShape(fieldRadius)
    Row(modifier.fillMaxWidth().heightIn(min = 52.dp).shadow(HWTokens.elevation_e1.dp.dp, shape).clip(shape).background(bg)
        .padding(start = s16, end = s8, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(s12)) {
        Symbol(if (kind == BannerKind.INFO) "info.circle.fill" else "exclamationmark.triangle.fill", size = iconM, tint = tint)
        Text(text, color = tint, style = DSType.subStrong, modifier = Modifier.weight(1f).semantics {
            contentDescription = DSWords.banner(kind.name.lowercase(), text); liveRegion = LiveRegionMode.Polite
        })
        action?.let {
            Box(Modifier.heightIn(min = hit).clickable(role = Role.Button, onClick = it.run).padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
                Text(it.title, color = if (kind == BannerKind.INFO) c.accentText else tint, style = DSType.subStrong)
            }
        }
    }
}

/**
 * Toast(text, undo, seconds): a short word after something happened ("Trip cleared · Undo"). Stays its seconds (twice as
 * long with TalkBack on), then `onDone`; announced when it shows (a live region).
 */
@Composable
fun DS.Toast(text: String, modifier: Modifier = Modifier, onUndo: (() -> Unit)? = null, seconds: Double = 5.0, onDone: () -> Unit = {}) {
    val c = this.t
    val context = LocalContext.current
    LaunchedEffect(text) {
        val am = context.getSystemService(android.content.Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager
        delay((DSWords.toastSeconds(seconds, am?.isTouchExplorationEnabled == true) * 1000).toLong())
        onDone()
    }
    Row(modifier.fillMaxWidth().heightIn(min = 48.dp).shadow(HWTokens.elevation_e3.dp.dp, CircleShape).clip(CircleShape).background(c.toast)
        .padding(start = s16, end = s8), verticalAlignment = Alignment.CenterVertically) {
        Text(text, color = c.onToast, style = DSType.subStrong, modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite })
        onUndo?.let { u ->
            Box(Modifier.heightIn(min = hit).clickable(role = Role.Button) { u(); onDone() }.padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
                Text("Undo", color = c.toastAction, style = DSType.subStrong)
            }
        }
    }
}
