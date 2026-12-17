package nl.haltewekker.ui

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import nl.haltewekker.travel.DockLine
import nl.haltewekker.ui.ds.Symbol
import nl.haltewekker.ui.screens.reduceMotion
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.HWTokens

/**
 * (0.21.0, iOS 0.54.0 `DockWait`, D6) The trip dock while you wait for your trip: the countdown ring and two lines, the
 * trip as one line (`DockLine`), one green button for the next step, ⋯ for the rest and ×. What it shows comes from
 * `TripDockBar`; it decides nothing. Colours: the dark surface with the divider's border (calm, over the map); the ring
 * grey while there's time, green from 10 minutes, orange from 5 (the warning's colour); the chips in their mode's
 * colours; green fills only the one primary button.
 */
object DockWaitUi {
    data class Chip(val ride: DockLine.Ride, val fill: Color, val ink: Color, val time: String)
    data class Item(val title: String, val action: () -> Unit)
}

@Composable
fun DockWait(minutes: Int, ringLabel: String, title: String, sub: String, leave: Double, end: Double, endTime: String, now: Double,
             chips: List<DockWaitUi.Chip>, walk: DockLine.Walk?, lineLabel: String, question: String?, primaryTitle: String?, onPrimary: () -> Unit,
             menu: List<DockWaitUi.Item>, onOpen: () -> Unit, onClear: () -> Unit, clearLabel: String,
             modifier: Modifier = Modifier, extra: (@Composable () -> Unit)? = null, pick: (@Composable () -> Unit)? = null,
             primaryQuiet: Boolean = false, ringTime: String = "", ringAtStop: Boolean = false,
             /** (0.21.26) the title is a warning ("Bus 5 due · may be late"): in the warning colour. */
             titleWarn: Boolean = false) {
    val c = DS.t
    val shape = RoundedCornerShape(26.dp)
    val big = LocalConfiguration.current.fontScale >= 1.3f
    Column(modifier.shadow(HWTokens.elevation_e3.dp.dp, shape).clip(shape).background(c.surface).border(1.dp, c.divider, shape).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.fillMaxWidth().clickable(onClickLabel = "Opens the whole trip", onClick = onOpen), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            if (big) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { Ring(minutes, ringLabel, ringTime, ringAtStop); Words(title, sub, warn = titleWarn) }
            } else {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Ring(minutes, ringLabel, ringTime, ringAtStop); Words(title, sub, Modifier.weight(1f), warn = titleWarn)
                }
            }
            DockLineRow(leave, end, endTime, now, chips, walk, Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = lineLabel })
        }
        extra?.invoke()
        if (pick != null) pick() else Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (question != null) Text(question, color = c.text, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                if (primaryTitle != null && primaryQuiet) {
                    // (0.21.11) waiting at the stop: what's going on, on the quiet surface (green is only for a tap)
                    Row(Modifier.weight(1f).heightIn(min = 52.dp).clip(RoundedCornerShape(14.dp)).background(c.surface2)
                        .border(1.dp, c.divider, RoundedCornerShape(14.dp)).padding(horizontal = 12.dp, vertical = 8.dp)
                        .semantics(mergeDescendants = true) {},
                        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
                        DS.Symbol("clock", size = 17.dp, tint = c.text)
                        // (0.21.20, field: the button wrapped to two lines) one line, always
                        FitLine(primaryTitle, c.text, FontWeight.SemiBold, 17.sp, Modifier.weight(1f, fill = false))
                    }
                } else if (primaryTitle != null) {
                    Box(Modifier.weight(1f).heightIn(min = 52.dp).clip(RoundedCornerShape(14.dp)).background(c.accent)
                        .clickable(role = Role.Button, onClick = onPrimary).padding(horizontal = 12.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
                        FitLine(primaryTitle, Color.White, FontWeight.Bold, 17.sp, Modifier.fillMaxWidth())
                    }
                } else Box(Modifier.weight(1f))
                if (menu.isNotEmpty()) {
                    var open by remember { mutableStateOf(false) }
                    Box {
                        Square(Modifier.clickable(role = Role.Button, onClickLabel = "More") { open = true }.semantics { contentDescription = "More" }) {
                            Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) { repeat(3) { Box(Modifier.size(4.dp).clip(CircleShape).background(c.text)) } }
                        }
                        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                            menu.forEach { m -> DropdownMenuItem(text = { Text(m.title) }, onClick = { open = false; m.action() }) }
                        }
                    }
                }
                Square(Modifier.clickable(role = Role.Button, onClick = onClear).semantics { contentDescription = clearLabel }) {
                    DS.Symbol("xmark", size = 18.dp, tint = c.text)
                }
            }
        }
    }
}

@Composable
private fun Square(modifier: Modifier, content: @Composable () -> Unit) {
    val c = DS.t
    val shape = RoundedCornerShape(14.dp)
    Box(Modifier.size(52.dp).clip(shape).background(c.surface2).border(1.dp, c.divider, shape).then(modifier), contentAlignment = Alignment.Center) { content() }
}

@Composable
private fun Words(title: String, sub: String, modifier: Modifier = Modifier, warn: Boolean = false) {
    val c = DS.t
    Column(modifier, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(title, color = if (warn) c.warning else c.text, fontWeight = FontWeight.ExtraBold, fontSize = 20.sp, maxLines = 2, style = TextStyle(fontFeatureSettings = "tnum"))
        Text(sub, color = c.secondary, fontSize = 15.sp, maxLines = 3, style = TextStyle(fontFeatureSettings = "tnum"))
    }
}

/**
 * (0.21.20, iOS `minimumScaleFactor`) One line that shrinks to the width it has (down to `minScale`), never wraps: the
 * ring's number inside its stroke, the one button's words.
 */
@Composable
internal fun FitLine(text: String, color: Color, weight: FontWeight, size: androidx.compose.ui.unit.TextUnit, modifier: Modifier = Modifier,
                     minScale: Float = 0.7f, lineHeight: androidx.compose.ui.unit.TextUnit = androidx.compose.ui.unit.TextUnit.Unspecified) {
    BoxWithConstraints(modifier, contentAlignment = Alignment.Center) {
        val m = androidx.compose.ui.text.rememberTextMeasurer()
        val limit = constraints.maxWidth
        val base = TextStyle(fontWeight = weight, fontFeatureSettings = "tnum", textAlign = TextAlign.Center)
        var scale = 1f
        if (limit < androidx.compose.ui.unit.Constraints.Infinity) {
            while (scale > minScale && m.measure(text, base.copy(fontSize = size * scale), maxLines = 1, softWrap = false).size.width > limit) scale -= 0.05f
        }
        Text(text, color = color, style = base.copy(fontSize = size * scale, lineHeight = if (lineHeight != androidx.compose.ui.unit.TextUnit.Unspecified) lineHeight * scale else lineHeight),
            maxLines = 1, softWrap = false, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
    }
}

@Composable
private fun Ring(minutes: Int, label: String, time: String = "", atStop: Boolean = false) {
    val c = DS.t
    val reduce = reduceMotion()
    val color = when (DockLine.tone(minutes)) { DockLine.Tone.QUIET -> c.secondary; DockLine.Tone.SOON -> c.accentText; DockLine.Tone.NOW -> c.warning }
    val ease = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)
    // (0.21.20, field: "5:41" over "h" ran into the stroke) the words always fit inside it: the minutes, "1 h 20", or far
    // off the time ("05:39", "leave at"), the ring empty
    val face = DockLine.face(minutes, atStop, time)
    val p by animateFloatAsState(DockLine.faceProgress(minutes).toFloat(), if (reduce) tween(0) else tween(600, easing = ease), label = "ring")
    // the small pop each minute (not with animations off)
    val pop = remember { Animatable(1f) }
    LaunchedEffect(minutes) {
        if (!reduce) pop.animateTo(1f, keyframes { durationMillis = 350; 1.1f at 140; 1f at 350 })
    }
    // the ring is 60 dp at every text size: its number keeps its size (as on iOS), the words beside it grow
    val d = LocalDensity.current
    val numSp = with(d) { 20.dp.toSp() }; val unitSp = with(d) { 10.dp.toSp() }; val unitLh = with(d) { 11.dp.toSp() }
    Box(Modifier.size(60.dp).scale(pop.value).semantics { contentDescription = label; liveRegion = LiveRegionMode.Polite }, contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(60.dp)) {
            val sw = 6.dp.toPx(); val inset = 5.dp.toPx() + sw / 2
            val tl = Offset(inset, inset); val sz = androidx.compose.ui.geometry.Size(size.width - 2 * inset, size.height - 2 * inset)
            drawArc(c.surface3, 0f, 360f, false, tl, sz, style = Stroke(sw))
            drawArc(color, -90f, 360f * p, false, tl, sz, style = Stroke(sw, cap = StrokeCap.Round))
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(34.dp).clearAndSetSemantics {}) {
            FitLine(face.number, c.text, FontWeight.ExtraBold, numSp, Modifier.fillMaxWidth(), minScale = 0.35f, lineHeight = numSp)
            if (face.unit.isNotEmpty()) FitLine(face.unit, c.secondary, FontWeight.Normal, unitSp, Modifier.fillMaxWidth(), minScale = 0.6f, lineHeight = unitLh)
        }
    }
}

/** (0.21.0, iOS `DockLineView`) The trip as one line: the walk dotted with the walker, each ride a chip as wide as it is
 *  long, the gaps at a change, the tick at the end; the times under it (a list when they'd touch). */
@Composable
private fun DockLineRow(leave: Double, end: Double, endTime: String, now: Double, chips: List<DockWaitUi.Chip>, walkNow: DockLine.Walk?, modifier: Modifier) {
    val c = DS.t
    val reduce = reduceMotion()
    val density = LocalDensity.current
    val measurer = rememberTextMeasurer()
    val fontScale = LocalConfiguration.current.fontScale
    val labelStyle = TextStyle(fontSize = 11.sp, fontFeatureSettings = "tnum")
    val chipStyle = TextStyle(fontSize = 12.sp, fontWeight = FontWeight.ExtraBold, fontFeatureSettings = "tnum")
    fun w(s: String, st: TextStyle): Double = with(density) { measurer.measure(s, st).size.width.toDp().value.toDouble() }
    val chipH = (12f * minOf(fontScale, 1.3f) + 8f).dp
    val top = 12.dp
    val labelTop = top + chipH + 6.dp
    val labelH = (11f * fontScale * 1.3f).dp
    val dep0 = chips.firstOrNull()?.ride?.departure ?: leave
    val wk = walkNow ?: DockLine.Walk(DockLine.walked(now, leave, dep0), now < leave, false)
    // the step bob only while walking; ready (before you leave): a soft ring breathes out from the walker. (0.23.2, power
    // P3 2.8, D3) a few steps or two breaths when it shows or its state changes, then still (`CalmMotion`); read only in
    // the draw layer (`graphicsLayer`), so the row (and its text measuring) isn't composed again each frame
    val walking = !(wk.ready || wk.waiting)
    val bob = remember { Animatable(0f) }
    val breath = remember { Animatable(0f) }
    LaunchedEffect(walking, reduce) {
        bob.snapTo(0f)
        if (reduce || !walking) return@LaunchedEffect
        repeat(nl.haltewekker.core.CalmMotion.BOB_STEPS) {
            bob.animateTo(-3f, tween(300, easing = FastOutSlowInEasing)); bob.animateTo(0f, tween(300, easing = FastOutSlowInEasing))
        }
    }
    LaunchedEffect(walking, reduce) {
        breath.snapTo(0f)
        if (reduce || walking) return@LaunchedEffect
        repeat(nl.haltewekker.core.CalmMotion.BREATHS) { breath.snapTo(0f); breath.animateTo(1f, tween(1600, easing = LinearOutSlowInEasing)) }
        breath.snapTo(0f)                       // a still ring, as with animations off
    }
    Column(modifier.padding(horizontal = 6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val width = maxWidth.value.toDouble()
            val parts = DockLine.parts(width, leave, chips.map { it.ride }, end)
            val texts = chips.map { it.time }
            val times = DockLine.times(parts, width, texts, texts.map { w(it, labelStyle) }, endTime, w(endTime, labelStyle))
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.fillMaxWidth().height(if (times.fits) labelTop + labelH else top + chipH + 6.dp)) {
                parts.forEach { p ->
                    when (p.kind) {
                        DockLine.Kind.WALK, DockLine.Kind.WALK_END -> Canvas(Modifier.offset(p.x.dp, top + chipH / 2 - 1.5.dp).width(p.w.dp).height(3.dp)) {
                            val s = 3.dp.toPx()
                            drawLine(c.secondary, Offset(s / 2, s / 2), Offset(maxOf(s / 2, size.width - s / 2), s / 2), strokeWidth = s, cap = StrokeCap.Round,
                                pathEffect = PathEffect.dashPathEffect(floatArrayOf(0.1f, 6.dp.toPx())))
                        }
                        DockLine.Kind.RIDE -> {
                            val ch = p.ride?.let { chips.getOrNull(it) }
                            val label = ch?.ride?.label ?: ""
                            Box(Modifier.offset(p.x.dp, top).width(p.w.dp).height(chipH).clip(RoundedCornerShape(6.dp)).background(ch?.fill ?: c.surface3),
                                contentAlignment = Alignment.Center) {
                                if (DockLine.chipLabelShows(p.w, w(label, chipStyle)))
                                    Text(label, color = ch?.ink ?: c.text, style = chipStyle, maxLines = 1, softWrap = false)
                            }
                        }
                    }
                }
                Box(Modifier.offset((width - DockLine.TICK).coerceAtLeast(0.0).dp, top - 4.dp).width(DockLine.TICK.dp).height(chipH + 8.dp)
                    .clip(RoundedCornerShape(2.dp)).background(c.text))
                if (times.fits) times.labels.forEach { l ->
                    Text(l.text, Modifier.offset(l.x.dp, labelTop), color = c.secondary, style = labelStyle, maxLines = 1, softWrap = false)
                }
                val walk = parts.firstOrNull { it.kind == DockLine.Kind.WALK }
                val wx = DockLine.walkerX(parts, wk.walked)
                if (walk != null && wx != null) {
                    val ease = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)
                    val x by animateFloatAsState(wx.toFloat(), if (reduce) tween(0) else tween(800, easing = ease), label = "walker")
                    if (wk.ready || wk.waiting) {
                        // (0.21.1) ready: a still ring with animations off; (0.21.11) the same while it waits at the stop
                        Box(Modifier.offset((x - DockLine.WALKER.toFloat()).dp, 0.dp).size((2 * DockLine.WALKER).dp)
                            .graphicsLayer { val b = breath.value; val sc = 1f + 0.45f * b; scaleX = sc; scaleY = sc; alpha = 1f - b }
                            .border(2.dp, c.text.copy(alpha = 0.35f), CircleShape))
                    }
                    Box(Modifier.offset((x - DockLine.WALKER.toFloat()).dp, 0.dp).graphicsLayer { translationY = bob.value.dp.toPx() }
                        .size((2 * DockLine.WALKER).dp).shadow(4.dp, CircleShape)
                        .clip(CircleShape).background(c.text), contentAlignment = Alignment.Center) {
                        DS.Symbol(if (wk.ready || wk.waiting) "figure.stand" else "figure.walk", size = 16.dp, tint = c.surface)
                    }
                    if (times.fits) {
                        val yw = w("you", labelStyle)
                        val y = DockLine.you(x.toDouble(), yw, walk, times.labels.firstOrNull())
                        if (y.shows) Text("you", Modifier.offset(y.x.dp, labelTop), color = c.secondary, style = labelStyle, maxLines = 1, softWrap = false)
                    }
                }
            }
            if (!times.fits) {
                // (big text) the times as a list, never on top of each other
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    chips.forEach { ch -> Text("${ch.time}  ${DockLine.name(ch.ride.label, ch.ride.isTrain)}", color = c.secondary, style = labelStyle) }
                    Text("$endTime  Arrive", color = c.secondary, style = labelStyle)
                }
            }
            }
        }
    }
}
