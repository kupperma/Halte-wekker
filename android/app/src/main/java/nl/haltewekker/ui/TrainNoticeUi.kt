package nl.haltewekker.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import nl.haltewekker.data.BoardDeparture
import nl.haltewekker.data.Ride
import nl.haltewekker.ride.TrainNotice
import nl.haltewekker.ride.TrainNoticeStore
import nl.haltewekker.ui.theme.DS

/**
 * (0.19.1, iOS 0.52.1 `TrainNoticeLines`) What NS says about the trains of a ride or trip, one line each: "Ends at
 * Tilburg (broken-down train) — you need another train to Breda" in the warning colour when it cuts your ride short,
 * with "Find another way" (`onAnother`: planned again from here and now) when given. Nothing when NS says nothing.
 * `yours`: each train's exit is where you get off it; `ink`: on a filled dock.
 */
@Composable
fun TrainNoticeLines(rides: List<Ride>, yours: Boolean = true, ink: Color? = null, limit: Int = 3, onAnother: ((String) -> Unit)? = null,
                     onlyAction: Boolean = false) {
    val c = LocalContext.current
    val trains = rides.filter { it.isTrain }
    if (trains.isEmpty()) return
    val rows by TrainNoticeStore.rows.collectAsState()
    val stops by TrainNoticeStore.stops.collectAsState()
    val codes = trains.map { TrainNoticeStore.code(c, it) }
    // (0.23.1, power P2) only on screen; at once when back
    WhileShown(trains.joinToString { it.id }) {
        while (true) {
            for (code in codes) if (code != null) TrainNoticeStore.board(code)
            delay(60_000)
        }
    }
    val lines = trains.zip(codes).flatMap { (r, code) ->
        if (code == null) emptyList() else TrainNoticeStore.lines(rows, stops, code, r, if (yours) r.toStop else null)
    }.take(limit)
    // a train that ends early: its stops, to tell whether that's before your stop
    val early = trains.zip(codes).filter { (r, code) ->
        code != null && TrainNotice.early(TrainNoticeStore.notices(rows, code, r.num, r.scheduledDeparture)) != null && stops[r.tripId] == null
    }.map { it.first.tripId }
    LaunchedEffect(early.joinToString()) { for (id in early) TrainNoticeStore.stopsOf(id) }
    if (lines.isEmpty()) return
    val cut = if (yours && onAnother != null) lines.firstOrNull { it.kind == TrainNotice.Kind.ENDS_EARLY && it.cut != TrainNotice.Cut.NO } else null
    if (onlyAction && cut == null) return
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (!onlyAction) lines.forEach { TrainNoticeRow(it, ink) }
        if (cut != null && onAnother != null) {
            val nl = TrainNotice.dutch(listOf(java.util.Locale.getDefault().toLanguageTag()))
            Text(if (nl) "Zoek een andere weg" else "Find another way",
                Modifier.fillMaxWidth().heightIn(min = DS.hit).semantics { role = Role.Button }.clickable { onAnother(cut.num) }.padding(vertical = 12.dp),
                color = ink ?: DS.t.accentText, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
fun TrainNoticeRow(l: TrainNoticeStore.Line, ink: Color? = null) {
    val tint = ink ?: if (l.warn) DS.t.warning else DS.t.secondary
    Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(if (l.warn) Icons.Filled.Warning else Icons.Filled.Info, null, tint = tint, modifier = Modifier.padding(top = 1.dp).size(16.dp))
        Text(l.text, color = tint, fontWeight = if (l.warn) FontWeight.SemiBold else FontWeight.Normal, style = MaterialTheme.typography.bodySmall)
    }
}

/** (0.19.1) A station board's train row: what NS says about it, by its planned time and where it goes. One line. */
@Composable
fun TrainBoardNotice(d: BoardDeparture) {
    if (!d.train || d.cancelled) return
    val c = LocalContext.current
    val code = try { nl.haltewekker.friends.NSCodes.get(c).railCode(d.stopId, d.stopName, null, null) } catch (_: Exception) { null } ?: return
    val rows by TrainNoticeStore.rows.collectAsState()
    WhileShown(code) { while (true) { TrainNoticeStore.board(code); delay(60_000) } }   // (0.23.1) only on screen
    TrainNoticeStore.boardLines(rows, code, d.scheduled, d.headsign).firstOrNull()?.let { TrainNoticeRow(it) }
}
