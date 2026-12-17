package nl.haltewekker.ui.screens

import nl.haltewekker.ui.ds.Symbol

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.sp
import nl.haltewekker.ui.theme.DSType
import kotlin.math.roundToInt
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import nl.haltewekker.core.Iso
import nl.haltewekker.ride.Phase
import nl.haltewekker.ride.RideService
import nl.haltewekker.ride.RideState
import nl.haltewekker.ride.TravelScreens
import nl.haltewekker.ride.VehicleSource
import nl.haltewekker.ui.BigButton
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Fmt
import nl.haltewekker.ui.Header
import nl.haltewekker.ui.HoldButton
import nl.haltewekker.ui.LegRow
import nl.haltewekker.ui.LinePill
import nl.haltewekker.ui.Note
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.theme.DS

/**
 * The ride: what you're on, how far your stop is, when it rings and when you're there; stop the alarm, end it.
 * (0.20.0, iOS `RideViewNew`) Laid out as on iOS: "Home ⌄" at the top right, the leg's kicker and its line over the
 * title, the GPS line, the one big number (minutes to your stop) with the way along under it, how far and how fast,
 * the stops ahead, then the change; Hold to end the trip stays at the bottom, above Android's own bar.
 */
/**
 * (travel S3a fix, INV-13) "Walk there" at the change: to the next ride's stop (leg `index`, `nx`), leaving when the
 * frame's change says (`TravelScreens.nextDep`, the same time the tab, the lock screen and the guide show); no time when
 * it is missed or not known, never the plan's departure. Null: no stop to walk to.
 */
internal fun changeWalk(nx: nl.haltewekker.data.Ride, nd: TravelScreens.NextDep?, index: Int): WalkTarget? {
    val to = nx.from ?: return null
    return WalkTarget(to, nx.fromStop, nx.platform, nd?.takeIf { it.leg == index }?.at, walkWhat(nx))
}

@Composable
fun RideScreen(s: RideState, onBack: () -> Unit) {
    val context = LocalContext.current
    BackHandler(onBack = onBack)
    var now by remember { mutableDoubleStateOf(Iso.now()) }
    nl.haltewekker.ui.WhileShown(Unit) { while (true) { now = Iso.now(); delay(5_000) } }   // (0.23.1) only on screen
    val leg = s.leg
    // (travel S1c, SPEC 4.5) the leg's frame: its time, words, kind and how it is known (`TravelScreens`), never the
    // legacy ones (`LegacyReaderTest.s1c`); no frame of this leg (yet): no time
    val frame by nl.haltewekker.ride.TravelHost.frame.collectAsState()
    val lf = TravelScreens.ride(frame, s.index)
    val notCalling = TravelScreens.notCalling(lf)
    // (0.19.9, iOS 0.52.5) its stops (every one, on the bar and in Stops ahead), and "I'm actually on…"
    var picking by remember { mutableStateOf(false) }
    if (picking) RidePickSheet(s) { picking = false }

    Column(Modifier.fillMaxSize().background(DS.t.page).safeDrawingPadding()) {
    // "Home ⌄": the ride made smaller (iOS 0.26.1), it goes on in the bar over the tabs
    // (0.21.14, V2) on the left, radius 14, in the text colour; "Leg 1 of 3" on the right
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        val homeShape = RoundedCornerShape(RideTabsLook.buttonRadius)
        Row(Modifier.heightIn(min = DS.hit).clip(homeShape).background(DS.t.surface).border(1.dp, DS.t.divider, homeShape).clickable(role = Role.Button, onClick = onBack)
            .semantics(mergeDescendants = true) { contentDescription = "Make the ride smaller" }.padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            DS.Symbol("chevron.down", size = 16.dp, tint = DS.t.text)
            Text("Home", color = DS.t.text, style = DSType.subStrong)
        }
        Spacer(Modifier.weight(1f))
        if (s.trip.rides.size > 1 && s.phase != Phase.FINISHED) Text("Leg ${s.index + 1} of ${s.trip.rides.size}", color = DS.t.secondary, style = DSType.footnote)
    }
    Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        when (s.phase) {
            // (0.21.23, iOS 0.54.21 `ArrivalAlert`) you're clearly awake: the calm card with Got it, no alarm
            Phase.ALARM -> if (s.alert.gentle) Panel {
                DS.Symbol("bell.badge.fill", size = 32.dp, tint = DS.t.warning)
                Text(nl.haltewekker.ride.ArrivalAlert.cardTitle(leg?.toStop ?: "your stop"), style = DSType.largeTitle, color = DS.t.text,
                    modifier = Modifier.semantics { heading() })
                // (SPEC 3.6) the alarm's own words: its legacy values (A0), as the alarm screen has them
                Text(nl.haltewekker.ride.AlarmWords.alertLine(s), color = DS.t.secondary, style = DSType.body)
                s.doorSide?.let { Text(it, color = DS.t.text, style = DSType.bodyStrong) }
                Text("No alarm while you’re on your phone. Not tapped within a minute, it rings as usual.", color = DS.t.secondary, style = DSType.footnote)
                BigButton(nl.haltewekker.ride.ArrivalAlert.GOT_IT) { RideService.send(context, RideService.ACTION_STOP_ALARM) }
            } else Panel {
                Text("Wake up", style = DSType.largeTitle, color = DS.t.warning)
                Text(nl.haltewekker.ride.AlarmWords.wakeLine(s), color = DS.t.text, style = DSType.body)
                if (s.quiet) Text("No headphones: it only vibrates, until you stop it.", color = DS.t.secondary, style = DSType.footnote)
                BigButton("Stop alarm") { RideService.send(context, RideService.ACTION_STOP_ALARM) }
            }
            Phase.FINISHED -> Panel {
                Text("You’re there", style = DSType.largeTitle, color = DS.t.accentText)
                Text("Your trip to ${s.destination} is done.", color = DS.t.text, style = DSType.body)
                BigButton("Close") { RideService.send(context, RideService.ACTION_END); onBack() }
            }
            else -> {}
        }
        // (A7, iOS 0.34/0.38) "305 or 306?": once, when two are still tied a minute after you left the stop
        s.ask?.let { q -> Panel {
            Text(q.title, style = DSType.headline, color = DS.t.text)
            Text(q.body, color = DS.t.secondary, style = DSType.sub)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                q.ids.forEachIndexed { k, id -> QuietButton(q.answers.getOrElse(k) { "This one" }) { RideService.send(context, RideService.ACTION_ANSWER, trip = id) } }
            }
        } }
        // (0.21.30, iOS 0.54.28 `OwnCalls`) it doesn't stop at your stop, or another one than planned: the best way on
        // from its own calls, the main card ("Get off at 's-Hertogenbosch 17:50 · bus 306 17:58 · home 18:33")
        // (travel S1c) by the frame: the planned ride too, and "This train ends at … today" when NS says it ends early
        if (notCalling || s.better?.offPlan == true) OffPlanPanel(s, lf?.words?.takeIf { notCalling })
        // (0.10.7, iOS 0.42.9) a later stop of the one you're on gets you there sooner
        else s.better?.let { b -> Panel {
            Text("A faster way: stay on", style = DSType.headline, color = DS.t.text)
            Text(b.text, color = DS.t.text, style = DSType.sub)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                QuietButton("Do this") { RideService.send(context, RideService.ACTION_BETTER_TAKE) }
                QuietButton("Keep my plan") { RideService.send(context, RideService.ACTION_BETTER_KEEP) }
            }
        } }
        // (A7, iOS 0.39.1) the wrong bus, and another line's bus at your stop
        s.wrongBus?.let { w -> Panel {
            Text(w.title, style = DSType.headline, color = DS.t.warning)
            Text(w.body, color = DS.t.text, style = DSType.sub)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                QuietButton("Pick again") { RideService.send(context, RideService.ACTION_PICK_AGAIN) }
                QuietButton("Got it") { RideService.send(context, RideService.ACTION_DISMISS, what = "wrong") }
            }
        } }
        s.otherAtStop?.let { o -> Panel {
            Text(o.title, style = DSType.headline, color = DS.t.warning)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(o.body, color = DS.t.text, style = DSType.sub, modifier = Modifier.weight(1f))
                QuietButton("Close") { RideService.send(context, RideService.ACTION_DISMISS, what = "other") }
            }
        } }
        if (leg != null && s.phase != Phase.FINISHED) {
            // the kicker and the title: "Leg 1 of 2 · You're on", the line and where it really goes
            val legWord: String? = null          // (0.21.14) "Leg 1 of 3" is in the top row
            // (travel S1c, match-16c) the frame's kicker: "You picked", "Checking which train", "You’re on"; none yet: riding
            val kicker = lf?.kicker ?: "Now riding"
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(listOfNotNull(legWord, kicker).joinToString(" · "), color = DS.t.secondary, style = DSType.subStrong)
                // (travel S1c, match-12) the title and the pill by the frame's own vehicle: a train found on a bus leg is a
                // train, the bus that runs instead of a train a bus. (U1U8) Before the leg's first frame: the plan's leg
                // (its kind, line and stop), never the legacy headline or line of a vehicle the frame hasn't taken yet
                val head = lf?.let { TravelScreens.headline(it, leg.toStop, s.stayOnTo) }
                val pillLine = lf?.vehicle?.line ?: leg.line
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    LinePill(pillLine, TravelScreens.pillKind(lf?.vehicle?.kind, pillLine, leg.kind, leg.line))
                    Text(head?.first ?: "${if (TravelScreens.kindWord(lf, leg.isTrain) == "train") "Train" else "Bus"} to ${leg.toStop}", color = DS.t.text, style = DSType.title,
                        modifier = Modifier.semantics { heading() })
                }
                // (0.21.30) "This train doesn't stop at Eindhoven" instead of "Get off at Eindhoven" (travel S1c: the frame's words)
                val words = lf?.words?.takeIf { notCalling }
                (words ?: head?.second)?.let { Text(it, color = if (words != null) DS.t.warning else DS.t.secondary, style = DSType.subStrong) }
                if (s.vehicleSource == VehicleSource.NONE) QuietButton("I’m on it") { RideService.send(context, RideService.ACTION_ON_IT) }
            }
            // GPS, and how the trip started
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DS.Symbol("location.fill", size = 14.dp, tint = DS.t.secondary)
                Text(s.accuracy?.let { "GPS ±${it.toInt()} m" } ?: "Finding GPS…", color = DS.t.secondary, style = DSType.footnote, modifier = Modifier.weight(1f))
                if (s.auto) Text("Started by itself", color = DS.t.accentText, style = DSType.footnoteStrong)
            }
            // (travel S1c, match-12, match-14) how it is known, by the frame's own kind, line and `how` (its own GPS only)
            Text((TravelScreens.howWords(lf) ?: "Looking for the ${TravelScreens.kindWord(lf, leg.isTrain)} you’re on…") +
                if (s.choosing.size > 1) " Checking: ${s.choosing.joinToString(" or ")}…" else "", color = DS.t.secondary, style = DSType.sub)
            // the one big thing: how long to your stop, and how far along you are
            // (0.21.23, iOS 0.54.21 `RideEta`) the time reconciled with the distance left; never 0 min while far
            // ("Arriving" near the stop); the bar by the distance along the road (8 December: 0 min, a full bar, 4.2 km out)
            // (0.21.30, iOS 0.54.28) it doesn't stop at your stop: the count goes to its own next call, by time
            // (travel S1c, INV-01) the frame's arrival and metres, as the dock and the notification count them
            // (S1c review) its own calls up to where NS says it ends today: never a count to a stop past the cut
            // (travel S4) its next call by where it is (the frame's rows), never by the clock or a fetch of the screen's
            val own = if (notCalling) TravelScreens.ownNextRow(lf) else null
            val arrivalAt = if (notCalling) own?.at else lf?.arrival?.at?.toDouble()
            val metresLeft = if (notCalling) null else lf?.metres?.toDouble()
            val cd = nl.haltewekker.ride.RideBar.countdown(arrivalAt, metresLeft, now)
            val mins = cd?.takeIf { it.unit == "min" }?.value?.toIntOrNull()
            val arriving = cd != null && cd.unit.isEmpty()
            val start = own?.before ?: TravelScreens.boardAt(lf) ?: leg.departure
            val end = arrivalAt ?: leg.arrival
            val byTime = ((now - start) / (end - start).coerceAtLeast(60.0)).coerceIn(0.0, 1.0)
            val legSpan = leg.from?.let { f -> leg.to?.let { t -> nl.haltewekker.core.Geo.metres(f, t) } }
            val byDistance = metresLeft?.let { d -> legSpan?.takeIf { it > 200 }?.let { (1 - d / it).coerceIn(0.0, 1.0) } }
            val p = if (notCalling) byTime else lf?.progress ?: byDistance ?: byTime
            val toName = own?.let { Fmt.place(it.name) } ?: leg.toStop
            Panel(padding = 20) {
                Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.semantics(mergeDescendants = true) {}) {
                    val dist = metresLeft
                    val big = if (arriving && s.phase != Phase.ALARM) "Arriving" else if (mins != null && s.phase != Phase.ALARM) "$mins" else dist?.let { Fmt.metres(it).substringBefore(" ") } ?: "–"
                    val unit = if (arriving && s.phase != Phase.ALARM) "at" else if (mins != null && s.phase != Phase.ALARM) "min" else dist?.let { Fmt.metres(it).substringAfter(" ") } ?: ""
                    // (0.21.14, V2) green only for live minutes of 10 or fewer
                    val liveNow = TravelScreens.live(lf)      // (0.21.28) its live times count too (travel S1c: the frame's)
                    val green = nl.haltewekker.ride.RideTabs.greenMinutes(if (mins != null && s.phase != Phase.ALARM) mins else null, liveNow)
                    Text(big, color = if (green) DS.t.accentText else DS.t.text,
                        style = DSType.number.copy(fontSize = if (big == "Arriving") 40.sp else 72.sp, lineHeight = if (big == "Arriving") 44.sp else 76.sp), maxLines = 1)
                    Column(Modifier.padding(bottom = 10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(if (unit == "at") "at $toName" else "$unit to $toName", color = DS.t.text, style = DSType.bodyStrong, maxLines = 2)
                        if (arrivalAt != null && unit == "min") Text("there at ${Fmt.time(arrivalAt)}", color = DS.t.secondary, style = DSType.sub)
                    }
                }
                // (0.19.9) the way along with every stop as a tick; (0.21.28, iOS 0.54.26) the long run said with its ends
                // ("Tilburg → Breda · no stops · 14 min"). (travel S4, ride-12) Both of the frame's rows still to come, by
                // where the vehicle is (`TravelScreens.dots`, `longRun`), never the stops whose times went by
                val longRun = if (own == null) TravelScreens.longRun(lf, leg.toStop, start, end, now) else null
                StopsBar(p, leg.kind, if (own == null) TravelScreens.dots(lf, start, end) else emptyList(),
                    fill = RideTabsLook.fill(leg.isTrain), runText = longRun?.let { nl.haltewekker.ride.RideStops.runWords(it) })
            }
            // how far, how fast (iOS `stats`)
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(DS.dockRadius)).background(DS.t.surface).padding(vertical = 12.dp)) {
                if (!notCalling) Stat(lf?.distanceText ?: "–", "to go", Modifier.weight(1f))
                val kmh = s.speed?.takeIf { it > 1 }?.let { "${(it * 3.6).roundToInt()} km/h" }
                Stat(kmh ?: "–", if (kmh == null) "standing still" else "speed", Modifier.weight(1f))
            }
            // when it rings: the wake distance, one step at a time
            if (s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE) Panel {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    DS.Symbol(if (s.phase == Phase.AWAKE) "bell.and.waves.left.and.right.fill" else "bell.fill", size = 20.dp,
                        tint = if (s.phase == Phase.AWAKE) DS.t.warning else DS.t.accentText)
                    Text(when (s.phase) {
                        Phase.SLEEPING -> "Rings ${Fmt.metres(s.wakeMetres)} before your stop. Sleep well."
                        else -> "You’re awake. It tells you when you’re there."
                    }, color = DS.t.text, style = DSType.sub, modifier = Modifier.weight(1f))
                }
                s.note?.let { if (s.phase == Phase.AWAKE) Text(it, color = DS.t.secondary, style = DSType.footnote) }
                if (s.phase == Phase.SLEEPING) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    val km = s.wakeMetres / 1000
                    QuietButton("−") { if (km > 0.5) RideService.send(context, RideService.ACTION_WAKE, km - 0.5) }
                    Text("%.1f km".format(km), color = DS.t.text, style = DSType.bodyStrong)
                    QuietButton("+") { if (km < 15) RideService.send(context, RideService.ACTION_WAKE, km + 0.5) }
                }
            }
            // (0.10.25, iOS 0.43.4) no headphones with the wake-up armed: it'll only buzz; out loud on this ride only if you say so
            val settings = (context.applicationContext as nl.haltewekker.App).store.settings.value
            if (s.buzzOnly(settings.headphonesOnly, settings.outLoudLater)) {
                Note(nl.haltewekker.ride.RingRule.BUZZ_ONLY_TEXT)
                QuietButton(nl.haltewekker.ride.RingRule.LOUD_THIS_RIDE_TITLE) { RideService.send(context, RideService.ACTION_LOUD_RIDE) }
            }
            // (0.19.9, iOS 0.20.5) "I'm actually on…": the buses and trains around you, one tap
            val asking = s.vehicleTripId == null || s.choosing.size > 1
            Text(if (asking) "Which one are you on?" else "Not this one?",
                Modifier.heightIn(min = DS.hit).clickable(role = androidx.compose.ui.semantics.Role.Button) { picking = true }.padding(vertical = 12.dp),
                color = DS.t.accentText, fontWeight = FontWeight.SemiBold)
            // (A7) student OV, rain on the walk and OV-fiets where the last train gets in, for what's left of the trip
            TripNotes(nl.haltewekker.data.DoorTrip(s.trip.rides.drop(s.index), leg.departure, s.trip.end), emptyList(), now)
            // (0.19.1, iOS 0.52.1) NS: before you're on, what it says about the train you wait for (on board: in its tab)
            if (s.vehicleTripId == null) nl.haltewekker.ui.TrainNoticeLines(listOf(leg))
        }
        // (0.21.14, iOS 0.54.12, V2) a tab per leg: its stops (the one you're on: every stop ahead, tap to make it yours), what
        // NS says, the change after it; the arrival under them
        // (0.21.30) off the plan: the current leg by the one you're on, its own calls
        if (leg != null && s.phase != Phase.FINISHED) RideTabsSection(s, now, lf) { CurrentStops(s, now, lf) }
        // (A8, iOS 0.39) the change ahead: platforms, walk, minutes; a miss with the one you make instead
        // (travel S3a, SPEC 4.8) its words by the frame's change, as the notification's (`TravelScreens.changeWords`)
        val words = TravelScreens.changeWords(frame, s.changeMiss, s.changeLine)
        if (words.line != null || words.miss != null || s.platformNote != null || s.changeFaster != null || s.changeChoices.isNotEmpty()) Panel {
            Text("Your change", color = DS.t.text, style = DSType.headline, modifier = Modifier.semantics { heading() })
            // (0.10.6) getting off for it: which side
            if (!(s.index > 0 && s.vehicleTripId == null && s.phase == Phase.SLEEPING)) s.doorSide?.let { Text("Get off at ${leg?.toStop ?: "your stop"}: ${it.replaceFirstChar { c -> c.lowercase() }}", color = DS.t.text) }
            // (0.10.1) a train of the trip got another platform, or is cancelled
            s.platformNote?.let { Text(it, color = DS.t.warning, fontWeight = FontWeight.SemiBold) }
            words.miss?.let { Text(it, color = DS.t.warning, fontWeight = FontWeight.SemiBold) }
            words.line?.let { Text(it, color = DS.t.text) }
            if (s.changeSwitch != null) QuietButton("Switch to that one") { RideService.send(context, RideService.ACTION_SWITCH_CHANGE) }
            // (0.13.1, iOS 0.46.1) field, 1 December: the 306 "+21" at the stop its trip starts from left at 18:59 after all
            s.changeChoices.firstOrNull { it.tripId == leg?.tripId && it.origin && it.delayMinutes >= 5 }?.let { c ->
                Text("It starts here: the ${c.delayMinutes} min late is only a guess. Be at ${nl.haltewekker.ride.ChangeChoices.fromWords(c.letter, c.stop)} by ${Fmt.time(c.scheduled)}.",
                    color = DS.t.warning, fontWeight = FontWeight.SemiBold)
            }
            // (0.13.1, iOS 0.46.1) another bus gets there clearly sooner: quietly, one tap to take it
            s.changeFaster?.let { f ->
                Text(f.text, color = DS.t.text, fontWeight = FontWeight.SemiBold)
                Text(f.detail, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                QuietButton("Take the ${f.option.line}") { RideService.send(context, RideService.ACTION_TAKE_FASTER) }
            }
            // (0.13.1, iOS 0.46.1 `ChangeChoices`) every stop letter's buses that get there, the first there on top
            if (s.changeChoices.isNotEmpty()) {
                Header("Next buses to ${leg?.toStop ?: "your stop"}")
                s.changeChoices.take(6).forEach { o -> ChoiceRow(o, mine = o.tripId == leg?.tripId) }
            }
            // (0.10.0, iOS 0.41) at the change: walk there with arrows (or in the maps app)
            val atChange = s.index > 0 && s.vehicleTripId == null && s.phase == Phase.SLEEPING
            // (travel S3a) at the change the leg is the next ride; before it nothing walks you there. It leaves when the
            // frame's change says (S3a fix, INV-13), as the tab and the lock screen count down
            val nx = leg?.takeIf { atChange }
            if (atChange && nx != null) changeWalk(nx, TravelScreens.nextDep(frame), s.index)?.let { WalkThere(it) }
        }
        if (s.offline) Note("No network: going by the stops and times saved on your phone.", icon = "icloud.slash")
        if (s.roughGPS || s.reducedGPS || s.changeLowGPS) Text(when {
                s.reducedGPS -> "Long way to go: rough location to save battery, the best GPS again well before your stop."
                // (0.23.2, power P3 2.1) the first stop's rough wait says so in the same words
                s.changeLowGPS && s.index == (s.firstLeg ?: 0) -> "Waiting at the stop: rough location to save battery, the best GPS again before it leaves."
                s.changeLowGPS -> "Waiting for the next one: rough location to save battery, the best GPS again before it leaves."
                else -> "Long way to go: GPS every 25 s to save battery, the best again well before your stop."
            }, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        // A3: friends on this ride, the one-time question, the coach picker
        if (s.phase != Phase.FINISHED) nl.haltewekker.ui.friends.RideFriendsCard(s)
        // A4: ask a friend to wait, delays on your rides, the live link (also without friends)
        nl.haltewekker.ui.friends.RideExtrasCards(s)
        if (s.lastFixAt == null && s.phase == Phase.SLEEPING) Note("No GPS yet. The backup alarm still rings by time before your stop.")
    }
    // the bottom: Hold to end the trip, always in reach (iOS keeps it under the scroll)
    // (0.21.14, V2) Share a live link beside it while there's none yet; radius 14, not pills
    if (s.phase != Phase.FINISHED) Row(Modifier.fillMaxWidth().background(DS.t.page).padding(horizontal = 16.dp).padding(top = 10.dp, bottom = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        val link by nl.haltewekker.friends.LiveLinkStore.link.collectAsState()
        val making by nl.haltewekker.friends.LiveLinkStore.making.collectAsState()
        val scope = rememberCoroutineScope()
        val shape = RoundedCornerShape(RideTabsLook.buttonRadius)
        if (link == null && nl.haltewekker.friends.LiveLinkStore.defaultName.isNotBlank()) {
            Row(Modifier.weight(1f).height(54.dp).clip(shape).background(DS.t.surface).border(1.dp, DS.t.divider, shape)
                .clickable(role = Role.Button) {
                    if (!making) scope.launch { nl.haltewekker.friends.LiveLinkStore.make(nl.haltewekker.friends.LiveLinkStore.defaultName)?.let { nl.haltewekker.ui.friends.shareLiveLink(context, it) } }
                }.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                DS.Symbol("link", size = 18.dp, tint = DS.t.text)
                Spacer(Modifier.width(8.dp))
                Text(if (making) "Making the link…" else "Share a live link", color = DS.t.text, style = DSType.bodyStrong, maxLines = 2)
            }
        }
        HoldButton("Hold to end trip", modifier = Modifier.weight(1f), shape = shape, height = 54.dp, surface = DS.t.surface,
            holdFill = DS.t.warning.copy(alpha = 0.28f), holdInk = DS.t.text) { RideService.send(context, RideService.ACTION_END); onBack() }
    }
    }
}

/**
 * (0.21.30, iOS 0.54.28 `OffPlanCard`) The one you're on doesn't stop at your stop ("This train doesn't stop at
 * Eindhoven", orange: a warning), or it's another one than planned ("A faster way home"): the best way on from its own
 * calls with one green "Do this"; while it looks, and when nothing was found yet, it says so.
 */
@Composable
private fun OffPlanPanel(s: RideState, words: String?) {
    val context = LocalContext.current
    val b = s.better?.takeIf { it.offPlan }
    val dest = when (s.destination) { "Home" -> "home"; "School" -> "school"; else -> s.destination }
    Panel {
        if (words != null) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            DS.Symbol("exclamationmark.triangle.fill", size = 20.dp, tint = DS.t.warning)
            Text(words, style = DSType.headline, color = DS.t.warning, modifier = Modifier.semantics { heading() })
        } else Text("A faster way $dest", style = DSType.headline, color = DS.t.text, modifier = Modifier.semantics { heading() })
        // (S1c review) the spinner only while it looks (`offLooking`), never as the resting state
        when (nl.haltewekker.ride.TravelScreens.offBody(b != null, s.offLooking, s.offNone)) {
            nl.haltewekker.ride.TravelScreens.OffBody.OFFER -> if (b != null) {
                Text(b.text, color = DS.t.text, style = DSType.bodyStrong.copy(fontFeatureSettings = "tnum"))
                BigButton("Do this", Modifier.semantics { contentDescription = "Do this: ${b.text}" }) { RideService.send(context, RideService.ACTION_BETTER_TAKE) }
                if (words == null) QuietButton("Keep my plan") { RideService.send(context, RideService.ACTION_BETTER_KEEP) }
            }
            nl.haltewekker.ride.TravelScreens.OffBody.NONE_FOUND ->
                Text("No way $dest from its stops found yet. It looks again in a few minutes.", color = DS.t.secondary, style = DSType.sub)
            nl.haltewekker.ride.TravelScreens.OffBody.LOOKING -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                androidx.compose.material3.CircularProgressIndicator(Modifier.size(18.dp), color = DS.t.secondary, strokeWidth = 2.dp)
                Text("Finding the best way $dest from its stops…", color = DS.t.secondary, style = DSType.sub)
            }
            nl.haltewekker.ride.TravelScreens.OffBody.TITLE_ONLY -> {}
        }
    }
}

/** A panel of the ride (iOS `dsPanel`): the surface, the card radius, padding 16 (20 for the big number). */
@Composable
private fun Panel(padding: Int = 16, content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(DS.cardRadius)).background(DS.t.surface).padding(padding.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
}

/** The way along: done in the line's colour, the bus or train where it is now (iOS's countdown bar). */
@Composable
private fun WayAlong(p: Float, fill: androidx.compose.ui.graphics.Color, train: Boolean) {
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxWidth().height(28.dp)
        .semantics { contentDescription = "Trip ${(p * 100).toInt()} percent done" }) {
        val w = maxWidth
        Box(Modifier.align(Alignment.CenterStart).fillMaxWidth().height(10.dp).clip(CircleShape).background(DS.t.surface3))
        Box(Modifier.align(Alignment.CenterStart).width(maxOf(10.dp, w * p)).height(10.dp).clip(CircleShape).background(fill))
        Box(Modifier.align(Alignment.CenterStart).offset(x = (w * p - 14.dp).coerceIn(0.dp, w - 28.dp)).size(28.dp).clip(CircleShape)
            .background(DS.t.surface).padding(2.5.dp).clip(CircleShape).background(fill), contentAlignment = Alignment.Center) {
            DS.Symbol(if (train) "tram.fill" else "bus.fill", size = 14.dp, tint = androidx.compose.ui.graphics.Color.White)
        }
    }
}

/** One of the small numbers under the big one (iOS `DSStat`). */
@Composable
private fun Stat(value: String, label: String, modifier: Modifier = Modifier) {
    Column(modifier.semantics(mergeDescendants = true) {}, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(value, color = DS.t.text, style = DSType.headline, maxLines = 1)
        Text(label, color = DS.t.secondary, style = DSType.footnote, maxLines = 1)
    }
}

/** A stop ahead: a dot, its name, "next" or "your stop", its time. */
@Composable
private fun StopAhead(name: String, time: String?, next: Boolean, yours: Boolean) {
    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(10.dp).clip(CircleShape).background(if (yours) DS.t.accent else if (next) DS.t.text else DS.t.surface3))
        Text(name, color = DS.t.text, style = if (yours || next) DSType.bodyStrong else DSType.body, maxLines = 2, modifier = Modifier.weight(1f, fill = false))
        if (next) Text("next", color = DS.t.accentText, style = DSType.footnoteStrong)
        if (yours) Text("your stop", color = DS.t.accentText, style = DSType.footnoteStrong)
        Spacer(Modifier.weight(1f))
        time?.let { Text(it, color = DS.t.text, style = DSType.subStrong, maxLines = 1) }
    }
}

/** (0.13.1, iOS 0.46.1 `DSChangeChoiceRow`) "306 · from stop C · 2 min walk", when it leaves and when it's there. */
@Composable
private fun ChoiceRow(o: nl.haltewekker.ride.ChangeChoices.Option, mine: Boolean) {
    val d = o.delayMinutes
    val late0 = if (d >= 1) "$d min late" else if (d <= -1) "${-d} min early" else if (o.live) "on time" else "timetable"
    // (a delay where its trip starts is only predicted: field, 1 December, the 306 "+21" left at 18:59)
    val late = if (o.origin && d >= 3) "$late0, may be sooner (it starts here)" else late0
    val walk = Math.round(o.walk / 60)
    val ride = maxOf(1L, Math.round((o.arrival - o.departure) / 60))
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        LinePill(o.line, nl.haltewekker.data.VehicleKind.of("BUS", o.line, o.isTrain)); Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f)) {
            // (travel S3b, INV-18) yours stays while it can still come: "yours · run" when only at a run
            Text("From ${nl.haltewekker.ride.ChangeChoices.fromWords(o.letter, o.stop)} · $walk min walk" + (if (mine) " · yours" else "") + (if (o.run) " · run" else ""),
                color = DS.t.text, fontWeight = FontWeight.SemiBold)
            Text("Leaves ${Fmt.time(o.departure)} · $late · $ride min ride", color = if (d >= 3) DS.t.warning else DS.t.secondary,
                style = MaterialTheme.typography.bodySmall)
        }
        Column(horizontalAlignment = Alignment.End) {
            Text(Fmt.time(o.arrival), color = DS.t.text, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleMedium)
            Text("there", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        }
    }
}
