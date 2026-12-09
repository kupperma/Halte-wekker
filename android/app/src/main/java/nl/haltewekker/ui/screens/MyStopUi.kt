package nl.haltewekker.ui.screens

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import nl.haltewekker.App
import nl.haltewekker.data.MyStop
import nl.haltewekker.data.Transit
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.ds.Symbol
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType

/**
 * (0.21.29, iOS 0.54.27 `MyStopSection`) Settings › School & mornings › My stop: the stop trips to School get off at
 * (`MyStop`). One row with what it is set to; tapped, the planner's own choice and the stops near School, nearest first,
 * with the walk. Rules used: Hick and Miller (at most 7, one per name), Fitts (whole rows of at least 48 dp), hierarchy by
 * weight, and no colour without a reason: the tick is the text colour (green is for the main action, live times and the
 * best trip only).
 */
@Composable
fun MyStopCard() {
    val app = LocalContext.current.applicationContext as App
    val haptic = LocalHapticFeedback.current
    val p by app.store.profile.collectAsState()
    val school = p.school ?: return
    var open by remember { mutableStateOf(false) }
    var offers by remember { mutableStateOf<List<MyStop.Offer>?>(null) }
    var failed by remember { mutableStateOf(false) }
    var round by remember { mutableIntStateOf(0) }
    val name = school.name
    val chosen = school.myStop
    LaunchedEffect(open, round) {
        if (!open || offers != null) return@LaunchedEffect
        failed = false
        val got = try { Transit.nearStops(school.point) } catch (_: Exception) { null }
        if (got == null) { failed = true; return@LaunchedEffect }
        val near = got.filter { !it.rail }.map { MyStop.Near(it.id, it.name, it.lat, it.lon) }
        val speed = nl.haltewekker.travel.HabitStore.pedestrianSpeed() ?: nl.haltewekker.data.WalkFirst.PLANNER_SPEED
        offers = MyStop.offers(near, school.point, speed)
    }
    fun set(s: MyStop.Stop?) {
        if (s == chosen) return
        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        app.store.updateProfile { pr -> pr.copy(school = pr.school?.copy(myStop = s)) }
        nl.haltewekker.logs.FieldLog.ride(s?.let { "my stop · ${it.name}" } ?: "my stop · the planner's")
    }
    Card(Modifier.animateContentSize()) {
        Text("Getting off", color = DS.t.text, style = DSType.bodyStrong)
        Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button) { open = !open }
            .semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
            Text("My stop", color = DS.t.text, style = DSType.body, modifier = Modifier.weight(1f))
            Text(chosen?.let { MyStop.short(it.name) } ?: "Planner's choice", color = DS.t.secondary, style = DSType.body)
            DS.Symbol(if (open) "chevron.down" else "chevron.right", size = 20.dp, tint = DS.t.secondary, modifier = Modifier.padding(start = 6.dp))
        }
        Text("Trips to $name get off at your stop when its bus calls there and that's at most 2 min later.",
            color = DS.t.secondary, style = DSType.footnote)
        if (open) {
            StopChoice("Planner's choice", "The stop the trip planner picks each time", chosen == null) { set(null) }
            val list = offers
            when {
                list != null -> {
                    if (chosen != null && list.none { it.stop.name == chosen.name }) StopChoice(MyStop.short(chosen.name), "Your stop", true) { set(chosen) }
                    list.forEachIndexed { i, o ->
                        StopChoice(MyStop.short(o.stop.name), "${o.walk} min walk · about ${o.metres} m" + if (i == 0) " · nearest" else "",
                            chosen?.name == o.stop.name) { set(o.stop) }
                    }
                    if (list.isEmpty()) Text("No bus stops within ${MyStop.NEAR.toInt()} m of $name.", color = DS.t.secondary, style = DSType.body)
                    Text("Only where you get off changes: the same buses. When your stop would get you there more than 2 min later, the trip keeps the planner's stop.",
                        color = DS.t.secondary, style = DSType.footnote)
                }
                failed -> Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.Button) { round++ },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    DS.Symbol("arrow.clockwise", size = 20.dp, tint = DS.t.text)
                    Text("The stops didn't load. Try again", color = DS.t.text, style = DSType.body)
                }
                else -> Text("Finding the stops near $name…", color = DS.t.secondary, style = DSType.body,
                    modifier = Modifier.heightIn(min = DS.hit).padding(vertical = 12.dp))
            }
        }
    }
}

@Composable
private fun StopChoice(title: String, sub: String, on: Boolean, tap: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable(role = Role.RadioButton, onClick = tap)
        .semantics(mergeDescendants = true) { selected = on; contentDescription = "$title, $sub" },
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = DS.t.text, style = DSType.bodyStrong)
            Text(sub, color = DS.t.secondary, style = DSType.footnote)
        }
        DS.Symbol("checkmark", size = 22.dp, tint = DS.t.text, modifier = Modifier.alpha(if (on) 1f else 0f))
    }
}
