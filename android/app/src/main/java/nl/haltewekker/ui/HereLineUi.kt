package nl.haltewekker.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.friends.NSTrains
import nl.haltewekker.ride.TrainNotice
import nl.haltewekker.ride.TrainNoticeStore
import nl.haltewekker.travel.BusyStore
import nl.haltewekker.travel.DockLine
import nl.haltewekker.travel.HereLine
import nl.haltewekker.travel.TrainCrowd
import nl.haltewekker.travel.WayWords
import nl.haltewekker.ui.ds.Symbol
import nl.haltewekker.ui.screens.reduceMotion
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.HWTokens
import nl.haltewekker.ui.theme.Tokens
import nl.haltewekker.ui.theme.tokenColor
import androidx.compose.ui.graphics.graphicsLayer

/** (0.21.16, H3) The "you" dot's blue: the map's own blue for where you are (Jakob's law). */
val HereBlue = Color(0xFF0A84FF)

private val tnum = TextStyle(fontFeatureSettings = "tnum")

/**
 * (0.21.16, iOS 0.54.14 `HereLineView`, concept H3 "Trip line with you") The whole trip as one line (`HereLine`): the
 * blue "you" dot at the start, each ride a chip as wide as it is long (bus orange, NS trains blue), the wait at a change
 * dotted (orange when tight, its minutes over it, pulsing once), the walk at the end dotted white, the tick where you
 * arrive, the times under it. A tap on a part shows it in the panel below (a 250 ms fade and slide): the ride with what
 * NS says and how busy it is, the change, or the walk.
 */
@Composable
fun HereLineUi(legs: List<HereLine.Leg>, end: Double, place: String, tight: Int?, next: String?, onAnother: ((HereLine.Leg) -> Unit)? = null) {
    val reduce = reduceMotion()
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    var turn by remember { mutableIntStateOf(0) }
    val fmt: (Double) -> String = { Fmt.time(it) }
    // which part is shown (the parts' keys don't depend on the width)
    val shown = HereLine.selected(picked, HereLine.keys(HereLine.parts(100.0, legs, end)), HereLine.attention(legs, tight))
    val detail = HereLine.detail(shown, legs, end, place, tight, next, fmt)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 4.dp).height(72.dp)) {
            val w = maxWidth.value.toDouble()
            val parts = HereLine.parts(w, legs, end)
            HereLineDrawing(parts, legs, end, w, tight, shown, reduce, fmt)
            HereLine.hits(parts, w).forEach { h ->
                val d = HereLine.detail(h.key, legs, end, place, tight, next, fmt)
                Box(Modifier.offset(h.x.dp, 13.dp).size(h.w.dp, 44.dp)
                    .clickable(role = Role.Tab, onClickLabel = "Show this part of your trip") { picked = h.key; turn++ }
                    .semantics { selected = h.key == shown; contentDescription = d?.let { "${it.title}, ${it.sub}" } ?: h.key })
            }
        }
        if (detail != null) AnimatedContent(targetState = "$shown|$turn", label = "hereDetail",
            transitionSpec = {
                (fadeIn(tween(250, easing = EaseOut)) + (if (reduce) fadeIn(tween(0)) else slideInVertically(tween(250, easing = EaseOut)) { it / 8 }))
                    .togetherWith(fadeOut(tween(120)))
            }) { k ->
            val key = k.substringBeforeLast('|')
            HereLine.detail(key, legs, end, place, tight, next, fmt)?.let { d ->
                val leg = key.removePrefix("ride:").toIntOrNull()?.takeIf { key.startsWith("ride:") }?.let { legs.getOrNull(it) }
                val another = if (onAnother != null && leg != null && (leg.cancelled || HereLine.endsEarly(leg) != null)) leg else null
                HerePanel(d, another, onAnother)
            }
        }
    }
}

@Composable
private fun HereLineDrawing(parts: List<HereLine.Part>, legs: List<HereLine.Leg>, end: Double, w: Double, tight: Int?, shown: String,
                            reduce: Boolean, fmt: (Double) -> String) {
    val c = DS.t
    parts.forEach { p ->
        val on = HereLine.key(p) == shown
        val o = if (on) 1f else 0.7f
        when (p.kind) {
            HereLine.Kind.LEAD -> Dotted(c.legQuiet, p, 1f)
            HereLine.Kind.CHANGE -> Dotted(if (p.leg == tight) c.warning else c.legQuiet, p, o)
            HereLine.Kind.WALK_END -> Dotted(c.text, p, o)
            HereLine.Kind.RIDE -> {
                val l = legs.getOrNull(p.leg ?: -1) ?: return@forEach
                val fill = if (l.isTrain) Tokens.train else Tokens.bus
                val ink = tokenColor(if (l.isTrain) HWTokens.train.text else HWTokens.bus.text)
                val fits = l.label.length * 7.5 + 2 * DockLine.CHIP_PAD <= p.w
                Box(Modifier.offset(p.x.dp, 24.dp).size(p.w.dp, 22.dp).alpha(if (l.cancelled) (if (on) 0.55f else 0.35f) else o)
                    .clip(RoundedCornerShape(6.dp)).background(fill), contentAlignment = Alignment.Center) {
                    if (fits) Text(l.label, color = ink, fontSize = 12.sp, fontWeight = FontWeight.ExtraBold, maxLines = 1, style = tnum,
                        textDecoration = if (l.cancelled) TextDecoration.LineThrough else null)
                    if (l.cancelled) Box(Modifier.fillMaxWidth().padding(horizontal = 4.dp).height(2.dp).background(ink))
                }
            }
        }
    }
    // the tick where you arrive
    Box(Modifier.offset((w - HereLine.TICK).coerceAtLeast(0.0).dp, 22.dp).size(HereLine.TICK.dp, 26.dp).clip(RoundedCornerShape(2.dp)).background(c.text))
    HereLine.badges(parts, legs, tight, w).forEach { b -> HereBadge(b, reduce) }
    // you: the blue dot at the start, "you" over it
    Text(HereLine.YOU, color = c.secondary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.offset((-4).dp, 2.dp).clearAndSetSemantics {})
    // (0.23.2, power P3 2.8, D3) three bobs when it shows, then still (`CalmMotion`), in the draw layer only
    val bob = remember { Animatable(0f) }
    LaunchedEffect(reduce) {
        bob.snapTo(0f)
        if (reduce) return@LaunchedEffect
        repeat(nl.haltewekker.core.CalmMotion.HERE_BOBS) { bob.animateTo(-3f, tween(600, easing = EaseInOut)); bob.animateTo(0f, tween(600, easing = EaseInOut)) }
    }
    Box(Modifier.offset((-6).dp, 28.dp).graphicsLayer { translationY = bob.value.dp.toPx() }.size(14.dp).clip(CircleShape).background(HereBlue).border(2.dp, Color.White, CircleShape))
    HereLine.times(parts, legs, end, w, fmt).forEach { t ->
        Text(t.text, color = if (t.late) c.warning else if (t.arrive) c.text else c.secondary, fontSize = 12.sp,
            fontWeight = if (t.arrive) FontWeight.ExtraBold else FontWeight.Normal, style = tnum, maxLines = 1,
            textDecoration = if (t.cancelled) TextDecoration.LineThrough else null,
            modifier = Modifier.offset(t.x.dp, 52.dp).clearAndSetSemantics {})
    }
}

@Composable
private fun Dotted(color: Color, p: HereLine.Part, alpha: Float) {
    Canvas(Modifier.offset(p.x.dp, 33.dp).size(p.w.coerceAtLeast(0.0).dp, 3.dp).alpha(alpha)) {
        val r = size.height / 2
        drawLine(color, Offset(r, r), Offset((size.width - r).coerceAtLeast(r), r), strokeWidth = size.height, cap = StrokeCap.Round,
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(0.1f, 5.dp.toPx())))
    }
}

@Composable
private fun HereBadge(b: HereLine.Badge, reduce: Boolean) {
    val c = DS.t
    val tightOne = b.key.startsWith("change:")
    val ring = remember { Animatable(0f) }
    LaunchedEffect(b.key) {
        if (!tightOne || reduce) return@LaunchedEffect
        delay(800); ring.animateTo(1f, tween(1300, easing = EaseOut))
    }
    Box(Modifier.offset(b.x.dp, 0.dp).size(b.w.dp, 20.dp).clearAndSetSemantics {}) {
        if (tightOne && !reduce && ring.value > 0f && ring.value < 1f) Box(Modifier.size(b.w.dp, 20.dp).scale(1f + 0.35f * ring.value)
            .alpha(0.6f * (1f - ring.value)).border(2.dp, c.warning, RoundedCornerShape(6.dp)))
        Box(Modifier.size(b.w.dp, 20.dp).clip(RoundedCornerShape(6.dp)).background(c.warningSoft).border(1.dp, c.warning, RoundedCornerShape(6.dp)),
            contentAlignment = Alignment.Center) {
            Text(b.text, color = c.warning, fontSize = 11.sp, fontWeight = FontWeight.ExtraBold, maxLines = 1, style = tnum)
        }
    }
}

/** How busy, the app's icons: three people, filled as far as it's busy (orange from busy). */
@Composable
fun HereCrowd(level: Int) {
    val c = DS.t
    Row(horizontalArrangement = Arrangement.spacedBy(1.dp)) {
        for (i in 1..3) DS.Symbol("person", size = 12.dp, tint = if (i <= level) (if (level >= 2) c.warning else c.text) else c.divider, fill = true)
    }
}

@Composable
private fun HerePanel(d: HereLine.Detail, another: HereLine.Leg?, onAnother: ((HereLine.Leg) -> Unit)?) {
    val c = DS.t
    val tone = when (d.tone) {
        HereLine.Tone.BUS -> Tokens.bus; HereLine.Tone.TRAIN -> Tokens.train; HereLine.Tone.TIGHT -> c.warning
        HereLine.Tone.CHANGE -> c.legQuiet; HereLine.Tone.WALK -> c.text
    }
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).heightIn(min = 62.dp).clip(RoundedCornerShape(16.dp)).background(c.surface2)
        .border(BorderStroke(1.dp, c.divider), RoundedCornerShape(16.dp))) {
        Box(Modifier.width(4.dp).fillMaxHeight().background(tone))
        Column(Modifier.weight(1f).padding(horizontal = 12.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            d.banner?.let { b ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    DS.Symbol("xmark", size = 16.dp, tint = c.warning)
                    Text(b, color = c.warning, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            Text(d.title, color = if (d.titleWarn) c.warning else c.text, fontSize = 15.sp, fontWeight = FontWeight.Bold)
            Text(d.sub, color = c.secondary, fontSize = 13.sp, style = tnum, textDecoration = if (d.banner != null) TextDecoration.LineThrough else null)
            d.lines.forEach { l ->
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    DS.Symbol(if (l.warn) "exclamationmark.triangle" else "info.circle", size = 14.dp, tint = if (l.warn) c.warning else c.secondary, fill = l.warn)
                    Text(l.text, color = if (l.warn) c.warning else c.secondary, fontSize = 13.sp, style = tnum,
                        fontWeight = if (l.warn) FontWeight.SemiBold else FontWeight.Normal)
                }
            }
            d.next?.let { n ->
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    DS.Symbol("arrow.triangle.branch", size = 14.dp, tint = c.text)
                    Text(n, color = c.text, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, style = tnum)
                }
            }
            if (another != null && onAnother != null) {
                Row(Modifier.heightIn(min = DS.hit).clickable(role = Role.Button) { onAnother(another) }, verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    DS.Symbol("arrow.triangle.branch", size = 16.dp, tint = c.text)
                    Text(if (TrainNotice.dutch(listOf(java.util.Locale.getDefault().toLanguageTag()))) "Zoek een andere weg" else "Find another way",
                        color = c.text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            d.load?.let { l ->
                Row(Modifier.padding(top = 2.dp).semantics(mergeDescendants = true) {}.clearAndSetSemantics { contentDescription = "How busy: ${l.word}, ${l.source}" },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    HereCrowd(l.level)
                    Text("${l.word} · ${l.source}", color = c.secondary, fontSize = 13.sp)
                }
            }
        }
    }
}

/**
 * (0.21.16, H3) The legs of a trip for the line: the rides as they are now, what NS says about each train
 * (`TrainNoticeStore`), its coaches and where it stops (`NSTrains.drawing`), NS's crowd forecast (`TrainCrowd`), a bus by
 * your own answers (`BusyStore`). The same relay calls the lists make (no new sources), after the card is drawn.
 */
@Composable
fun rememberHereLegs(t: DoorTrip): List<HereLine.Leg> {
    val context = LocalContext.current
    val rows by TrainNoticeStore.rows.collectAsState()
    val stops by TrainNoticeStore.stops.collectAsState()
    val crowdSeen by TrainCrowd.changed.collectAsState()
    val drawings = remember(t.id) { mutableStateMapOf<String, nl.haltewekker.friends.TrainDrawing>() }
    val trains = t.rides.filter { it.isTrain }
    val codes = trains.associate { it.id to TrainNoticeStore.code(context, it) }
    LaunchedEffect(t.id) {
        delay(400)      // (after the card is drawn: the low-priority calls)
        for (code in codes.values.filterNotNull().distinct()) TrainNoticeStore.board(code)
        TrainCrowd.load(context, listOf(t))
        for (r in trains) {
            val code = codes[r.id] ?: continue
            if (r.num.isEmpty()) continue
            NSTrains.drawing(r.num, code)?.let { drawings[r.id] = it }
        }
    }
    return t.rides.map { r -> hereLeg(context, r, rows, stops, codes[r.id], drawings[r.id], if (crowdSeen >= 0) TrainCrowd.of(r) else 0) }
}

private fun hereLeg(context: android.content.Context, r: Ride, rows: Map<String, List<TrainNoticeStore.Row>>, stops: Map<String, List<String>>,
                    code: String?, drawing: nl.haltewekker.friends.TrainDrawing?, crowd: Int): HereLine.Leg {
    val notices = if (r.isTrain && code != null) TrainNoticeStore.lines(rows, stops, code, r, r.toStop).map { HereLine.Notice(it.kind, it.text, it.warn, it.cut) } else emptyList()
    val stand = drawing?.let { d ->
        val a = d.units.minOfOrNull { it.x }; val b = d.units.maxOfOrNull { it.x + it.w }
        if (a == null || b == null) null else HereLine.standAt(a, b, d.letters)
    }
    return HereLine.Leg(r.departure, r.arrival, r.scheduledDeparture, r.scheduledArrival, r.line, r.isTrain, live = r.live, cancelled = r.cancelled,
        tripId = r.tripId, num = r.num, fromStop = r.fromStop, toStop = r.toStop, headsign = r.headsign, platform = r.platform, walkBefore = r.walkBefore,
        notices = notices, cars = drawing?.cars?.takeIf { it > 0 }, standAt = stand, crowd = crowd,
        bus = if (r.isTrain) null else BusyStore.level(context, r))
}

/** (H3) The tight change of `t`, by `WayWords`' rules: the ride after it. */
fun hereTight(t: DoorTrip): Int? = WayWords.tightAt(t)

/** (H3) A cancelled ride's next way among `ways` (`SafePick`): "Next: Bus 306 at 07:18, there 08:47", and that way. */
fun hereNext(t: DoorTrip, ways: List<DoorTrip>, now: Double): Pair<String, DoorTrip>? {
    val c = t.rides.firstOrNull { it.cancelled } ?: return null
    val pool = ways.filter { it.id != t.id && it.first.departure > now }
    val id = HereLine.next(pool.map { HereLine.Way(it.id, it.end, WayWords.tight(it), it.rides.map { r -> r.tripId }) }, c.tripId) ?: return null
    val o = pool.firstOrNull { it.id == id } ?: return null
    val f = o.first
    return HereLine.nextWords(DockLine.name(if (f.isTrain) nl.haltewekker.data.LineLabel.trainLabel(f.line) else f.line, f.isTrain),
        Fmt.time(f.departure), Fmt.time(o.end)) to o
}

/**
 * (0.21.16, iOS 0.54.14 `GoToCard` at the stop, H3) "YOU'RE HERE" in grey with the blue dot, where you stand big
 * ("Stop C", "Platform 4") and the stop under it, the ride you wait for (its line, where it goes, its time and how late),
 * "Waiting for Bus 305 · in 2 min" (the minutes green once live and 10 or less), then the whole trip as one line
 * (`HereLineUi`). "Find another way" on a cancelled or cut-short train picks the first way without it (`onPick`).
 */
@Composable
fun HereCard(t: DoorTrip, trips: List<DoorTrip>, now: Double, place: String, onPick: (DoorTrip) -> Unit) {
    val c = DS.t
    val f = t.first
    val legs = rememberHereLegs(t)
    val next = hereNext(t, trips, now)
    val spot = DockLine.spot(f.isTrain, f.platform)
    val stop = DockLine.stopName(f.fromStop)
    val label = if (f.isTrain) nl.haltewekker.data.LineLabel.trainLabel(f.line) else f.line
    val vehicle = DockLine.name(label, f.isTrain)
    val d = HereLine.delay(legs.firstOrNull() ?: return)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.semantics(mergeDescendants = true) {}) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(HereBlue))
                Text("YOU’RE HERE", color = c.secondary, fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.2.sp)
            }
            Text(spot ?: stop, color = c.text, fontSize = 30.sp, fontWeight = FontWeight.ExtraBold, lineHeight = 33.sp)
            if (spot != null) Text(stop, color = c.secondary, fontSize = 15.sp)
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            RidePill(f)
            Text("$vehicle to ${f.headsign.ifEmpty { f.toStop }}", color = c.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            Column(horizontalAlignment = Alignment.End) {
                Text(Fmt.time(if (f.cancelled) f.scheduledDeparture else f.departure), color = c.text, fontSize = 22.sp, fontWeight = FontWeight.ExtraBold, style = tnum,
                    textDecoration = if (f.cancelled) TextDecoration.LineThrough else null)
                val (word, warn) = when {
                    f.cancelled -> "Cancelled" to true
                    !f.live -> "timetable" to false
                    d >= 1 -> "+$d min" to true
                    d <= -1 -> "${-d} min early" to true
                    else -> "on time" to false
                }
                Text(word, color = if (warn) c.warning else c.secondary, fontSize = 13.sp, fontWeight = FontWeight.Bold, style = tnum)
            }
        }
        val m = Math.floor((f.departure - now) / 60).toInt()
        val tail = if (m >= 1) "in $m min" else if (m <= -2) "left ${-m} min ago" else "due now"
        val green = HereLine.waitGreen(m, f.live) && m >= -1 && !f.cancelled
        Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            DS.Symbol("clock", size = 20.dp, tint = c.secondary)
            Text(androidx.compose.ui.text.buildAnnotatedString {
                append("Waiting for $vehicle · ")
                pushStyle(androidx.compose.ui.text.SpanStyle(color = if (green) c.accentText else c.text))
                append(if (f.cancelled) "at ${Fmt.time(f.scheduledDeparture)}" else tail)
                pop()
            }, color = c.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, style = tnum)
        }
        HereLineUi(legs, t.end, place, hereTight(t), next?.first, onAnother = { l ->
            trips.firstOrNull { o -> o.id != t.id && o.first.departure >= now && o.rides.none { it.tripId == l.tripId } }?.let(onPick)
        })
    }
}
