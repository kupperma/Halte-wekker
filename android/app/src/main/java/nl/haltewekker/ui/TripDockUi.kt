package nl.haltewekker.ui

import android.content.Context
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.profile.SavedPlace
import nl.haltewekker.ride.TravelHost
import nl.haltewekker.ride.WaitStore
import nl.haltewekker.ride.WaitWatch
import nl.haltewekker.travel.PlanPick
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travel.TripDock
import nl.haltewekker.travel.DockLine
import nl.haltewekker.travel.DockWalker
import nl.haltewekker.travel.DueLeft
import nl.haltewekker.travel.DockFresh
import nl.haltewekker.travel.DockLooks
import nl.haltewekker.travel.WatchedRide
import nl.haltewekker.ui.ds.modeOf
import nl.haltewekker.ui.ds.tokens
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.ds.Dock
import nl.haltewekker.ui.ds.DockPill

/**
 * (0.10.26, iOS 0.43.5) The trip dock: a trip you picked (Plan's Go, the search's Go, a friend's trip) waits in one bar
 * at the bottom of the home and Friends, like a music app's mini player, watched as Fastest trip watches (`WaitStore`,
 * in `RideService`). Once you're on board the ride starts by itself and the ride screen takes over; "I'm on it" starts it
 * by hand; tap it for the whole trip (Plan); × lets it go.
 */
object TripDockStore {
    /** (0.14.0) `planned`: a trip for later (Plan › When › By train) waiting as Picked, not watched yet; kept on the
     *  phone (`PREFS`) so it's still there in the morning. */
    @kotlinx.serialization.Serializable
    data class Docked(val trip: DoorTrip, val to: String, val place: SavedPlace, val ways: List<DoorTrip>, val departure: Double,
                      val planned: Boolean = false)

    private val _docked = MutableStateFlow<Docked?>(null)
    val docked: StateFlow<Docked?> = _docked
    private const val PREFS = "trip_dock"
    private const val KEY = "planned"
    private val json = kotlinx.serialization.json.Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private var restored = false

    /**
     * (0.14.0, iOS 0.47.0) A trip taken from Plan's train list: docked and watched now when it leaves within Fastest
     * trip's three hours (`TripDock.canDock`), else waiting in the dock as Picked until it's time (`ByTrain.watchesNow`,
     * `due`). False: nowhere to watch for.
     * (travel S5, plan-10, INV-22) Every Take goes through here too (`verb` "take"; By train's is "byTrain"): a trip more
     * than three hours ahead is docked as planned and watched from 20 minutes before you leave (`due`), never as a watch
     * that stops after three hours. The core gets the record with the tapped trip's TripKey ([sync]).
     */
    fun plan(context: Context, t: DoorTrip, to: String, place: SavedPlace?, ways: List<DoorTrip> = emptyList(), verb: String = "byTrain"): Boolean {
        if (TripDock.canDock(t.first.departure, Iso.now())) { forget(context); return dock(context, t, to, ways, place, verb) }
        val p = place ?: t.last.to?.let { SavedPlace(to, it.lat, it.lon) } ?: return false
        val d = Docked(t, to, p, ways.filter { !TripKeys.same(it, t) }, t.first.departure, planned = true)
        if (_docked.value?.planned == false) WaitStore.stop(context, "dock replaced")
        _docked.value = d
        save(context, d)
        sync(verb, "planned")
        return true
    }

    /**
     * Once per run of the app: the docked trip comes back into the dock (unless it has gone). (travel S5) The core's
     * docked trip came back before (`TravelHost.restore`, from its Memo), so the same TripKey sends no record.
     * (travel S6a, carried over from S5) A watched trip is kept over a restart too: it comes back docked and watched again
     * (the same watching as before the restart, with its own rules to stop); one for later waits for its time (`due`).
     * Nothing kept, or it has gone: the core lets go of it too ([sync]).
     */
    fun restore(context: Context) {
        if (restored) return
        restored = true
        if (_docked.value != null) return
        val d = saved(context)
        when {
            d == null || !nl.haltewekker.travel.ByTrain.shows(d.trip.first.departure, Iso.now(), false) -> forget(context)
            d.planned -> _docked.value = d
            else -> {
                WaitStore.opened()
                WaitStore.watch(context, WaitWatch.Request(d.place.name, d.place.planId, GeoPoint(d.place.lat, d.place.lon), listOf(d.trip) + d.ways))
                _docked.value = d
            }
        }
        sync("switch", if (d == null) "not kept after a restart" else "gone")
    }

    /** The docked trip (for later or watched, travel S6a) as kept on the phone; null: none (or unreadable). */
    fun saved(context: Context): Docked? {
        val text = try { context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) } catch (_: Exception) { null } ?: return null
        return try { json.decodeFromString(Docked.serializer(), text) } catch (_: Exception) { null }
    }

    /**
     * The planned trip: watched from 20 minutes before you leave (the same watching as any docked trip); gone: cleared.
     * (travel S5, plan-10) Run from the app's own loop (`MainActivity`, every 30 s while a trip is planned), so only while
     * the app is alive: no timer, wake-up or background start of the watch service is added for it (SPEC 2.2, 3.5); a
     * start with the app closed is carried to S6b, the one leave clock.
     */
    fun due(context: Context, now: Double = Iso.now()) {
        val d = _docked.value ?: return
        if (!d.planned) return
        if (!nl.haltewekker.travel.ByTrain.shows(d.trip.first.departure, now, false)) { clear(context, stopWatching = false, why = "gone"); return }
        if (nl.haltewekker.travel.ByTrain.watchesNow(d.trip.start, d.trip.first.departure, now)) dock(context, d.trip, d.to, d.ways, d.place)
    }

    private fun forget(context: Context) {
        try { context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(KEY).apply() } catch (_: Exception) {}
    }

    /**
     * (travel S6a) The watching ended (stopped by itself, from the notification, a ride started): a watched trip kept on
     * the phone is let go, so a restart never watches again what had stopped (the dock still shows it ended until then,
     * with Watch again, which keeps it again). One for later stays.
     */
    fun watchEnded(context: Context) {
        if (saved(context)?.planned == false) forget(context)
    }

    /** (travel S6a) The docked trip kept on the phone, for later or watched, so a restart brings it back ([restore]). */
    private fun save(context: Context, d: Docked) {
        try { context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, json.encodeToString(Docked.serializer(), d)).apply() } catch (_: Exception) {}
    }

    /**
     * Dock `t` (to `to`), with the other ways to fall back on; false: nowhere to watch for (no end point). (travel S5)
     * `verb`: how it came (Take; Take next, Watch again, a switch by the dock's own rule), the core's record of it.
     */
    fun dock(context: Context, t: DoorTrip, to: String, ways: List<DoorTrip> = emptyList(), place: SavedPlace? = null, verb: String = "take"): Boolean {
        val p = place ?: t.last.to?.let { SavedPlace(to, it.lat, it.lon) } ?: return false
        val rest = ways.filter { !TripKeys.same(it, t) }
        WaitStore.opened()
        WaitStore.watch(context, WaitWatch.Request(p.name, p.planId, GeoPoint(p.lat, p.lon), listOf(t) + rest))
        val d = Docked(t, to, p, rest, t.first.departure)
        _docked.value = d
        save(context, d)
        sync(verb, "dock follows")
        return true
    }

    /**
     * (travel S5, SPEC 4.11, INV-22, INV-23) The core's docked TripKey follows [docked], with one record per change: the
     * handoff that caused it (`verb`: take, byTrain, takeNext, watchAgain; else a switch by the dock's own rule, `why`);
     * nothing docked any more, the core lets go of it (`clear`, `why`). The same key (a live move, a planned trip whose
     * watching begins) sends nothing. The core logs each as one `ride plan ·` line (INV-24). (travel S6a) Then the dock's
     * look at once (`DockFeed`), so the first word on a trip just taken is the core's (plan-15).
     */
    private fun sync(verb: String, why: String) {
        val now = Iso.now()
        val tz = nl.haltewekker.ride.TravelHost.tz(now)
        val held = nl.haltewekker.ride.TravelHost.frame.value.dock?.tripKey
        val d = _docked.value
        val e = when {
            d == null -> if (held == null) null else nl.haltewekker.travelcore.UserIn(now, clear = why, tz = tz)
            TripKeys.of(d.trip) == held -> null
            else -> nl.haltewekker.travelcore.UserIn(now, take = nl.haltewekker.travelcore.TakeIn(verb, TripKeys.trip(d.trip), why.takeIf { verb == "switch" }), tz = tz)
        }
        if (e != null) nl.haltewekker.ride.TravelHost.send(nl.haltewekker.travelcore.Event.User(e))
        DockFeed.send(null, now, force = true)
    }

    /**
     * (0.21.3, iOS 0.54.3 `WatchKeep`) A sheet or Plan closed with a trip docked: its watching goes on, on the docked
     * trip (Plan may have watched its own ways meanwhile). One for later waits for its time (`due`). (travel S1a, dock-7)
     * While it watches, the docked trip stays (`WatchedRide.rewatch`: the watching's anchor follows the first way that
     * has not left by itself; the next one is the dock's Take). When it doesn't, and the docked one has left with a next
     * one, that one is docked instead, so Watch again starts on it; a watching that stopped by itself is not begun again
     * here (only Watch again does that). (travel S5) The same trip by its TripKey; another one is the dock's own switch.
     */
    fun rewatch(context: Context) {
        val d = _docked.value ?: return
        if (d.planned) return
        val now = Iso.now()
        val t = nl.haltewekker.travel.WatchedRide.rewatch(d.trip, WaitStore.live.value, here(context), now, next(d, now),
            watching = WaitStore.request.value != null)
        val rest = (d.ways + d.trip).filter { !TripKeys.same(it, t) }
        if (!TripKeys.same(t, d.trip)) {
            val n = Docked(t, d.to, d.place, rest, t.first.departure)
            _docked.value = n
            save(context, n)
            sync("switch", "gone")
        }
        WaitStore.watch(context, WaitWatch.Request(d.place.name, d.place.planId, GeoPoint(d.place.lat, d.place.lon), listOf(t) + rest))
        DockFeed.send(context, force = true)
    }

    /**
     * (travel S1a, dock-7) Watch again, after the watching stopped by itself: the docked trip while it may still come,
     * else the next one (`next`), so it never docks the one that has gone again while a later one comes (that stopped
     * again within one look). With no next one, the same one: the watching stops again at its first look, as before.
     */
    fun watchAgain(context: Context, d: Docked) {
        val t = again(context, d, Iso.now())
        dock(context, t, d.to, (d.ways + d.trip).filter { !TripKeys.same(it, t) }, d.place, verb = "watchAgain")
    }

    /** `WatchedRide.again` with the service's live departures and where the phone last was. */
    private fun again(context: Context, d: Docked, now: Double): DoorTrip =
        nl.haltewekker.travel.WatchedRide.again(d.trip, WaitStore.live.value, here(context), now, next(d, now))

    /** (travel S6a, dock-20) Where you are by the core's best-fix rule (`Reach.best`, `DockFeed.here`), standing. */
    private fun here(context: Context): nl.haltewekker.travel.WatchedRide.Fix? =
        DockFeed.here(context)?.let { nl.haltewekker.travel.WatchedRide.Fix(it, 0.0) }

    /** The docked departure has gone: dock the next one. */
    fun takeNext(context: Context, next: DoorTrip) {
        val d = _docked.value ?: return
        dock(context, next, d.to, d.ways + d.trip, d.place, verb = "takeNext")
    }

    /** × (and the watching stops), or a trip started (the ride has it: the watching is the service's to end). (travel S5)
     *  `why`: what the core's `clear` record says. */
    fun clear(context: Context?, stopWatching: Boolean, why: String = if (stopWatching) "cleared" else "ride started") {
        val was = _docked.value
        _docked.value = null
        if (context != null) forget(context)
        if (stopWatching && context != null && was?.planned != true) WaitStore.stop(context, "dock cleared")
        if (was != null) sync("take", why)
    }

    /** (0.15.0, iOS 0.48.0) After ×: "07:12 trip cleared · Undo" for a few seconds (`OpenTrip.undoOnClear`). */
    data class Undo(val text: String, val docked: Docked, val at: Long = System.nanoTime())
    private val _undo = MutableStateFlow<Undo?>(null)
    val undo: StateFlow<Undo?> = _undo

    /** × in the dock: the trip goes and its watching stops (as before), with Undo while there was still a trip to watch. */
    fun clearByHand(context: Context, s: TripDock.State) {
        val d = _docked.value ?: return
        clear(context, stopWatching = true, why = "by hand")
        if (!d.planned && nl.haltewekker.travel.OpenTrip.undoOnClear(s))
            _undo.value = Undo(nl.haltewekker.travel.OpenTrip.clearedWords(Fmt.time(d.trip.first.departure)), d)
    }

    /** Undo: the same trip docked again, watched as before (not over a new one or a ride). */
    fun undo(context: Context) {
        val u = _undo.value ?: return
        _undo.value = null
        if (_docked.value != null || nl.haltewekker.ride.RideStore.state.value != null) return
        dock(context, u.docked.trip, u.docked.to, u.docked.ways, u.docked.place, verb = "take")
    }

    fun dropUndo(u: Undo) { if (_undo.value == u) _undo.value = null }

    /** The next departure after the docked one: the same way first, else any later way. */
    fun next(d: Docked, now: Double): DoorTrip? {
        val later = d.ways.filter { it.first.departure > now }
        val w = PlanPick.way(d.trip, Fmt.time(d.trip.first.departure))
        val same = PlanPick.otherTimes(w, later.map { PlanPick.way(it, Fmt.time(it.first.departure)) }, max = 1).firstOrNull()
        return later.firstOrNull { it.id == same?.id } ?: later.minByOrNull { it.first.departure }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun TripDockBar(d: TripDockStore.Docked, riding: Boolean, onOpen: () -> Unit, onStart: (DoorTrip) -> Unit, onAnother: ((String) -> Unit)? = null) {
    val context = LocalContext.current
    // (travel S2b) the start gate's open "Which one?": its rows on the dock, a tap answers it
    val asked by WaitStore.asked.collectAsState()
    val request by WaitStore.request.collectAsState()
    var now by remember { mutableDoubleStateOf(Iso.now()) }
    // (travel S6a, SPEC 3.4) each redraw is also the dock's look for the core (the fixes heard since, the times heard)
    LaunchedEffect(Unit) { while (true) { DockFeed.send(context, Iso.now()); delay(15_000); now = Iso.now() } }
    val walkFix by rememberDockFixes()
    // (travel S8b, INV-34) the trip as shown: its door end as the core says it (`frame.fed`, `rememberDockEnd`); a start,
    // the pick list and the rows get the trip as taken (its walk after the last ride unchanged)
    val taken = d.trip
    val t = taken.copy(end = rememberDockEnd(d))
    val f = t.first
    // (travel S6a, SPEC 4.12; dock-14, dock-20, INV-25, INV-26) the core's one dock machine: its state, at-stop (by the
    // best fix: in at 120 m, out at 200 m), the departure (live, last live, timetable or plan, with its age), "may be
    // late" (never gone while you can still make it), the ask, the one button and the ring. The dock only draws it.
    val v = rememberDockDue(d, now, riding)
    // (travel S8b, dock-5) a train's live platform from NS's board, else the plan's
    val platform = rememberDockPlatform(d)
    val s = v.state
    val boarding = v.boarding
    val seen = s == TripDock.State.BOARDING
    val next = if (s == TripDock.State.GONE) v.next?.let { k -> d.ways.firstOrNull { TripKeys.of(it) == k } } else null
    // (0.19.9, iOS 0.52.5) "On the 306 now? · Yes, I'm on it", or the short list (`BoardAsk`): the core's ask
    val standing by WaitStore.standing.collectAsState()
    val nearSeen by NearVehicles.seen.collectAsState()
    var picking by remember(t.id) { mutableStateOf(false) }
    val ask = when {
        riding || standing != null || d.planned -> nl.haltewekker.travel.BoardAsk.Prompt.NONE
        picking && request != null -> nl.haltewekker.travel.BoardAsk.Prompt.PICK
        else -> v.ask
    }
    // the rows and the list's title: the vehicles around you, at the stop as the core says (one at-stop, INV-26)
    val askIn = remember(nearSeen, now, ask, standing, v, riding, walkFix, asked) {
        boardAskInput(taken, ask != nl.haltewekker.travel.BoardAsk.Prompt.NONE, riding, standing != null, v.atStop, v.metres, seen,
            fast = v.fast, asked = asked, boarding = boarding)
    }
    // (travel S6a, dock-10, INV-28) no location permission: "Allow location", never "Stopped watching"
    val allow = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { got ->
        if (got.values.any { it }) TripDockStore.rewatch(context)
        else try { context.startActivity(nl.haltewekker.ui.screens.Perms.appSettings(context)) } catch (_: Exception) {}
    }
    // (0.19.8, iOS 0.52.3, the colour rule) no green dock: filled green only for the one primary action
    val fill = false
    val walk = if (f.walkBefore > 0) "${f.walkBefore} min walk to ${f.fromStop}" else null
    val status = if (v.needsLocation) NEEDS_LOCATION_WORDS
        else if (d.planned) nl.haltewekker.travel.ByTrain.status(t.start, now, Fmt.time(t.start), dayWord(t.start, now))
        else if (s == TripDock.State.GONE && v.cancelled) DockFresh.cancelledWords(Fmt.time(f.scheduledDeparture), next?.let { Fmt.time(it.first.departure) })
        // (travel S2b rule 7) boarding names the vehicle the gate sees you board, not the planned line
        else if (s == TripDock.State.BOARDING && boarding != null) nl.haltewekker.travelcore.Start.boardingTitle(boarding)
        // (travel S6b, INV-27) the core's one leave clock: its words of `frame.dock.leaveAt`, as Time to go and the widget
        else TripDock.status(s, v.leaveWords, f.line, Fmt.time(v.departure), next?.let { Fmt.time(it.first.departure) },
        walk = walk, stop = f.fromStop, due = TripDock.dueWords(v.departure, now, Fmt.time(v.departure)))
    val ink = if (fill) Color.White else DS.t.secondary
    val lookingOff by WaitStore.lookingOff.collectAsState()
    val watching by WaitStore.watching.collectAsState()
    // (0.21.0, iOS 0.54.0, D6) while you wait for it: the ring, the line and one button (`DockWait`)
    if (!d.planned && !v.needsLocation && s in listOf(TripDock.State.PICKED, TripDock.State.WATCHING, TripDock.State.LEAVE_SOON, TripDock.State.AT_STOP, TripDock.State.BOARDING)) {
        val fromAt = f.from
        val walkTo = if (fromAt != null && f.walkBefore > 0 && standing == null)
            nl.haltewekker.ui.screens.WalkTarget(fromAt, f.fromStop, platform, f.departure, nl.haltewekker.ui.screens.walkWhat(f)) else null
        // (0.21.11, iOS 0.54.9) the walker from every fix heard (it redraws the dock); (travel S6a, INV-26) it waits at the
        // stop only when the core says you are at it, so its words and the dock's agree; (S6b fix, INV-27) it sets off at
        // the core's one leave time (`v.leaveAt`, the plan's start only while the core has no word), as the words say
        val walkNow = remember(now, t.id, walkFix, v) {
            DockWalker.shared.walk(t.id, f.from, maxOf(now, Iso.now()), v.leaveAt, v.departure).copy(waiting = v.atStop)
        }
        val shown = s
        // the core's button; one the dock holds back (riding, standing with a bus) or the list opened by hand: by the same rule
        val p = if (ask == v.ask) v.primary
            else DockLine.primary(s, ask, walkTo != null, hasNext = false, planned = false, atStop = v.atStop)
        val line = f.line
        val mins = DockLine.minutes(v.ringTarget, now)
        val arrive = DockLine.arriveWord(d.to.equals("home", ignoreCase = true), d.to)
        val dark = DS.t.isDark
        val chips = t.rides.map { r ->
            val mode = DS.modeOf(r.kind)
            val tk = DS.tokens(mode)
            DockWaitUi.Chip(DockLine.Ride(r.departure, r.arrival, nl.haltewekker.ui.ds.DSWords.chipText(r.line.take(6), mode), r.isTrain),
                nl.haltewekker.ui.theme.tokenColor(if (dark) tk.fillDark else tk.fill), nl.haltewekker.ui.theme.tokenColor(tk.text), Fmt.time(r.departure))
        }
        val menu = buildList {
            // (0.21.11) waiting at the stop: "I'm on the 305" stays one tap away (the button says it waits)
            if (p == DockLine.Primary.WAIT) add(DockWaitUi.Item("I’m on the ${nl.haltewekker.travel.BoardAsk.name(line, f.isTrain)}") { onStart(taken) })
            if (lookingOff != null) add(DockWaitUi.Item("Stop looking with the screen off") { WaitStore.stopLookingOff() })
            else if (watching && s != TripDock.State.PICKED && nl.haltewekker.ride.BackgroundLook.offers(true, riding, false))
                add(DockWaitUi.Item(nl.haltewekker.ride.BackgroundLook.BUTTON) { WaitStore.keepLookingOff() })
            if (standing == null && request != null && ask != nl.haltewekker.travel.BoardAsk.Prompt.PICK)
                add(DockWaitUi.Item(nl.haltewekker.travel.BoardAsk.another(f.isTrain)) { picking = true })
            add(DockWaitUi.Item("Clear this trip") { TripDockStore.clearByHand(context, s) })
        }
        val showExtra = standing != null || lookingOff != null || t.rides.any { it.isTrain }
        // (0.21.1, iOS 0.54.1) the stop by its own name, where to stand on the button; the walker by the distance covered
        val stopName = DockLine.stopName(f.fromStop)
        val ringAt = shown == TripDock.State.AT_STOP || shown == TripDock.State.BOARDING
        val ringTime = Fmt.time(v.ringTarget)
        // (0.21.26) "Bus 5 due · may be late", the later trip kept as the fallback ("· else <time>"): the core's mayBeLate;
        // (S6a fix) "At <stop>" only when the core says you are at it, on the way the walk's words (DockLooks.lateWords)
        val late = DockLooks.lateWords(v)
        val spot = DockLine.spot(f.isTrain, platform)
        DockWait(mins, DockLine.ringSpoken(mins, ringAt, ringTime),
            if (late != DockLooks.Late.NONE) DueLeft.title(DockLine.name(line, f.isTrain)) else DockLine.title(line, f.isTrain, Fmt.time(v.departure)),
            // (0.21.20) the button says only "Walk to Stop C": the stop's full name is in the words above it
            if (late == DockLooks.Late.AT_STOP) DueLeft.sub(stopName, arrive, Fmt.time(t.end), TripDockStore.next(d, now)?.let { Fmt.time(it.first.departure) })
            else DockLine.sub(shown, v.leaveWords, stopName, arrive, Fmt.time(t.end),
                if (p == DockLine.Primary.WALK) DockLine.stopName(f.fromStop, spot) else null),
            // (S6b fix, INV-27) the line's walk and "ready" read the same leave time as the words above it
            v.leaveAt, t.end, Fmt.time(t.end), now, chips, walkNow,
            DockLine.spoken(f.walkBefore, stopName, t.rides.map { it.line to it.isTrain }, Fmt.time(v.departure), arrive, Fmt.time(t.end)),
            question = if (p == DockLine.Primary.BOARD) nl.haltewekker.travel.BoardAsk.question(line, f.isTrain) else null,
            primaryTitle = when (p) {
                DockLine.Primary.WALK -> DockLine.walkTitle(stopName, spot)
                DockLine.Primary.BOARD -> nl.haltewekker.travel.BoardAsk.YES
                DockLine.Primary.ON_IT -> "I’m on the ${nl.haltewekker.travel.BoardAsk.name(line, f.isTrain)}"
                DockLine.Primary.WAIT -> DockLine.waitTitle(line, f.isTrain)
                else -> null
            },
            primaryQuiet = p == DockLine.Primary.WAIT,
            onPrimary = {
                when (p) {
                    DockLine.Primary.WALK -> walkTo?.let { nl.haltewekker.ui.screens.WalkNav.open(it) }
                    DockLine.Primary.BOARD, DockLine.Primary.ON_IT -> { if (nl.haltewekker.travel.BoardAsk.ownNear(askIn)) FarStartGate.known(); onStart(taken) }
                    else -> {}
                }
            },
            menu = menu, onOpen = onOpen, onClear = { TripDockStore.clearByHand(context, s) }, clearLabel = "Clear this trip. This stops the watching.",
            ringTime = ringTime, ringAtStop = ringAt, titleWarn = late != DockLooks.Late.NONE,
            modifier = Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 6.dp)
                .pointerInput(Unit) { detectVerticalDragGestures { _, drag -> if (drag < -20) onOpen() } },
            extra = if (showExtra) ({
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    TrainNoticeLines(t.rides, ink = null, limit = 2)
                    TrainNoticeLines(t.rides, ink = null, onAnother = onAnother, onlyAction = true)
                    if (standing != null || lookingOff != null) LookRows(standing, lookingOff, false, riding, plain = true, onStart = onStart)
                }
            }) else null,
            // (travel S6a, dock-13) the core's pick: the list, never "I'm on the <planned line>"
            pick = if (p == DockLine.Primary.PICK) ({ DockPickList(taken, askIn, onStart, back = { picking = false }) }) else null)
        return
    }
    // (0.11.0) drawn in the DS dock's shape (DS.Dock: radius 22, the handle, ×); what it says and does is unchanged
    DS.Dock(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 6.dp)
        .pointerInput(Unit) { detectVerticalDragGestures { _, drag -> if (drag < -20) onOpen() } },
        tone = if (fill) nl.haltewekker.ui.ds.DockTone.FILL else nl.haltewekker.ui.ds.DockTone.PLAIN,
        onClear = { TripDockStore.clearByHand(context, s) },
        clearLabel = if (d.planned) "Clear this planned trip" else "Clear this trip. This stops the watching.",
        main = {
        Column(Modifier.weight(1f).heightIn(min = DS.hit).clickable(onClick = onOpen).semantics { contentDescription = "Your trip: ${Fmt.time(t.first.departure)} to ${Fmt.time(t.end)}. $status. Opens the whole trip." },
            verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text("${Fmt.time(t.first.departure)} → ${Fmt.time(t.end)}", color = if (fill) Color.White else DS.t.text, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleSmall)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                t.rides.forEach { RidePill(it) }
                Text("· ${Fmt.minutes(t.totalMinutes)}", color = ink, style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.align(Alignment.CenterVertically))
            }
            Text(status, color = when {
                    fill -> Color.White
                    v.needsLocation || s == TripDock.State.GONE || s == TripDock.State.BOARDING -> DS.t.warning
                    else -> DS.t.text      // (0.21.0, D6) no green words in the dock
                }, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodySmall)
            if (s == TripDock.State.PICKED && f.walkBefore > 0)
                Text("${f.walkBefore} min walk to ${f.fromStop}", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall, maxLines = 1)
            // (0.19.1, iOS 0.52.1) NS: a train of it ends early, is shorter, … ("Find another way" is under the bar)
            TrainNoticeLines(t.rides, ink = if (fill) Color.White else null, limit = 2)
        }
        },
        control = {
        if (v.needsLocation) DockPill(ALLOW_LOCATION) { allow.launch(LOCATION_PERMISSIONS) }
        else if (ask == nl.haltewekker.travel.BoardAsk.Prompt.NONE) when (s) {
            TripDock.State.GONE -> next?.let { n -> DockPill("Take ${Fmt.time(n.first.departure)}") { TripDockStore.takeNext(context, n) } }
            TripDock.State.ENDED -> DockPill("Watch again") { TripDockStore.watchAgain(context, d) }
            TripDock.State.PICKED, TripDock.State.WATCHING, TripDock.State.BOARDING, TripDock.State.LEAVE_SOON, TripDock.State.AT_STOP ->
                if (!d.planned) DS.DockPill("I'm on it", tone = if (fill) nl.haltewekker.ui.ds.DockTone.FILL else nl.haltewekker.ui.ds.DockTone.PLAIN) { onStart(taken) }
            else -> {}
        }
        },
        extra = {
    if (ask == nl.haltewekker.travel.BoardAsk.Prompt.PICK) {
        DockPickList(taken, askIn, onStart, back = if (picking) ({ picking = false }) else null, ink = DS.t.accentText)
    } else if (ask != nl.haltewekker.travel.BoardAsk.Prompt.NONE) {
        BoardAskBlock(ask, askIn.own, nl.haltewekker.travel.BoardAsk.rows(askIn), onYes = { if (nl.haltewekker.travel.BoardAsk.ownNear(askIn)) FarStartGate.known(); onStart(taken) },
            onRow = { r -> picking = false; startOnRow(context, taken, r, onStart) }, onAnother = { picking = true }, // TC: hand S2b
            back = if (picking) ({ picking = false }) else null, title = nl.haltewekker.travel.BoardAsk.pickTitle(askIn))
    } else {
    if (!riding) TrainNoticeLines(t.rides, ink = if (fill) Color.White else null, onAnother = onAnother, onlyAction = true)
    // (0.15.0, iOS 0.48.0) Walk there is in the dock: the arrows to the stop, while it's time to go
    val fromAt = f.from
    if (!d.planned && !v.needsLocation && fromAt != null && f.walkBefore > 0 && standing == null && (s == TripDock.State.WATCHING || s == TripDock.State.LEAVE_SOON)) {
        Text(if (s == TripDock.State.LEAVE_SOON) "Walk there" else "Walk there · ${f.walkBefore} min walk to ${f.fromStop}",
            Modifier.fillMaxWidth().heightIn(min = DS.hit)
                .clickable { nl.haltewekker.ui.screens.WalkNav.open(nl.haltewekker.ui.screens.WalkTarget(fromAt, f.fromStop, platform, f.departure, nl.haltewekker.ui.screens.walkWhat(f))) }
                .semantics { contentDescription = "Walk there: ${f.walkBefore} min walk to ${f.fromStop}. The arrows to the stop." }
                .padding(vertical = 12.dp),
            color = if (fill) Color.White else DS.t.accentText, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
    }
    LookRows(standing, lookingOff, watching && !v.needsLocation && (s == TripDock.State.WATCHING || s == TripDock.State.BOARDING || s == TripDock.State.LEAVE_SOON
        || s == TripDock.State.AT_STOP), riding, fill = fill, onStart = onStart)
    }
        },
    )
}

/** (travel S6a, dock-10, INV-28) The dock with no location permission: what it says and its one button. */
const val NEEDS_LOCATION_WORDS = "Location is off · allow it to watch this trip"
const val ALLOW_LOCATION = "Allow location"
val LOCATION_PERMISSIONS = arrayOf(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION)

/**
 * (travel S6a, dock-13) "Which one are you on?": the list of the vehicles around you, each one tap, for the dock and
 * the chosen page alike; never "I'm on the <planned line>". A row starts by hand (`startOnRow`, through the core's
 * by-hand rule) or answers the start gate's own ask.
 */
@Composable
fun DockPickList(t: DoorTrip, askIn: nl.haltewekker.travel.BoardAsk.Input, onStart: (DoorTrip) -> Unit, back: (() -> Unit)?, ink: Color = DS.t.text) {
    val context = LocalContext.current
    BoardAskBlock(nl.haltewekker.travel.BoardAsk.Prompt.PICK, askIn.own, nl.haltewekker.travel.BoardAsk.rows(askIn),
        onYes = { if (nl.haltewekker.travel.BoardAsk.ownNear(askIn)) FarStartGate.known(); onStart(t) },
        onRow = { r -> back?.invoke(); startOnRow(context, t, r, onStart) }, onAnother = {}, // TC: hand S2b
        back = back, ink = ink, title = nl.haltewekker.travel.BoardAsk.pickTitle(askIn))
}

/**
 * (0.10.26, iOS 0.43.5) Under the dock (and in Fastest trip): "Looks like you're on the 305 (leaves 07:34) · Yes / No"
 * (`StandingWith`), else "Keep looking with the screen off", or "Looking in the background · Stop".
 */
@Composable
fun LookRows(standing: DoorTrip?, lookingOff: Double?, offer: Boolean, riding: Boolean, fill: Boolean = false, plain: Boolean = false,
             onStart: (DoorTrip) -> Unit) {
    val text = if (fill) Color.White else DS.t.text
    // (0.21.0) `plain`: the D6 dock, no green words
    val link = if (fill) Color.White else if (plain) DS.t.text else DS.t.accentText
    if (standing != null) {
        Row(Modifier.fillMaxWidth().padding(end = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(nl.haltewekker.ride.StandingWith.question(standing.first.line, Fmt.time(standing.first.departure)), color = text,
                fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            DS.DockPill("Yes", tone = if (fill) nl.haltewekker.ui.ds.DockTone.FILL else nl.haltewekker.ui.ds.DockTone.PLAIN) { onStart(standing) }
            Text("No", Modifier.heightIn(min = DS.hit).clickable { WaitStore.standingNo() }.padding(horizontal = 12.dp, vertical = 12.dp),
                color = link, fontWeight = FontWeight.SemiBold)
        }
    } else if (lookingOff != null) {
        Row(Modifier.fillMaxWidth().padding(end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(nl.haltewekker.ride.BackgroundLook.LOOKING, color = text, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.weight(1f))
            Text("Stop", Modifier.heightIn(min = DS.hit).clickable { WaitStore.stopLookingOff() }.padding(horizontal = 12.dp, vertical = 12.dp),
                color = link, fontWeight = FontWeight.SemiBold)
        }
    } else if (offer && nl.haltewekker.ride.BackgroundLook.offers(true, riding, false)) {
        Text(nl.haltewekker.ride.BackgroundLook.BUTTON, Modifier.heightIn(min = DS.hit).clickable { WaitStore.keepLookingOff() }.padding(vertical = 12.dp),
            color = link, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun DockPill(title: String, onClick: () -> Unit) = DS.DockPill(title, onClick = onClick)

/** (0.14.0) "tomorrow", "Thursday 3 Dec"; null today (iOS `PlannedDockStore.dayWord`). */
fun dayWord(t: Double, now: Double): String? {
    val c = java.util.Calendar.getInstance()
    c.timeInMillis = (now * 1000).toLong()
    val today = c.get(java.util.Calendar.YEAR) * 1000 + c.get(java.util.Calendar.DAY_OF_YEAR)
    c.add(java.util.Calendar.DAY_OF_YEAR, 1)
    val tomorrow = c.get(java.util.Calendar.YEAR) * 1000 + c.get(java.util.Calendar.DAY_OF_YEAR)
    c.timeInMillis = (t * 1000).toLong()
    val day = c.get(java.util.Calendar.YEAR) * 1000 + c.get(java.util.Calendar.DAY_OF_YEAR)
    return when (day) {
        today -> null
        tomorrow -> "tomorrow"
        else -> java.text.SimpleDateFormat("EEEE d MMM", java.util.Locale.UK).format(java.util.Date((t * 1000).toLong()))
    }
}

/**
 * (0.12.0, iOS 0.45.0 `DockRide`) The dock while you ride: the ride made smaller, at the bottom of every screen but the
 * ride's (it was the ride bar at the top of the home). What you're on, the countdown, how the wake-up stands; a tap
 * opens the ride. No ×: the ride is stopped on the ride screen, never by a stray tap here.
 * (travel S1b, SPEC 3.6) The title, the countdown and the detail are the core's (`Project.dockRide`): one arrival with
 * the notification, nothing counting to a stop the vehicle doesn't call at ("Next stop …" instead). Without a frame
 * (the ride just restored) it says where to, and the leg.
 */
@Composable
fun TripDockRide(r: nl.haltewekker.ride.RideState, ringAtStop: Boolean, onOpen: () -> Unit) {
    var now by remember { mutableDoubleStateOf(Iso.now()) }
    WhileShown(Unit) { while (true) { now = Iso.now(); delay(10_000) } }   // (0.23.1) only on screen
    val leg = r.leg
    val frame by nl.haltewekker.ride.TravelHost.frame.collectAsState()
    val dock = frame.ride?.let { nl.haltewekker.ride.TravelHost.guard("dockRide") { nl.haltewekker.travelcore.Project.dockRide(it, now) } }
    val wake = nl.haltewekker.ride.RideBar.wake(r.phase, r.vehicleSource != nl.haltewekker.ride.VehicleSource.NONE)
    val title = dock?.title ?: nl.haltewekker.ride.RideBar.title(null, leg?.toStop ?: r.destination)
    val detail = dock?.detail ?: nl.haltewekker.ride.RideBar.detail(null, r.index, r.trip.rides.size)
    val wakeText = nl.haltewekker.ride.RideBar.wakeText(wake, ringAtStop)
    DS.Dock(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 6.dp)
        .pointerInput(Unit) { detectVerticalDragGestures { _, drag -> if (drag < -20) onOpen() } },
        main = {
            Row(Modifier.weight(1f).heightIn(min = DS.hit).clickable(onClick = onOpen)
                .semantics { contentDescription = listOf(title, detail, wakeText).filter { it.isNotEmpty() }.joinToString(", ") + ". Opens your ride." },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (leg != null) LinePill(r.vehicleLine ?: leg.line, leg.kind)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(title, color = DS.t.text, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleSmall, maxLines = 2)
                    if (detail.isNotEmpty()) Text(detail, color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium, maxLines = 2)
                    Text(wakeText, color = if (r.phase == nl.haltewekker.ride.Phase.AWAKE) DS.t.warning else DS.t.accentText,
                        fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium, maxLines = 2)
                    DockSongLine()
                }
            }
        },
    )
}

/**
 * (0.19.2, iOS 0.52.2 `DockSongLine`) The song playing now in the ride dock (`DockSong.pick`): Listening now's, while it
 * plays and is fresh; a small cover when there is one, the title and artist on one line. Only read; nothing when
 * nothing plays or there's no notification access (no song), and the dock's words keep the full width.
 */
@Composable
private fun DockSongLine() {
    val m by nl.haltewekker.friends.MusicShareStore.current.collectAsState()
    var now by remember { mutableDoubleStateOf(Iso.now()) }
    WhileShown(m) { while (true) { now = Iso.now(); delay(30_000) } }   // (0.23.1) only on screen
    val seen = m?.let { nl.haltewekker.core.DockSong.Seen(it.title, it.artist, it.playing, now - it.seen) }
    val shown = nl.haltewekker.core.DockSong.pick(null, seen) ?: return
    val art = nl.haltewekker.ui.friends.cover(m?.coverUrl)
    androidx.compose.foundation.layout.Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val shape = RoundedCornerShape(5.dp)
        if (art != null) androidx.compose.foundation.Image(art, null, Modifier.size(24.dp).clip(shape), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
        else Text("\u266A", color = DS.t.accentText, fontWeight = FontWeight.Bold, modifier = Modifier.size(24.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        Text(shown.line, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall, maxLines = 1,
            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
    }
}

/** (0.21.11, iOS 0.54.9) Every fix the phone gets while the dock is up, into `DockWalker` (the newest known one at
 *  once, then the passive provider's: no position of its own is asked for), and the model's newest fix as state: a
 *  new position redraws the dock. */
@Composable
fun rememberDockFixes(): androidx.compose.runtime.State<DockWalker.Fix?> {
    val context = LocalContext.current
    LaunchedEffect(Unit) {
        fun hear(l: android.location.Location) {
            DockFeed.hear(l)      // (travel S6a) every fix for the core's best-fix rule (`Reach.best` weighs accuracy and age)
            if (l.hasAccuracy() && l.accuracy >= 100f) return
            DockWalker.shared.seen(DockWalker.Fix(GeoPoint(l.latitude, l.longitude), l.time / 1000.0))
        }
        Locator.lastFix(context)?.let { hear(it) }
        Locator.passive(context).collect { hear(it) }
    }
    return DockWalker.shared.fix.collectAsState()
}

/**
 * (0.22.0, iOS 0.55.0, T2) The docked trip's next step, the same one the dock's button says (`DockLine.primary`): for
 * the chosen trip page's one button. The walk to the stop, "Yes, I'm on it", "I'm on the 158", the next one, Watch
 * again. What each does is the dock's: nothing new is watched or started here.
 * (travel S6a, SPEC 4.12; dock-13, dock-14) It is the core's dock (`frame.dock`, [rememberDockDue]): the same state,
 * at-stop, button and ring as the dock bar. "Which one are you on?" opens the list ([pick] while [picking]), never "I'm
 * on the <planned line>"; no location permission: "Allow location" ([needsLocation]).
 */
class DockStep(val state: TripDock.State, val primary: DockLine.Primary, val walkTitle: String, val lineName: String,
               val next: DoorTrip?, val ringTarget: Double, val atStop: Boolean, val needsLocation: Boolean, val picking: Boolean,
               val pick: @Composable () -> Unit, val run: () -> Unit, val leaveAt: Double = ringTarget)

@Composable
fun rememberDockStep(d: TripDockStore.Docked, now: Double, riding: Boolean, onStart: (DoorTrip) -> Unit): DockStep {
    val context = LocalContext.current
    // (travel S6a, SPEC 3.4) the page's redraw is also the dock's look for the core, as the dock bar's
    LaunchedEffect(now) { DockFeed.send(context, now) }
    val asked by WaitStore.asked.collectAsState()
    val standing by WaitStore.standing.collectAsState()
    val nearSeen by NearVehicles.seen.collectAsState()
    val walkFix by rememberDockFixes()
    val t = d.trip
    val f = t.first
    val v = rememberDockDue(d, now, riding)     // (travel S6a) the core's dock, as the dock bar's
    val platform = rememberDockPlatform(d)     // (travel S8b, dock-5) NS's live platform, else the plan's
    val s = v.state
    val next = if (s == TripDock.State.GONE) v.next?.let { k -> d.ways.firstOrNull { TripKeys.of(it) == k } } else null
    val ask = if (riding || standing != null || d.planned) nl.haltewekker.travel.BoardAsk.Prompt.NONE else v.ask
    val askIn = remember(nearSeen, now, ask, standing, v, riding, walkFix, asked) {
        boardAskInput(t, ask != nl.haltewekker.travel.BoardAsk.Prompt.NONE, riding, standing != null, v.atStop, v.metres,
            s == TripDock.State.BOARDING, fast = v.fast, asked = asked, boarding = v.boarding)
    }
    val fromAt = f.from
    val walkTo = if (fromAt != null && f.walkBefore > 0 && standing == null)
        nl.haltewekker.ui.screens.WalkTarget(fromAt, f.fromStop, platform, f.departure, nl.haltewekker.ui.screens.walkWhat(f)) else null
    // the core's button; one the page holds back (riding, standing with a bus): by the same rule, at the core's at-stop
    val p = if (ask == v.ask) v.primary
        else DockLine.primary(s, ask, walkTo != null, hasNext = next != null, planned = d.planned, atStop = v.atStop)
    var picking by remember(t.id) { mutableStateOf(false) }
    LaunchedEffect(p) { if (p != DockLine.Primary.PICK) picking = false }
    val allow = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { got ->
        if (got.values.any { it }) TripDockStore.rewatch(context)
        else try { context.startActivity(nl.haltewekker.ui.screens.Perms.appSettings(context)) } catch (_: Exception) {}
    }
    val run: () -> Unit = {
        when {
            v.needsLocation -> allow.launch(LOCATION_PERMISSIONS)
            else -> when (p) {
                DockLine.Primary.WALK -> walkTo?.let { nl.haltewekker.ui.screens.WalkNav.open(it) }
                DockLine.Primary.BOARD, DockLine.Primary.ON_IT, DockLine.Primary.WAIT -> { if (nl.haltewekker.travel.BoardAsk.ownNear(askIn)) FarStartGate.known(); onStart(t) }
                // (travel S6a, dock-13) the list: never a start on the planned line from "Which one are you on?"
                DockLine.Primary.PICK -> picking = true
                DockLine.Primary.TAKE_NEXT -> next?.let { TripDockStore.takeNext(context, it) }
                DockLine.Primary.WATCH_AGAIN -> TripDockStore.watchAgain(context, d)
                DockLine.Primary.NONE -> {}
            }
        }
    }
    return DockStep(s, p, DockLine.walkTitle(DockLine.stopName(f.fromStop), DockLine.spot(f.isTrain, platform)),
        nl.haltewekker.travel.BoardAsk.name(f.line, f.isTrain), next, v.ringTarget, v.atStop, v.needsLocation, picking,
        pick = { DockPickList(t, askIn, onStart, back = { picking = false }) }, run = run, leaveAt = v.leaveAt)
}

/**
 * (0.21.26, iOS 0.54.24; travel S6a, SPEC 4.12) The docked trip as the core's one dock machine says it (`frame.dock`,
 * `DockLooks.view`): its state, departure, "may be late", at-stop, ask, button and ring, for the dock bar and the chosen
 * page alike (dock-14, dock-20, INV-25, INV-26). The watching's asks (`RideService`, also with the phone locked) reach
 * the core in the dock's look (`DockFeed`); what they heard (`WaitStore.live`) is read here only for the departure shown
 * before the core's first word on this trip, or when the core failed (the plain watch, SPEC 2.5).
 */
@Composable
fun rememberDockDue(d: TripDockStore.Docked, now: Double, riding: Boolean = false): DockLooks.View {
    val frame by TravelHost.frame.collectAsState()
    val heard by WaitStore.live.collectAsState()
    val request by WaitStore.request.collectAsState()
    val f = d.trip.first
    val l = if (d.planned || f.fromId == "onboard") null else heard[WatchedRide.key(d.trip)]
    val dep = WatchedRide.live(d.trip, l) ?: d.departure
    return DockLooks.view(d.trip, d.planned, frame.dock, riding, ended = request == null, now = now, departure = dep,
        canWalk = f.from != null && f.walkBefore > 0)
}

/** (travel S8b, INV-34) The docked trip's door end as the core says it (`frame.fed`, `DockLooks.end`). */
@Composable
fun rememberDockEnd(d: TripDockStore.Docked): Double {
    val frame by TravelHost.frame.collectAsState()
    return if (d.planned) d.trip.end else DockLooks.end(d.trip, frame.dock, frame.fed)
}

/** (travel S8b, dock-5) Where the docked train leaves from: NS's live platform, else the plan's (`DockLooks.platform`). */
@Composable
fun rememberDockPlatform(d: TripDockStore.Docked): String? {
    val heard by WaitStore.live.collectAsState()
    val f = d.trip.first
    return DockLooks.platform(d.trip, if (d.planned || f.fromId == "onboard") null else heard[WatchedRide.key(d.trip)])
}
