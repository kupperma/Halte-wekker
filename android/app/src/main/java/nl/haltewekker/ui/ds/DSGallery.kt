package nl.haltewekker.ui.ds

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.ui.BigButton
import nl.haltewekker.ui.LinePill
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType

/** (0.11.0) Every DS part in its states and sizes, for the probe's screenshots. Not reachable from the app's screens. */
@Composable
fun DSGallery(page: String) {
    val c = DS.t
    Column(Modifier.fillMaxSize().background(c.page).statusBarsPadding().verticalScroll(rememberScrollState()).padding(horizontal = DS.edge, vertical = DS.s24),
        verticalArrangement = Arrangement.spacedBy(DS.s16)) {
        Text("DS · $page", color = c.text, style = DSType.largeTitle)
        when (page) {
            "buttons" -> Buttons()
            "chips" -> Chips()
            "cards" -> Cards()
            "sheets" -> Sheets()
            "states" -> States()
            "hereline" -> HereLines()
            // (0.21.14) the ride's train tab in each state NS can put it in: late, short, cancelled, ends early
            "ridetabs" -> nl.haltewekker.ride.RideTabs.Demo.values().forEach { nl.haltewekker.ui.screens.RideTabsDemo(it) }
            else -> Docks()
        }
    }
}

/** (0.21.15, H3) The trip line with you in each demo state (`HereLine.demo`). */
@Composable
private fun HereLines() {
    val now = Math.floor(System.currentTimeMillis() / 60_000.0) * 60
    for (s in nl.haltewekker.travel.HereLine.Demo.values()) {
        val d = nl.haltewekker.travel.HereLine.demo(s, now) { nl.haltewekker.ui.Fmt.time(it) }
        Label(s.key)
        nl.haltewekker.ui.HereLineUi(d.legs, d.end, d.place, d.tight, d.next, onAnother = {})
    }
}

@Composable private fun Label(t: String) = Text(t.uppercase(), color = DS.t.secondary, style = DSType.caption)

private val way = listOf(DSWords.Leg.walking, DSWords.Leg.ride("306", DSWords.Mode.BUS), DSWords.Leg.ride("IC", DSWords.Mode.INTERCITY), DSWords.Leg.walking)
private val way2 = listOf(DSWords.Leg.ride("305", DSWords.Mode.BUS), DSWords.Leg.ride("IC", DSWords.Mode.INTERCITY))

@Composable
private fun Buttons() {
    for (k in ButtonKind.entries.filter { it != ButtonKind.ROUND }) {
        Label(k.name)
        for (st in ButtonState.entries) {
            DS.Button(when (k) { ButtonKind.DANGER -> "Stop the alarm"; ButtonKind.TEXT -> "Show the whole trip"; ButtonKind.SECONDARY -> "Other times"; else -> "Take this trip" },
                kind = k, icon = if (k == ButtonKind.PRIMARY) "bell.fill" else null, state = st) {}
        }
    }
    Label("small 44 · round · hold")
    FlowRow(horizontalArrangement = Arrangement.spacedBy(DS.s8), verticalArrangement = Arrangement.spacedBy(DS.s8)) {
        DS.Button("I'm on it", size = ButtonSize.SMALL, full = false) {}
        DS.Button("Leave in 10", kind = ButtonKind.SECONDARY, size = ButtonSize.SMALL, full = false) {}
        DS.Button("Edit", kind = ButtonKind.TEXT, size = ButtonSize.SMALL) {}
        DS.Button("Back", kind = ButtonKind.ROUND, icon = "chevron.left") {}
        DS.Button("Where am I", kind = ButtonKind.ROUND, icon = "location.fill") {}
    }
    DS.Button("Stop the alarm", kind = ButtonKind.DANGER, hold = 1f) {}
    Label("old names, now these")
    BigButton("BigButton") {}
    QuietButton("QuietButton") {}
    Label("segmented and section")
    var a by remember { mutableIntStateOf(0) }
    var b by remember { mutableIntStateOf(1) }
    DS.Segmented(listOf("Leave now", "Leave at", "Arrive by", "By train"), a) { a = it }
    DS.Segmented(listOf("Times", "Map"), b) { b = it }
    DS.Section("Around you", action = DSAction("See all") {})
    DS.Section("Your trips today")
}

@Composable
private fun Chips() {
    for (z in ChipSize.entries) {
        Label("size ${z.name}")
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            DS.LineChip("306", mode = DSWords.Mode.BUS, size = z)
            DS.LineChip("IC", mode = DSWords.Mode.INTERCITY, size = z)
            DS.LineChip("SPR", mode = DSWords.Mode.SPRINTER, size = z)
            DS.LineChip("1", mode = DSWords.Mode.TRAM, size = z)
            DS.LineChip("F1", mode = DSWords.Mode.FERRY, size = z)
            DS.LineChip("306", mode = DSWords.Mode.BUS, size = z, state = ChipState.PLANNED)
            DS.LineChip("IC", mode = DSWords.Mode.INTERCITY, size = z, state = ChipState.CANCELLED)
        }
    }
    Label("widget: tinted · clear")
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        DS.LineChip("306", widget = ChipWidget.TINTED)
        DS.LineChip("306", Modifier.background(Color.Gray, RoundedCornerShape(8.dp)).padding(4.dp), widget = ChipWidget.CLEAR)
    }
    Label("tags")
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        DS.Tag("Fastest", TagKind.FASTEST); DS.Tag("Surest", TagKind.SUREST); DS.Tag("Often full", TagKind.FULL)
        DS.Tag("Tight change", TagKind.TIGHT); DS.Tag("Cancelled", TagKind.CANCELLED)
    }
    Label("LinePill (old name)")
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) { LinePill("306", VehicleKind.BUS); LinePill("IC", VehicleKind.IC); LinePill("SPR", VehicleKind.SPRINTER) }
}

@Composable
private fun Cards() {
    Label("trip card · hero")
    DS.TripCard("07:12", "08:58", legs = way, role = TripRole.HERO, header = "Fastest way to BUas", inText = "in 9 min", duration = "1 h 46",
        change = "Den Bosch", changeMinutes = 6, tag = "Fastest" to TagKind.FASTEST, action = DSAction("Take this trip", "bell.fill") {})
    Label("trip card · option, selected")
    DS.TripCard("07:12", "08:58", legs = way, duration = "1 h 46", note = "Change at Den Bosch · 6 min", change = "Den Bosch", changeMinutes = 6,
        selected = true, tag = "Surest" to TagKind.SUREST)
    Label("trip rows")
    DS.RowGroup {
        DS.TripRow("07:42", "09:28", legs = way2, duration = "1 h 46", note = "Change 4 min")
        DS.Divider()
        DS.TripRow("08:12", "09:58", legs = way2, duration = "1 h 46", note = "Change 2 min", warn = true, selected = true)
        DS.Divider()
        DS.TripRow("08:42", "10:28", legs = way2, duration = "1 h 46", note = "Change 4 min")
    }
    Label("stop rows")
    DS.RowGroup {
        DS.StopRow("Veghel, Bolkenplein", walk = "5 min walk", lines = listOf(DSWords.Leg.ride("305", DSWords.Mode.BUS), DSWords.Leg.ride("306", DSWords.Mode.BUS)),
            leave = "07:12", tag = "Fastest" to TagKind.FASTEST)
        DS.Divider()
        DS.StopRow("Veghel, Oprit N265", walk = "17 min walk", lines = listOf(DSWords.Leg.ride("305", DSWords.Mode.BUS), DSWords.Leg.ride("306", DSWords.Mode.BUS)), leave = "07:01")
    }
    Label("map cards")
    Row(horizontalArrangement = Arrangement.spacedBy(DS.s8), verticalAlignment = Alignment.Top) {
        DS.MapCard("leave 07:12 · 5 min walk", lines = listOf(DSWords.Leg.ride("306", DSWords.Mode.BUS), DSWords.Leg.ride("305", DSWords.Mode.BUS)), sub = "there 08:58")
        DS.MapCard("live · 2 min late · Bolkenplein", kind = MapCardKind.VEHICLE, lines = listOf(DSWords.Leg.ride("306", DSWords.Mode.BUS)), title = "to Eindhoven", sub = "07:14")
    }
}

@Composable
private fun Sheets() {
    Label("sheet, pushed inside itself")
    var s by remember { mutableIntStateOf(0) }
    DS.Sheet(Modifier.height(380.dp), title = "Bolkenplein", onBack = {}, onClose = {}) {
        DS.Segmented(listOf("Times", "Map"), s) { s = it }
        DS.TripRow("07:12", "08:58", legs = way2, duration = "1 h 46", note = "Change 6 min")
        DS.TripRow("07:42", "09:28", legs = way2, duration = "1 h 46", note = "Change 4 min")
        DS.Button("Take the 07:12", icon = "bell.fill") {}
    }
    Label("banners and toast")
    DS.Banner("Works on the IC tonight: buses from Den Bosch", action = DSAction("Details") {})
    DS.Banner("No headphones: the alarm will only buzz", kind = BannerKind.WARNING, action = DSAction("Out loud") {})
    DS.Banner("Your 07:12 is cancelled", kind = BannerKind.DANGER, action = DSAction("Next one") {})
    DS.Toast("Trip cleared", onUndo = {}, seconds = 3600.0)
}

@Composable
private fun States() {
    val shape = RoundedCornerShape(DS.cardRadius)
    Label("empty")
    DS.EmptyState("No buses from here before 05:32", Modifier.background(DS.t.surface, shape), text = "The last way home left at 00:19.", action = DSAction("Plan for the morning") {})
    Label("loading")
    DS.LoadingState(Modifier.background(DS.t.surface, shape), rows = 3, title = "Finding the ways there…")
    Label("error")
    DS.ErrorState("No connection", Modifier.background(DS.t.surface, shape), age = "07:01", retry = {})
    DS.ErrorState("Couldn't get this stop's times just now. The alarm still works.", Modifier.background(DS.t.surface, shape), retry = {})
}

@Composable
private fun DockMain(title: String, lines: List<DSWords.Leg>, status: String, warn: Boolean = false, fill: Boolean = false, m: Modifier) {
    val c = DS.t
    Column(m, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = if (fill) Color.White else c.text, style = DSType.bodyStrong, maxLines = 1)
            lines.forEach { DS.LineChip(it.line, mode = it.mode, size = ChipSize.S) }
        }
        Text(status, color = if (fill) Color.White else if (warn) c.warning else c.accentText, style = DSType.footnoteStrong)
    }
}

@Composable
private fun Docks() {
    val both = way2.map { if (it.line == "305") DSWords.Leg.ride("306", DSWords.Mode.BUS) else it }
    val one = listOf(DSWords.Leg.ride("306", DSWords.Mode.BUS))
    Label("picked")
    DS.Dock(Modifier.fillMaxWidth(), onClear = {}, main = { DockMain("07:12 → 08:58", both, "Leave at 07:12 · tomorrow", m = Modifier.weight(1f)) })
    Label("watching")
    DS.Dock(Modifier.fillMaxWidth(), onClear = {}, main = { DockMain("07:12 → 08:58", both, "Leave in 9 min · watching for the 306", m = Modifier.weight(1f)) },
        control = { DS.DockPill("I'm on it") {} })
    Label("leave soon (fill)")
    DS.Dock(Modifier.fillMaxWidth(), tone = DockTone.FILL, onClear = {}, main = { DockMain("07:12 → 08:58", both, "Leave now · 5 min walk to Bolkenplein", fill = true, m = Modifier.weight(1f)) },
        control = { DS.DockPill("I'm on it", tone = DockTone.FILL) {} })
    Label("boarding")
    DS.Dock(Modifier.fillMaxWidth(), onClear = {}, main = { DockMain("On the 306?", one, "Checking… it starts by itself", warn = true, m = Modifier.weight(1f)) },
        control = { DS.DockPill("Yes") {} })
    Label("missed · next")
    DS.Dock(Modifier.fillMaxWidth(), onClear = {}, main = { DockMain("07:12 has left", one, "Next 07:42 · there 09:28", warn = true, m = Modifier.weight(1f)) },
        control = { DS.DockPill("Take 07:42") {} })
}
