package nl.haltewekker.ui.screens

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import nl.haltewekker.ride.TravelScreens
import nl.haltewekker.travelcore.RideFrame
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import nl.haltewekker.core.Geo
import nl.haltewekker.data.Ride
import nl.haltewekker.data.SafePick
import nl.haltewekker.data.TripStop
import nl.haltewekker.ride.ChangeRoom
import nl.haltewekker.ride.RideCacheStore
import nl.haltewekker.ride.RideService
import nl.haltewekker.ride.RideState
import nl.haltewekker.ride.RideStops
import nl.haltewekker.ride.RideTabs
import nl.haltewekker.ride.TrainNoticeStore
import nl.haltewekker.ride.VehicleSource
import nl.haltewekker.travel.ChangeFloor
import nl.haltewekker.ui.Fmt
import nl.haltewekker.ui.ds.Symbol
import nl.haltewekker.ui.ds.Toast
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType
import nl.haltewekker.ui.theme.Tokens

// (0.21.14, iOS 0.54.12, concept V2 "A tab per leg") Under the ride's live part: a tab per leg (Bus 305 | IC | Bus 4) with
// its live state, the selected leg's panel (its stops with times and platforms, what NS says, the change after it) and
// the trip's arrival. Words and states from `RideTabs` (pure, tested). Colours: the bus orange and NS blue for trains
// (NS's own blue, the train token); green only on the selected tab's marker and live minutes of 10 or fewer; the warning
// orange for late, short, cancelled and a tight change.

object RideTabsLook {
    val cardRadius = 18.dp
    val buttonRadius = 14.dp
    val trackPad = 4.dp
    val train: Color get() = Tokens.train               // NS blue #0A93B5
    val bus: Color get() = Tokens.bus
    val onChip = Color(0xFF14171A)
    fun fill(train: Boolean) = if (train) this.train else bus

    @Composable
    fun tone(t: RideTabs.Tone, selected: Boolean): Color = when (t) {
        RideTabs.Tone.LATE, RideTabs.Tone.WARN -> DS.t.warning
        RideTabs.Tone.LIVE, RideTabs.Tone.OK -> if (selected) DS.t.text else DS.t.secondary
        else -> DS.t.secondary
    }
}

private val ease = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)

@Composable
fun RideLegChip(text: String, train: Boolean, struck: Boolean = false) {
    Box(Modifier.heightIn(min = 22.dp).widthIn(min = 30.dp).clip(RoundedCornerShape(6.dp))
        .background(RideTabsLook.fill(train).copy(alpha = if (struck) 0.55f else 1f)).padding(horizontal = 6.dp), contentAlignment = Alignment.Center) {
        Text(text, color = RideTabsLook.onChip, fontSize = 13.sp, fontWeight = FontWeight.ExtraBold, maxLines = 1,
            textDecoration = if (struck) TextDecoration.LineThrough else null)
    }
}

/** The tabs: equal widths, the selected one on a raised plate that slides to it, with a green marker. */
@Composable
fun RideLegTabBar(tabs: List<RideTabs.Tab>, pick: (Int) -> Unit) {
    val reduce = reduceMotion()
    val sel = tabs.indexOfFirst { it.selected }.coerceAtLeast(0)
    val shape = RoundedCornerShape(RideTabsLook.buttonRadius)
    BoxWithConstraints(Modifier.fillMaxWidth().clip(shape).background(DS.t.surface).border(1.dp, DS.t.divider, shape).padding(RideTabsLook.trackPad)
        .semantics { contentDescription = "Legs of this trip" }) {
        val w = maxWidth / tabs.size.coerceAtLeast(1)
        val x by animateDpAsState(w * sel, if (reduce) snap() else tween(300, easing = ease), label = "tab")
        Box(Modifier.offset(x = x).width(w).height(56.dp).clip(RoundedCornerShape(RideTabsLook.buttonRadius - RideTabsLook.trackPad)).background(DS.t.surface3)) {
            Box(Modifier.align(Alignment.BottomCenter).padding(horizontal = 16.dp).fillMaxWidth().height(3.dp).clip(CircleShape).background(DS.t.accentText))
        }
        Row(Modifier.fillMaxWidth()) {
            tabs.forEachIndexed { k, t ->
                Column(Modifier.weight(1f).heightIn(min = 56.dp).clickable(role = Role.Tab) { pick(k) }
                    .semantics(mergeDescendants = true) { contentDescription = t.aria; selected = t.selected },
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically)) {
                    Spacer(Modifier.height(4.dp))
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        RideLegChip(t.chip, t.train, t.struck)
                        Text(t.at, color = if (t.selected) DS.t.text else DS.t.secondary, style = DSType.subStrong, maxLines = 1,
                            textDecoration = if (t.struck) TextDecoration.LineThrough else null)
                    }
                    Text(t.state, color = RideTabsLook.tone(t.tone, t.selected), style = DSType.footnoteStrong, fontSize = 12.sp, maxLines = 1)
                    Spacer(Modifier.height(4.dp))
                }
            }
        }
    }
}

/** One stop on the leg's line: the line in the mode's colour through a dot, the name, a note, the time and a tag. */
@Composable
fun RideRailRow(name: String, time: String?, color: Color, sub: String? = null, tag: String? = null, tagColor: Color = DS.t.secondary,
                strong: Boolean = false, end: Boolean = false, first: Boolean = false, last: Boolean = false, struck: Boolean = false,
                onTap: (() -> Unit)? = null) {
    val deco = if (struck) TextDecoration.LineThrough else null
    val line = color
    val ring = DS.t.surface
    val dot = DS.t.text
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).heightIn(min = 48.dp).then(if (onTap != null) Modifier.clickable(role = Role.Button, onClick = onTap) else Modifier)
        .semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.width(14.dp).fillMaxHeight().drawBehind {
            val x = 7.dp.toPx()
            val top = if (first) size.height / 2 else 0f
            val bottom = if (last) size.height / 2 else size.height
            if (bottom > top) drawLine(line, Offset(x, top), Offset(x, bottom), strokeWidth = 4.dp.toPx())
            val r = (if (end) 7.dp else 6.dp).toPx()
            drawCircle(ring, r, Offset(x, size.height / 2))
            drawCircle(dot, r - 2.dp.toPx(), Offset(x, size.height / 2))
        })
        Column(Modifier.weight(1f).padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(name, color = DS.t.text, style = if (strong) DSType.bodyStrong else DSType.body, maxLines = 2, textDecoration = deco)
            sub?.let { Text(it, color = DS.t.secondary, style = DSType.footnote, maxLines = 2) }
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(1.dp)) {
            time?.let { Text(it, color = DS.t.text, style = DSType.bodyStrong, maxLines = 1, textDecoration = deco) }
            tag?.let { Text(it, color = tagColor, style = DSType.footnoteStrong, fontSize = 12.sp, maxLines = 1) }
        }
    }
}

@Composable
private fun TabBanner(b: RideTabs.Banner) {
    val tint = if (b.warn) DS.t.warning else DS.t.secondary
    val icon = when (b.kind) { "cancelled" -> "xmark.circle"; "late" -> "clock.badge.exclamationmark"; "short" -> "tram"; else -> if (b.warn) "exclamationmark.triangle" else "info.circle" }
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(tint.copy(alpha = if (b.warn) 0.12f else 0.06f)).padding(12.dp)
        .semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        DS.Symbol(icon, size = 18.dp, tint = tint, fill = b.warn)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(b.title, color = if (b.kind == "late" || b.kind == "cancelled") DS.t.warning else DS.t.text,
                style = if (b.kind == "cancelled") DSType.headline else DSType.subStrong)
            b.detail?.let { Text(it, color = DS.t.secondary, style = DSType.sub) }
        }
    }
}

/**
 * The tabs, the selected leg's panel and the arrival. `current`: the stops of the leg you're on (the live list, with
 * tap-to-make-it-your-stop).
 */
@Composable
fun RideTabsSection(s: RideState, now: Double, ride: RideFrame? = null, current: @Composable () -> Unit) {
    val context = LocalContext.current
    val reduce = reduceMotion()
    var picked by rememberSaveable { mutableStateOf<Int?>(null) }
    var pickedOn by rememberSaveable { mutableStateOf<Int?>(null) }
    var from by rememberSaveable { mutableStateOf(0) }
    var openLeg by rememberSaveable { mutableStateOf<Int?>(null) }
    val rows by TrainNoticeStore.rows.collectAsState()
    val stops by TrainNoticeStore.stops.collectAsState()
    // (travel S3a, ride-6, change-14) the next ride's live departure (`frame.change`) and the one trip end (`frame.trip`)
    val frame by nl.haltewekker.ride.TravelHost.frame.collectAsState()
    val nextDep = TravelScreens.nextDep(frame)
    val door = TravelScreens.doorEnd(frame, s.index)
    val walkAfter = TravelScreens.walkAfterMin(frame)
    val rides = s.trip.rides
    // NS's boards for the trains still to come (as `TrainNoticeLines` asks: the background lane, at most once a minute)
    val codes = rides.mapIndexed { k, r -> if (k >= s.index && r.isTrain) TrainNoticeStore.code(context, r) else null }
    nl.haltewekker.ui.WhileShown(codes.joinToString()) {     // (0.23.1, power P2) only on screen; at once when back
        while (true) {
            for (c in codes) if (c != null) TrainNoticeStore.board(c)
            delay(60_000)
        }
    }
    val clock: (Double) -> String = { Fmt.time(it) }
    val legs = rides.mapIndexed { k, r -> legIn(s, k, r, codes[k], rows, stops, ride, now, nextDep) }.let { l ->
        l.mapIndexed { k, x -> if (k + 1 < l.size) x.copy(tightAfter = tight(s, x, l[k + 1], k, ride)) else x }
    }.mapIndexed { k, x -> if (k > s.index && RideTabs.isCancelled(x)) x.copy(alternative = alternative(s, k)) else x }
    val sel = RideTabs.selected(s.index, legs.size, picked, pickedOn)
    val tabs = RideTabs.tabs(legs, s.index, sel, clock, now)
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (legs.size > 1) RideLegTabBar(tabs) { k -> if (k != sel) { from = sel; picked = k; pickedOn = s.index } }
        AnimatedContent(targetState = sel, transitionSpec = {
            if (reduce) fadeIn(tween(0)) togetherWith fadeOut(tween(0))
            else (fadeIn(tween(280, easing = ease)) + slideInHorizontally(tween(280, easing = ease)) { if (targetState >= initialState) 40 else -40 }) togetherWith fadeOut(tween(120))
        }, label = "leg") { k ->
            legs.getOrNull(k)?.let { l -> Panel(s, l, k, legs, now, clock, openLeg == k, { openLeg = k }, ride, door, walkAfter, current) }
        }
        if (legs.size > 1) legs.lastOrNull()?.let { last -> ArrivalCard(s, last, clock, ride, door, walkAfter) }
        // (0.21.30) a single leg off the plan: where the way on gets you, once found
        else if (s.better?.offPlan == true) legs.lastOrNull()?.let { last -> ArrivalCard(s, last, clock, ride, door, walkAfter) }
    }
}

@Composable
private fun Panel(s: RideState, l: RideTabs.LegIn, k: Int, legs: List<RideTabs.LegIn>, now: Double, clock: (Double) -> String, open: Boolean,
                  onOpen: () -> Unit, ride: RideFrame?, door: Double?, walkAfter: Int, current: @Composable () -> Unit) {
    val cur = k == s.index
    val (st, tone) = RideTabs.state(l, k, s.index, now)
    val shape = RoundedCornerShape(RideTabsLook.cardRadius)
    val border = when (tone) { RideTabs.Tone.MUTED, RideTabs.Tone.DONE -> DS.t.divider; RideTabs.Tone.LIVE, RideTabs.Tone.OK -> DS.t.legQuiet; else -> DS.t.warning }
    Column(Modifier.fillMaxWidth().clip(shape).background(DS.t.surface).border(1.dp, DS.t.divider, shape).padding(start = 16.dp, end = 16.dp, top = 18.dp, bottom = 8.dp)) {
        Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(RideTabs.title(l), color = DS.t.text, style = DSType.title, modifier = Modifier.semantics { heading() },
                    textDecoration = if (RideTabs.isCancelled(l)) TextDecoration.LineThrough else null)
                Text(RideTabs.sub(l, k, s.index, now, s.accuracy?.toInt()), color = DS.t.secondary, style = DSType.footnote)
            }
            Text(st, Modifier.clip(RoundedCornerShape(8.dp)).border(1.dp, border, RoundedCornerShape(8.dp)).padding(horizontal = 8.dp, vertical = 4.dp),
                color = RideTabsLook.tone(tone, true), style = DSType.footnoteStrong)
        }
        val banners = RideTabs.banners(l, cur, clock)
        if (banners.isNotEmpty()) Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { banners.forEach { TabBanner(it) } }
        Column(Modifier.padding(top = 12.dp)) { if (cur) current() else OtherStops(s, l, k, clock, open, onOpen) }
        // the change after it, or the walk at the end
        val next = legs.getOrNull(k + 1)
        val c = next?.let { RideTabs.change(l, it) }
        // (0.21.30, iOS 0.54.28) the one you're on doesn't stop at this leg's stop: no change there, said in orange
        // (travel S1c) by the frame: the planned ride too
        // (S1c review) NS's cut in the frame's own words ("This train ends at Tilburg today"), never "doesn't stop there"
        val offHere = cur && TravelScreens.notCalling(ride)
        val line = when {
            offHere -> TravelScreens.footer(ride, l.train, Fmt.place(s.leg?.toStop ?: l.to))
            c != null -> c.text
            // (travel S3a, INV-36) the one trip end, door kind (none when the core has none)
            next == null -> RideTabs.end(walkAfter, s.destination, door, clock)
            else -> null
        }
        if (line != null) {
            val warn = offHere || c?.warn == true
            Box(Modifier.fillMaxWidth().padding(top = 6.dp).height(1.dp).background(DS.t.divider))
            Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).padding(vertical = 4.dp).semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                DS.Symbol(if (warn) "exclamationmark.triangle" else if (c != null) "arrow.up.arrow.down" else "figure.walk", size = 18.dp,
                    tint = if (warn) DS.t.warning else DS.t.secondary, fill = warn)
                Text(line, color = if (warn) DS.t.warning else DS.t.secondary, style = if (warn) DSType.subStrong else DSType.sub)
            }
        }
    }
}

/** A leg you're not on: its stops from the copy of its ride saved as the trip started (`RideCache`), else where you get
 *  on and off; the first and last with their platforms, the rest folding away past 3. */
@Composable
private fun OtherStops(s: RideState, l: RideTabs.LegIn, k: Int, clock: (Double) -> String, open: Boolean, onOpen: () -> Unit) {
    val color = RideTabsLook.fill(l.train)
    val (st, tone) = RideTabs.state(l, k, s.index, nl.haltewekker.core.Iso.now())
    val tagColor = if (tone == RideTabs.Tone.LATE || tone == RideTabs.Tone.WARN) DS.t.warning else DS.t.secondary
    val struck = RideTabs.isCancelled(l)
    val mids = middleStops(s, k)
    val (rows, more) = RideStops.list(mids.size, open)
    val firstSub = l.depPlatform?.let { if (l.train) "platform $it" else "stop $it" }
    val lastSub = listOfNotNull("get off", l.arrPlatform?.let { if (l.train) "platform $it" else "stop $it" }).joinToString(" · ")
    RideRailRow(l.from, l.dep?.let(clock), color, sub = firstSub, tag = if (k < s.index) null else st, tagColor = tagColor, strong = true, first = true, struck = struck)
    mids.take(rows).forEach { m -> RideRailRow(m.name, (m.arrival ?: m.departure)?.let(clock), color, struck = struck) }
    if (more > 0) Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button, onClick = onOpen).semantics { contentDescription = "$more more stops" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.padding(start = 5.dp, end = 5.dp).width(4.dp).height(DS.hit).background(color))
        Text(RideStops.moreWords(more), color = DS.t.text, style = DSType.subStrong)
    }
    RideRailRow(l.to, l.arr?.let(clock), color, sub = lastSub, tag = if (k == s.trip.rides.size - 1 || k < s.index) null else "you get off",
        strong = true, end = true, last = true, struck = struck)
}

/** The stops between where you get on and off, from the saved copy of the leg's ride. */
private fun middleStops(s: RideState, k: Int): List<TripStop> {
    val r = s.trip.rides.getOrNull(k) ?: return emptyList()
    val saved = RideCacheStore.saved(r.tripId, s.startedAt, nl.haltewekker.core.Iso.now()) ?: return emptyList()
    val stops = saved.stops
    if (stops.size < 3) return emptyList()
    fun near(p: nl.haltewekker.core.GeoPoint?, after: Int): Int? {
        p ?: return null
        val i = stops.indices.filter { it > after }.minByOrNull { Geo.metres(stops[it].point, p) } ?: return null
        return if (Geo.metres(stops[i].point, p) < 1500) i else null
    }
    val a = near(r.from, -1) ?: 0
    val b = near(r.to, a) ?: (stops.size - 1)
    if (b <= a + 1) return emptyList()
    return (a + 1 until b).map { i -> TripStop(stops[i].name, stops[i].point, stops[i].arrival, stops[i].departure, stops[i].scheduled) }
}

@Composable
private fun ArrivalCard(s: RideState, last: RideTabs.LegIn, clock: (Double) -> String, ride: RideFrame?, door: Double?, walkAfter: Int) {
    // (0.21.30, iOS 0.54.28) off the plan: the way on's end once found ("Do this"), no time while it isn't
    val offer = s.better?.takeIf { it.offPlan }?.trip
    val lastArr = offer?.last?.arrival
    val walk = if (offer != null && lastArr != null) Math.max(0, Math.round((offer.end - lastArr) / 60).toInt()) else walkAfter
    // (travel S3a, ride-6, INV-36) the trip end is the core's door end (`frame.trip.doorEnd`), none while it has none
    val at = if (offer != null && lastArr != null) lastArr + walk * 60 else if (TravelScreens.notCalling(ride)) null else door
    // (0.21.29) the place and the stop together: "BUas" over "get off at St.Ignatiusstraat · 3 min walk"
    val words = nl.haltewekker.data.MyStop.card(s.destination, offer?.last?.toStop ?: last.to, walk)
    val shape = RoundedCornerShape(RideTabsLook.cardRadius)
    Row(Modifier.fillMaxWidth().clip(shape).background(DS.t.surface).border(1.dp, DS.t.divider, shape).padding(horizontal = 16.dp, vertical = 14.dp)
        .semantics(mergeDescendants = true) { contentDescription = "Arrive at ${words.line}" + (at?.let { " at ${clock(it)}" } ?: "") },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(18.dp).border(4.dp, DS.t.text, CircleShape))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(words.title, color = DS.t.text, style = DSType.bodyStrong)
            Text(words.sub, color = DS.t.secondary, style = DSType.footnote)
        }
        at?.let { Text(clock(it), color = DS.t.text, style = DSType.title) }
    }
}

// the trip's legs as the tabs take them

private fun trainName(line: String) = when (line) { "IC" -> "Intercity"; "SPR" -> "Sprinter"; "" -> "Train"; else -> line }

private fun legIn(s: RideState, k: Int, r: Ride, code: String?, rows: Map<String, List<TrainNoticeStore.Row>>, stops: Map<String, List<String>>,
                  ride: RideFrame? = null, now: Double = nl.haltewekker.core.Iso.now(),
                  nextDep: TravelScreens.NextDep? = null): RideTabs.LegIn {
    val cur = k == s.index
    // (U1U8) the leg you're on by its frame's line; before its first frame, the plan's (never the legacy vehicle line)
    val line = if (cur) ride?.vehicle?.line ?: r.line else r.line
    // (travel S1c, match-12) the leg you're on by its own vehicle's title: never "Intercity" for the bus that runs instead
    val name = if (cur && ride?.known == true) ride.vehicle.title else if (r.isTrain) trainName(line) else if (line.isEmpty()) "Bus" else "Bus $line"
    val german = nl.haltewekker.core.Country.onlyGermany(nl.haltewekker.live.LiveNeed.stops(r))
    // (Improve wave 1, B18) a German bay's "Pos. 16" reads "16"
    var l = RideTabs.LegIn(r.isTrain, line, name, r.fromStop, r.toStop, walkBefore = if (k == 0) 0 else r.walkBefore,
        depPlatform = RideTabs.stand(r.platform ?: r.plannedPlatform, german || nl.haltewekker.data.LineLabel.deFeed(r.tripId)),
        german = german)
    if (cur) {
        // (0.21.28) live also by its live times alone (a train by its times, NS's time at your stop)
        val tracked = s.legTracked
        // (travel S1c, INV-01, ride-8) the frame's arrival, delay and label (`Project.tab`): the same as the lock screen's,
        // late only by the vehicle's own live data or the stops it passed late, "on time" only from a live time
        // (travel S3a) at a change the leg is already the next ride: its departure is the core's change (INV-13); a
        // missed one shows none (S3a fix: never the plan's, which has gone or is another day's)
        val nd = nextDep?.takeIf { it.leg == k }
        l = l.copy(dep = if (nd != null) nd.at else r.departure, arr = ride?.arrival?.at?.toDouble(), live = TravelScreens.live(ride), tracked = tracked,
            schedArr = ride?.arrival?.scheduled?.toDouble(), shown = ride?.let { TravelScreens.shown(it, now) })
        // (0.21.30, iOS 0.54.28) it doesn't stop at this leg's stop: the leg is the one you're on, to its own last stop
        // (travel S1c: by the frame, the planned ride too; to where it ends today when NS says it ends early)
        // (travel S4) its own calls are the frame's rows
        TravelScreens.ownEndRow(ride, s.headsign)?.let { (to, at) ->
            l = l.copy(to = Fmt.place(to), arr = at, schedArr = null, arrPlatform = null)
        }
    } else {
        // (travel S3a, change-14, INV-13) the next ride by the core's change (its own live departure, rebuilt every pass),
        // with its words ("on time" only from a live time, "last known", "missed"); a missed one shows no departure, never
        // the plan's (S3a fix, logs-12/F16); the legs after it as planned
        val nd = nextDep?.takeIf { it.leg == k }
        l = l.copy(dep = if (nd != null) nd.at else r.departure, schedDep = nd?.scheduled ?: r.scheduledDeparture, arr = r.arrival,
            schedArr = r.scheduledArrival, live = nd?.live ?: false, cancelled = k > s.index && (r.cancelled || nd?.cancelled == true), shown = nd?.shown)
    }
    if (r.isTrain && k >= s.index && code != null) {
        val lines = TrainNoticeStore.lines(rows, stops, code, r, r.toStop)
        l = l.copy(notices = lines.map { RideTabs.Notice(it.kind.key, it.text, it.warn) })
    }
    return l
}

/** The change after leg `k` is tight by the rules the change card goes by (`ChangeRoom`, `ChangeFloor`). */
private fun tight(s: RideState, a: RideTabs.LegIn, b: RideTabs.LegIn, k: Int, ride: RideFrame?): Boolean {
    if (k == s.index && TravelScreens.notCalling(ride)) return false        // (0.21.30) no change there: the card says so
    val arr = a.arr ?: return false
    val dep = b.dep ?: return false
    val m = Math.floor((dep - arr) / 60).toInt()
    if (k == s.index && s.changeMiss != null) return true
    return ChangeRoom.changeNote(m, b.walkBefore, a.train, null).red || ChangeFloor.underFloor(arr, dep, a.train, b.train, 0, 0)
}

/** The next way for a cancelled leg, when the app already has one: the change guide's "take the 08:27 instead", or the
 *  first there of the next leg's buses it lists (`SafePick`, the plan's own pick rule). */
private fun alternative(s: RideState, k: Int): String? {
    if (k != s.index + 1) return null
    s.changeMiss?.let { return it }
    val planned = s.trip.rides.getOrNull(k)?.tripId
    val opts = s.changeChoices.filter { !it.cancelled && it.tripId != planned }
    val id = SafePick.suggested(opts.map { SafePick.Way(it.tripId, it.arrival, false) }, null) ?: return null
    val o = opts.firstOrNull { it.tripId == id } ?: return null
    return "Next: the ${o.line} at ${Fmt.time(o.departure)} from ${nl.haltewekker.ride.ChangeChoices.fromWords(o.letter, o.stop)}, there at ${Fmt.time(o.arrival)}"
}

/**
 * The leg you're on, in its panel: every stop still to come (the next 3, "N more stops ›", then yours), a tap making one
 * your stop on the last leg, with Undo; the next one's minutes green when live and 10 or fewer. (travel S4, ride-2,
 * live-20) The stops still to come are the frame's rows by where the vehicle is (`TravelScreens.ahead`), never the ones
 * whose times went by: a late bus without live times keeps the stops it hasn't reached.
 */
@Composable
fun CurrentStops(s: RideState, now: Double, ride: RideFrame? = null) {
    val r0 = s.leg ?: return
    // (0.21.30, iOS 0.54.28) it doesn't stop at this leg's stop: its own calls still to come, to its last stop
    // (travel S1c: by the frame, the planned ride too; up to where NS says it ends today; S4: the frame's rows)
    TravelScreens.ownAhead(ride)?.let { own -> OwnStops(s, own, now, RideTabsLook.fill(r0.isTrain), TravelScreens.live(ride)); return }
    val context = LocalContext.current
    var open by rememberSaveable(s.index) { mutableStateOf(false) }
    val r = s.leg ?: return
    val color = RideTabsLook.fill(r.isTrain)
    val live = TravelScreens.live(ride)      // (0.21.28) its live times count too (travel S1c: the frame's)
    val canSet = s.index == s.trip.rides.size - 1
    s.exitNote?.let { Text(it, color = DS.t.secondary, style = DSType.footnote, modifier = Modifier.padding(bottom = 6.dp)) }
    s.stopUndo?.let {
        androidx.compose.runtime.key(r.toStop) {
            DS.Toast(RideStops.setWords(r.toStop), onUndo = { RideService.send(context, RideService.ACTION_UNDO_STOP) }, seconds = 8.0)
        }
    }
    val ahead = TravelScreens.ahead(ride)
    val (rows, more) = RideStops.list(ahead.size, open)
    ahead.take(rows).forEachIndexed { k, st ->
        val mins = st.at?.let { Math.ceil((it - now) / 60).toInt() }
        val tag = if (k == 0) mins?.let { RideTabs.nextTag(it, live) } ?: ("next" to false) else null
        RideRailRow(st.name, st.at?.let { Fmt.time(it) }, color, tag = tag?.first, tagColor = if (tag?.second == true) DS.t.accentText else DS.t.secondary,
            strong = k == 0, first = k == 0,
            onTap = if (canSet && st.at != null && st.lat != null && st.lon != null) ({ RideService.setStop(context, st.name, st.lat, st.lon, st.at) }) else null)
    }
    if (more > 0) Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button) { open = true }.semantics { contentDescription = "$more more stops" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.padding(start = 5.dp, end = 5.dp).width(4.dp).height(DS.hit).background(color))
        Text(RideStops.moreWords(more), color = DS.t.text, style = DSType.subStrong)
    }
    // (travel S1c, INV-01) your stop's time is the frame's (none when it doesn't call there, or no frame of this leg yet)
    RideRailRow(r.toStop, ride?.arrival?.at?.let { Fmt.time(it.toDouble()) }, color, sub = "get off", tag = "your stop", tagColor = DS.t.text,
        strong = true, end = true, first = ahead.isEmpty(), last = true)
    s.doorSide?.let { d ->
        Row(Modifier.padding(start = 26.dp, bottom = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            DS.Symbol("door.left.hand.open", size = 14.dp, tint = DS.t.text)
            Text(d, color = DS.t.text, style = DSType.footnoteStrong)
        }
    }
}

/** (0.21.30, iOS 0.54.28 `ownStops`) Its own calls still to come (the next 3, "N more stops ›"), its last stop last.
 *  (travel S4) The frame's rows still to come by where it is (`TravelScreens.ownAhead`), never by the clock. */
@Composable
private fun OwnStops(s: RideState, own: List<TravelScreens.Ahead>, now: Double, color: androidx.compose.ui.graphics.Color, live: Boolean) {
    var open by rememberSaveable(s.index, s.vehicleTripId) { mutableStateOf(false) }
    val last = own.last()
    val ahead = own.dropLast(1)
    val (rows, more) = RideStops.list(ahead.size, open)
    ahead.take(rows).forEachIndexed { k, st ->
        val at = st.at
        val mins = at?.let { Math.ceil((it - now) / 60).toInt() }
        val tag = if (k == 0) mins?.let { RideTabs.nextTag(it, live) } ?: ("next" to false) else null
        RideRailRow(Fmt.place(st.name), at?.let { Fmt.time(it) }, color, tag = tag?.first, tagColor = if (tag?.second == true) DS.t.accentText else DS.t.secondary,
            strong = k == 0, first = k == 0)
    }
    if (more > 0) Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button) { open = true }.semantics { contentDescription = "$more more stops" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.padding(start = 5.dp, end = 5.dp).width(4.dp).height(DS.hit).background(color))
        Text(RideStops.moreWords(more), color = DS.t.text, style = DSType.subStrong)
    }
    RideRailRow(Fmt.place(last.name), last.at?.let { Fmt.time(it) }, color, tag = "last stop", tagColor = DS.t.secondary,
        strong = true, end = true, first = ahead.isEmpty(), last = true)
}

/** (gallery) Every state of the train tab, for the probe's screenshots and a look by hand. */
@Composable
fun RideTabsDemo(state: RideTabs.Demo) {
    val now = nl.haltewekker.core.Iso.now()
    val first = RideTabs.LegIn(false, "305", "Bus 305", "Uden", "Eindhoven Centraal", dep = now - 600, schedDep = now - 600, arr = now + 1260,
        schedArr = now + 1260, live = true, tracked = true, arrPlatform = "K")
    val clock: (Double) -> String = { Fmt.time(it) }
    val legs = RideTabs.demoLegs(first, state, now, clock)
    val tabs = RideTabs.tabs(legs, 0, 1, clock)
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Ride tabs · ${state.key}", color = DS.t.text, style = DSType.headline)
        RideLegTabBar(tabs) {}
        val l = legs[1]
        val (st, tone) = RideTabs.state(l, 1, 0)
        Text("${RideTabs.title(l)} · $st", color = RideTabsLook.tone(tone, true), style = DSType.subStrong)
        RideTabs.banners(l, false, clock).forEach { TabBanner(it) }
        RideTabs.change(legs[1], legs[2])?.let { Text(it.text, color = if (it.warn) DS.t.warning else DS.t.secondary, style = DSType.sub) }
    }
}
