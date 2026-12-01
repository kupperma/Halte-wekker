package nl.haltewekker.ui

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.profile.SavedPlace
import nl.haltewekker.ride.WaitStore
import nl.haltewekker.ride.WaitWatch
import nl.haltewekker.travel.PlanPick
import nl.haltewekker.travel.TripDock
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.ds.Dock
import nl.haltewekker.ui.ds.DockPill

/**
 * (0.10.26, iOS 0.43.5) The trip dock: a trip you picked (Plan's Go, the search's Go, a friend's trip) waits in one bar
 * at the bottom of the home and Friends, like a music app's mini player, watched as Fastest trip watches (`WaitStore`,
 * in `RideService`). Once you're on board the ride starts by itself and the ride screen takes over; "I'm on it" starts it
 * by hand; tap it for the whole trip (Plan); × lets it go.
 */
object TripDockStore {
    data class Docked(val trip: DoorTrip, val to: String, val place: SavedPlace, val ways: List<DoorTrip>, val departure: Double)

    private val _docked = MutableStateFlow<Docked?>(null)
    val docked: StateFlow<Docked?> = _docked

    /** Dock `t` (to `to`), with the other ways to fall back on; false: nowhere to watch for (no end point). */
    fun dock(context: Context, t: DoorTrip, to: String, ways: List<DoorTrip> = emptyList(), place: SavedPlace? = null): Boolean {
        val p = place ?: t.last.to?.let { SavedPlace(to, it.lat, it.lon) } ?: return false
        val rest = ways.filter { it.id != t.id }
        WaitStore.opened()
        WaitStore.watch(context, WaitWatch.Request(p.name, p.planId, GeoPoint(p.lat, p.lon), listOf(t) + rest))
        _docked.value = Docked(t, to, p, rest, t.first.departure)
        return true
    }

    /** The docked departure has gone: dock the next one. */
    fun takeNext(context: Context, next: DoorTrip) {
        val d = _docked.value ?: return
        dock(context, next, d.to, d.ways + d.trip, d.place)
    }

    /** × (and the watching stops), or a trip started (the ride has it: the watching is the service's to end). */
    fun clear(context: Context?, stopWatching: Boolean) {
        _docked.value = null
        if (stopWatching && context != null) WaitStore.stop(context, "dock cleared")
    }

    /** The next departure after the docked one: the same way first, else any later way. */
    fun next(d: Docked, now: Double): DoorTrip? {
        val later = d.ways.filter { it.first.departure > now }
        val w = PlanPick.way(d.trip, Fmt.time(d.trip.first.departure))
        val same = PlanPick.otherTimes(w, later.map { PlanPick.way(it, Fmt.time(it.first.departure)) }, max = 1).firstOrNull()
        return later.firstOrNull { it.id == same?.id } ?: later.minByOrNull { it.first.departure }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun TripDockBar(d: TripDockStore.Docked, riding: Boolean, onOpen: () -> Unit, onStart: (DoorTrip) -> Unit) {
    val context = LocalContext.current
    val seen by WaitStore.atVehicleSpeed.collectAsState()
    val request by WaitStore.request.collectAsState()
    var now by remember { mutableDoubleStateOf(Iso.now()) }
    LaunchedEffect(Unit) { while (true) { delay(15_000); now = Iso.now() } }
    val t = d.trip
    val f = t.first
    // (0.12.0, iOS 0.45.0) at its first stop already: no walk left and this close (the last fix the phone has)
    val away = remember(now) {
        val a = f.fromLat; val o = f.fromLon
        if (a == null || o == null) null else nl.haltewekker.ui.Locator.last(context)?.let { nl.haltewekker.core.Geo.metres(it, GeoPoint(a, o)) }
    }
    val s = TripDock.state(TripDock.Input(docked = true, leave = t.start, departure = d.departure, now = now, seen = seen, riding = riding,
        ended = request == null, atStop = TripDock.atStop(f.walkBefore, away)))
    val next = if (s == TripDock.State.GONE) TripDockStore.next(d, now) else null
    val fill = TripDock.filled(s)
    val walk = if (f.walkBefore > 0) "${f.walkBefore} min walk to ${f.fromStop}" else null
    val status = TripDock.status(s, TripDock.leaveWords(t.start, now, Fmt.time(t.start)), f.line, Fmt.time(d.departure), next?.let { Fmt.time(it.first.departure) },
        walk = walk, stop = f.fromStop, due = TripDock.dueWords(f.departure, now, Fmt.time(f.departure)))
    val ink = if (fill) Color.White else DS.t.secondary
    val standing by WaitStore.standing.collectAsState()
    val lookingOff by WaitStore.lookingOff.collectAsState()
    val watching by WaitStore.watching.collectAsState()
    // (0.11.0) drawn in the DS dock's shape (DS.Dock: radius 22, the handle, ×); what it says and does is unchanged
    DS.Dock(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 6.dp)
        .pointerInput(Unit) { detectVerticalDragGestures { _, drag -> if (drag < -20) onOpen() } },
        tone = if (fill) nl.haltewekker.ui.ds.DockTone.FILL else nl.haltewekker.ui.ds.DockTone.PLAIN,
        onClear = { TripDockStore.clear(context, stopWatching = true) },
        main = {
        Column(Modifier.weight(1f).heightIn(min = DS.hit).clickable(onClick = onOpen).semantics { contentDescription = "Your trip: ${Fmt.time(t.first.departure)} to ${Fmt.time(t.end)}. $status. Opens the whole trip." },
            verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text("${Fmt.time(t.first.departure)} → ${Fmt.time(t.end)}", color = if (fill) Color.White else DS.t.text, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleSmall)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                t.rides.forEach { RidePill(it) }
                Text("· ${Fmt.minutes(t.totalMinutes)}", color = ink, style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.align(Alignment.CenterVertically))
            }
            Text(status, color = when {
                    fill -> Color.White
                    s == TripDock.State.GONE || s == TripDock.State.BOARDING -> DS.t.warning
                    else -> DS.t.accentText
                }, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodySmall)
            if ((s == TripDock.State.PICKED || s == TripDock.State.WATCHING) && f.walkBefore > 0)
                Text("${f.walkBefore} min walk to ${f.fromStop}", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall, maxLines = 1)
        }
        },
        control = {
        when (s) {
            TripDock.State.GONE -> next?.let { n -> DockPill("Take ${Fmt.time(n.first.departure)}") { TripDockStore.takeNext(context, n) } }
            TripDock.State.ENDED -> DockPill("Watch again") { TripDockStore.dock(context, t, d.to, d.ways, d.place) }
            TripDock.State.PICKED, TripDock.State.WATCHING, TripDock.State.BOARDING, TripDock.State.LEAVE_SOON, TripDock.State.AT_STOP ->
                DS.DockPill("I'm on it", tone = if (fill) nl.haltewekker.ui.ds.DockTone.FILL else nl.haltewekker.ui.ds.DockTone.PLAIN) { onStart(t) }
            else -> {}
        }
        },
        extra = {
    LookRows(standing, lookingOff, watching && (s == TripDock.State.WATCHING || s == TripDock.State.BOARDING || s == TripDock.State.LEAVE_SOON
        || s == TripDock.State.AT_STOP), riding, fill = fill, onStart = onStart)
        },
    )
}

/**
 * (0.10.26, iOS 0.43.5) Under the dock (and in Fastest trip): "Looks like you're on the 305 (leaves 07:34) · Yes / No"
 * (`StandingWith`), else "Keep looking with the screen off", or "Looking in the background · Stop".
 */
@Composable
fun LookRows(standing: DoorTrip?, lookingOff: Double?, offer: Boolean, riding: Boolean, fill: Boolean = false, onStart: (DoorTrip) -> Unit) {
    val text = if (fill) Color.White else DS.t.text
    val link = if (fill) Color.White else DS.t.accentText
    if (standing != null) {
        Row(Modifier.fillMaxWidth().padding(end = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(nl.haltewekker.ride.StandingWith.question(standing.first.line, Fmt.time(standing.first.departure)), color = text,
                fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            DS.DockPill("Yes", tone = if (fill) nl.haltewekker.ui.ds.DockTone.FILL else nl.haltewekker.ui.ds.DockTone.PLAIN) { onStart(standing) }
            Text("No", Modifier.heightIn(min = DS.hit).clickable { WaitStore.standingNo() }.padding(horizontal = 12.dp, vertical = 12.dp),
                color = link, fontWeight = FontWeight.SemiBold)
        }
    } else if (lookingOff != null) {
        Row(Modifier.fillMaxWidth().padding(end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(nl.haltewekker.ride.BackgroundLook.LOOKING, color = text, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.weight(1f))
            Text("Stop", Modifier.heightIn(min = DS.hit).clickable { WaitStore.stopLookingOff() }.padding(horizontal = 12.dp, vertical = 12.dp),
                color = link, fontWeight = FontWeight.SemiBold)
        }
    } else if (offer && nl.haltewekker.ride.BackgroundLook.offers(true, riding, false)) {
        Text(nl.haltewekker.ride.BackgroundLook.BUTTON, Modifier.heightIn(min = DS.hit).clickable { WaitStore.keepLookingOff() }.padding(vertical = 12.dp),
            color = link, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun DockPill(title: String, onClick: () -> Unit) = DS.DockPill(title, onClick = onClick)

/**
 * (0.12.0, iOS 0.45.0 `DockRide`) The dock while you ride: the ride made smaller, at the bottom of every screen but the
 * ride's (it was the ride bar at the top of the home). What you're on, the countdown, how the wake-up stands; a tap
 * opens the ride. No ×: the ride is stopped on the ride screen, never by a stray tap here.
 */
@Composable
fun TripDockRide(r: nl.haltewekker.ride.RideState, ringAtStop: Boolean, onOpen: () -> Unit) {
    var now by remember { mutableDoubleStateOf(Iso.now()) }
    LaunchedEffect(Unit) { while (true) { delay(10_000); now = Iso.now() } }
    val leg = r.leg
    val vehicle = r.vehicleLine?.let { if (leg?.isTrain == true) it else "Bus $it" }
    val wake = nl.haltewekker.ride.RideBar.wake(r.phase, r.vehicleSource != nl.haltewekker.ride.VehicleSource.NONE)
    val title = nl.haltewekker.ride.RideBar.title(vehicle, leg?.toStop ?: r.destination)
    val detail = nl.haltewekker.ride.RideBar.detail(nl.haltewekker.ride.RideBar.countdown(r.legArrival, r.distance, now), r.index, r.trip.rides.size)
    val wakeText = nl.haltewekker.ride.RideBar.wakeText(wake, ringAtStop)
    DS.Dock(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 6.dp)
        .pointerInput(Unit) { detectVerticalDragGestures { _, drag -> if (drag < -20) onOpen() } },
        main = {
            Row(Modifier.weight(1f).heightIn(min = DS.hit).clickable(onClick = onOpen)
                .semantics { contentDescription = listOf(title, detail, wakeText).filter { it.isNotEmpty() }.joinToString(", ") + ". Opens your ride." },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (leg != null) LinePill(r.vehicleLine ?: leg.line, leg.kind)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(title, color = DS.t.text, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleSmall, maxLines = 2)
                    if (detail.isNotEmpty()) Text(detail, color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium, maxLines = 2)
                    Text(wakeText, color = if (r.phase == nl.haltewekker.ride.Phase.AWAKE) DS.t.warning else DS.t.accentText,
                        fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium, maxLines = 2)
                }
            }
        },
    )
}
