package nl.haltewekker.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Transit
import nl.haltewekker.travel.ChosenTrip
import nl.haltewekker.travel.DockDetent
import nl.haltewekker.travel.DockLine
import nl.haltewekker.ui.DockStep
import nl.haltewekker.ui.Fmt
import nl.haltewekker.ui.RidePill
import nl.haltewekker.ui.TrainNoticeLines
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.ds.Symbol

/** (0.22.0) The page's bottom: the standing bus question (Yes / No), or the background look. */
class ChosenQuiet(val title: String, val action: () -> Unit)

/**
 * (0.21.19, iOS 0.54.17) The open dock's height for the chosen trip page: "medium" (half up) or "large" (all the way).
 * `OpenDockSheet` provides it; elsewhere the page is all the way up.
 */
val LocalDockDetent = androidx.compose.runtime.compositionLocalOf { "large" }

/**
 * (0.22.0, iOS 0.55.0, concept T2 "Leave-in hero") The chosen trip: the dock opened all the way. "To Sint Lucas ⌄" (the
 * destination switcher) by the close chevron; one ring that says when to leave, the times and the lines under it; three
 * times of the same lines to swap between (a 250 ms fade and slide); the steps folded away ("5 steps", the departures
 * board inside the first ride's step); one green button (Take, or the dock's next step once taken) and a plain one under
 * it. The watching, the dock and the ride are unchanged: Take does what Take did, the dock's step what the dock's does.
 * No green words on it (`ChosenTrip`, docs/chosen-trip-vectors.json).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ChosenTripPage(title: String, menu: List<Pair<String, () -> Unit>>, trips: List<DoorTrip>, anchor: DoorTrip, shown: DoorTrip,
                   dockedId: String?, step: DockStep?, now: Double, destination: String, destName: String, home: Boolean,
                   onClose: () -> Unit, onPick: (DoorTrip) -> Unit, onTake: (DoorTrip) -> Unit, onSwitch: (DoorTrip) -> Unit,
                   quiet: ChosenQuiet?, question: String? = null, onNo: (() -> Unit)? = null, onYes: (() -> Unit)? = null) {
    val c = DS.t
    val reduce = reduceMotion()
    val large = LocalConfiguration.current.fontScale >= 1.3f
    val detent = LocalDockDetent.current
    // (travel S8b, INV-34) a trip's door end as the core says it: the docked one's moved by its first ride's fed lateness
    // (`frame.fed`, `DockLooks.end`), any other as planned
    val frame by nl.haltewekker.ride.TravelHost.frame.collectAsState()
    val endOf: (DoorTrip) -> Double = { nl.haltewekker.travel.DockLooks.end(it, frame.dock, frame.fed) }
    val density = LocalDensity.current
    val window = androidx.compose.ui.platform.LocalView.current
    // (0.21.19, field: half up, the page was laid out for all the way up and its button sat below the edge) the part of
    // the page on screen now: half up, dragged, or all the way. The sheet keeps its full height; the page fits what shows.
    var top by remember { mutableStateOf<Float?>(null) }
    val navBottom = androidx.compose.foundation.layout.WindowInsets.navigationBars.getBottom(density)
    BoxWithConstraints(Modifier.fillMaxSize().background(c.surface)
        .onGloballyPositioned { top = it.positionInWindow().y }) {
        val full = maxHeight
        val seen = top?.let { t -> with(density) { (window.rootView.height - t).coerceAtLeast(0f).toDp() } }
        val pageH = if (seen != null && seen < full) seen else full
        val dockedShown = shown.id == dockedId
        val here = dockedShown && step != null && (step.state == nl.haltewekker.travel.TripDock.State.AT_STOP ||
            step.state == nl.haltewekker.travel.TripDock.State.BOARDING || step.primary == DockLine.Primary.WAIT) && shown.rides.isNotEmpty()
        val timeIds = ChosenTrip.times(anchor.id, trips.map { ChosenTrip.Time(it.id, it.first.departure, it.rides.map { r -> r.line }) }, now)
        val (kind, label) = when {
            question != null && onYes != null -> ChosenTrip.Button.ON_IT to "Yes, start"
            // (travel S6a, dock-10, INV-28) no location permission: the dock's "Allow location", never "Stopped watching"
            dockedShown && step != null && step.needsLocation -> ChosenTrip.Button.ON_IT to nl.haltewekker.ui.ALLOW_LOCATION
            // (travel S6a, dock-13) the core's pick opens the list ("Which one are you on?"), never "I'm on the <planned line>"
            dockedShown && step != null && step.primary == DockLine.Primary.PICK -> ChosenTrip.Button.ON_IT to nl.haltewekker.travel.BoardAsk.PICK_TITLE
            else -> ChosenTrip.button(dockedShown && step != null, step?.primary ?: DockLine.Primary.NONE, Fmt.time(shown.first.departure),
                step?.walkTitle ?: "", step?.lineName ?: "", step?.next?.let { Fmt.time(it.first.departure) })
        }
        val fit = DockDetent.fit(DockDetent.Input(detent = detent, height = (pageH - with(density) { navBottom.toDp() }).value.toDouble(),
            largeText = large, here = here, times = timeIds.size > 1,
            button = if (label == null) DockDetent.Button.NONE else if (kind == ChosenTrip.Button.WAIT) DockDetent.Button.WAIT else DockDetent.Button.GREEN,
            look = quiet != null && question == null, standing = question != null))
        val ease = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)
        val show = if (reduce) tween<Float>(0) else tween(300, easing = ease)
        Column(Modifier.fillMaxWidth().height(pageH).align(Alignment.TopCenter)) {
            // 1. the close chevron and where to: the switcher is a tap on the title (all the way up: half up, the grabber)
            if (fit.header) Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 4.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.size(44.dp).clip(CircleShape).background(c.surface2).clickable(onClickLabel = "Close", role = Role.Button, onClick = onClose)
                    .semantics { contentDescription = "Close. It keeps watching, in the dock." }, contentAlignment = Alignment.Center) {
                    DS.Symbol("chevron.down", size = 18.dp, tint = c.text)
                }
                var open by remember { mutableStateOf(false) }
                Box(Modifier.weight(1f)) {
                    Row(Modifier.heightIn(min = DS.hit).clip(RoundedCornerShape(10.dp)).clickable(onClickLabel = "Change where you’re going", role = Role.Button) { open = true }
                        .semantics { heading(); contentDescription = "$title. Tap to change where you’re going." }.padding(end = 6.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(title, color = c.text, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 2)
                        DS.Symbol("chevron.down", size = 14.dp, tint = c.secondary)
                    }
                    DropdownMenu(open, onDismissRequest = { open = false }) {
                        menu.forEach { (label, act) -> DropdownMenuItem(text = { Text(label) }, onClick = { open = false; act() }) }
                    }
                }
            }
            // (0.21.25, iOS 0.54.23, field: the ring cut off under the header) all the way up the hero is fixed under the
            // header, as T2 has it: only the times, the steps and the rest scroll (at large text all of it does)
            val pinned = !fit.row && !large
            val hero: @Composable () -> Unit = {
                // (0.21.19) half up: the same hero made small, the ring (170 / 1.618) beside the times and the lines
                if (fit.row) {
                    HeroRow(shown, endOf(shown), dockedShown, step, now, fit, here, if (kind == ChosenTrip.Button.WAIT) label else null, reduce)
                } else {
                // 2. the hero: the golden ratio's smaller part of the page (at large text: as tall as it needs)
                // a swap fades and slides in (250 ms); a new answer for the same ride (its live time) doesn't
                val fade = remember { Animatable(1f) }
                var last by remember { mutableStateOf(shown.first.tripId) }
                LaunchedEffect(shown.first.tripId) {
                    if (shown.first.tripId == last) return@LaunchedEffect
                    last = shown.first.tripId
                    fade.snapTo(0f); fade.animateTo(1f, tween(250, easing = EaseOut))
                }
                val slide = with(LocalDensity.current) { 8.dp.toPx() }
                Column(Modifier.fillMaxWidth().heightIn(min = if (large) 0.dp else pageH * ChosenTrip.HERO_SHARE.toFloat())
                    .graphicsLayer { alpha = fade.value; translationY = if (reduce) 0f else (1f - fade.value) * slide }
                    .padding(start = 16.dp, end = 16.dp, top = 22.dp, bottom = 16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    // (travel S6a, dock-14) the dock's own ring: the core's target, the same as the dock bar's
                    val target = if (dockedShown && step != null) step.ringTarget else shown.start
                    val atStop = dockedShown && step != null && (step.state == nl.haltewekker.travel.TripDock.State.AT_STOP || step.state == nl.haltewekker.travel.TripDock.State.BOARDING)
                    val mins = DockLine.minutes(target, now)
                    // (0.21.16, H3 "Trip line with you") at the stop you board at: "YOU'RE HERE", the ride you wait for and
                    // the whole trip as one line, in place of the ring (the button below stays the dock's: "Waiting for the 305")
                    if (here) {
                        nl.haltewekker.ui.HereCard(shown, trips, now, if (home) "home" else destName, onPick)
                    } else {
                    HeroRing(mins, atStop, ChosenTrip.ringSize(large).dp, reduce, Fmt.time(target))
                    Text("${Fmt.time(shown.first.departure)} → ${Fmt.time(endOf(shown))}", color = c.text, fontSize = 26.sp, fontWeight = FontWeight.ExtraBold,
                        style = TextStyle(fontFeatureSettings = "tnum"), textAlign = TextAlign.Center)
                    Legs(shown, center = true)
                    }
                }
                }
            }
            if (pinned) hero()
            Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())) {
                if (!pinned) hero()
                Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    // (0.21.19, H3) half up at the stop: the trip line with you under the small hero (all the way up it is the hero)
                    AnimatedVisibility(fit.row && fit.here, enter = fadeIn(show), exit = fadeOut(show)) {
                        nl.haltewekker.ui.HereCard(shown, trips, now, if (home) "home" else destName, onPick)
                    }
                    // 3. the other times: the one before, this one, the one after (the same lines), never a fourth
                    val times = timeIds.mapNotNull { id -> trips.firstOrNull { it.id == id } }
                    AnimatedVisibility(fit.times && times.size > 1, enter = fadeIn(show) + expandVertically(), exit = fadeOut(show) + shrinkVertically()) {
                    FlowRow(Modifier.fillMaxWidth().selectableGroup().semantics { contentDescription = "Other times" },
                        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        times.forEach { t ->
                            val on = t.id == shown.id
                            val bg by animateColorAsState(if (on) c.surface3 else Color.Transparent, tween(200), label = "time")
                            Box(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(22.dp)).background(bg)
                                .border(BorderStroke(1.dp, if (on) c.legQuiet else c.divider), RoundedCornerShape(22.dp))
                                .selectable(selected = on, role = Role.RadioButton) { onPick(t) }
                                .semantics { contentDescription = "Leave ${Fmt.time(t.first.departure)}, there ${Fmt.time(endOf(t))}" }
                                .padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
                                Text(Fmt.time(t.first.departure), color = c.text, fontSize = 15.sp, fontWeight = FontWeight.Bold,
                                    style = TextStyle(fontFeatureSettings = "tnum"))
                            }
                        }
                    }
                    }
                    // 4. the steps, folded away
                    AnimatedVisibility(fit.steps, enter = fadeIn(show) + expandVertically(), exit = fadeOut(show) + shrinkVertically()) {
                        // (travel S6b, INV-27) the docked trip's walk step at the core's one leave clock; (S8b review,
                        // live-4) its Arrive step at the fed door end (`frame.fed`), as the hero and the trip line
                        StepsCard(shown, trips, destination, destName, home, reduce, onSwitch,
                            leave = if (dockedShown && step != null) step.leaveAt else shown.start, end = endOf(shown))
                    }
                    // (0.21.19) NS's word on the trip's trains (the trip line says it at the stop)
                    if (fit.details && !here) TrainNoticeLines(shown.rides)
                    // no room by the button: the look with the screen off here, a scroll away
                    if (!fit.lookPinned && question == null) quiet?.let { q -> PlainButton(q.title, q.action) }
                    Spacer(Modifier.height(8.dp))
                }
            }
            // 5. one green button, a plain one under it
            Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 12.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                // (travel S6a, dock-13) "Which one are you on?" tapped: the list, each one tap (the dock's own)
                if (dockedShown && step != null && step.picking && question == null) step.pick() else {
                if (question != null) Text(question, color = c.text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth(), style = TextStyle(fontFeatureSettings = "tnum"))
                if (label != null && kind == ChosenTrip.Button.WAIT && fit.waitInline) {
                    // (0.21.19) half up on a small phone: the wait is said in the hero, the button stays
                    PlainButton("I’m on the ${step?.lineName ?: ""}") { step?.run?.invoke() }
                } else if (label != null && kind == ChosenTrip.Button.WAIT) {
                    Box(Modifier.fillMaxWidth().heightIn(min = 54.dp).clip(RoundedCornerShape(14.dp)).background(c.surface2)
                        .border(1.dp, c.divider, RoundedCornerShape(14.dp)).padding(horizontal = 16.dp, vertical = 12.dp), contentAlignment = Alignment.Center) {
                        nl.haltewekker.ui.FitLine(label, c.text, FontWeight.SemiBold, 17.sp, Modifier.fillMaxWidth())
                    }
                    Box(Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).clickable(role = Role.Button) { step?.run?.invoke() },
                        contentAlignment = Alignment.Center) {
                        Text("I’m on the ${step?.lineName ?: ""}", color = c.secondary, fontSize = 15.sp, textAlign = TextAlign.Center)
                    }
                } else if (label != null) Box(Modifier.fillMaxWidth().heightIn(min = 54.dp).clip(RoundedCornerShape(14.dp)).background(c.accent)
                    .clickable(role = Role.Button) {
                        when {
                            question != null && onYes != null -> onYes()
                            kind == ChosenTrip.Button.TAKE -> onTake(shown)
                            else -> step?.run?.invoke()
                        }
                    }.padding(horizontal = 16.dp, vertical = 12.dp), contentAlignment = Alignment.Center) {
                    // (0.21.20, field: the walk wrapped to two lines) one line, always (`DockLine.CTA_MAX`)
                    nl.haltewekker.ui.FitLine(label, nl.haltewekker.ui.theme.Tokens.onAccent, FontWeight.Bold, 17.sp, Modifier.fillMaxWidth())
                }
                val plain = if (question != null && onNo != null) ChosenQuiet("No", onNo) else quiet?.takeIf { fit.lookPinned }
                plain?.let { q -> PlainButton(q.title, q.action) }
                }
            }
        }
    }
}

/** The lines as chips with the summary after them ("158 › SPR · 1 h 32 · change at Den Bosch"). */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Legs(t: DoorTrip, center: Boolean) {
    val c = DS.t
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp, if (center) Alignment.CenterHorizontally else Alignment.Start),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        t.rides.forEachIndexed { k, r ->
            if (k > 0) Text("›", color = c.secondary, fontSize = 14.sp, modifier = Modifier.align(Alignment.CenterVertically).clearAndSetSemantics {})
            RidePill(r)
        }
        Text(ChosenTrip.summary(Fmt.minutes(t.totalMinutes), t.changes), color = c.secondary, fontSize = 14.sp,
            textAlign = if (center) TextAlign.Center else TextAlign.Start,
            style = TextStyle(fontFeatureSettings = "tnum"), modifier = Modifier.align(Alignment.CenterVertically))
    }
}

/**
 * (0.21.19, iOS 0.54.17) Half up: the hero made small. The ring (170 / 1.618) beside the times and the lines; at the
 * stop "You're here · Stop C"; with no room for the grey wait slab, "Waiting for the 305" here instead.
 */
@Composable
private fun HeroRow(t: DoorTrip, end: Double, dockedShown: Boolean, step: DockStep?, now: Double, fit: DockDetent.Fit, here: Boolean, wait: String?,
                    reduce: Boolean) {
    val c = DS.t
    val target = if (dockedShown && step != null) step.ringTarget else t.start     // (travel S6a, dock-14) the core's ring
    val atStop = dockedShown && step != null && (step.state == nl.haltewekker.travel.TripDock.State.AT_STOP || step.state == nl.haltewekker.travel.TripDock.State.BOARDING)
    val mins = DockLine.minutes(target, now)
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        HeroRing(mins, atStop, fit.ring.dp, reduce, Fmt.time(target))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (here) Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(nl.haltewekker.ui.HereBlue))
                val f = t.first
                val spot = DockLine.spot(f.isTrain, f.platform) ?: DockLine.stopName(f.fromStop)
                Text("YOU’RE HERE · ${spot.uppercase()}", color = c.secondary, fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp, maxLines = 1)
            }
            if (fit.waitInline && wait != null) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DS.Symbol("clock", size = 16.dp, tint = c.text)
                Text(wait, color = c.text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
            Text("${Fmt.time(t.first.departure)} → ${Fmt.time(end)}", color = c.text, fontSize = 22.sp, fontWeight = FontWeight.ExtraBold,
                style = TextStyle(fontFeatureSettings = "tnum"), maxLines = 1)
            Legs(t, center = false)
        }
    }
}

/** The plain button under the green one: neutral words, a full touch target. */
@Composable
private fun PlainButton(title: String, action: () -> Unit) {
    Box(Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).clickable(role = Role.Button, onClick = action),
        contentAlignment = Alignment.Center) {
        Text(title, color = DS.t.secondary, fontSize = 15.sp, textAlign = TextAlign.Center)
    }
}

/** The ring: grey above 10 min, green at 10 or less, orange at 5 or less; full at an hour. "leave in / 19 / min". */
@Composable
private fun HeroRing(minutes: Int, atStop: Boolean, size: androidx.compose.ui.unit.Dp, reduce: Boolean, time: String = "") {
    val c = DS.t
    val ring = ChosenTrip.ring(minutes)
    val color by animateColorAsState(when (ring.tone) { ChosenTrip.Tone.QUIET -> c.secondary; ChosenTrip.Tone.SOON -> c.accentText; ChosenTrip.Tone.NOW -> c.warning },
        if (reduce) tween(0) else tween(300), label = "ringColour")
    val ease = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)
    // (0.21.20, field: "5:41" ran into the stroke) the minutes, "1 h 20", or far off the time ("05:39", "leave at"), empty
    val face = DockLine.face(minutes, atStop, time)
    val p by animateFloatAsState(if (face.far) 0f else ring.progress.toFloat(), if (reduce) tween(0) else tween(600, easing = ease), label = "ring")
    val spoken = DockLine.ringSpoken(minutes, atStop, time)
    val small = size < 150.dp
    Box(Modifier.size(size).semantics { contentDescription = spoken }, contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(size)) {
            val sw = 12.dp.toPx() * (if (small) 0.8f else 1f)
            val r = this.size.width * (74f / 170f)
            val tl = Offset(center.x - r, center.y - r)
            val sz = Size(2 * r, 2 * r)
            drawArc(c.surface3, 0f, 360f, false, tl, sz, style = Stroke(sw))
            if (p > 0f) drawArc(color, -90f, 360f * p, false, tl, sz, style = Stroke(sw, cap = StrokeCap.Round))
        }
        // the number keeps the ring's size at any text size (the words around it say the rest)
        val d = LocalDensity.current
        // (0.21.19) the half dock's smaller ring: the number with it (40 at the large-text ring, as before)
        val numSp = with(d) { (if (small) minOf(40f, size.value * 0.33f).dp else 54.dp).toSp() }
        val wordSp = with(d) { (if (size < 110.dp) 12.dp else 13.dp).toSp() }
        val wordLh = with(d) { 16.dp.toSp() }
        // the width inside the stroke, a little less for its curve
        val inner = size * (2 * 74f / 170f) * 0.8f
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(inner).clearAndSetSemantics {}) {
            face.top?.let { nl.haltewekker.ui.FitLine(it, c.secondary, FontWeight.Normal, wordSp, Modifier.fillMaxWidth(), lineHeight = wordLh) }
            nl.haltewekker.ui.FitLine(face.number, c.text, FontWeight.ExtraBold, numSp, Modifier.fillMaxWidth(), minScale = 0.35f, lineHeight = numSp)
            if (face.unit.isNotEmpty()) nl.haltewekker.ui.FitLine(face.unit, c.secondary, FontWeight.Normal, wordSp, Modifier.fillMaxWidth(), lineHeight = wordLh)
        }
    }
}

/** "5 steps", folded: each step's time and what to do; the stops in between under a ride; the first ride's departures. */
@Composable
private fun StepsCard(t: DoorTrip, trips: List<DoorTrip>, destination: String, destName: String, home: Boolean, reduce: Boolean,
                      onSwitch: (DoorTrip) -> Unit, leave: Double, end: Double) {
    val c = DS.t
    // (0.21.25) folded for each trip shown
    var open by rememberSaveable(t.id) { mutableStateOf(false) }
    val steps = ChosenTrip.steps(leave, end, t.rides.map {
        ChosenTrip.Ride(it.line, it.isTrain, it.departure, it.arrival, it.fromStop, it.toStop, it.platform, it.walkBefore)
    }, destName, home, t.walkAfter)
    val title = ChosenTrip.stepsTitle(steps.size)
    val rot by animateFloatAsState(if (open) 180f else 0f, if (reduce) tween(0) else tween(250), label = "chevron")
    // the stops in between, once open (the trip's stops the app asks for its route; remembered a few minutes)
    val between = remember(t.id) { mutableStateMapOf<Int, List<String>>() }
    LaunchedEffect(open, t.id) {
        if (!open) return@LaunchedEffect
        t.rides.forEachIndexed { k, r ->
            if (between.containsKey(k) || r.tripId.isEmpty()) return@forEachIndexed
            val lt = try { Transit.trip(r.tripId, maxAge = 300.0) } catch (_: Exception) { null } ?: return@forEachIndexed
            between[k] = ChosenTrip.between(lt.stops.map { it.name }, lt.stops.map { it.arrival ?: it.departure }, r.departure, r.arrival, r.fromStop, r.toStop)
        }
    }
    val shape = RoundedCornerShape(18.dp)
    Column(Modifier.fillMaxWidth().clip(shape).background(c.surface2).border(1.dp, c.divider, shape)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(role = Role.Button) { open = !open }
            .semantics {
                stateDescription = if (open) "Expanded" else "Collapsed"
                if (open) collapse { open = false; true } else expand { open = true; true }
            }
            .padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = c.text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            DS.Symbol("chevron.down", Modifier.rotate(rot), size = 16.dp, tint = c.secondary)
        }
        val ease = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)
        AnimatedVisibility(open, enter = expandVertically(if (reduce) tween(0) else tween(300, easing = ease)),
            exit = shrinkVertically(if (reduce) tween(0) else tween(300, easing = ease))) {
            Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                steps.forEach { s ->
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(Fmt.time(s.at), color = c.text, fontSize = 14.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(48.dp).alignByBaseline(),
                                style = TextStyle(fontFeatureSettings = "tnum"))
                            Text(s.what, color = c.secondary, fontSize = 14.sp, modifier = Modifier.weight(1f).alignByBaseline())
                        }
                        val via = s.ride?.takeIf { s.kind == ChosenTrip.Kind.RIDE }?.let { between[it] }.orEmpty()
                        if (via.isNotEmpty()) Text(viaWords(via), color = c.secondary, fontSize = 13.sp, modifier = Modifier.padding(start = 60.dp))
                        if (s.board && t.first.fromId.isNotEmpty() && t.first.fromId != "onboard") Box(Modifier.padding(start = 60.dp)) {
                            Column { FromStopFold(t, trips.filter { it.id != t.id }, destination, plain = true, onSwitch = onSwitch) }
                        }
                    }
                }
            }
        }
    }
}

/** "3 stops: Berlicum · Rosmalen · Den Bosch Oost", the first few and how many more (Miller: a short chunk). */
private fun viaWords(stops: List<String>): String {
    val head = stops.take(4).joinToString(" · ")
    val more = stops.size - 4
    val n = if (stops.size == 1) "1 stop" else "${stops.size} stops"
    return if (more > 0) "$n: $head and $more more" else "$n: $head"
}
