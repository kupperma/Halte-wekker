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
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Header
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.theme.DS

/**
 * (iOS 0.20.7 `BatteryDataScreen`) Settings › Battery & data: what the app itself cost today (GPS, network, CPU, time
 * behind the screen), the mobile data of today and this week, what it asked for, and the last rides, each with its
 * best GPS against the rough tiers. From the app's own counts (`BatteryLog`). No places, no coordinates.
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
    LaunchedEffect(Unit) { while (true) { kotlinx.coroutines.delay(60_000); again++ } }

    Card {
        Header("What the app used today")
        Text(batteryLine(today), color = DS.t.text, fontWeight = FontWeight.SemiBold)
        Text("On screen ${BatteryReport.duration(today.foreground)} · behind the screen during rides ${BatteryReport.duration(today.background)}",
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
    val kinds = BatteryReport.kinds(today)
    if (kinds.isNotEmpty()) Card {
        Header("What it asked for today")
        kinds.forEach { k -> ValueRow(k.kind.label.replaceFirstChar { it.uppercase() }, "${BatteryReport.mb(k.bytes)} · ${k.requests}×") }
    }
    Card {
        Header("Last rides")
        saved.ride?.let { Text("A ride on now, since ${nl.haltewekker.ui.Fmt.time(it.start)}", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
        if (saved.rides.isEmpty()) Text("No rides yet.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        saved.rides.reversed().take(12).forEach { r ->
            Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
                Text(BatteryReport.rideLine(r), color = DS.t.text, style = MaterialTheme.typography.bodySmall)
                BatteryReport.gpsSplit(r)?.let { Text(it, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
            }
        }
        Text("Reduced: the rough location of a long ride far from the stop with the vehicle confirmed, and of a wait at a change. The best GPS comes back near the stop, on any doubt, and before the alarm.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
    Card {
        QuietButton(if (copied) "Copied: paste it in the chat" else "Copy as text") {
            val n = System.currentTimeMillis() / 1000.0
            val t = BatteryReport.text(log.snapshot(n), n, { log.dayKey(it) })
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

@Composable
private fun ValueRow(title: String, value: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = DS.t.text, modifier = Modifier.weight(1f))
        Text(value, color = DS.t.text, fontWeight = FontWeight.SemiBold)
    }
}
