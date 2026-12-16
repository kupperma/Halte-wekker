package nl.haltewekker.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import nl.haltewekker.logs.BatteryDay
import nl.haltewekker.logs.BatteryLogStore
import nl.haltewekker.logs.BatteryReport
import nl.haltewekker.logs.PowerReport
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Header
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.theme.DS

/**
 * (iOS 0.20.7 `BatteryDataScreen`) Settings › Battery & data: what the app itself cost today (GPS, network, CPU, time
 * behind the screen), the mobile data of today and this week, what it asked for, and the last rides, each with its
 * best GPS against the rough tiers. From the app's own counts (`BatteryLog`). No places, no coordinates.
 *
 * (0.23.0, power P1 "measure first") Also: each kind it asked for with its size and how often (an hour today, a day this
 * week), the background wakes by reason, each watch's cost, the ride notification's updates by cause, the battery
 * outside rides and the phone's own count. Rows as the rest of the page (title and value, a detail under).
 */
@Composable
fun BatteryDataCards() {
    val c = LocalContext.current
    var again by remember { mutableIntStateOf(0) }
    var copied by remember { mutableStateOf(false) }
    var confirmClear by remember { mutableStateOf(false) }
    val now = remember(again) { BatteryLogStore.sample(); System.currentTimeMillis() / 1000.0 }
    val log = BatteryLogStore.log
    val saved = remember(again) { log.snapshot(now) }
    val key = log.dayKey(now)
    val today = saved.days.lastOrNull { it.day == key } ?: BatteryDay(key)
    val mobile = BatteryReport.mobile(saved.days, now) { log.dayKey(it) }
    // (0.23.1) only on screen; (review fix) shown again: counted again at once
    nl.haltewekker.ui.WhileShown(Unit) { again++; while (true) { kotlinx.coroutines.delay(60_000); again++ } }
    LaunchedEffect("meters") { BatteryLogStore.meters(); again++ }     // (0.23.0) the phone's own count, read now

    Card {
        Header("What the app used today")
        Text(batteryLine(today), color = DS.t.text, fontWeight = FontWeight.SemiBold)
        outsideLine(today)?.let { Text(it, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
        Text("On screen ${BatteryReport.duration(today.foreground)} · behind the screen during rides and watches ${BatteryReport.duration(today.background)}",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        BatteryReport.bars(today).forEach { b ->
            HorizontalDivider(color = DS.t.divider)
            Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(b.title, color = DS.t.text, fontWeight = FontWeight.SemiBold)
                    Text(b.value, color = DS.t.text, fontWeight = FontWeight.SemiBold)
                }
                Box(Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp)).background(DS.t.surface3)) {
                    if (b.fraction > 0) Box(Modifier.fillMaxWidth(b.fraction.toFloat()).widthIn(min = 6.dp).height(8.dp).clip(RoundedCornerShape(4.dp)).background(DS.t.accent))
                }
                Text(b.detail, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
            }
        }
        Text("Each bar against today’s biggest, by rough weights (a minute of the best GPS counts 1, a radio wake 0.15, a CPU minute 1, a minute behind the screen 0.05). The battery drop is what really happened.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    Card {
        Header("Mobile data")
        ValueRow("Today", BatteryReport.mb(mobile.today))
        ValueRow("This week", BatteryReport.mb(mobile.week))
        ValueRow("All data today, Wi‑Fi too", BatteryReport.mb(today.bytes))
        Text(if (mobile.measured || today.requests == 0) "The bytes the app sent and received over the mobile network, headers included."
            else "Not measured yet: the sizes of what came back are shown instead.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    // (0.23.0, power P1 M1) each kind with its size and how often; OVapi's bus times (the one big file) its own row
    val week = saved.days.mapNotNull { d -> daysAgo(d.day, key)?.let { it to d.net } }
    val asked = PowerReport.asked(today.net, week, (now - log.dayStart(now)) / 3600)
    if (asked.isNotEmpty()) Card {
        Header("What it asked for today")
        asked.forEach { a -> DetailRow(a.kind.label.replaceFirstChar { it.uppercase() }, a.value, a.detail) }
        Text("Each: the size of one. An hour: since midnight. A day: the days of this week kept here.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    // (0.23.0, power P1 M4) why the app woke with its screen away
    Card {
        Header("Background wakes today")
        val wakes = PowerReport.wakeReasons.mapNotNull { r -> today.wakes[r.key]?.takeIf { it > 0 }?.let { r.label to it } }.sortedByDescending { it.second }
        if (wakes.isEmpty()) Text("None yet today.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        wakes.forEach { (label, n) -> ValueRow(label.replaceFirstChar { it.uppercase() }, "$n×") }
        if (today.starts > 0 || today.circleSets > 0 || today.circleFires > 0) HorizontalDivider(color = DS.t.divider)
        if (today.starts > 0) ValueRow("App starts", "${today.starts}×")
        if (today.circleSets > 0) ValueRow("Home circles set", "${today.circleSets}× · ${today.circles} circles")
        if (today.circleFires > 0) ValueRow("Home circles fired", "${today.circleFires}×")
        Text("Each time the app woke with its screen away: a widget, a background refresh, an alarm, leaving or reaching a place, a restart, a clock change. Home circles fired: also with the app on screen.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    // (0.23.0, power P1 M2) what each watch cost: before a trip, the auto-start look after leaving a place
    Card {
        Header("Watching")
        saved.watch?.let { Text("A watch on now: ${PowerReport.watchLabel(it.kind)}", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
        if (saved.watches.isEmpty()) Text("No watches yet.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        saved.watches.reversed().take(8).forEach { w ->
            Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
                Text(PowerReport.watchRow(w), color = DS.t.text, style = MaterialTheme.typography.bodySmall)
                Text(PowerReport.watchDetail(w), color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
            }
        }
        Text("Before a trip: Fastest trip watching for your ride. Auto-start look: the look for your ride after you leave a place. Full GPS: the best and 10 m; cheap: the network location (100 m).",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    Card {
        Header("Last rides")
        saved.ride?.let { Text("A ride on now, since ${nl.haltewekker.ui.Fmt.time(it.start)}", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
        if (saved.rides.isEmpty()) Text("No rides yet.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        saved.rides.reversed().take(12).forEach { r ->
            Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
                Text(BatteryReport.rideLine(r), color = DS.t.text, style = MaterialTheme.typography.bodySmall)
                BatteryReport.gpsSplit(r)?.let { Text(it, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
                // (0.23.0, power P1 M6) the ride notification's updates by cause, and the charge counter's mAh
                Text(PowerReport.updatesPage(r) + (r.mAh?.let { " · $it mAh" } ?: ""), color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
            }
        }
        Text("Reduced: the rough location of a long ride far from the stop with the vehicle confirmed, and of a wait at a change. The best GPS comes back near the stop, on any doubt, and before the alarm.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    // (0.23.0, power P1 M7) what Android itself counted for the app
    Card {
        Header("The phone’s own count today")
        val os = PowerReport.osKeys.mapNotNull { k -> today.os[k.key]?.let { k to it } }
        if (os.isEmpty()) Text("Nothing read yet today.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        os.forEach { (k, v) -> ValueRow(k.label.replaceFirstChar { it.uppercase() }, osValue(k, v)) }
        Text("What Android itself counted for the app, read when a ride starts and ends, when a day starts and on this page.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    Card {
        QuietButton(if (copied) "Copied: paste it in the chat" else "Copy as text") {
            val n = System.currentTimeMillis() / 1000.0
            val longRides = try { (c.applicationContext as nl.haltewekker.App).store.settings.value.roughGPSOnLongRides } catch (_: Exception) { null }
            val t = BatteryReport.text(log.snapshot(n), n, { log.dayKey(it) }, longRides = longRides)
            c.getSystemService(android.content.ClipboardManager::class.java)?.setPrimaryClip(android.content.ClipData.newPlainText("Battery & data", t))
            copied = true
        }
        QuietButton("Clear") { confirmClear = true }
        Text("Counted by the app itself, kept on this phone for 14 days and the last 30 rides: kinds, counts, sizes and times only, no places or coordinates.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    if (confirmClear) nl.haltewekker.ui.ds.DSAlert(onDismissRequest = { confirmClear = false }, title = { Text("Clear the battery and data log?") },
        confirmButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { log.clear(); BatteryLogStore.flush(); confirmClear = false; again++ }) { Text("Clear", color = DS.t.warning) } },
        dismissButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { confirmClear = false }) { Text("Cancel") } })
}

private fun batteryLine(d: BatteryDay): String {
    if (d.unplugged < 60) return "Battery: not enough time unplugged yet today"
    return "Battery −${Math.round(d.drop)}% while unplugged" + (BatteryReport.perHour(d)?.let { " · $it" } ?: "")
}

/** (0.23.0, power P1 M5) The battery outside rides, and the charges left out (the battery went up with nobody seeing it). */
private fun outsideLine(d: BatteryDay): String? {
    val parts = ArrayList<String>()
    PowerReport.offPerHour(d)?.let { parts.add("Outside rides $it") }
    if (d.skipped > 0) parts.add(if (d.skipped == 1) "a charge the app didn’t see is left out" else "${d.skipped} charges the app didn’t see are left out")
    if (parts.isEmpty()) return null
    return parts.joinToString(" · ").replaceFirstChar { it.uppercase() }
}

private fun daysAgo(day: String, today: String): Int? = try {
    java.time.temporal.ChronoUnit.DAYS.between(java.time.LocalDate.parse(day), java.time.LocalDate.parse(today)).toInt()
} catch (_: Exception) { null }

private fun osValue(k: PowerReport.OsKey, v: Double): String = when (k.unit) {
    PowerReport.OsUnit.SECONDS -> BatteryReport.duration(v)
    PowerReport.OsUnit.COUNT -> "${Math.round(v)}×"
    PowerReport.OsUnit.BYTES -> BatteryReport.mb(v.toInt())
}

/** A row as the bars': its title and value, the detail under. */
@Composable
private fun DetailRow(title: String, value: String, detail: String) {
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = DS.t.text, modifier = Modifier.weight(1f))
            Text(value, color = DS.t.text, fontWeight = FontWeight.SemiBold)
        }
        Text(detail, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
private fun ValueRow(title: String, value: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = DS.t.text, modifier = Modifier.weight(1f))
        Text(value, color = DS.t.text, fontWeight = FontWeight.SemiBold)
    }
}
