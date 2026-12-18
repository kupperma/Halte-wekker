package nl.haltewekker.ui.screens

import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.ds.Symbol
import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animateTo
import androidx.compose.animation.core.tween
import androidx.compose.animation.rememberSplineBasedDecay
import androidx.compose.animation.core.calculateTargetValue
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.FlingBehavior
import androidx.compose.foundation.gestures.ScrollScope
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import nl.haltewekker.travel.ResultsPaging
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.ScrollAxisRange
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.horizontalScrollAxisRange
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.scrollBy
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.LineLabel
import nl.haltewekker.map.LiveMap
import nl.haltewekker.map.MapLine
import nl.haltewekker.travel.PlanPick
import nl.haltewekker.travel.ResultsChart
import nl.haltewekker.travel.PlanRows
import nl.haltewekker.travelcore.Num
import nl.haltewekker.travelcore.Plan
import nl.haltewekker.ride.TravelHost
import androidx.compose.runtime.collectAsState
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import nl.haltewekker.travel.WayWords
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * (0.19.6, iOS 0.53.0) Plan's trip results, concept S3 "Pan the chart like a camera": the map fills the screen with the
 * picked trip on it in its legs' colours; a see-through top (back, "To Home", the window as a chip that also opens
 * Leave at / Arrive by); a glass card with a two-hour chart of the trips you pan like a camera (drag left = later, it
 * snaps to half hours); and the pick with "Take the 20:49" at the bottom. The rules are `ResultsChart` (pure, vectors).
 * It replaces the list of ways and Your pick; the planner, its pick (`WayWords`/`SafePick`) and Take's dock are as
 * before. At font scale 1.5 and up the same trips are a list.
 */
object ResultsInk {
    val glass = Color(0xE01C1F23)          // rgba(28,31,35,.88): the chart card
    val glassBottom = Color(0xE61C1F23)    // .90: the bottom card
    val solid = Color(0xFF1C1F23)          // high contrast text, or no blur (API < 31)
    val hairline = Color(0x1AECEEF0)
    val text = Color(0xFFECEEF0)
    val secondary = Color(0xFFA3ABB3)
    val off = Color(0xFF6B747E)
    val band = Color(0xFF163A2C)           // the selected row, behind its bars
    val best = Color(0xFF4CC792)           // the best trip's arrival and tag
    val bestBorder = Color(0xFF12A070)
    val warn = Color(0xFFFF8A5C)           // a tight change
    val go = Color(0xFF0E7A55)             // the one green button
    val bus = Color(0xFFE0632E); val onBus = Color(0xFF14171A)
    // (0.21.24) every NS train NS blue, the one train token (was indigo): 4.6:1 on the glass, dark text on it
    val train = nl.haltewekker.ui.theme.tokenColor(nl.haltewekker.ui.theme.HWTokens.train.fill)
    val onTrain = nl.haltewekker.ui.theme.tokenColor(nl.haltewekker.ui.theme.HWTokens.train.text)
    val chip = Color(0xCC24282D)           // rgba(36,40,45,.8)
    val tickFull = Color(0xFF33383E); val tickHalf = Color(0xFF2C3137)
    val hatch = Color(0x0DECEEF0)
    val glow = Color(0x1FECEEF0)
    val skeleton = Color(0x14ECEEF0)
    fun ride(kind: String) = if (kind == "train") train else bus
    fun onRide(kind: String) = if (kind == "train") onTrain else onBus
}

/**
 * A planner way as the chart sees it (its lines as on its chips; tight and via in Plan's own words). (travel S8a)
 * `judged`: the row's state as drawn (`ResultsChart.judge`: the travel core's, `frame.plan`).
 */
fun chartTrip(t: DoorTrip, judged: String? = null): ResultsChart.Trip = ResultsChart.Trip(
    t.id, t.start, t.first.departure, t.end,
    t.rides.map { r ->
        ResultsChart.Leg(if (r.isTrain) "train" else LineLabel.kind(r.mode, false).ifEmpty { "bus" },
            if (r.isTrain) LineLabel.trainLabel(r.line) else r.line, r.departure, r.arrival)
    },
    WayWords.tight(t), WayWords.tightWords(t), WayWords.via(t), t.first.cancelled, judged)

private fun offsetNow(t: Double): Int = java.util.TimeZone.getDefault().getOffset((t * 1000).toLong()) / 1000

/** The selected way on the map: rides in their colours (bus, train), walks dotted; from you, to the place. */
fun chartRoute(t: DoorTrip?, me: GeoPoint?, to: GeoPoint?): List<MapLine> {
    t ?: return emptyList()
    val out = mutableListOf<MapLine>()
    val walk = 0xFFA3ABB3.toInt()
    var prev: GeoPoint? = me
    // (0.21.22) each ride on its road: the planner's own leg shapes, kept beside the trip (`TransitParse.routes`)
    val roads = nl.haltewekker.data.TransitParse.routes[t.id]?.filter { !it.walk }
    for ((i, r) in t.rides.withIndex()) {
        val a = if (r.fromLat != null && r.fromLon != null) GeoPoint(r.fromLat, r.fromLon) else null
        val b = if (r.toLat != null && r.toLon != null) GeoPoint(r.toLat, r.toLon) else null
        if (prev != null && a != null) out.add(MapLine(listOf(prev, a), walk, walk = true))
        val road = roads?.takeIf { it.size == t.rides.size }?.get(i)?.points
        if (a != null && b != null) out.add(MapLine(road ?: listOf(a, b), (if (r.isTrain) ResultsInk.train else ResultsInk.bus).toArgb(), opacity = 1.0))
        prev = b ?: prev
    }
    if (prev != null && to != null) out.add(MapLine(listOf(prev, to), walk, walk = true))
    return out
}

/** Where the selected way's points are, for the map's frame. */
fun chartFrame(t: DoorTrip?, me: GeoPoint?): List<GeoPoint> {
    t ?: return emptyList()
    val pts = t.rides.flatMap { r -> listOfNotNull(
        if (r.fromLat != null && r.fromLon != null) GeoPoint(r.fromLat, r.fromLon) else null,
        if (r.toLat != null && r.toLon != null) GeoPoint(r.toLat, r.toLon) else null) }
    val first = pts.firstOrNull()
    // you too, when you're near where it starts (as iOS 0.52.3)
    val near = me != null && first != null && abs(me.lat - first.lat) < 0.05 && abs(me.lon - first.lon) < 0.08
    return pts + listOfNotNull(if (near) me else null)
}

private fun reduceMotion(c: android.content.Context): Boolean =
    try { android.provider.Settings.Global.getFloat(c.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f } catch (_: Exception) { false }

/** High-contrast text (Accessibility settings) or the system's contrast turned up (API 34+): every surface solid. */
private fun highContrast(c: android.content.Context): Boolean {
    val hct = try { android.provider.Settings.Secure.getInt(c.contentResolver, "high_text_contrast_enabled", 0) == 1 } catch (_: Exception) { false }
    val more = Build.VERSION.SDK_INT >= 34 && try {
        (c.getSystemService(android.content.Context.UI_MODE_SERVICE) as android.app.UiModeManager).contrast > 0.3f
    } catch (_: Exception) { false }
    return hct || more
}

@Composable
fun PlanResults(
    title: String, destName: String, home: Boolean, place: GeoPoint?, me: GeoPoint?,
    trips: List<DoorTrip>, answer: List<DoorTrip>, selected: String?, onSelect: (String) -> Unit,
    now: Double, loading: Boolean, loadingMore: Boolean, error: String?, anchor: Double?, arriveBy: Boolean,
    onMore: (Double, Boolean) -> Unit, onBack: () -> Unit, onWhen: () -> Unit, menu: List<Pair<String, () -> Unit>>,
    onTake: (DoorTrip) -> Unit, dark: Boolean, loadedUntil: Double? = null,
    show: nl.haltewekker.travel.TripLoad.Show = nl.haltewekker.travel.TripLoad.Show.FRESH, staleAt: Double? = null,
    onRetry: () -> Unit = {}, onBoard: (() -> Unit)? = null, moreEnd: Boolean = false, moreFailed: Boolean = false,
    german: Boolean = false,
    extra: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val view = LocalView.current
    val reduce = remember { reduceMotion(context) }
    val solid = remember { highContrast(context) } || Build.VERSION.SDK_INT < 31
    val glass = if (solid) ResultsInk.solid else ResultsInk.glass
    val glassBottom = if (solid) ResultsInk.solid else ResultsInk.glassBottom
    val off = offsetNow(now)
    val big = LocalConfiguration.current.fontScale >= 1.5f

    // (travel S8a, SPEC 4.14) the core's Plan rows (`frame.plan`): each trip's state as the chart draws it, the window
    val planFlow = remember { TravelHost.frame.map { it.plan }.distinctUntilChanged() }
    val plan by planFlow.collectAsState(TravelHost.frame.value.plan)
    // (S8a review) each trip as the core judged it (`ResultsChart.judge`): one it has not judged is not offered; main's
    // clock rule only with no plan frame at all (the core out, SPEC 2.5). Take, the best and the words follow the state
    val judged = remember(plan) { plan?.rows?.associate { it.id to it.state } }
    val chart = remember(trips, judged, now) { ResultsChart.judge(trips.map { chartTrip(it) }, judged, now) }
    val byId = remember(trips) { trips.associateBy { it.id } }
    val chartById = remember(chart) { chart.associateBy { it.id } }
    // the best among the answer's own ways: an open one; a may-be-late bus only when none is open
    val bestId = remember(answer, chartById) { ResultsChart.best(answer.mapNotNull { chartById[it.id] }, null) }
    val pickId = selected?.takeIf { s -> chartById[s]?.let(ResultsChart::takeable) == true } ?: bestId
    val pick = pickId?.let { byId[it] }
    val bw = ResultsChart.bestWord(destName, home)

    // the window: where it opens (now, Leave at, Arrive by); the content starts at the earliest it can be
    val origin = remember(anchor, arriveBy) { ResultsChart.minStart(now, off) }
    // (travel S8a, plan-17) where it opens is the core's (`frame.plan.window`: the question's own start, earlier for a trip
    // you can take that sets off before it, never before half an hour ago); its rule over no rows while it has none for
    // this question. It follows the core until you move the window yourself
    val mode = PlanRows.mode(anchor, arriveBy)
    val forThis = plan?.mode == mode && plan?.at == anchor?.let(Num::round)
    val start0 = plan?.window?.takeIf { forThis }?.toDouble() ?: Plan.window(now, off, mode, anchor, emptyList(), null).toDouble()
    var start by remember(anchor, arriveBy) { mutableDoubleStateOf(start0) }
    var moved by remember(anchor, arriveBy) { mutableStateOf(false) }
    LaunchedEffect(start0) { if (!moved) start = max(start0, ResultsChart.minStart(now, off)) }
    val lo = max(origin, ResultsChart.minStart(now, off))
    // (0.20.2) the planner's own answers only: the other ways don't move where the next batch starts
    val lastDep = loadedUntil ?: chart.maxOfOrNull { it.depart }
    // (never before where it opened: a first answer of an hour's trips doesn't pull the window back)
    val hi = max(max(lo, start0), ResultsChart.maxStart(lastDep, now, off))
    LaunchedEffect(lo) { if (start < lo) start = lo }
    // more trips as the window nears the last one loaded
    val more by rememberUpdatedState(onMore)
    // (0.21.22) never again by itself after a page that didn't come (Later asks again), nor after the last one today
    LaunchedEffect(start, lastDep, loadingMore, moreFailed, moreEnd) {
        if (!loadingMore && !moreFailed && !moreEnd && lastDep != null && ResultsChart.needsMore(start, lastDep)) more(lastDep, false)
    }
    // (Berlin, 0.24.0) a plan to or from Germany whose every trip takes over five hours (Utrecht to Berlin): the track
    // grows to hold them (`ResultsChart.cap`); every Dutch plan keeps five hours
    val cap = remember(chart, german) { ResultsChart.cap(chart.minOfOrNull { it.arrive - it.start }, german) }
    val rows = ResultsChart.rows(chart, start, ResultsChart::takeable, bestId, cap = cap)
    // every window change: said politely (TalkBack)
    var said by remember { mutableStateOf<Double?>(null) }
    LaunchedEffect(start, rows.size) {
        if (said != null && said != start) view.announceForAccessibility(ResultsChart.announcement(start, rows.size, off))
        said = start
    }
    val step = { by: Int -> start = ResultsChart.step(start, by, lo, hi); moved = true }
    // (0.21.22, `ResultsPaging`) Later: half an hour on; at the end, the next page (and on once it's in); grey only when
    // there's nothing more today
    val laterState = ResultsPaging.later(start, hi, loadingMore || loading, moreEnd, moreFailed)
    var pendingLater by remember { mutableStateOf(false) }
    val later: () -> Unit = {
        when (ResultsPaging.tap(laterState)) {
            ResultsPaging.Action.STEP -> step(1)
            ResultsPaging.Action.ASK -> { pendingLater = true; lastDep?.let { more(it, true) } }
            ResultsPaging.Action.WAIT -> pendingLater = true
            ResultsPaging.Action.NONE -> {}
        }
    }
    LaunchedEffect(hi, loadingMore) {
        if (!pendingLater) return@LaunchedEffect
        if (ResultsPaging.stepAfterLoad(start, hi, pendingLater)) { pendingLater = false; start = ResultsChart.step(start, 1, lo, hi); moved = true }
        else if (!loadingMore) pendingLater = false
    }
    // dragged on past the last half hour (later): as Later
    val pull: () -> Unit = { if (!pendingLater && ResultsPaging.tap(laterState).let { it == ResultsPaging.Action.ASK || it == ResultsPaging.Action.WAIT }) later() }
    var live by remember { mutableDoubleStateOf(start) }      // the view while dragging (the chip and the bubble)

    Box(Modifier.fillMaxSize().background(ResultsInk.solid)) {
        // the map: the trip in the window between the top and the chart card (about 35 % of the screen down)
        val lines = remember(pick, me, place) { chartRoute(pick, me, place) }
        val frame = remember(pick?.id) { chartFrame(pick, me) }
        LiveMap(Modifier.fillMaxSize(), centre = me ?: place, me = me, dots = emptyList(), lines = lines,
            frame = frame, frameId = pick?.id, cover = if (big) 0.82 else 0.62, dark = dark, onBounds = { _, _, _ -> })
        Column(Modifier.fillMaxSize()) {
            Top(title, { ResultsChart.rangeText(live, off) }, loading, onBack, onWhen, menu)
            // (0.21.2, iOS 0.54.2 `TripLoad`) nothing to draw: what happened and what to do, never a bare axis
            val empty = if (trips.isEmpty() && !loading) nl.haltewekker.travel.TripLoad.empty(show, onBoard != null) else null
            if (empty != null) {
                Spacer(Modifier.weight(0.6f))
                EmptyCard(empty, glass, onRetry, onBoard)
                Spacer(Modifier.weight(0.4f))
            } else {
            if (show == nl.haltewekker.travel.TripLoad.Show.STALE && staleAt != null) StaleRow(now - staleAt, glass, onRetry)
            if (big) {
                Spacer(Modifier.height(8.dp))
                BigList(rows, chart, now, off, pickId, bestId, bw, start, lo, hi, step, onSelect, glass, Modifier.weight(1f),
                    ResultsPaging.hint(laterState), laterState, later)
            } else {
                Spacer(Modifier.weight(0.6f))
                ChartCard(rows, now, off, origin, start, lo, hi, live = { live = it }, onStart = { start = it; moved = true }, pickId, bestId, bw,
                    reduce, loadingMore || (loading && trips.isEmpty()), lastDep, step, onSelect, { pick?.let(onTake) }, glass,
                    hint = ResultsPaging.hint(laterState), laterState = laterState, onLater = later, onPull = pull, cap = cap)
                Spacer(Modifier.weight(0.4f))
            }
            }
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).navigationBarsPadding().padding(bottom = 12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                extra()
                if (error != null && trips.isEmpty()) Text(error, color = ResultsInk.text, fontSize = 15.sp,
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(glassBottom).padding(16.dp))
                if (pick != null) Bottom(pick, chartById[pick.id] ?: chartTrip(pick), pick.id == bestId, bw, glassBottom, big) { onTake(pick) }
            }
        }
    }
    LaunchedEffect(start) { live = start }
}

/** (0.21.2, iOS 0.54.2) The card with no trips: its title and why, Try again (the green button), the departures board. */
@Composable
private fun EmptyCard(e: nl.haltewekker.travel.TripLoad.Empty, glass: Color, onRetry: () -> Unit, onBoard: (() -> Unit)?) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).clip(RoundedCornerShape(22.dp)).background(glass)
        .padding(horizontal = 20.dp, vertical = 24.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(e.title, color = ResultsInk.text, fontSize = 20.sp, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier.semantics { heading() })
        Text(e.detail, color = ResultsInk.secondary, fontSize = 15.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        Box(Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(14.dp)).background(ResultsInk.go).clickable(onClick = onRetry)
            .padding(horizontal = 24.dp), contentAlignment = Alignment.Center) {
            Text(e.primary, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)
        }
        if (e.secondary != null && onBoard != null)
            Box(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).clickable(onClick = onBoard).padding(horizontal = 16.dp)
                .semantics { contentDescription = "${e.secondary}. Opens the departures of the stop nearest where you start" },
                contentAlignment = Alignment.Center) {
                Text(e.secondary, color = ResultsInk.text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            }
    }
}

/** (0.21.2) The last good answer on screen: how old it is, and Try again. */
@Composable
private fun StaleRow(age: Double, glass: Color, onRetry: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 6.dp).clip(RoundedCornerShape(14.dp)).background(glass)
        .padding(start = 14.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(nl.haltewekker.travel.TripLoad.staleText(age), color = ResultsInk.warn, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
            style = TextStyle(fontFeatureSettings = "tnum"), maxLines = 1, modifier = Modifier.weight(1f))
        Box(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).clickable(onClick = onRetry).padding(horizontal = 12.dp),
            contentAlignment = Alignment.Center) {
            Text("Try again", color = ResultsInk.text, fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
private fun Top(title: String, rangeOf: () -> String, loading: Boolean, onBack: () -> Unit, onWhen: () -> Unit, menu: List<Pair<String, () -> Unit>>) {
    var open by remember { mutableStateOf(false) }
    val range = rangeOf()
    // no hard edge: the fade runs out into the map
    Box(Modifier.fillMaxWidth().background(Brush.verticalGradient(0f to Color(0x73111417), 0.75f to Color(0x1F111417), 1f to Color.Transparent))) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 22.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.size(44.dp).clip(CircleShape).background(ResultsInk.chip).clickable(onClick = onBack)
                .semantics { contentDescription = "Back" }, contentAlignment = Alignment.Center) {
                DS.Symbol("chevron.left", size = 22.dp, tint = ResultsInk.text)
            }
            Box(Modifier.weight(1f)) {
                Row(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).clickable { open = true }
                    .semantics(mergeDescendants = true) { heading() }, verticalAlignment = Alignment.CenterVertically) {
                    Text(title, color = ResultsInk.text, fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 2,
                        style = TextStyle(shadow = Shadow(Color(0xB3000000), Offset(0f, 2f), 16f)))
                    DS.Symbol("chevron.down", size = 22.dp, tint = ResultsInk.text, label = "Change where to")
                }
                DropdownMenu(open, { open = false }) {
                    menu.forEach { (t, f) -> DropdownMenuItem(text = { Text(t) }, onClick = { open = false; f() }) }
                }
            }
            Row(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(22.dp)).clickable(onClick = onWhen)
                .semantics(mergeDescendants = true) { contentDescription = "Times shown: $range. Leave at or arrive by" },
                verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.height(40.dp).clip(RoundedCornerShape(20.dp)).background(ResultsInk.chip).padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (loading) CircularProgressIndicator(Modifier.size(14.dp), color = ResultsInk.secondary, strokeWidth = 2.dp)
                    Text(range, color = ResultsInk.text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                        style = TextStyle(fontFeatureSettings = "tnum"))
                }
            }
        }
    }
}

/** A fling's end: its projection (or, with Reduce Motion, where the finger let go) on the nearest half hour, at most 2 h. */
private class SnapFling(val decay: androidx.compose.animation.core.DecayAnimationSpec<Float>, val reduce: Boolean,
                        val pos: () -> Pair<Double, Double>, val settle: (Double, Double) -> Double, val toPx: (Double) -> Float,
                        val done: (Double) -> Unit) : FlingBehavior {
    override suspend fun ScrollScope.performFling(initialVelocity: Float): Float {
        val (cur, curPx) = pos()
        val proj = decay.calculateTargetValue(curPx.toFloat(), initialVelocity)
        val target = settle(cur, cur + (proj - curPx) / (toPx(cur + 1) - toPx(cur)))
        val tPx = toPx(target)
        if (reduce) { scrollBy(tPx - curPx.toFloat()); done(target); return 0f }
        var last = curPx.toFloat()
        AnimationState(initialValue = last, initialVelocity = initialVelocity).animateTo(tPx, tween(320, easing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f))) {
            scrollBy(value - last); last = value
        }
        done(target)
        return 0f
    }
}

@Composable
private fun ChartCard(rows: List<ResultsChart.Trip>, now: Double, off: Int, origin: Double, start: Double, lo: Double, hi: Double,
                      live: (Double) -> Unit, onStart: (Double) -> Unit, pickId: String?, bestId: String?, bw: String, reduce: Boolean,
                      loadingMore: Boolean, loadedUntil: Double?, step: (Int) -> Unit, onSelect: (String) -> Unit, onTake: () -> Unit, glass: Color,
                      hint: String, laterState: ResultsPaging.Later, onLater: () -> Unit, onPull: () -> Unit,
                      cap: Double = ResultsChart.MAX_SPAN) {
    val density = LocalDensity.current
    val view = LocalView.current
    val measurer = rememberTextMeasurer()
    val decay = rememberSplineBasedDecay<Float>()
    val rowsH = 26.dp + 44.dp * ResultsChart.MAX_ROWS
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).clip(RoundedCornerShape(22.dp)).background(glass)
        .border(1.dp, ResultsInk.hairline, RoundedCornerShape(22.dp)).padding(horizontal = 12.dp, vertical = 10.dp)) {
        Row {
            BoxWithConstraints(Modifier.weight(1f).height(rowsH)) {
                val wPx = constraints.maxWidth.toFloat()
                // (0.20.2) px per second: the track fits the rows' whole bars (`ResultsChart.span`), the flag's room kept free
                val capPx = with(density) { ResultsChart.CAP_ROOM.dp.toPx() }
                val span = ResultsChart.span(rows, start, cap)
                val pps = ((wPx - capPx).coerceAtLeast(1f) / span).toFloat()
                val toPx = { t: Double -> ((t - origin) * pps).toFloat() }
                val contentW = with(density) { ((hi + wPx / pps - origin) * pps).toFloat().toDp() }
                val scroll = rememberScrollState(toPx(start).roundToInt())
                val dragged by scroll.interactionSource.collectIsDraggedAsState()
                val startNow by rememberUpdatedState(start)
                val loNow by rememberUpdatedState(lo); val hiNow by rememberUpdatedState(hi)
                val fling = remember(pps, reduce) {
                    SnapFling(decay, reduce, pos = { Pair(origin + scroll.value / pps, scroll.value.toDouble()) },
                        settle = { cur, proj -> ResultsChart.settle(startNow, cur, proj, loNow, hiNow, reduce, off) }, toPx = toPx,
                        done = { onStart(it) })
                }
                // the buttons, VoiceOver-style steps and a new start move the view (instantly with Reduce Motion)
                // (0.20.2) re-packed rows on another scale: straight to the same half hour (no slide)
                val lastPps = remember { floatArrayOf(pps) }
                LaunchedEffect(start, pps, hi) {
                    val target = toPx(start).roundToInt()
                    val rescaled = lastPps[0] != pps
                    lastPps[0] = pps
                    if (abs(scroll.value - target) > 1 && !scroll.isScrollInProgress) {
                        if (reduce || rescaled) scroll.scrollTo(target) else scroll.animateScrollTo(target, tween(320, easing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)))
                    }
                }
                // haptics: a tick at each hour mark, a stronger one crossing now; the view for the chip and the bubble
                LaunchedEffect(pps) {
                    var prev: Double? = null
                    snapshotFlow { scroll.value }.collect { v ->
                        val viewT = origin + v / pps
                        live(Math.round(viewT / 60) * 60.0)      // whole minutes (a pixel is a few seconds)
                        val mid = viewT + ResultsChart.WINDOW / 2
                        prev?.let { p ->
                            val c = ResultsChart.crossings(p, mid, now, off)
                            if (c.now) view.performHapticFeedback(if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.GESTURE_THRESHOLD_ACTIVATE else HapticFeedbackConstants.CONTEXT_CLICK)
                            else if (c.hours > 0) view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                        }
                        prev = mid
                    }
                }
                val viewT = origin + scroll.value / pps
                val later = viewT >= start
                val glowL by animateFloatAsState(if (dragged && viewT < start - 60) 1f else 0f, tween(150), label = "early")
                val glowR by animateFloatAsState(if (dragged && viewT > start + 60) 1f else 0f, tween(150), label = "late")
                // (0.23.2, power P3 2.8, D3) the loading bars pulse three times while more loads, then stay (`CalmMotion`); before,
                // the pulse ran (and drew the chart again) every frame the chart was up, loading or not
                val pulseA = remember { androidx.compose.animation.core.Animatable(1f) }
                LaunchedEffect(loadingMore, reduce) {
                    pulseA.snapTo(1f)
                    if (reduce || !loadingMore) return@LaunchedEffect
                    repeat(nl.haltewekker.core.CalmMotion.SKELETON_PULSES) { pulseA.animateTo(0.5f, tween(800)); pulseA.animateTo(1f, tween(800)) }
                }
                val pickIdx = rows.indexOfFirst { it.id == pickId }

                // the window: one adjustable element (TalkBack scroll actions step half an hour), Earlier/Later/Take
                val actions = listOf(CustomAccessibilityAction("Earlier") { step(-1); true }, CustomAccessibilityAction("Later") { onLater(); true },
                    CustomAccessibilityAction("Take") { onTake(); true })
                Box(Modifier.fillMaxSize().clearAndSetSemantics {
                    contentDescription = "Trips over time. " + ResultsChart.announcement(start, rows.size, off)
                    horizontalScrollAxisRange = ScrollAxisRange({ (start - lo).toFloat() }, { (hi - lo).toFloat() })
                    scrollBy { x, _ -> if (x > 0) onLater() else step(-1); true }
                    customActions = actions
                }.graphicsLayer(compositingStrategy = CompositingStrategy.Offscreen).drawWithContent {
                    drawContent()
                    val e = 14.dp.toPx() / size.width
                    drawRect(Brush.horizontalGradient(0f to Color.Transparent, e to Color.Black, 1f - e to Color.Black, 1f to Color.Transparent),
                        blendMode = BlendMode.DstIn)
                }) {
                    // the selected row's band, behind the bars (never over them, never a ring)
                    if (pickIdx >= 0) Box(Modifier.fillMaxWidth().height(44.dp).offset(y = 26.dp + 44.dp * pickIdx)
                        .clip(RoundedCornerShape(10.dp)).background(ResultsInk.band))
                    // (0.21.22) a drag on past the end (the scroll can't take it): the next page, as Later
                    val pullNow by rememberUpdatedState(onPull)
                    val pullConn = remember(density) {
                        object : NestedScrollConnection {
                            var pulled = 0f
                            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                                if (source == NestedScrollSource.UserInput && available.x < 0f) {
                                    pulled -= available.x
                                    if (ResultsPaging.pulledPast((pulled / density.density).toDouble(), 0.0)) { pulled = 0f; pullNow() }
                                } else if (available.x > 0f || consumed.x != 0f) pulled = 0f
                                return Offset.Zero
                            }
                            override suspend fun onPreFling(available: androidx.compose.ui.unit.Velocity): androidx.compose.ui.unit.Velocity {
                                pulled = 0f
                                return androidx.compose.ui.unit.Velocity.Zero
                            }
                        }
                    }
                    Box(Modifier.fillMaxSize().nestedScroll(pullConn).horizontalScroll(scroll, flingBehavior = fling)) {
                        Canvas(Modifier.width(contentW).fillMaxHeight().pointerInput(rows, now) {
                            detectTapGestures { o ->
                                val i = ((o.y - 26.dp.toPx()) / 44.dp.toPx()).toInt()
                                val t = rows.getOrNull(i)
                                if (o.y >= 26.dp.toPx() && t != null && ResultsChart.takeable(t)) {
                                    view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK); onSelect(t.id)
                                }
                            }
                        }) {
                            val top = 26.dp.toPx(); val rh = 44.dp.toPx()
                            val x = { t: Double -> ((t - origin) * pps).toFloat() }
                            val vx = scroll.value.toFloat()
                            // past time hatched
                            val nx = x(now)
                            if (nx > 0) clipRect(0f, top, nx, size.height) {
                                var k = -size.height
                                while (k < nx) { drawLine(ResultsInk.hatch, Offset(k, size.height), Offset(k + size.height, top), 2.dp.toPx()); k += 8.dp.toPx() }
                            }
                            // half-hour lines and labels (none within 16 of the edges of what you see)
                            var t = ResultsChart.floorTick(origin, off)
                            while (x(t) <= size.width) {
                                val full = ((t + off) % 3600.0) == 0.0
                                drawLine(if (full) ResultsInk.tickFull else ResultsInk.tickHalf, Offset(x(t), top), Offset(x(t), size.height), 1f)
                                val rel = x(t) - vx
                                if (rel > 16.dp.toPx() && rel < wPx - 16.dp.toPx()) {
                                    val lay = measurer.measure(if (full) ResultsChart.hhmm(t, off) else ":30",
                                        TextStyle(color = if (full) ResultsInk.text else ResultsInk.secondary, fontSize = 12.sp,
                                            fontWeight = if (full) FontWeight.SemiBold else FontWeight.Normal, fontFeatureSettings = "tnum"))
                                    drawText(lay, topLeft = Offset(x(t) - lay.size.width / 2f, 4.dp.toPx()))
                                }
                                t += ResultsChart.TICK
                            }
                            // now
                            drawRect(ResultsInk.text, Offset(nx - 1.dp.toPx(), 22.dp.toPx()), Size(2.dp.toPx(), size.height - 22.dp.toPx()))
                            rows.forEachIndexed { i, tr ->
                                val y0 = top + i * rh
                                val a = if (ResultsChart.takeable(tr)) 1f else 0.38f
                                ResultsChart.segments(tr).forEach { g ->
                                    val p = ResultsChart.place(g.from, g.to, origin, 0.0, ResultsChart.minWidth(g.kind).dp.toPx().toDouble(), pps.toDouble())
                                    val gx = p.x.toFloat(); val gw = p.w.toFloat()
                                    when (g.kind) {
                                        "ride" -> {
                                            drawRoundRect(ResultsInk.ride(g.mode), Offset(gx, y0 + 8.dp.toPx()), Size(gw, 28.dp.toPx()), CornerRadius(6.dp.toPx()), alpha = a)
                                            val lay = measurer.measure(g.label, TextStyle(color = ResultsInk.onRide(g.mode), fontSize = 12.sp, fontWeight = FontWeight.ExtraBold))
                                            // (0.20.2) whole or not at all: a short bar is its colour, the trip's label says the line
                                            if (ResultsChart.labelFits(lay.size.width.toDp().value.toDouble(), gw.toDp().value.toDouble())) drawText(lay, topLeft = Offset(gx + (gw - lay.size.width) / 2, y0 + 22.dp.toPx() - lay.size.height / 2f), alpha = a)
                                        }
                                        "change" -> {
                                            // a long wait: a thin line, and the change block where you get on the next one
                                            val b14 = 14.dp.toPx()
                                            val long = gw > b14 + 6.dp.toPx()
                                            if (long) drawLine(ResultsInk.secondary, Offset(gx, y0 + 22.dp.toPx()), Offset(gx + gw - b14, y0 + 22.dp.toPx()), 2.dp.toPx(), alpha = a * 0.6f)
                                            val cx = if (long) gx + gw - b14 else gx
                                            val cw = if (long) b14 else gw
                                            drawRoundRect(ResultsInk.warn, Offset(cx, y0 + 14.dp.toPx()), Size(cw, 16.dp.toPx()), CornerRadius(6.dp.toPx()), alpha = a)
                                            val lay = measurer.measure("⇄", TextStyle(color = ResultsInk.onBus, fontSize = 11.sp, fontWeight = FontWeight.ExtraBold))
                                            drawText(lay, topLeft = Offset(cx + (cw - lay.size.width) / 2, y0 + 22.dp.toPx() - lay.size.height / 2f), alpha = a)
                                        }
                                        else -> drawLine(ResultsInk.secondary, Offset(gx, y0 + 21.5f.dp.toPx()), Offset(gx + gw, y0 + 21.5f.dp.toPx()), 3.dp.toPx(),
                                            pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx())), alpha = a)
                                    }
                                }
                                // (0.20.2) the end: a flag at the arrival, its time beside it (the best one green, as on the right)
                                val ex = x(tr.arrive)
                                drawRoundRect(ResultsInk.text, Offset(ex - 1.dp.toPx(), y0 + 6.dp.toPx()), Size(2.dp.toPx(), 32.dp.toPx()), CornerRadius(1.dp.toPx()), alpha = a)
                                val flag = measurer.measure(ResultsChart.hhmm(tr.arrive, off), TextStyle(color = if (tr.id == bestId) ResultsInk.best else ResultsInk.secondary,
                                    fontSize = 11.sp, fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum"))
                                drawText(flag, topLeft = Offset(ex + 4.dp.toPx(), y0 + 22.dp.toPx() - flag.size.height / 2f), alpha = a)
                            }
                            // loading more: skeleton bars where the next trips will be
                            val until = loadedUntil ?: origin
                            if (loadingMore && start + ResultsChart.WINDOW > until) {
                                for (i in rows.size until ResultsChart.MAX_ROWS) {
                                    val sx = x(max(start, until)) + 8.dp.toPx() + (i % 2) * 24.dp.toPx()
                                    drawRoundRect(ResultsInk.skeleton, Offset(sx, top + i * rh + 8.dp.toPx()), Size(64.dp.toPx(), 28.dp.toPx()),
                                        CornerRadius(6.dp.toPx()), alpha = pulseA.value)
                                }
                            }
                        }
                    }
                }
                // the edge you drag towards glows; the bubble says where it lands
                Box(Modifier.align(Alignment.CenterEnd).offset(y = 13.dp).width(64.dp).height(rowsH - 26.dp).alpha(glowR)
                    .background(Brush.horizontalGradient(listOf(Color.Transparent, ResultsInk.glow))))
                Box(Modifier.align(Alignment.CenterStart).offset(y = 13.dp).width(64.dp).height(rowsH - 26.dp).alpha(glowL)
                    .background(Brush.horizontalGradient(listOf(ResultsInk.glow, Color.Transparent))))
                if (dragged) Text(ResultsChart.bubble(later, ResultsChart.roundTick(viewT, off).coerceIn(lo, max(lo, hi)), off),
                    color = ResultsInk.onBus, fontSize = 14.sp, fontWeight = FontWeight.ExtraBold, style = TextStyle(fontFeatureSettings = "tnum"),
                    modifier = Modifier.align(Alignment.TopCenter).offset(y = 120.dp).clip(RoundedCornerShape(14.dp)).background(ResultsInk.text)
                        .padding(horizontal = 12.dp, vertical = 6.dp).clearAndSetSemantics { })
                // one element per trip for TalkBack (touches pass through to the chart)
                Column(Modifier.fillMaxWidth().offset(y = 26.dp)) {
                    rows.forEach { tr ->
                        val ok = ResultsChart.takeable(tr)
                        Box(Modifier.fillMaxWidth().height(44.dp).semantics {
                            contentDescription = ResultsChart.label(tr, ResultsChart.row(tr), tr.id == bestId, bw, off)
                            selected = tr.id == pickId
                            if (ok) onClick("Pick") { onSelect(tr.id); true } else disabled()
                            customActions = actions
                        })
                    }
                }
            }
            // the arrival times, fixed on the right
            Box(Modifier.width(48.dp).height(rowsH).clearAndSetSemantics { }) {
                rows.forEachIndexed { i, tr ->
                    Text(ResultsChart.hhmm(tr.arrive, off), color = when (tr.id) { bestId -> ResultsInk.best; pickId -> ResultsInk.text; else -> ResultsInk.secondary },
                        fontSize = 13.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, style = TextStyle(fontFeatureSettings = "tnum"),
                        modifier = Modifier.fillMaxWidth().offset(y = 26.dp + 44.dp * i + 13.dp))
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
            StepButton("‹ Earlier", start > lo) { step(-1) }
            // (0.20.2) at the last trip loaded it says why Later can't move (and TalkBack reads it then)
            Text(hint, color = ResultsInk.secondary, fontSize = 12.sp, maxLines = 1, modifier = (if (start >= hi) Modifier else Modifier.clearAndSetSemantics { }).weight(1f, fill = false).padding(horizontal = 4.dp))
            LaterButton(laterState, onLater)
        }
    }
}

/** (0.21.22) Later: a small spinner while its page comes, grey only when there's nothing more today. */
@Composable
private fun LaterButton(l: ResultsPaging.Later, onClick: () -> Unit) {
    val on = ResultsPaging.laterOn(l)
    Row(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).clickable(enabled = on, onClick = onClick).padding(horizontal = 8.dp)
        .semantics { contentDescription = if (l == ResultsPaging.Later.END) "Later. " + ResultsPaging.hint(l) else if (l == ResultsPaging.Later.LOADING) "Later. Loading" else "Later" },
        verticalAlignment = Alignment.CenterVertically) {
        Text(if (l == ResultsPaging.Later.LOADING) "Later" else "Later ›", color = if (on) ResultsInk.text else ResultsInk.off, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        if (l == ResultsPaging.Later.LOADING) {
            Spacer(Modifier.width(6.dp))
            CircularProgressIndicator(Modifier.size(12.dp), color = ResultsInk.text, strokeWidth = 1.5.dp)
        }
    }
}

@Composable
private fun StepButton(label: String, on: Boolean, onClick: () -> Unit) {
    Box(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).clickable(enabled = on, onClick = onClick).padding(horizontal = 8.dp),
        contentAlignment = Alignment.Center) {
        Text(label, color = if (on) ResultsInk.text else ResultsInk.off, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
    }
}

/** Font scale 1.5 and up: the same trips as a list, each with a strip of its parts to scale. */
@Composable
private fun BigList(rows: List<ResultsChart.Trip>, all: List<ResultsChart.Trip>, now: Double, off: Int, pickId: String?, bestId: String?, bw: String,
                    start: Double, lo: Double, hi: Double, step: (Int) -> Unit, onSelect: (String) -> Unit, glass: Color, modifier: Modifier,
                    hint: String, laterState: ResultsPaging.Later, onLater: () -> Unit) {
    Column(modifier.fillMaxWidth().padding(horizontal = 16.dp).clip(RoundedCornerShape(22.dp)).background(glass)
        .border(1.dp, ResultsInk.hairline, RoundedCornerShape(22.dp)).verticalScroll(rememberScrollState()).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            StepButton("‹ Earlier", start > lo) { step(-1) }
            Spacer(Modifier.weight(1f))
            LaterButton(laterState, onLater)
        }
        rows.forEach { tr ->
            val ok = ResultsChart.takeable(tr)
            val tag = ResultsChart.tag(tr, ResultsChart.row(tr), tr.id == bestId, bw)
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (tr.id == pickId) ResultsInk.band else Color.Transparent)
                .clickable(enabled = ok) { onSelect(tr.id) }
                .semantics(mergeDescendants = true) { contentDescription = ResultsChart.label(tr, ResultsChart.row(tr), tr.id == bestId, bw, off); selected = tr.id == pickId }
                .alpha(if (ok) 1f else 0.38f).padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("${ResultsChart.hhmm(tr.depart, off)} → ${ResultsChart.hhmm(tr.arrive, off)}", color = if (tr.id == bestId) ResultsInk.best else ResultsInk.text,
                    fontSize = 20.sp, fontWeight = FontWeight.Bold, style = TextStyle(fontFeatureSettings = "tnum"))
                Text(tag.text, color = when (tag.tone) { "warning" -> ResultsInk.warn; "best" -> ResultsInk.best; else -> ResultsInk.secondary }, fontSize = 15.sp)
                Row(Modifier.fillMaxWidth().height(10.dp).clip(RoundedCornerShape(5.dp))) {
                    ResultsChart.strip(tr).forEach { p ->
                        if (p.f > 0) Box(Modifier.weight(p.f.toFloat()).fillMaxHeight().background(when (p.kind) {
                            "walk" -> Color(0x33ECEEF0); "change" -> ResultsInk.warn; "train" -> ResultsInk.train; else -> ResultsInk.bus }))
                    }
                }
            }
        }
        if (start >= hi) Text(hint, color = ResultsInk.secondary, fontSize = 15.sp)
        if (rows.isEmpty()) Text(ResultsChart.announcement(start, 0, off), color = ResultsInk.secondary, fontSize = 15.sp)
    }
}

@Composable
private fun Bottom(t: DoorTrip, c: ResultsChart.Trip, best: Boolean, bw: String, glass: Color, big: Boolean, onTake: () -> Unit) {
    val off = offsetNow(c.depart)
    val tag = ResultsChart.tag(c, ResultsChart.row(c), best, bw)
    val border = when (tag.tone) { "warning" -> ResultsInk.warn; "best" -> ResultsInk.bestBorder; else -> ResultsInk.hairline }
    val title = PlanPick.goTitle(ResultsChart.hhmm(c.depart, off), t.last.toStop)
    val words: @Composable () -> Unit = {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text("${ResultsChart.hhmm(c.depart, off)} → ${ResultsChart.hhmm(c.arrive, off)}", color = ResultsInk.text, fontSize = 24.sp,
                fontWeight = FontWeight.Bold, style = TextStyle(fontFeatureSettings = "tnum"))
            Text(tag.text, color = when (tag.tone) { "warning" -> ResultsInk.warn; "best" -> ResultsInk.best; else -> ResultsInk.secondary },
                fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            // (0.19.1) its train ends before your stop: the action to plan again
            nl.haltewekker.ui.TrainNoticeLines(t.rides, ink = ResultsInk.warn, onlyAction = true)
        }
    }
    val button: @Composable (Modifier) -> Unit = { m ->
        Box(m.heightIn(min = 52.dp).clip(RoundedCornerShape(14.dp)).background(ResultsInk.go).clickable(onClick = onTake)
            .semantics { contentDescription = "$title. " + PlanPick.goHint(t.last.toStop) }.padding(horizontal = 20.dp, vertical = 12.dp),
            contentAlignment = Alignment.Center) {
            Text(title, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, style = TextStyle(fontFeatureSettings = "tnum"))
        }
    }
    val box = Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(glass).border(1.dp, border, RoundedCornerShape(24.dp))
        .padding(horizontal = 16.dp, vertical = 14.dp)
    if (big) Column(box, verticalArrangement = Arrangement.spacedBy(12.dp)) { words(); button(Modifier.fillMaxWidth()) }
    else Row(box, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.weight(1f)) { words() }
        button(Modifier)
    }
}
