package nl.haltewekker.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.live.RealPositions
import nl.haltewekker.ride.RideService
import nl.haltewekker.travel.BoardAsk
import nl.haltewekker.ui.ds.Button
import nl.haltewekker.ui.theme.DS

/**
 * (0.19.9, iOS 0.52.5) What the dock asks (`BoardAsk`) for the docked trip `t`: the buses and trains around you from the
 * home map (`NearVehicles`), its own train found by its number among NS's ("ns<number>"), and only its own kind of the
 * others (a pick rides it on this trip's first leg). NS trains other than its own aren't offered: they have no trip.
 */
fun boardAskInput(t: DoorTrip, docked: Boolean, riding: Boolean, standing: Boolean, atStop: Boolean, stopMetres: Double?, seen: Boolean,
                  now: Double = Iso.now(), fast: Boolean = false, asked: List<BoardAsk.Vehicle> = emptyList(),
                  boarding: nl.haltewekker.travelcore.BoardingVehicle? = null): BoardAsk.Input {
    val f = t.first
    val near = NearVehicles.fresh(now)
    val ns = if (f.isTrain) RealPositions.trainNumber(f.num)?.let { "ns$it" } else null
    val list = (near?.vehicles ?: emptyList()).mapNotNull { v ->
        when {
            ns != null && v.tripId == ns -> v.copy(tripId = f.tripId)
            v.tripId.startsWith("ns") -> null
            else -> v
        }
    }
    return BoardAsk.Input(riding = riding, docked = docked, standing = standing,
        own = BoardAsk.Vehicle(f.tripId, f.line, f.isTrain, f.headsign), departure = f.departure, now = now, stopMetres = stopMetres,
        atStop = atStop, seen = seen, moving = near?.moving ?: false, vehicles = list, sameKind = true, fast = fast, asked = asked,
        boarding = boarding?.let { BoardAsk.Vehicle(it.key, it.line, it.kind == "train") })
}

/**
 * Start the docked trip `t` on `row`: its own bus as "I'm on it", another one picked by hand for its first leg. The start
 * goes through the core's by-hand rule (`onStart` → `HandStart.go`, travel S2b rule 8): a row whose vehicle is known
 * near you is not asked "Start anyway"; the "your trip" row from far away is (dock-12). A row of the start gate's own
 * "Which one?" (`row.asked`) answers the gate instead (its `user pick`, run by the watching's `runGate`): no start by
 * hand beside it.
 */
fun startOnRow(context: android.content.Context, t: DoorTrip, row: BoardAsk.Row, onStart: (DoorTrip) -> Unit) {
    if (row.asked) { RideService.gatePick(context, row.vehicle.tripId); return }
    if (BoardAsk.rowNear(row)) FarStartGate.known()
    onStart(t)
    if (!row.yours) RideService.pick(context, row.vehicle.tripId, row.vehicle.line, row.vehicle.isTrain)
}

/**
 * The dock's question, "On the 306 now?" with one green "Yes, I'm on it" (the one primary action on the dock) and
 * "I'm on another bus"; or the list, "Which one are you on?", the nearest 2 or 3, each one tap (no sheet over the
 * dock). `back`: the list opened by hand goes back to the dock as it was.
 */
@Composable
fun BoardAskBlock(prompt: BoardAsk.Prompt, own: BoardAsk.Vehicle, rows: List<BoardAsk.Row>, onYes: () -> Unit,
                  onRow: (BoardAsk.Row) -> Unit, onAnother: () -> Unit, back: (() -> Unit)?,
                  ink: androidx.compose.ui.graphics.Color = DS.t.accentText, title: String = BoardAsk.PICK_TITLE) {
    Column(Modifier.fillMaxWidth().padding(end = 8.dp, top = 4.dp, bottom = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (prompt == BoardAsk.Prompt.CONFIRM) {
            Text(BoardAsk.question(own.line, own.isTrain), color = DS.t.text, fontWeight = FontWeight.Bold,
                style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
            DS.Button(BoardAsk.YES, onClick = onYes)
            Text(BoardAsk.another(own.isTrain), Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button, onClick = onAnother)
                .padding(vertical = 12.dp), color = ink, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
        } else if (prompt == BoardAsk.Prompt.PICK) {
            Text(title, color = DS.t.text, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.semantics { heading() })
            rows.forEachIndexed { k, r ->
                if (k > 0) HorizontalDivider(color = DS.t.divider)
                BoardAskRow(r, onClick = { onRow(r) })
            }
            if (back != null) Text(BoardAsk.BACK, Modifier.heightIn(min = DS.hit).clickable(role = Role.Button, onClick = back)
                .padding(vertical = 12.dp, horizontal = 4.dp), color = ink, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun BoardAskRow(r: BoardAsk.Row, onClick: () -> Unit) {
    val v = r.vehicle
    val title = BoardAsk.rowTitle(v.line, v.isTrain, v.headsign)
    val detail = BoardAsk.rowDetail(v.metres, r.yours)
    Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button, onClick = onClick)
        .semantics { contentDescription = "$title${if (detail.isEmpty()) "" else ", $detail"}. ${BoardAsk.ON_THIS_ONE}." }
        .padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        LinePill(v.line.ifEmpty { if (v.isTrain) "NS" else "?" }, VehicleKind.of(if (v.isTrain) "RAIL" else "BUS", v.line, v.isTrain))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = DS.t.text, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyLarge, maxLines = 2)
            if (detail.isNotEmpty()) Text(detail, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        }
        Text("›", color = DS.t.secondary, style = MaterialTheme.typography.titleLarge)
    }
}

/**
 * (0.21.3 `FarStart`) The next start by hand is on a vehicle it knows (one from the list, its own bus near you): it
 * doesn't ask "Start anyway". Taken by that start; gone after a few seconds.
 */
object FarStartGate {
    @Volatile private var at = 0L
    fun known() { at = System.nanoTime() }
    fun take(): Boolean { val ok = at != 0L && System.nanoTime() - at < 5_000_000_000L; at = 0L; return ok }
}
