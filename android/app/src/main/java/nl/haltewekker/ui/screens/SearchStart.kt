package nl.haltewekker.ui.screens

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import nl.haltewekker.App
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.HomeSearchCore
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Transit
import nl.haltewekker.profile.SavedPlace
import nl.haltewekker.ui.Fmt
import nl.haltewekker.ui.LinePill
import nl.haltewekker.ui.Locator
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType
import java.util.Calendar

/*
 * (0.19.5, iOS 0.53.0 `SearchStart.swift`) Search, concept 6 as the design council adjusted it: the map dims under a
 * scrim and everything over it is solid, in three levels (L0 the map and the scrim, L1 content on surface with a
 * hairline, L2 the From/To card raised on surface2 with a shadow). Only the action is green. The keyboard waits for a
 * tap on To; typed results replace the chips and recents in place. A pick slides the chips out, the place crossfades
 * into To, and Plan's results take over (0.19.7: the chart, `PlanResults`).
 */

// MARK: ETAs for the place chips

/** How long to your places from where you are now (arrival, epoch s); asked at most every 5 minutes or after 300 m. */
object ChipEtas {
    val arrivals = MutableStateFlow<Map<String, Double>>(emptyMap())
    private val asked = HashMap<String, Pair<Double, GeoPoint>>()
    @Volatile private var busy = false

    fun minutes(id: String, now: Double = Iso.now()): Int? {
        val a = arrivals.value[id] ?: return null
        return if (a > now) Math.round((a - now) / 60.0).toInt() else null
    }

    fun note(id: String, arrival: Double?) {
        if (arrival == null || arrival <= Iso.now()) return
        arrivals.value = arrivals.value + (id to arrival)
    }

    suspend fun refresh(list: List<Pair<String, SavedPlace>>, from: GeoPoint?) {
        if (from == null || busy) return
        busy = true
        try {
            for ((id, p) in list.take(6)) {
                val a = asked[id]
                if (a != null && Iso.now() - a.first < 300 && Geo.metres(a.second, from) < 300) continue
                asked[id] = Iso.now() to from
                val trips = try { Transit.plan("${from.lat},${from.lon}", p.planId, Iso.now(), count = 3) } catch (_: Exception) { emptyList() }
                val end = trips.map { it.end }.filter { it > Iso.now() }.minOrNull() ?: continue
                arrivals.value = arrivals.value + (id to end)
            }
        } finally { busy = false }
    }
}

/** Your places as chips ("home", "school"), in the order you'd want them now; kept for the session. */
object ChipOrder {
    private var previous: List<String>? = null

    fun ordered(home: SavedPlace?, school: SavedPlace?, here: GeoPoint?, now: Double = Iso.now()): List<Pair<String, SavedPlace>> {
        val all = listOfNotNull(home?.let { "home" to it }, school?.let { "school" to it })
        val at = here?.let { h -> all.firstOrNull { Geo.metres(it.second.point, h) < 300 }?.first }
        val cal = HashMap<String, Int>()
        nl.haltewekker.school.SchoolAlarm.next(now)?.let { n -> if (school != null) cal["school"] = ((n.classStart - now) / 60).toInt() }
        val c = Calendar.getInstance().apply { timeInMillis = (now * 1000).toLong() }
        val minute = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE)
        val weekend = c.get(Calendar.DAY_OF_WEEK).let { it == Calendar.SATURDAY || it == Calendar.SUNDAY }
        val full = HomeSearchCore.rank(all.map { HomeSearchCore.ChipPlace(it.first, it.first) }, null, cal, emptyList(), minute, weekend, previous)
        previous = full
        return full.filter { it != at }.mapNotNull { id -> all.firstOrNull { it.first == id } }
    }
}

// MARK: icons (the mockup's strokes, so both phones draw the same)

private fun stroke(d: String, width: Float = 2.4f): ImageVector =
    ImageVector.Builder(defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f)
        .addPath(PathParser().parsePathString(d).toNodes(), stroke = SolidColor(Color.Black), strokeLineWidth = width,
            strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round).build()

object SearchIcons {
    val home by lazy { stroke("M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z") }
    val school by lazy { stroke("M2 9l10-5 10 5-10 5zM6 11v5c3 2 9 2 12 0v-5") }
    val pin by lazy { stroke("M12 22s7-7 7-12a7 7 0 0 0-14 0c0 5 7 12 7 12zM12 12a2 2 0 1 0 0-4 2 2 0 0 0 0 4z") }
    val clock by lazy { stroke("M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18zM12 7v5l3 2", 2.2f) }
    val back by lazy { stroke("M15 5l-7 7 7 7") }
    val swap by lazy { stroke("M7 4v16M3 8l4-4 4 4M17 20V4M13 16l4 4 4-4", 2.2f) }
    val bell by lazy { stroke("M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9M10 21h4") }
    fun of(id: String) = when (id) { "home" -> home; "school" -> school; else -> pin }
}

/** Animations off in the system settings: no slides, only fades. */
@Composable
fun reduceMotion(): Boolean {
    val c = LocalContext.current
    return remember {
        try { android.provider.Settings.Global.getFloat(c.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f } catch (_: Exception) { false }
    }
}

/** What makes way for the results: it fades and slides left (24 dp, 250 ms, 30 ms apart, no overshoot). */
@Composable
private fun Modifier.leaving(out: Boolean, index: Int, reduce: Boolean): Modifier {
    val d = if (reduce) 0 else minOf(index, 6) * 30
    val a by animateFloatAsState(if (out) 0f else 1f, tween(if (reduce) 200 else 220, d, FastOutSlowInEasing), label = "out")
    val px = with(LocalDensity.current) { 24.dp.toPx() }
    return this.alpha(a).graphicsLayer { translationX = if (reduce) 0f else -(1f - a) * px }
}

// MARK: the search over the map

/**
 * `next`: the predicted next trip (where the home's trips go) to `nextPlace`; `onTake` docks it as Take does;
 * `onMore`: the whole Plan (Leave now, Options, swap).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SearchStart(s: SearchState, next: DoorTrip?, nextPlace: SavedPlace?, nextName: String, onTake: (DoorTrip) -> Unit,
                onMore: (SavedPlace?) -> Unit, onPicked: (SavedPlace) -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    val app = context.applicationContext as App
    val profile = app.store.profile.value
    val reduce = reduceMotion()
    val focus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    var picking by remember { mutableStateOf<String?>(null) }
    var pickedName by remember { mutableStateOf<String?>(null) }
    val etas by ChipEtas.arrivals.collectAsState()
    val here = Locator.last(context)
    val results = s.place != null
    LaunchedEffect(s.place) { if (s.place == null) { picking = null; pickedName = null } }
    LaunchedEffect(s.q) {
        if (s.q.trim().length < HomeSearchCore.MIN_QUERY) { s.hits = emptyList(); return@LaunchedEffect }
        delay(300)
        s.hits = Transit.findPlaces(s.q.trim(), here)
    }
    val saved = listOfNotNull(profile.home?.let { "home" to it }, profile.school?.let { "school" to it })

    fun pick(id: String, name: String, p: SavedPlace) {
        if (picking != null) return
        focus.clearFocus()
        picking = id; pickedName = name
        // (0.19.7) then the results: Plan's (the chart), with this place as To
        noteRecent(app, p)
        scope.launch {
            delay(250)
            s.q = ""
            onPicked(p)
        }
    }
    fun found(): List<Triple<String, String, SavedPlace>> {
        val order = HomeSearchCore.order(s.q, saved.map { HomeSearchCore.Saved(it.first, it.second.name) },
            s.hits.map { HomeSearchCore.Hit(it.id, it.name, it.kind) })
        return order.mapNotNull { k ->
            if (k.startsWith("saved:")) saved.firstOrNull { "saved:${it.first}" == k }?.let { Triple(k, it.second.name, it.second) }
            else s.hits.firstOrNull { "hit:${it.id}" == k }?.let { h -> Triple(k, h.name, SavedPlace(h.name, h.lat, h.lon)) }
        }
    }

    Box(Modifier.fillMaxSize()) {
        // L0: the map, dimmed (not once the results are up: the way is drawn on it)
        if (!results) Box(Modifier.fillMaxSize().background(Color(0x8C111417)).clickable(indication = null,
            interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }) { focus.clearFocus() }
            .clearAndSetSemantics { })
        Column(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = DS.edge).padding(top = 6.dp),
            verticalArrangement = Arrangement.spacedBy(DS.s16)) {
            TopCard(s, pickedName ?: s.place?.name, onBack = {
                if (results) { s.place = null; s.trips = emptyList(); picking = null; pickedName = null } else { focus.clearFocus(); onClose() }
            }, onSubmit = { found().firstOrNull()?.let { pick(it.first, it.second, it.third) } }, onMore = { onMore(s.place) })
            if (!results) Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(bottom = DS.s24),
                verticalArrangement = Arrangement.spacedBy(DS.s16)) {
                val out = picking != null
                if (s.q.trim().length >= HomeSearchCore.MIN_QUERY) {
                    val list = found()
                    L1Group {
                        if (list.isEmpty()) Text(if (s.hits.isEmpty()) "Searching…" else "Nothing found for “${s.q.trim()}”", style = DSType.sub,
                            color = DS.t.secondary, modifier = Modifier.heightIn(min = 54.dp).padding(vertical = 16.dp))
                        list.forEachIndexed { i, f ->
                            if (i > 0) Box(Modifier.fillMaxWidth().padding(start = 36.dp).height(1.dp).background(DS.t.divider))
                            val sub = if (f.first.startsWith("saved:")) "Your place" else s.hits.firstOrNull { "hit:${it.id}" == f.first }?.let { h ->
                                listOf(if (h.kind == "stop") "" else h.kind.replaceFirstChar { it.uppercase() }, h.town).filter { it.isNotEmpty() }.joinToString(" · ") }
                            PlaceRow(if (f.first.startsWith("saved:")) SearchIcons.of(f.first.removePrefix("saved:")) else SearchIcons.pin, f.second, sub) {
                                pick(f.first, f.second, f.third)
                            }
                        }
                    }
                } else {
                    if (next != null && nextPlace != null) Box(Modifier.leaving(out, 0, reduce)) {
                        NextCard(next, nextName, if (nextPlace == profile.school) SearchIcons.school else if (nextPlace == profile.home) SearchIcons.home else SearchIcons.pin, onOpen = { pick("next", nextName, nextPlace) }, onTake = { onTake(next) })
                    }
                    val others = ChipOrder.ordered(profile.home, profile.school, here).filter { next == null || it.second != nextPlace }
                    if (others.isNotEmpty()) {
                        Text("OTHER PLACES", style = DSType.footnoteStrong, color = Color(0xE6ECEEF0),
                            modifier = Modifier.leaving(out, 1, reduce).semantics { heading() })
                        val big = LocalDensity.current.fontScale >= 1.5f
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(DS.s8), verticalArrangement = Arrangement.spacedBy(DS.s8)) {
                            others.forEachIndexed { i, (id, p) ->
                                val m = etas[id]?.let { a -> if (a > Iso.now()) Math.round((a - Iso.now()) / 60.0).toInt() else null }
                                PlaceChip(id, p.name, m, big, Modifier.leaving(out, i + 2, reduce), hidden = picking == id) { pick(id, p.name, p) }
                            }
                        }
                    }
                    val mine = saved.map { it.second }
                    val recents = searchRecents(app).filter { r ->
                        mine.none { Geo.metres(it.point, r.point) < 150 } && (here == null || Geo.metres(here, r.point) > 300)
                    }.take(2)
                    if (recents.isNotEmpty()) Box(Modifier.leaving(out, 6, reduce)) {
                        L1Group {
                            recents.forEachIndexed { i, r ->
                                if (i > 0) Box(Modifier.fillMaxWidth().padding(start = 36.dp).height(1.dp).background(DS.t.divider))
                                PlaceRow(SearchIcons.clock, r.name, "Recent") { pick("r-$i", r.name, r) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** L2: back, From (your location), To (a real text field), swap; Leave now and Options. */
@Composable
private fun TopCard(s: SearchState, to: String?, onBack: () -> Unit, onSubmit: () -> Unit, onMore: () -> Unit) {
    val shape = RoundedCornerShape(DS.cardRadius)
    Column(Modifier.fillMaxWidth().shadow(12.dp, shape).clip(shape).background(DS.t.surface2).border(1.dp, DS.t.divider, shape)
        .padding(start = 4.dp, end = 10.dp, top = 10.dp, bottom = 10.dp).semantics { isTraversalGroup = true },
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(DS.hit).clip(CircleShape).clickable(onClick = onBack)
                .semantics { contentDescription = if (s.place != null) "Back to the search" else "Close the search"; role = Role.Button; traversalIndex = 0f },
                contentAlignment = Alignment.Center) {
                Icon(SearchIcons.back, null, tint = DS.t.text, modifier = Modifier.size(22.dp))
            }
            Column(Modifier.weight(1f)) {
                Row(Modifier.heightIn(min = 46.dp).semantics(mergeDescendants = true) { contentDescription = "From: My location"; traversalIndex = 1f },
                    verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(10.dp).clip(CircleShape).background(Color(0xFF3B82F6)))
                    Spacer(Modifier.size(12.dp))
                    Text("My location", style = DSType.body, color = DS.t.text)
                }
                Box(Modifier.fillMaxWidth().height(1.dp).background(DS.t.divider))
                Row(Modifier.heightIn(min = 46.dp).semantics { traversalIndex = 2f }, verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(10.dp).clip(RoundedCornerShape(2.dp)).background(DS.t.text))
                    Spacer(Modifier.size(12.dp))
                    Crossfade(to, label = "to", modifier = Modifier.weight(1f)) { name ->
                        if (name != null) {
                            Text(name, style = DSType.bodyStrong, color = DS.t.text, maxLines = 1,
                                modifier = Modifier.fillMaxWidth().clickable(onClickLabel = "Search another place") { if (s.place != null) onBack() }
                                    .semantics { contentDescription = "To: $name" })
                        } else {
                            Box(contentAlignment = Alignment.CenterStart) {
                                if (s.q.isEmpty()) Text("Where to?", style = DSType.body, color = DS.t.secondary)
                                BasicTextField(s.q, { s.q = it }, Modifier.fillMaxWidth().semantics { contentDescription = "To" }, singleLine = true,
                                    textStyle = DSType.body.copy(color = DS.t.text), cursorBrush = SolidColor(DS.t.accentText),
                                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Go),
                                    keyboardActions = KeyboardActions(onGo = { onSubmit() }))
                            }
                        }
                    }
                }
            }
            Box(Modifier.size(44.dp).clip(CircleShape).background(DS.t.surface3).clickable(enabled = s.place != null) { onMore() }
                .semantics { contentDescription = "Swap start and end"; role = Role.Button; traversalIndex = 3f },
                contentAlignment = Alignment.Center) {
                Icon(SearchIcons.swap, null, tint = if (s.place != null) DS.t.text else DS.t.secondary, modifier = Modifier.size(22.dp))
            }
        }
        Row(Modifier.padding(start = 48.dp), horizontalArrangement = Arrangement.spacedBy(DS.s8)) {
            Pill("Leave now", 4f, onMore)
            Pill("Options", 5f, onMore)
        }
    }
}

@Composable
private fun Pill(t: String, order: Float, onClick: () -> Unit) {
    Box(Modifier.heightIn(min = DS.hit).semantics { traversalIndex = order }, contentAlignment = Alignment.Center) {
        Text(t, style = DSType.subStrong, color = DS.t.text,
            modifier = Modifier.clip(CircleShape).background(DS.t.surface3).clickable(role = Role.Button, onClick = onClick)
                .heightIn(min = 40.dp).padding(horizontal = 16.dp, vertical = 10.dp))
    }
}

/** L1: a group on surface with a hairline. */
@Composable
private fun L1Group(content: @Composable () -> Unit) {
    val shape = RoundedCornerShape(DS.groupRadius)
    Column(Modifier.fillMaxWidth().clip(shape).background(DS.t.surface).border(1.dp, DS.t.divider, shape).padding(horizontal = DS.s16, vertical = 2.dp)) {
        content()
    }
}

@Composable
private fun PlaceRow(icon: ImageVector, title: String, sub: String?, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 54.dp).clickable(role = Role.Button, onClick = onClick).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = DS.t.accentText, modifier = Modifier.size(20.dp))
        Spacer(Modifier.size(16.dp))
        Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
            Text(title, style = DSType.body, color = DS.t.text, maxLines = 2)
            if (!sub.isNullOrEmpty()) Text(sub, style = DSType.footnote, color = DS.t.secondary, maxLines = 1)
        }
    }
}

/** A place with its ETA in the accent text colour; neutral (a prediction is never filled). */
@Composable
private fun PlaceChip(id: String, name: String, minutes: Int?, full: Boolean, modifier: Modifier, hidden: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(18.dp)
    Column(modifier.then(if (full) Modifier.fillMaxWidth() else Modifier.widthIn(min = 88.dp)).heightIn(min = 60.dp).clip(shape)
        .background(DS.t.surface).border(1.dp, DS.t.divider, shape).clickable(role = Role.Button, onClick = onClick)
        .clearAndSetSemantics { contentDescription = HomeSearchCore.chipSpoken(name, minutes, selected = false); role = Role.Button }
        .padding(horizontal = 12.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically)) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.alpha(if (hidden) 0f else 1f)) {
            Icon(SearchIcons.of(id), null, tint = DS.t.accentText, modifier = Modifier.size(16.dp))
            Spacer(Modifier.size(6.dp))
            Text(name, style = DSType.bodyStrong, color = DS.t.text, maxLines = if (full) 3 else 1)
        }
        Text(HomeSearchCore.eta(minutes) ?: " ", style = DSType.footnote, color = DS.t.accentText)
    }
}

/** The predicted next trip: neutral (no green card for a guess); only its button is filled. */
@Composable
private fun NextCard(t: DoorTrip, name: String, icon: ImageVector, onOpen: () -> Unit, onTake: () -> Unit) {
    val now = Iso.now()
    val leave = maxOf(0, Math.round((t.start - now) / 60.0).toInt())
    val dur = HomeSearchCore.eta(Math.round((t.end - t.start) / 60.0).toInt()) ?: ""
    val leaveText = if (leave == 0) "Leave now" else "Leave in ${HomeSearchCore.eta(leave)}"
    val soon = HomeSearchCore.minutesTone(leave) == HomeSearchCore.Tone.LIVE
    val change = t.rides.getOrNull(1)?.let { r -> "Change at ${r.fromStop}" + (r.platform?.takeIf { it.isNotEmpty() }?.let { " · platform $it" } ?: "") }
    val shape = RoundedCornerShape(DS.cardRadius)
    Column(Modifier.fillMaxWidth().shadow(10.dp, shape).clip(shape).background(DS.t.surface2).border(1.dp, DS.t.divider, shape).padding(DS.s16),
        verticalArrangement = Arrangement.spacedBy(DS.s12)) {
        Column(Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = "Show the ways to $name", onClick = onOpen)
            .clearAndSetSemantics { contentDescription = "Next to $name. ${Fmt.time(t.start)} to ${Fmt.time(t.end)}, $dur. $leaveText."; role = Role.Button },
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(icon, null, tint = DS.t.accentText, modifier = Modifier.size(18.dp))
                Spacer(Modifier.size(8.dp))
                Text("Next to $name", style = DSType.subStrong, color = DS.t.text, modifier = Modifier.weight(1f), maxLines = 1)
                Text(leaveText, style = DSType.subStrong, color = if (soon) DS.t.accentText else DS.t.text)
            }
            Text("${Fmt.time(t.start)} → ${Fmt.time(t.end)}", style = DSType.number, color = DS.t.text, maxLines = 1)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                t.rides.take(4).forEach { r -> LinePill(r.line, r.kind) }
                if (dur.isNotEmpty()) Text("· $dur", style = DSType.sub, color = DS.t.secondary)
            }
            if (change != null) Text(change, style = DSType.sub, color = DS.t.secondary)
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(RoundedCornerShape(14.dp)).background(DS.t.accent)
            .clickable(role = Role.Button, onClick = onTake), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
            Icon(SearchIcons.bell, null, tint = Color.White, modifier = Modifier.size(20.dp))
            Spacer(Modifier.size(8.dp))
            Text("Take this trip · wake me", style = DSType.headline, color = Color.White)
        }
    }
}

// MARK: the home's top

/**
 * (0.19.5) The home's top over the map: the search bar, neutral and never green, the most solid raised thing there
 * (surface2 in the dark, white in the light, a hairline and a soft shadow); under it your places as neutral chips, the
 * place you're at left out, each with its ETA in the accent text colour.
 */
@Composable
fun HomeTop(modifier: Modifier, here: GeoPoint?, onSearch: () -> Unit, onPlace: (SavedPlace) -> Unit) {
    val app = LocalContext.current.applicationContext as App
    val profile by app.store.profile.collectAsState()
    val etas by ChipEtas.arrivals.collectAsState()
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(DS.s8)) {
        val shape = RoundedCornerShape(DS.fieldRadius)
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).shadow(6.dp, shape).clip(shape).background(if (DS.t.isDark) DS.t.surface2 else DS.t.surface)
            .border(1.dp, DS.t.divider, shape).clickable(role = Role.Button, onClickLabel = "Search a place and plan a trip", onClick = onSearch)
            .semantics(mergeDescendants = true) { contentDescription = "Where to?" }.padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(androidx.compose.material.icons.Icons.Filled.Search, null, tint = DS.t.secondary, modifier = Modifier.size(22.dp))
            Spacer(Modifier.size(10.dp))
            Text("Where to?", style = DSType.body, color = DS.t.secondary)
        }
        val list = ChipOrder.ordered(profile.home, profile.school, here)
        if (list.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(DS.s8)) {
            list.forEach { (id, p) ->
                val m = etas[id]?.let { a -> if (a > Iso.now()) Math.round((a - Iso.now()) / 60.0).toInt() else null }
                val eta = HomeSearchCore.eta(m)
                Row(Modifier.heightIn(min = DS.hit).clip(CircleShape).background(DS.t.surface).border(1.dp, DS.t.divider, CircleShape)
                    .clickable(role = Role.Button) { onPlace(p) }
                    .clearAndSetSemantics { contentDescription = HomeSearchCore.chipSpoken(p.name, m, selected = false); role = Role.Button }
                    .padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(SearchIcons.of(id), null, tint = DS.t.accentText, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.size(6.dp))
                    Text(p.name, style = DSType.subStrong, color = DS.t.text, maxLines = 1)
                    if (eta != null) Text(" · $eta", style = DSType.subStrong, color = DS.t.accentText, maxLines = 1)
                }
            }
        }
    }
}
