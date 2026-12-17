package nl.haltewekker.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.Manifest
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.builtins.ListSerializer
import nl.haltewekker.App
import nl.haltewekker.R
import nl.haltewekker.data.Net
import nl.haltewekker.data.Transit
import nl.haltewekker.friends.FriendJson
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.HaltewekkerTheme
import nl.haltewekker.ui.MainActivity
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * (A6, iOS 0.37 `StopWidget.swift`) "Next departures" on the home screen: a stop you pick when you add it, its next
 * departures from Transitous (`/v6/stoptimes`, asked by the widget itself; `StopBoardCore`). It moves the list up
 * just after each departure leaves without asking again, and asks again every 12 minutes (sooner when the list runs
 * short, at least 5 min apart; 30 min with nothing leaving), by an inexact AlarmManager broadcast to itself: no
 * WorkManager, no Play services, nothing while no widget is placed. Tap: the app on that stop.
 * (0.10.15, iOS 0.42.19) one stop, two stops (two sections), or Near me (the nearest stops with something leaving where
 * you are; without a fix the last ones found); a stop can be an address or a place too, then the nearest stop around
 * it (`WidgetSourceCore`). The line is in an outlined pill, readable on any wallpaper and in any theme.
 */
class StopWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        nl.haltewekker.logs.BatteryLogStore.wake("widget")      // (0.23.0, power P1 M4) counted only
        val p = goAsync()
        StopWidgetStore.scope.launch { try { ids.forEach { safeRefresh(context, it, force = false) } } finally { p.finish() } }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_TICK) {
            nl.haltewekker.logs.BatteryLogStore.wake("widget")
            val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, -1)
            if (id < 0) return
            val p = goAsync()
            StopWidgetStore.scope.launch { try { safeRefresh(context, id, force = false) } finally { p.finish() } }
            return
        }
        super.onReceive(context, intent)
    }

    override fun onDeleted(context: Context, ids: IntArray) { ids.forEach { StopWidgetStore.forget(context, it) } }

    companion object {
        const val ACTION_TICK = "nl.haltewekker.widget.TICK"
        const val COUNT = 4

        /** (0.21.7) A throw while building shows "Open Haltewekker", never the launcher's "Can't load widget". */
        suspend fun safeRefresh(context: Context, id: Int, force: Boolean) =
            WidgetSafe.guard(context, "Stop", { intArrayOf(id) }) { StopWidgetStore.refresh(context, id, force) }

        fun updateAll(context: Context) {
            val m = AppWidgetManager.getInstance(context)
            val ids = m.getAppWidgetIds(ComponentName(context, StopWidget::class.java))
            StopWidgetStore.scope.launch { ids.forEach { safeRefresh(context, it, force = true) } }
        }

        /** (0.10.15) The app in front: the Near me widgets look again (where you are is known best now). (0.23.2, power
         *  P3 2.4, and-ui-L4) Only those whose last look is 3 minutes old or more, or when you moved 250 m since
         *  (`WidgetPace.nearMeDue`): opening the app a few times in a row asks once. */
        fun nearMeRefresh(context: Context) {
            val m = AppWidgetManager.getInstance(context)
            val here = nl.haltewekker.ui.Locator.lastFix(context)?.let { nl.haltewekker.core.GeoPoint(it.latitude, it.longitude) }
            val now = System.currentTimeMillis() / 1000.0
            val ids = m.getAppWidgetIds(ComponentName(context, StopWidget::class.java))
                .filter { StopWidgetStore.source(context, it) == WidgetSourceCore.Source.NEAR_ME }
                .filter { StopWidgetStore.nearMeDue(it, now, here) }
            if (ids.isEmpty()) return
            StopWidgetStore.scope.launch { ids.forEach { safeRefresh(context, it, force = true) } }
        }
    }
}

object StopWidgetStore {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** (0.23.2, P3 2.4) Each Near me widget's last look: when, and from where (in memory only: none after a restart, so
     *  the first app open asks). */
    private val nearAsked = java.util.concurrent.ConcurrentHashMap<Int, Pair<Double, nl.haltewekker.core.GeoPoint?>>()

    fun nearMeDue(id: Int, now: Double, here: nl.haltewekker.core.GeoPoint?): Boolean {
        val (at, from) = nearAsked[id] ?: return true
        val moved = if (here != null && from != null) nl.haltewekker.core.Geo.metres(from, here) else null
        return WidgetPace.nearMeDue(now - at, moved)
    }
    private val depSer = ListSerializer(StopBoardCore.Departure.serializer())
    private fun prefs(c: Context) = c.getSharedPreferences("widgets", Context.MODE_PRIVATE)
    private val hm = SimpleDateFormat("HH:mm", Locale.UK)
    private fun hhmm(t: Double) = hm.format(Date((t * 1000).toLong()))
    private fun now() = System.currentTimeMillis() / 1000.0

    data class Board(val stop: StopBoardCore.Stop, val deps: List<StopBoardCore.Departure>)

    fun stop(c: Context, id: Int): StopBoardCore.Stop? = prefs(c).getString("stop.$id", null)?.let(StopBoardCore::decode)
    fun stop2(c: Context, id: Int): StopBoardCore.Stop? = prefs(c).getString("stop2.$id", null)?.let(StopBoardCore::decode)
    fun source(c: Context, id: Int): WidgetSourceCore.Source = WidgetSourceCore.Source.of(prefs(c).getString("source.$id", null))

    fun setStop(c: Context, id: Int, s: StopBoardCore.Stop) {
        setup(c, id, WidgetSourceCore.Source.ONE, s, null)
    }

    /** (0.10.15) What the widget shows: one stop, two, or the stops near you. */
    fun setup(c: Context, id: Int, source: WidgetSourceCore.Source, first: StopBoardCore.Stop?, second: StopBoardCore.Stop?) {
        val e = prefs(c).edit().putString("source.$id", source.key).remove("deps.$id").remove("reload.$id").remove("boards.$id")
        if (first != null) e.putString("stop.$id", StopBoardCore.encode(first)) else e.remove("stop.$id")
        if (second != null) e.putString("stop2.$id", StopBoardCore.encode(second)) else e.remove("stop2.$id")
        e.apply()
    }

    fun forget(c: Context, id: Int) {
        prefs(c).edit().remove("stop.$id").remove("stop2.$id").remove("source.$id").remove("deps.$id").remove("reload.$id")
            .remove("boards.$id").remove("found.near.$id").remove("note.$id").remove("needloc.$id").apply()
        c.getSystemService(AlarmManager::class.java)?.cancel(tick(c, id))
    }

    private fun tick(c: Context, id: Int) = PendingIntent.getBroadcast(c, 5000 + id,
        Intent(c, StopWidget::class.java).setAction(StopWidget.ACTION_TICK).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private fun loadDeps(c: Context, stopId: String): List<StopBoardCore.Departure>? =
        prefs(c).getString("board.$stopId", null)?.let { try { FriendJson.decode(depSer, it) } catch (_: Exception) { null } }

    private fun saveDeps(c: Context, stopId: String, deps: List<StopBoardCore.Departure>) {
        prefs(c).edit().putString("board.$stopId", FriendJson.encodeString(depSer, deps)).apply()
    }

    private fun loadStops(c: Context, key: String): List<StopBoardCore.Stop> =
        prefs(c).getString(key, null)?.split('\n')?.mapNotNull { StopBoardCore.decode(it) } ?: emptyList()

    private fun saveStops(c: Context, key: String, stops: List<StopBoardCore.Stop>) {
        prefs(c).edit().putString(key, stops.joinToString("\n") { StopBoardCore.encode(it) }).apply()
    }

    private suspend fun ask(stopId: String, now: Double): List<StopBoardCore.Departure>? {
        val a = Net.get(StopBoardCore.stoptimesUrl(stopId, now - 60, 12))
        return if (a.ok) StopBoardCore.parseStoptimes(a.text) else null
    }

    /** One stop's departures: asked, else the kept ones (false: no answer). */
    private suspend fun board(c: Context, s: StopBoardCore.Stop, now: Double): Pair<Board, Boolean> {
        val fresh = ask(s.id, now)
        if (fresh != null) saveDeps(c, s.id, fresh)
        return Board(s, fresh ?: loadDeps(c, s.id) ?: emptyList()) to (fresh != null)
    }

    /** The nearest stops around a spot with something leaving (null: no answer). */
    private suspend fun around(c: Context, lat: Double, lon: Double, want: Int, now: Double): List<Board>? {
        val a = Net.get(WidgetSourceCore.mapStopsUrl(lat, lon))
        if (!a.ok) return null
        val cands = WidgetSourceCore.nearest(a.text, lat, lon).take(4).map { it.stop }
        val boards = HashMap<String, List<StopBoardCore.Departure>>()
        for (s in cands) ask(s.id, now)?.let { boards[s.id] = it; saveDeps(c, s.id, it) }
        return WidgetSourceCore.pick(cands, boards, want, now).map { Board(it, boards[it.id] ?: emptyList()) }
    }

    private class Answer {
        val boards = ArrayList<Board>()
        var fresh = true
        var near = false
        var needsLocation = false
        var older = false
    }

    private suspend fun answer(c: Context, id: Int, slots: List<WidgetSourceCore.Slot>, now: Double): Answer {
        val a = Answer()
        for (slot in slots) when (slot) {
            is WidgetSourceCore.Slot.Stop -> {
                val (b, ok) = board(c, slot.stop, now)
                a.boards.add(b); if (!ok) a.fresh = false
            }
            is WidgetSourceCore.Slot.Around -> {
                val key = "found.around.${slot.stop.id}"
                val found = around(c, slot.stop.lat, slot.stop.lon, 1, now)
                if (!found.isNullOrEmpty()) { saveStops(c, key, found.map { it.stop }); a.boards.addAll(found) }
                else { loadStops(c, key).forEach { a.boards.add(board(c, it, now).first) }; a.fresh = false }
            }
            WidgetSourceCore.Slot.Here -> {
                a.near = true
                val key = "found.near.$id"
                val fix = nl.haltewekker.ui.Locator.lastFix(c)?.takeIf { System.currentTimeMillis() - it.time < 30 * 60_000L }
                nearAsked[id] = now to fix?.let { nl.haltewekker.core.GeoPoint(it.latitude, it.longitude) }
                val found = fix?.let { around(c, it.latitude, it.longitude, 2, now) }
                if (!found.isNullOrEmpty()) { saveStops(c, key, found.map { it.stop }); a.boards.addAll(found) }
                else {
                    val last = loadStops(c, key)
                    last.take(2).forEach { a.boards.add(board(c, it, now).first) }
                    a.older = last.isNotEmpty()
                    a.needsLocation = last.isEmpty() && !nl.haltewekker.ui.Locator.granted(c)
                    if (last.isEmpty() && !a.needsLocation) a.fresh = false
                }
            }
        }
        return a
    }

    /** Draws widget `id` now: from its kept answer while that's still good, else asked again. */
    suspend fun refresh(c: Context, id: Int, force: Boolean) {
        val m = AppWidgetManager.getInstance(c)
        val slots = WidgetSourceCore.slots(source(c, id), stop(c, id), stop2(c, id))
        if (slots.isEmpty()) { m.updateAppWidget(id, unset(c, id)); return }
        val now = now()
        val p = prefs(c)
        val reload = p.getFloat("reload.$id", 0f).toDouble()
        val kept = p.getString("boards.$id", null)
        var near = slots.any { it is WidgetSourceCore.Slot.Here }
        var note: String? = null
        var needsLocation = false
        val boards: List<Board>
        if (!force && kept != null && now < reload - 5) {
            boards = kept.split('\n').mapNotNull { StopBoardCore.decode(it) }.map { Board(it, loadDeps(c, it.id) ?: emptyList()) }
            note = p.getString("note.$id", null)
            needsLocation = p.getBoolean("needloc.$id", false)
        } else {
            val a = answer(c, id, slots, now)
            boards = a.boards
            near = a.near
            needsLocation = a.needsLocation
            note = if (a.older) "last known stops" else if (!a.fresh) "not refreshed" else null
            // (0.23.2, power P3 2.4, and-net-L8) its own refresh: 12 minutes with a departure within the hour, else an
            // hour by day and 2 hours at night (`WidgetPace.stop`); its earlier reloads when the board runs short stay
            val deps = boards.flatMap { it.deps }
            val firstIn = StopBoardCore.upcoming(deps, now, 1).firstOrNull()?.let { it.time - now }
            val z = java.time.Instant.ofEpochMilli((now * 1000).toLong()).atZone(nl.haltewekker.school.Timetable.amsterdam)
            val pace = WidgetPace.stop(firstIn, z.hour * 60 + z.minute)
            var reloadAt = StopBoardCore.timeline(deps, now, StopWidget.COUNT, refresh = pace).second
            if (firstIn == null) reloadAt = maxOf(reloadAt, now + pace)          // nothing on the board: not every 30 minutes
            if (note != null || needsLocation) reloadAt = minOf(reloadAt, now + 10 * 60)
            if (near) reloadAt = minOf(reloadAt, now + 15 * 60)
            // (2.7) Battery Saver with nothing docked or riding: no sooner than 30 minutes (`QuietExtras`)
            reloadAt = now + nl.haltewekker.core.QuietExtras.widgetReload(nl.haltewekker.ride.QuietNow.quiet(c, now), reloadAt - now)
            p.edit().putString("boards.$id", boards.joinToString("\n") { StopBoardCore.encode(it.stop) })
                .putFloat("reload.$id", reloadAt.toFloat()).putString("note.$id", note)
                .putBoolean("needloc.$id", needsLocation).apply()
        }
        val reloadAt = p.getFloat("reload.$id", (now + 10 * 60).toFloat()).toDouble()
        m.updateAppWidget(id, views(c, id, boards, now, near, needsLocation, note))
        // the next moment it changes: just after the next departure leaves, or the refresh
        val entries = StopBoardCore.timeline(boards.flatMap { it.deps }, now, StopWidget.COUNT).first
        val next = entries.drop(1).firstOrNull()?.date?.coerceAtMost(reloadAt) ?: reloadAt
        val am = c.getSystemService(AlarmManager::class.java) ?: return
        try { am.setWindow(AlarmManager.RTC, (maxOf(next, now + 30) * 1000).toLong(), 60_000L, tick(c, id)) } catch (_: Exception) {}
    }

    private fun configIntent(c: Context, id: Int) = PendingIntent.getActivity(c, 6000 + id,
        Intent(c, StopWidgetConfig::class.java).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private val rowIds = listOf(R.id.row0, R.id.row1, R.id.row2, R.id.row3)
    private val lineIds = listOf(R.id.line0, R.id.line1, R.id.line2, R.id.line3)
    private val headIds = listOf(R.id.head0, R.id.head1, R.id.head2, R.id.head3)
    private val timeIds = listOf(R.id.time0, R.id.time1, R.id.time2, R.id.time3)

    private fun unset(c: Context, id: Int): RemoteViews {
        val v = RemoteViews(c.packageName, R.layout.widget_stop)
        v.setTextViewText(R.id.title, "Next departures")
        v.setTextViewText(R.id.empty, "Pick a stop")
        v.setViewVisibility(R.id.empty, View.VISIBLE)
        v.setViewVisibility(R.id.title2, View.GONE)
        rowIds.forEach { v.setViewVisibility(it, View.GONE) }
        v.setOnClickPendingIntent(R.id.widget_root, configIntent(c, id))
        return v
    }

    private fun fill(c: Context, v: RemoteViews, i: Int, d: StopBoardCore.Departure?) {
        v.setViewVisibility(rowIds[i], if (d == null) View.GONE else View.VISIBLE)
        if (d == null) return
        v.setTextViewText(lineIds[i], d.line)
        v.setContentDescription(lineIds[i], StopBoardCore.title(d))
        v.setTextViewText(headIds[i], d.headsign)
        v.setTextViewText(timeIds[i], StopBoardCore.timeText(d) { hhmm(it) })
        v.setTextColor(timeIds[i], c.getColor(if (d.cancelled || d.delay > 2) R.color.widget_warning else R.color.widget_text))
    }

    fun views(c: Context, id: Int, boards: List<Board>, now: Double, near: Boolean, needsLocation: Boolean, note: String?): RemoteViews {
        val v = RemoteViews(c.packageName, R.layout.widget_stop)
        val suffix = note?.let { " · $it" } ?: ""
        if (boards.isEmpty()) {
            v.setTextViewText(R.id.title, if (near) "Near me" else "Next departures")
            v.setTextViewText(R.id.empty, when {
                needsLocation -> "Tap to allow your location, then this shows the stops near you."
                near -> "No stops found near you just now."
                else -> "Nothing found just now."
            })
            v.setViewVisibility(R.id.empty, View.VISIBLE)
            v.setViewVisibility(R.id.title2, View.GONE)
            rowIds.forEach { v.setViewVisibility(it, View.GONE) }
            v.setOnClickPendingIntent(R.id.widget_root, configIntent(c, id))
            return v
        }
        val pin = if (near) "Near you · " else ""
        val a = boards[0]
        val ra = StopBoardCore.upcoming(a.deps, now, StopWidget.COUNT)
        if (boards.size == 1) {
            v.setTextViewText(R.id.title, pin + a.stop.name + suffix)
            v.setViewVisibility(R.id.title2, View.GONE)
            v.setViewVisibility(R.id.empty, if (ra.isEmpty()) View.VISIBLE else View.GONE)
            v.setTextViewText(R.id.empty, "Nothing leaves soon")
            for (i in 0 until 4) fill(c, v, i, ra.getOrNull(i))
        } else {
            // two stops: two sections of two rows (the empty line says when one has nothing)
            val b = boards[1]
            val rb = StopBoardCore.upcoming(b.deps, now, 2)
            v.setViewVisibility(R.id.empty, View.GONE)
            v.setTextViewText(R.id.title, pin + a.stop.name + (if (ra.isEmpty()) " · nothing soon" else "") + suffix)
            v.setViewVisibility(R.id.title2, View.VISIBLE)
            v.setTextViewText(R.id.title2, b.stop.name + if (rb.isEmpty()) " · nothing soon" else "")
            fill(c, v, 0, ra.getOrNull(0)); fill(c, v, 1, ra.getOrNull(1))
            fill(c, v, 2, rb.getOrNull(0)); fill(c, v, 3, rb.getOrNull(1))
        }
        val s = a.stop
        val open = if (WidgetSourceCore.isPlace(s.id)) Intent(c, MainActivity::class.java)
            else Intent(Intent.ACTION_VIEW, Uri.parse(StopBoardCore.link(s)), c, MainActivity::class.java)
        v.setOnClickPendingIntent(R.id.widget_root, PendingIntent.getActivity(c, 7000 + id, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        return v
    }
}

/**
 * Picking what the widget shows: one stop, two stops, or Near me; a stop from your home stops or a search, which finds
 * addresses and places too (Transitous `/v1/geocode`, the app's own place search: no Play services). Near me asks for
 * your location here, as the widget can't.
 */
class StopWidgetConfig : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent?.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID) ?: AppWidgetManager.INVALID_APPWIDGET_ID
        setResult(RESULT_CANCELED, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) { finish(); return }
        val app = application as App
        val home = app.store.profile.value.homeStops.map { StopBoardCore.Stop(it.id, it.name, lat = it.lat, lon = it.lon, rail = it.rail) }
        fun done(source: WidgetSourceCore.Source, first: StopBoardCore.Stop?, second: StopBoardCore.Stop?) {
            StopWidgetStore.setup(this, id, source, first, second)
            StopWidgetStore.scope.launch { StopWidget.safeRefresh(this@StopWidgetConfig, id, force = true) }
            setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
            finish()
        }
        val startSource = StopWidgetStore.source(this, id)
        val startFirst = StopWidgetStore.stop(this, id)
        setContent {
            HaltewekkerTheme {
                var source by remember { mutableStateOf(startSource) }
                var first by remember { mutableStateOf(if (startSource == WidgetSourceCore.Source.TWO) startFirst else null) }
                var q by remember { mutableStateOf("") }
                var hits by remember { mutableStateOf<List<WidgetSourceCore.Hit>>(emptyList()) }
                val askLocation = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
                    done(WidgetSourceCore.Source.NEAR_ME, null, null)
                }
                fun pick(s: StopBoardCore.Stop) {
                    if (source == WidgetSourceCore.Source.TWO && first == null) { first = s; q = ""; hits = emptyList() }
                    else if (source == WidgetSourceCore.Source.TWO) done(source, first, s)
                    else done(WidgetSourceCore.Source.ONE, s, null)
                }
                LaunchedEffect(q) {
                    if (q.trim().length < 3) { hits = emptyList(); return@LaunchedEffect }
                    delay(400)
                    val here = nl.haltewekker.ui.Locator.last(this@StopWidgetConfig)
                    val stops = Net.get(StopBoardCore.geocodeUrl(q.trim(), here?.let { it.lat to it.lon }))
                        .let { if (it.ok) StopBoardCore.parseGeocode(it.text) else emptyList() }
                    val places = try { Transit.findPlaces(q.trim(), here) } catch (_: Exception) { emptyList() }
                    val stopHits = stops.map { WidgetSourceCore.Hit(it.id, it.name, it.town, it.lat, it.lon, WidgetSourceCore.Kind.STOP) }
                    val placeHits = places.filter { it.kind != "stop" }.map {
                        WidgetSourceCore.Hit("", it.name, it.town, it.lat, it.lon, if (it.kind == "address") WidgetSourceCore.Kind.ADDRESS else WidgetSourceCore.Kind.PLACE)
                    }
                    hits = WidgetSourceCore.mergeHits(stopHits, placeHits)
                    railOf.clear(); stops.forEach { railOf[it.id] = it.rail }
                }
                Column(Modifier.fillMaxSize().background(DS.t.page).safeDrawingPadding().verticalScroll(rememberScrollState()).padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("Next departures from…", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = DS.t.text)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        nl.haltewekker.ui.ds.DSChip(source == WidgetSourceCore.Source.ONE, { source = WidgetSourceCore.Source.ONE; first = null }, label = { Text("One stop") })
                        nl.haltewekker.ui.ds.DSChip(source == WidgetSourceCore.Source.TWO, { source = WidgetSourceCore.Source.TWO; first = null }, label = { Text("Two stops") })
                        nl.haltewekker.ui.ds.DSChip(source == WidgetSourceCore.Source.NEAR_ME, { source = WidgetSourceCore.Source.NEAR_ME }, label = { Text("Near me") })
                    }
                    if (source == WidgetSourceCore.Source.NEAR_ME) {
                        Text("The nearest stops with something leaving, where you are. Without your location: the last ones it found.",
                            color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                        Button(onClick = {
                            if (nl.haltewekker.ui.Locator.granted(this@StopWidgetConfig)) done(WidgetSourceCore.Source.NEAR_ME, null, null)
                            else askLocation.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
                        }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text("Show the stops near me") }
                    } else {
                        if (source == WidgetSourceCore.Source.TWO) {
                            Text(first?.let { "First stop: ${it.name}. Now pick the second." } ?: "Pick the first stop.",
                                color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
                        }
                        if (home.isNotEmpty()) Card {
                            Text("Your home stops", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                            home.forEach { s -> Text(s.name, color = DS.t.text, fontWeight = FontWeight.SemiBold, modifier = Modifier.fillMaxWidth().clickable { pick(s) }.padding(vertical = 12.dp)) }
                        }
                        nl.haltewekker.ui.ds.DSTextField(q, { q = it }, Modifier.fillMaxWidth(), label = { Text("A stop, station, address or place") }, singleLine = true)
                        hits.forEach { h ->
                            val what = when (h.kind) { WidgetSourceCore.Kind.ADDRESS -> "address · nearest stop"; WidgetSourceCore.Kind.PLACE -> "place · nearest stop"; else -> if (railOf[h.id] == true) "station" else "" }
                            Column(Modifier.fillMaxWidth().clickable {
                                pick(StopBoardCore.Stop(h.id, h.name, h.town, h.lat, h.lon, railOf[h.id] == true))
                            }.padding(vertical = 8.dp)) {
                                Text(h.name, color = DS.t.text, fontWeight = FontWeight.SemiBold)
                                val sub = listOf(h.town, what).filter { it.isNotEmpty() }.joinToString(" · ")
                                if (sub.isNotEmpty()) Text(sub, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                            }
                        }
                    }
                }
            }
        }
    }

    private val railOf = HashMap<String, Boolean>()
}
