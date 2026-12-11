package nl.haltewekker.ui.screens

import androidx.compose.foundation.background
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.Transit
import nl.haltewekker.data.TripStop
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.live.LiveFeeds
import nl.haltewekker.live.RealPositions
import nl.haltewekker.match.RidePick
import nl.haltewekker.ride.RideService
import nl.haltewekker.ride.RideState
import nl.haltewekker.ride.RideStops
import nl.haltewekker.ride.VehicleSource
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Fmt
import nl.haltewekker.ui.LinePill
import nl.haltewekker.ui.Locator
import nl.haltewekker.ui.ds.Toast
import nl.haltewekker.ui.theme.DS

/** (0.19.9, iOS 0.52.5) The stops of the bus or train you're on (its whole trip), every minute while the ride is open. */
@Composable
fun rememberVehicleStops(tripId: String?): List<TripStop> {
    val stops by produceState(emptyList<TripStop>(), tripId) {
        val id = tripId ?: return@produceState
        while (true) {
            try { Transit.trip(id)?.stops?.let { value = it } } catch (_: Exception) {}
            delay(60_000)
        }
    }
    return stops
}

/** Its stops from where you got on up to yours (yours last), by the nearest to the leg's two ends; empty: not known. */
fun legStops(s: RideState, stops: List<TripStop>): List<TripStop> {
    val leg = s.leg ?: return emptyList()
    val to = leg.to ?: return emptyList()
    val timed = stops.withIndex().filter { (it.value.arrival ?: it.value.departure) != null }
    val end = timed.minByOrNull { Geo.metres(it.value.point, to) }?.takeIf { Geo.metres(it.value.point, to) < 1500 } ?: return emptyList()
    val start = leg.from?.let { f -> timed.filter { it.index < end.index }.minByOrNull { Geo.metres(it.value.point, f) }?.takeIf { Geo.metres(it.value.point, f) < 1500 } }
    return stops.subList(start?.index ?: 0, end.index + 1)
}

/** The ride's bar: done in the line's colour, (0.19.9) every stop still to come a dot by its time, a long run said. */
@Composable
fun StopsBar(progress: Double, kind: VehicleKind, bar: RideStops.Bar?, fill: androidx.compose.ui.graphics.Color? = null, runText: String? = null) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        BoxWithConstraints(Modifier.fillMaxWidth().height(14.dp).semantics { contentDescription = "Trip ${(progress * 100).toInt()} percent done" }) {
            val w = maxWidth
            Box(Modifier.fillMaxWidth().height(10.dp).align(Alignment.CenterStart).background(DS.t.surface3, CircleShape))
            Box(Modifier.width(w * progress.coerceIn(0.03, 1.0).toFloat()).height(10.dp).align(Alignment.CenterStart).background(fill ?: DS.t.kind(kind), CircleShape))
            bar?.dots?.forEach { f ->
                Box(Modifier.offset(x = (w - 6.dp) * f.toFloat()).size(6.dp).align(Alignment.CenterStart).background(DS.t.surface, CircleShape))
            }
        }
        // (0.21.28, iOS 0.54.26) the long run with its ends (`RideStops.run`), never a bare "no stops · 14 min"
        runText?.let { Text(it, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
    }
}

/**
 * (0.19.9, iOS 0.52.5) Stops ahead: the next 3, "N more stops ›" (opens the rest), then yours; on the last leg a tap on
 * one makes it your stop, with Undo; "Bolkenplein isn't on the 158 · nearest: …" when your own stop isn't one of them.
 */
@Composable
fun StopsAheadCard(s: RideState, leg: List<TripStop>, now: Double) {
    val context = LocalContext.current
    var open by rememberSaveable(s.index) { mutableStateOf(false) }
    val r = s.leg ?: return
    val ahead = leg.dropLast(1).drop(1).filter { (it.arrival ?: it.departure ?: 0.0) > now }
    val (rows, more) = RideStops.list(ahead.size, open)
    val canSet = s.index == s.trip.rides.size - 1
    Card {
        Text("Stops ahead", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = DS.t.text, modifier = Modifier.semantics { heading() })
        s.exitNote?.let { Text(it, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
        s.stopUndo?.let { was ->
            androidx.compose.runtime.key(r.toStop) {
                DS.Toast(RideStops.setWords(r.toStop), onUndo = { RideService.send(context, RideService.ACTION_UNDO_STOP) }, seconds = 8.0)
            }
        }
        ahead.take(rows).forEachIndexed { k, st ->
            StopLine(st.name, st.arrival ?: st.departure, next = k == 0, yours = false,
                onTap = if (canSet) ({ RideService.setStop(context, st.name, st.point.lat, st.point.lon, st.arrival ?: st.departure ?: 0.0) }) else null)
        }
        if (more > 0) Text(RideStops.moreWords(more), Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button) { open = true }
            .padding(start = 22.dp, top = 12.dp, bottom = 12.dp), color = DS.t.accentText, fontWeight = FontWeight.SemiBold)
        // (travel S1c, INV-01) your stop's time is the frame's (none when it doesn't call there, or no frame of this leg yet)
        val frame by nl.haltewekker.ride.TravelHost.frame.collectAsState()
        StopLine(r.toStop, nl.haltewekker.ride.TravelScreens.ride(frame, s.index)?.arrival?.at?.toDouble(), next = false, yours = true, onTap = null)
    }
}

@Composable
private fun StopLine(name: String, time: Double?, next: Boolean, yours: Boolean, onTap: (() -> Unit)?) {
    Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).then(if (onTap != null) Modifier.clickable(role = Role.Button, onClick = onTap) else Modifier)
        .semantics { contentDescription = listOfNotNull(name, if (next) "next" else null, if (yours) "your stop" else null, time?.let { Fmt.time(it) },
            if (onTap != null) "Tap to make it your stop" else null).joinToString(", ") },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(10.dp).background(if (yours) DS.t.accent else if (next) DS.t.text else DS.t.surface3, CircleShape))
        Text(name, color = DS.t.text, fontWeight = if (yours || next) FontWeight.SemiBold else FontWeight.Normal, maxLines = 2, modifier = Modifier.weight(1f))
        if (next) Text("next", color = DS.t.accentText, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodySmall)
        if (yours) Text("your stop", color = DS.t.accentText, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodySmall)
        time?.let { Text(Fmt.time(it), color = DS.t.text, fontWeight = FontWeight.Bold) }
    }
}

/**
 * (0.19.9, iOS 0.20.5 `RidePickSheet`) "I'm actually on…": during a ride, the buses and trains that could be yours now
 * (`RidePick`): the map's vehicles around you and every line leaving the stops around you lately, nearest first, the one
 * it thinks it is checked, a line by its number when the list is long. A tap: that one for the rest of this leg (as an
 * answer to "305 or 306?" is). Every 10 s while open.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RidePickSheet(s: RideState, onClose: () -> Unit) {
    val context = LocalContext.current
    var query by remember { mutableStateOf("") }
    var loaded by remember { mutableStateOf(false) }
    val rows by produceState(emptyList<RidePick.Row>()) {
        while (true) {
            value = try { pickRows(context, s) } catch (_: Exception) { value }
            loaded = true
            delay(10_000)
        }
    }
    val shown = RidePick.matching(rows, query)
    ModalBottomSheet(onDismissRequest = onClose, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = DS.t.page) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("I’m actually on…", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = DS.t.text,
                    modifier = Modifier.weight(1f).semantics { heading() })
                Text("Cancel", Modifier.heightIn(min = DS.hit).clickable(role = Role.Button, onClick = onClose).padding(12.dp),
                    color = DS.t.accentText, fontWeight = FontWeight.SemiBold)
            }
            Text("Tap the one you’re on. It stays with that one for the rest of this leg, and wakes you for its stop.",
                color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
            if (rows.size >= RidePick.SEARCH_FROM) androidx.compose.material3.OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(),
                placeholder = { Text("Line number, e.g. 5") }, singleLine = true)
            Card(padding = 12) {
                when {
                    !loaded -> Text("Looking around you…", color = DS.t.secondary)
                    rows.isEmpty() -> Text("No buses or trains near you just now. It looks again every 10 s.", color = DS.t.secondary)
                    shown.isEmpty() -> Text("No bus or train ${query.trim()} around you just now.", color = DS.t.secondary)
                }
                shown.forEachIndexed { k, r ->
                    if (k > 0) HorizontalDivider(color = DS.t.divider)
                    PickRow(r) {
                        RideService.pick(context, r.tripId, r.line, r.isTrain)
                        onClose()
                    }
                }
            }
        }
    }
}

@Composable
private fun PickRow(r: RidePick.Row, onClick: () -> Unit) {
    val title = (if (r.isTrain) (if (r.line == "IC") "Intercity" else if (r.line == "SPR") "Sprinter" else r.line.ifEmpty { "Train" }) else "Bus ${r.line.ifEmpty { "?" }}") +
        if (r.headsign.isNotBlank()) " to ${r.headsign}" else ""
    val detail = r.stopTime?.let { RidePick.stopDetail(r.stop, Fmt.time(it), it <= Iso.now()) } ?: r.metres?.let {
        (if (it < 1000) "${Math.round(it / 10) * 10} m" else String.format(java.util.Locale.US, "%.1f km", it / 1000)) + " from you · " + if (r.byGPS) "GPS" else "by its times"
    } ?: if (r.byGPS) "GPS" else "by its times"
    val fit = RidePick.fitWords(if (r.fit == RidePick.Fit.NONE && r.moves) RidePick.Fit.YOUR_WAY else r.fit)
    Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button, onClick = onClick)
        .semantics { contentDescription = listOfNotNull(title, detail, fit?.lowercase(), if (r.current) "the one it thinks you’re on" else null).joinToString(", ") }
        .padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        LinePill(r.line.ifEmpty { "?" }, VehicleKind.of(if (r.isTrain) "RAIL" else "BUS", r.line, r.isTrain))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = DS.t.text, fontWeight = FontWeight.SemiBold, maxLines = 2)
            Text(detail, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
            fit?.let { Text(it, color = if (r.fit == RidePick.Fit.WITH_YOU) DS.t.accentText else DS.t.secondary, fontWeight = FontWeight.SemiBold,
                style = MaterialTheme.typography.bodySmall) }
        }
        if (r.current) Text("✓", color = DS.t.accentText, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleMedium)
    }
}

/** The rows: the map's vehicles within `RidePick` reach of you (by their GPS, else their times), the one it shows, and
 *  every line leaving the stops around you lately (`RidePick.addStops`), ranked. */
private suspend fun pickRows(context: android.content.Context, s: RideState): List<RidePick.Row> {
    val me = Locator.last(context) ?: return emptyList()
    val now = Iso.now()
    val d = 0.01
    val segs = Transit.vehicles(GeoPoint(me.lat - d, me.lon - d * 1.6), GeoPoint(me.lat + d, me.lon + d * 1.6), back = 60.0, ahead = 240.0)
    val buses = LiveFeeds.busFixes()
    val rows = ArrayList<RidePick.Row>()
    for ((id, list) in segs.groupBy { it.tripId }) {
        val seg = list.firstOrNull { it.position(now) != null } ?: list.first()
        if (seg.isTrain && RealPositions.isRail(seg.mode)) continue          // NS trains: no trip of theirs to pick
        val fix = RealPositions.usable(buses, id, now)
        val p = fix?.point ?: seg.position(now)
        val m = p?.let { Geo.metres(me, it) }
        val current = id == s.vehicleTripId
        if (!current && (m == null || m > 600.0)) continue
        rows += RidePick.Row(id, seg.line, seg.isTrain, metres = m, byGPS = fix != null, current = current)
    }
    val near = (Transit.nearStops(me) ?: emptyList()).filter { it.meters <= RidePick.STOPS_NEAR }.take(6)
    val deps = if (near.isEmpty()) emptyList() else Transit.board(near.map { it.id }, n = 10).map { b ->
        RidePick.StopRide(b.tripId, b.line, b.train, b.headsign, b.stopName, b.time, near.firstOrNull { it.id == b.stopId }?.meters ?: Double.POSITIVE_INFINITY, b.cancelled)
    }
    val ranked = RidePick.rank(rows)
    val all = RidePick.addStops(ranked, deps, now)
    // the one it shows, when it's not around: still listed, checked
    if (s.vehicleTripId != null && all.none { it.tripId == s.vehicleTripId } && s.vehicleSource != VehicleSource.NONE)
        return listOf(RidePick.Row(s.vehicleTripId, s.vehicleLine ?: s.leg?.line ?: "", s.leg?.isTrain ?: false, current = true)) + all
    return all.take(RidePick.LIMIT)
}
