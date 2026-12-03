package nl.haltewekker.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import nl.haltewekker.R
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.ui.LinePill
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.weather.WearShown
import nl.haltewekker.weather.WearStore
import nl.haltewekker.weather.WearTrip

/** The tone's colours (design D1): text and icons, and their soft background, AA on the page in light and dark. */
object WearInk {
    @Composable fun fg(t: WearTrip.Tone): Color {
        val d = isSystemInDarkTheme()
        return when (t) {
            WearTrip.Tone.COLD -> if (d) Color(0xFF8CCBFF) else Color(0xFF1764A8)
            WearTrip.Tone.RAIN -> if (d) Color(0xFF7DB8FF) else Color(0xFF1D5FC4)
            WearTrip.Tone.HEAT -> if (d) Color(0xFFF2B356) else Color(0xFF8A5200)
            WearTrip.Tone.MILD -> if (d) Color(0xFFC9D1D9) else Color(0xFF3A424B)
        }
    }
    @Composable fun bg(t: WearTrip.Tone): Color {
        val d = isSystemInDarkTheme()
        return when (t) {
            WearTrip.Tone.COLD -> if (d) Color(0xFF16273A) else Color(0xFFDCEBFA)
            WearTrip.Tone.RAIN -> if (d) Color(0xFF162540) else Color(0xFFDDE7FB)
            WearTrip.Tone.HEAT -> if (d) Color(0xFF3A2A12) else Color(0xFFFBEBD3)
            WearTrip.Tone.MILD -> if (d) Color(0xFF23282E) else Color(0xFFE6E8EB)
        }
    }
    @Composable fun band(): Color = if (isSystemInDarkTheme()) Color(0xFF1E262F) else Color(0xFFE3ECF6)
    @Composable fun warnBg(): Color = if (isSystemInDarkTheme()) Color(0xFF2E2614) else Color(0xFFFBEBD3)
    @Composable fun warn(): Color = if (isSystemInDarkTheme()) Color(0xFFF2B356) else Color(0xFF8A5200)
    @Composable fun skeleton(): Color = if (isSystemInDarkTheme()) Color(0xFF23272D) else Color(0xFFE3E6EA)
    @Composable fun quiet(): Color = if (isSystemInDarkTheme()) Color(0xFF8C959F) else Color(0xFF5F6873)

    fun item(i: WearTrip.Item): Int = when (i) {
        WearTrip.Item.WINTER_COAT, WearTrip.Item.COAT -> R.drawable.ic_wear_coat
        WearTrip.Item.SWEATER -> R.drawable.ic_wear_sweater
        WearTrip.Item.TSHIRT -> R.drawable.ic_wear_tshirt
        WearTrip.Item.SCARF -> R.drawable.ic_wear_scarf
        WearTrip.Item.GLOVES -> R.drawable.ic_wear_gloves
        WearTrip.Item.UMBRELLA -> R.drawable.ic_wear_umbrella
        WearTrip.Item.WATER -> R.drawable.ic_wear_water
        WearTrip.Item.SUNGLASSES -> R.drawable.ic_wear_sunglasses
    }
    fun icon(key: String): Int = when (key) {
        "rain" -> R.drawable.ic_wear_rain
        "sun" -> R.drawable.ic_wear_sun
        "wind" -> R.drawable.ic_wear_wind
        "house" -> R.drawable.ic_wear_house
        "calendar" -> R.drawable.ic_wear_calendar
        "cloud_sun" -> R.drawable.ic_wear_sun
        else -> if (key == "thermo") R.drawable.ic_wear_thermo else R.drawable.ic_wear_cloud
    }
}

/**
 * (0.10.24, iOS 0.43.3 `WearScreen`) What to wear, design D1 "Answer first": which ride, what to wear (the sentence is
 * the icons' own list), how cold, why (one part of the real trip); then the trip step by step with the parts outside
 * marked, the way back in one line and the feels-like from leaving until home. Now | Out | Back on top (only the ones
 * there are, and only with two or more); after the last ride it is tomorrow's.
 */
@Composable
fun WearScreen(onBack: () -> Unit, onPlan: (() -> Unit)? = null) {
    val c = LocalContext.current
    val all by WearStore.shown.collectAsState()
    val pick by WearStore.selected.collectAsState()
    val loading by WearStore.loading.collectAsState()
    val scope = rememberCoroutineScope()
    BackHandler(onBack = onBack)
    LaunchedEffect(Unit) { WearStore.refresh(c, force = false) }
    Column(Modifier.fillMaxSize().background(DS.t.page).statusBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(start = 4.dp, end = 16.dp, top = 2.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(painterResource(R.drawable.ic_wear_back), "Back", tint = DS.t.text) }
            // (0.19.x) Now | Out | Back, only the ones there are; one alone is just the header line under it (no lone bar)
            if (nl.haltewekker.weather.WearNow.picker(all.size)) Row(Modifier.weight(1f).heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).background(DS.t.surface).padding(3.dp),
                horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                all.forEachIndexed { i, s ->
                    val on = i == pick
                    Box(Modifier.weight(1f).heightIn(min = 38.dp).then(if (on) Modifier.shadow(1.dp, RoundedCornerShape(9.dp)) else Modifier)
                        .clip(RoundedCornerShape(9.dp)).background(if (on) DS.t.surface3 else Color.Transparent)
                        .clickable { WearStore.selected.value = i }.semantics { contentDescription = "${s.segment}, leave ${s.segmentTime}" },
                        contentAlignment = Alignment.Center) {
                        // (0.19.x) up to three: at large text the time goes under its word (two lines, nothing cut off)
                        Text("${s.segment} ${s.segmentTime}", color = if (on) DS.t.text else DS.t.secondary, fontWeight = FontWeight.Bold,
                            style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum"), maxLines = 2,
                            textAlign = androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.padding(horizontal = 2.dp))
                    }
                }
            }
        }
        val s = all.getOrNull(pick) ?: all.firstOrNull()
        if (s == null) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (loading) Row(verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = nl.haltewekker.ui.theme.DS.t.secondary); Spacer(Modifier.width(10.dp))
                    Text("Finding your ride…", color = DS.t.text)
                } else {
                    Text("No ride planned", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = DS.t.text)
                    Text("Plan a ride, or take your trip to school once, and What to wear follows it: the walks, the waits and the weather on the way.", color = DS.t.secondary)
                    if (onPlan != null) nl.haltewekker.ui.QuietButton("Plan a ride") { onPlan() }
                }
            }
            return@Column
        }
        AnimatedContent(targetState = pick, label = "ride",
            transitionSpec = { (fadeIn(tween(180, easing = FastOutSlowInEasing)) + slideInVertically(tween(180)) { 8 }) togetherWith fadeOut(tween(120)) }) { p ->
            val shown = all.getOrNull(p) ?: s
            WearBody(shown, other = { if (all.size > 1) WearStore.selected.value = (p + 1) % all.size },
                retry = { scope.launch { WearStore.refresh(c, force = true) } }, plan = onPlan)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun WearBody(s: WearShown, other: () -> Unit, retry: () -> Unit, plan: (() -> Unit)?) {
    val num = TextStyle(fontFeatureSettings = "tnum")
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 40.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)) {
        s.banner?.let { Banner(it, retry, plan) }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(s.lead, color = DS.t.text, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, style = num)
                s.soon?.let { Text(it, color = DS.t.accentText, fontWeight = FontWeight.Bold, fontSize = 17.sp, style = num) }
            }
            if (s.waiting) Skeleton() else {
                FlowRow(Modifier.semantics(mergeDescendants = true) { heading(); contentDescription = "Wear: " + WearTrip.sentence(s.items) },
                    horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    s.items.forEachIndexed { i, it ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(painterResource(WearInk.item(it)), null, tint = DS.t.text, modifier = Modifier.size(27.dp))
                            Spacer(Modifier.width(7.dp))
                            Text((if (i == 0) it.word else it.inner) + if (i < s.items.size - 1) "," else "", color = DS.t.text,
                                fontWeight = FontWeight.ExtraBold, fontSize = 30.sp, lineHeight = 35.sp, maxLines = 1)
                        }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Text(s.temp, color = DS.t.text, fontWeight = FontWeight.Bold, fontSize = 64.sp, lineHeight = 64.sp, style = num)
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("feels ${s.feels}", color = WearInk.fg(s.tone), fontWeight = FontWeight.Bold, fontSize = 20.sp, style = num)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(painterResource(WearInk.icon(s.skyIcon)), null, tint = DS.t.secondary, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(s.sky, color = DS.t.secondary, fontSize = 14.sp, style = num)
                        }
                        s.asOf?.let { Text(it, color = WearInk.warn(), fontWeight = FontWeight.SemiBold, fontSize = 13.sp, style = num) }
                    }
                }
                s.reason?.let { Callout(WearInk.icon(it.icon), it.text, it.tone, null) }
                s.change?.let { Callout(R.drawable.ic_wear_later, it.first, WearTrip.Tone.HEAT, it.second) }
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Label(s.tripTitle, s.tripTime)
            Steps(s)
        }
        if (!s.waiting && s.homeTitle.isNotEmpty()) {
            Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(onClick = other).padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(34.dp).clip(CircleShape).background(WearInk.bg(WearTrip.Tone.MILD)), contentAlignment = Alignment.Center) {
                    Icon(painterResource(WearInk.icon(s.homeIcon)), null, tint = WearInk.fg(WearTrip.Tone.MILD), modifier = Modifier.size(19.dp))
                }
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(s.homeTitle, color = DS.t.text, fontWeight = FontWeight.Bold, fontSize = 15.sp, style = num)
                    Text(s.homeLine, color = DS.t.secondary, fontSize = 14.sp, style = num)
                }
                Icon(painterResource(R.drawable.ic_wear_chevron), null, tint = WearInk.quiet(), modifier = Modifier.size(18.dp))
            }
        }
        if (!s.waiting) s.chart?.let {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Label(s.chartTitle, "shaded = trip")
                Chart(it, Modifier.fillMaxWidth().height(96.dp).semantics {
                    contentDescription = "Feels-like from ${WearTrip.clock(it.start)} to ${WearTrip.clock(it.end)}"
                })
            }
        }
        if (!s.waiting) Text("Forecast by Open-Meteo, for each stop of the trip at the time you’re there. “Feels” counts the wind.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
private fun Label(t: String, right: String) {
    Row(Modifier.fillMaxWidth()) {
        Text(t, color = DS.t.secondary, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.weight(1f), style = TextStyle(fontFeatureSettings = "tnum"))
        Text(right, color = DS.t.secondary, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, style = TextStyle(fontFeatureSettings = "tnum"))
    }
}

@Composable
private fun Callout(icon: Int, text: String, tone: WearTrip.Tone, sub: String?) {
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(16.dp)).background(WearInk.bg(tone)).padding(horizontal = 14.dp, vertical = 10.dp)
        .semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(icon), null, tint = WearInk.fg(tone), modifier = Modifier.size(22.dp))
        Spacer(Modifier.width(12.dp))
        Column {
            Text(text.replace("feels ", "feels\u00A0"), color = DS.t.text, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, style = TextStyle(fontFeatureSettings = "tnum"))
            sub?.let { Text(it, color = DS.t.secondary, fontSize = 13.sp, style = TextStyle(fontFeatureSettings = "tnum")) }
        }
    }
}

@Composable
private fun Steps(s: WearShown) {
    val line = DS.t.divider
    val num = TextStyle(fontFeatureSettings = "tnum")
    // the time column grows with the text size (130%: still one line)
    val tc = (46 * androidx.compose.ui.platform.LocalDensity.current.fontScale.coerceIn(1f, 1.6f)).dp
    Box {
        Canvas(Modifier.matchParentSize()) {
            val x = tc.toPx() + (10 + 17).dp.toPx()
            drawLine(line, Offset(x, 22.dp.toPx()), Offset(x, size.height - 22.dp.toPx()), strokeWidth = 2.dp.toPx())
        }
        Column {
            s.rows.forEach { r ->
                if (r.kind == WearTrip.Kind.RIDE) {
                    Row(Modifier.fillMaxWidth().heightIn(min = 30.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                        Text(r.time, color = WearInk.quiet(), fontWeight = FontWeight.SemiBold, fontSize = 14.sp, modifier = Modifier.width(tc), style = num, maxLines = 1, softWrap = false)
                        Spacer(Modifier.width(10.dp))
                        Box(Modifier.width(34.dp).height(26.dp).background(DS.t.page), contentAlignment = Alignment.Center) {
                            Icon(painterResource(if (r.train) R.drawable.ic_wear_train else R.drawable.ic_wear_bus), null, tint = WearInk.quiet(), modifier = Modifier.size(17.dp))
                        }
                        Spacer(Modifier.width(10.dp))
                        LinePill(r.line, if (r.train) VehicleKind.IC else VehicleKind.BUS)
                        Spacer(Modifier.width(7.dp))
                        Text(r.title, color = WearInk.quiet(), fontSize = 14.sp, modifier = Modifier.weight(1f), maxLines = 2)
                        Text("inside", color = WearInk.quiet(), fontSize = 13.sp)
                    }
                } else {
                    Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).padding(vertical = 3.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                        Text(r.time, color = DS.t.text, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.width(tc), style = num, maxLines = 1, softWrap = false)
                        Spacer(Modifier.width(10.dp))
                        Box(Modifier.size(34.dp).clip(CircleShape).background(WearInk.bg(r.tone)), contentAlignment = Alignment.Center) {
                            Icon(painterResource(if (r.kind == WearTrip.Kind.WALK) R.drawable.ic_wear_walk else R.drawable.ic_wear_wait), null,
                                tint = WearInk.fg(r.tone), modifier = Modifier.size(19.dp))
                        }
                        Spacer(Modifier.width(10.dp))
                        Column(Modifier.weight(1f)) {
                            Text(r.title, color = DS.t.text, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                            Text(r.detail, color = DS.t.secondary, fontSize = 13.sp, style = num)
                        }
                        if (r.feels != null) Column(horizontalAlignment = Alignment.End) {
                            Text(r.feels, color = WearInk.fg(r.tone), fontWeight = FontWeight.ExtraBold, fontSize = 20.sp, style = num)
                            Text("feels", color = DS.t.secondary, fontSize = 12.sp)
                        } else if (s.waiting) Box(Modifier.width(36.dp).height(18.dp).clip(RoundedCornerShape(8.dp)).background(WearInk.skeleton()))
                    }
                }
            }
        }
    }
}

@Composable
private fun Skeleton() {
    val k = WearInk.skeleton()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.semantics { contentDescription = "Getting the weather" }) {
        Box(Modifier.fillMaxWidth(0.86f).height(32.dp).clip(RoundedCornerShape(8.dp)).background(k))
        Box(Modifier.fillMaxWidth(0.52f).height(32.dp).clip(RoundedCornerShape(8.dp)).background(k))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.width(96.dp).height(68.dp).clip(RoundedCornerShape(14.dp)).background(k))
            Spacer(Modifier.width(16.dp))
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.width(120.dp).height(20.dp).clip(RoundedCornerShape(8.dp)).background(k))
                Box(Modifier.width(90.dp).height(14.dp).clip(RoundedCornerShape(8.dp)).background(k))
            }
        }
        Box(Modifier.fillMaxWidth().height(48.dp).clip(RoundedCornerShape(16.dp)).background(k))
    }
}

@Composable
private fun Banner(b: WearShown.Banner, retry: () -> Unit, plan: (() -> Unit)?) {
    val (icon, title, sub) = when (b) {
        WearShown.Banner.Loading -> Triple(R.drawable.ic_wear_refresh, "Getting the weather for your trip", "Your ride is known; the forecast takes a second.")
        is WearShown.Banner.Offline -> Triple(R.drawable.ic_wear_nowifi, "No internet", b.sub)
        is WearShown.Banner.NoRide -> Triple(R.drawable.ic_wear_calendar, "No ride planned today", b.sub)
    }
    val warn = b is WearShown.Banner.Offline
    val button: Pair<String, () -> Unit>? = when (b) {
        is WearShown.Banner.Offline -> "Try again" to retry
        is WearShown.Banner.NoRide -> plan?.let { p -> "Plan a ride" to p }
        else -> null
    }
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(if (warn) WearInk.warnBg() else DS.t.surface)
        .padding(start = 14.dp, end = 10.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(icon), null, tint = if (warn) WearInk.warn() else DS.t.accentText, modifier = Modifier.size(22.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = DS.t.text, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Text(sub, color = DS.t.secondary, fontSize = 13.sp, style = TextStyle(fontFeatureSettings = "tnum"))
        }
        button?.let { (t, a) ->
            Box(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(12.dp)).background(DS.t.surface3).clickable(onClick = a).padding(horizontal = 14.dp),
                contentAlignment = Alignment.Center) { Text(t, color = DS.t.text, fontWeight = FontWeight.Bold, fontSize = 14.sp) }
        }
    }
}

/** The feels-like from leaving until home: one line, the trip's hours shaded, rain as a bar under it. */
@Composable
private fun Chart(c: WearShown.Chart, modifier: Modifier) {
    val measurer = rememberTextMeasurer()
    val text = DS.t.text; val sec = DS.t.secondary; val band = WearInk.band(); val rain = WearInk.fg(WearTrip.Tone.RAIN)
    Canvas(modifier) {
        if (c.end <= c.start || c.points.isEmpty()) return@Canvas
        val w = size.width; val h = size.height
        val vals = c.points.map { it.feels }
        var lo = vals.min(); var hi = vals.max()
        if (hi - lo < 6) { val pad = (6 - (hi - lo)) / 2; lo -= pad; hi += pad }
        val padX = 14.dp.toPx(); val top = 26.dp.toPx(); val bot = h - 30.dp.toPx()
        fun x(m: Int) = padX + (m - c.start).toFloat() / (c.end - c.start) * (w - 2 * padX)
        fun y(v: Double) = bot - ((v - lo) / (hi - lo)).toFloat() * (bot - top)
        fun at(m: Int) = c.points.lastOrNull { it.minute <= m }?.feels ?: c.points[0].feels
        c.bands.forEach { b -> drawRoundRect(band, Offset(x(b.first), top - 10.dp.toPx()), Size(maxOf(2f, x(b.last) - x(b.first)), bot - top + 20.dp.toPx()), CornerRadius(6.dp.toPx())) }
        c.rain.forEach { b -> drawRoundRect(rain, Offset(x(b.first), bot + 6.dp.toPx()), Size(maxOf(4f, x(b.last) - x(b.first)), 6.dp.toPx()), CornerRadius(3.dp.toPx())) }
        val p = Path()
        c.points.forEachIndexed { i, pt -> if (i == 0) p.moveTo(x(pt.minute), y(pt.feels)) else p.lineTo(x(pt.minute), y(pt.feels)) }
        drawPath(p, text, style = Stroke(2.2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        val bold = TextStyle(color = text, fontSize = 12.sp, fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum")
        val quiet = TextStyle(color = sec, fontSize = 12.sp, fontFeatureSettings = "tnum")
        c.labels.forEach { l ->
            val px = x(l.minute); val v = at(l.minute); val py = y(v)
            drawCircle(text, 3.dp.toPx(), Offset(px, py))
            val a = measurer.measure(WearTrip.deg(v), bold)
            val b = measurer.measure(l.text, quiet)
            fun left(wd: Int) = when { px < 22.dp.toPx() -> 2f; px > w - 22.dp.toPx() -> w - 2 - wd; else -> px - wd / 2f }
            drawText(a, topLeft = Offset(left(a.size.width), py - 10.dp.toPx() - a.size.height))
            drawText(b, topLeft = Offset(left(b.size.width), h - b.size.height.toFloat()))
        }
    }
}

/** (design Wear2Entry) The Next leave card's bottom line: what to wear for this same ride; the whole row opens What to wear. */
@Composable
fun WearEntryRow(trip: nl.haltewekker.data.DoorTrip, toHome: Boolean, dest: String, onOpen: () -> Unit) {
    val c = LocalContext.current
    val e by WearStore.entry.collectAsState()
    LaunchedEffect(trip.id) { WearStore.offer(c, trip, toHome, dest) }
    val ln = e?.takeIf { it.first == trip.id }?.second ?: return
    if (ln.items.isEmpty()) return
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clip(RoundedCornerShape(14.dp)).clickable(onClick = onOpen).padding(vertical = 4.dp)
        .semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(36.dp).clip(CircleShape).background(WearInk.bg(ln.tone)), contentAlignment = Alignment.Center) {
            Icon(painterResource(WearInk.item(ln.items[0])), null, tint = WearInk.fg(ln.tone), modifier = Modifier.size(20.dp))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(ln.sentence, color = DS.t.text, fontWeight = FontWeight.Bold, fontSize = 16.sp)
            Text(ln.words, color = DS.t.secondary, fontSize = 13.sp, style = TextStyle(fontFeatureSettings = "tnum"))
        }
        Icon(painterResource(R.drawable.ic_wear_chevron), "What to wear", tint = WearInk.quiet(), modifier = Modifier.size(18.dp))
    }
}
