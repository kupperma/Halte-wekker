package nl.haltewekker.ui.screens

import nl.haltewekker.ui.ds.Symbol

import nl.haltewekker.travel.GhostDepartures

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.heightIn
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import nl.haltewekker.App
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.PlaceHit
import nl.haltewekker.data.Transit
import nl.haltewekker.data.TransitParse
import nl.haltewekker.profile.SavedPlace
import nl.haltewekker.travel.PlanPick
import nl.haltewekker.ui.BigButton
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Direction
import nl.haltewekker.ui.Fmt
import nl.haltewekker.ui.LegRow
import nl.haltewekker.ui.Locator
import nl.haltewekker.ui.Note
import nl.haltewekker.ui.TripRow
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.ds.Button

/**
 * Plan (iOS `GoNew`, the A1 part): from where you are (or home, without a location) to school, home or any place you
 * search, the trips worth taking, soonest first; pick one and Take docks it. While open it plans again every 40 s (20 s
 * within 12 minutes of leaving, as iOS `GoPace`); nothing runs when it's closed.
 * (0.15.0, iOS 0.48.0, overhaul 3.2) `inSheet`: the dock, open (`OpenDockSheet`): the docked trip over the tabs, titled
 * by it ("The one you chose · to BUas"), closed with its chevron, a swipe down or back (the sheet's own), still watched.
 * The page from the home is Plan (it was titled "Fastest trip").
 * (0.16.0, iOS 0.49.0, overhaul 3.3) `nearby`: opened on the stops around you (the home's "Stops around you"); Plan
 * itself opens on its ways. The stops and a stop in them are pages inside it (`SheetPages`): back closes the stop, then
 * the stops (back to the trip), and only then the sheet or Plan.
 */
@Composable
fun PlanScreen(start: Direction?, canStart: Boolean, onBack: () -> Unit, onStart: (DoorTrip, String) -> Unit, place: SavedPlace? = null,
               docked: DoorTrip? = null, onDocked: () -> Unit = {}, byTrain: Boolean = false, inSheet: Boolean = false,
               nearby: Boolean = false, onSetPlaces: (() -> Unit)? = null) {
    val context = LocalContext.current
    val app = context.applicationContext as App
    val profile by app.store.profile.collectAsState()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    // (0.10.3, iOS 0.42.4) going back stops the watching; nothing else on screen does (it runs in `RideService`).
    // (0.12.0, iOS 0.45.0) back never undoes a choice: with a trip docked its watching goes on (× in the dock stops it)
    // (0.21.3, iOS 0.54.3 `WatchKeep`) and with a trip docked it watches that trip again (Plan may have watched another)
    val back = {
        val dk = nl.haltewekker.ui.TripDockStore.docked.value
        if (nl.haltewekker.ride.WatchKeep.closeStops(docked = dk != null)) nl.haltewekker.ride.WaitStore.stop(context, nl.haltewekker.ride.WatchKeep.Event.CLOSE.why)
        else nl.haltewekker.ui.TripDockStore.rewatch(context)
        onBack()
    }
    BackHandler(enabled = !inSheet, onBack = back)
    // (0.21.9) Plan to School without a school it can plan to (none saved, or no real spot): "Set your school", not
    // "No trips found" (a field case: a school that never counted in the setup)
    val school = profile.school
    if (!inSheet && place == null && start == Direction.TO_SCHOOL && !nl.haltewekker.profile.SetupChoice.usable(school)) {
        Column(Modifier.fillMaxSize().background(DS.t.page).safeDrawingPadding()) {
            Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                nl.haltewekker.ui.ds.DSTextButton(onClick = back) { DS.Symbol("chevron.left", size = 22.dp, tint = DS.t.accentText); Text("Back") }
            }
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text("Set your school", style = nl.haltewekker.ui.theme.DSType.largeTitle, color = DS.t.text, modifier = Modifier.semantics { heading() })
                Text(if (school == null) "Haltewekker doesn\u2019t know your school yet. Pick it from the list, find it by name, or put a pin on the map."
                     else "Your school\u2019s spot isn\u2019t a real place, so no trip can be planned to it. Pick it again from the list, by name or on the map.",
                    color = DS.t.text)
                if (onSetPlaces != null) nl.haltewekker.ui.BigButton("Set your school") { onSetPlaces() }
            }
        }
        return
    }
    LaunchedEffect(Unit) { nl.haltewekker.ride.WaitStore.opened() }
    // (travel S6a, plan-16) the fixes the phone gets anyway while Plan is open (the passive provider: no GPS of its own)
    LaunchedEffect(Unit) { Locator.passive(context).collect { nl.haltewekker.ui.DockFeed.hear(it) } }
    val atVehicleSpeed by nl.haltewekker.ride.WaitStore.atVehicleSpeed.collectAsState()
    val watching by nl.haltewekker.ride.WaitStore.watching.collectAsState()
    val standing by nl.haltewekker.ride.WaitStore.standing.collectAsState()
    val lookingOff by nl.haltewekker.ride.WaitStore.lookingOff.collectAsState()
    // (travel S5, dock-9) a trip docked: its own watching has it, Plan builds no watch request of its own
    val dockedNow by nl.haltewekker.ui.TripDockStore.docked.collectAsState()

    var dest by remember { mutableStateOf(place ?: start?.let { if (it == Direction.TO_SCHOOL) profile.school else profile.home } ?: profile.school ?: profile.home) }
    var searching by rememberSaveable { mutableStateOf(false) }
    var q by rememberSaveable { mutableStateOf("") }
    var hits by remember { mutableStateOf<List<PlaceHit>>(emptyList()) }
    var trips by remember { mutableStateOf(listOfNotNull(docked)) }
    var loading by remember { mutableStateOf(false) }
    var asked by remember { mutableStateOf(false) }
    // (0.21.2, iOS 0.54.2 `TripLoad`) what the results show: the answer, the last good one (from `staleAt`), or the empty card
    var loadShow by remember { mutableStateOf(nl.haltewekker.travel.TripLoad.Show.FRESH) }
    var staleAt by remember { mutableStateOf<Double?>(null) }
    var goodAt by remember { mutableStateOf<Double?>(null) }
    // (travel S8a) the last ask failed (with nothing on screen the core then says no "No trips")
    var failedAsk by remember { mutableStateOf(false) }
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    // (0.10.26, iOS 0.43.5) your pick: a tap on a way (or one of its Other times); Go docks it. Opened from the dock: on it
    var selected by remember { mutableStateOf(docked?.id) }
    var pickNote by remember { mutableStateOf<String?>(null) }
    var now by remember { mutableDoubleStateOf(Iso.now()) }
    var again by remember { mutableIntStateOf(0) }
    var fromLabel by remember { mutableStateOf("") }
    // (travel S6a review, plan-16) where this Plan screen last found you by the best-fix rule: the origin of the trips on
    // screen until a newer fix comes, so a refresh with no new fix does not flip them to home (`PlanFrom`)
    var foundAt by remember { mutableStateOf<nl.haltewekker.core.GeoPoint?>(null) }
    fun origin(): nl.haltewekker.travel.PlanFrom.From {
        val best = hereNow(context)
        if (best != null) foundAt = best
        return nl.haltewekker.travel.PlanFrom.of(best, foundAt, profile.home?.point, Locator.granted(context))
    }
    var goTrip by remember { mutableStateOf(docked) }
    var showNearby by rememberSaveable { mutableStateOf(nearby && docked == null && !byTrain && nearbyFirst(canStart, planned = false)) }
    // (0.16.0) the stop open in the stops around you (`SheetPages` "stop")
    var stopPicked by rememberSaveable { mutableStateOf<String?>(null) }
    val pages = listOfNotNull(if (showNearby && canStart) "stops" else null, if (showNearby && canStart && stopPicked != null) "stop" else null)
    // back inside first: the stop, then the stops (to the trip); opened on the stops from the home, back from them
    // leaves Plan (where you came from)
    BackHandler(enabled = pages.isNotEmpty() && (inSheet || stopPicked != null || !nearby)) {
        val n = nl.haltewekker.core.SheetPages.back(pages).first
        if ("stop" !in n) stopPicked = null
        if ("stops" !in n) showNearby = false
    }
    // (0.19.6) Somewhere else, from the chart's title: back goes back to the chart
    BackHandler(enabled = searching && !inSheet) { searching = false }
    // (0.14.0, iOS 0.47.0, overhaul 3.1) When: now (the ways from here), or By train today or tomorrow (the day's trains,
    // to School or Home: tap one and it's your trip, docked)
    // (0.19.6, iOS 0.53.0) the results chart: Leave at / Arrive by (null: now), and the later trips loaded as you pan
    var whenAt by rememberSaveable { mutableStateOf<Double?>(null) }
    var arriveBy by rememberSaveable { mutableStateOf(false) }
    var more by remember { mutableStateOf<List<DoorTrip>>(emptyList()) }
    var moreLoading by remember { mutableStateOf(false) }
    var moreAsked by remember { mutableStateOf<Double?>(null) }
    // (0.21.22, iOS 0.54.20 `ResultsPaging`) the last departure a page brought (the next is asked after it), nothing more
    // today, the last page didn't come (Later asks again: `moreTry`)
    var pageCursor by remember { mutableStateOf<Double?>(null) }
    var moreEnd by remember { mutableStateOf(false) }
    var moreFailed by remember { mutableStateOf(false) }
    var moreTry by remember { mutableIntStateOf(0) }
    // (0.20.2, iOS 0.53.2 `TripVariety`) the other ways: the planner's best by way of the last stop of each other line at
    // your first stop that heads your way (the 306 via Den Bosch next to its 305s via Eindhoven); null: not asked yet
    var alt by remember { mutableStateOf<List<DoorTrip>>(emptyList()) }
    var vias by remember { mutableStateOf<List<String>?>(null) }
    var whenOpen by remember { mutableStateOf(false) }
    var trainDay by rememberSaveable { mutableStateOf(if (byTrain) (if (java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY) >= 19) 1 else 0) else null) }

    LaunchedEffect(dest, again, trainDay, whenAt, arriveBy) {
        val d = dest ?: return@LaunchedEffect
        if (trainDay != null) return@LaunchedEffect
        more = emptyList(); moreAsked = null; alt = emptyList(); vias = null
        pageCursor = null; moreEnd = false; moreFailed = false; moreLoading = false
        // (travel S5, plan-18) the question, to the core (one `ride plan · ask` line per question, not per refresh)
        nl.haltewekker.ui.PlanCore.ask(whenAt, arriveBy)
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                // (travel S6a, plan-16) the best fix, never an old last-known one; none: where this screen last found
                // you, else home, said as such ("From home · no location yet")
                val o = origin()
                val here = if (o.here) o.point else null
                val from = o.point
                if (from == null) { asked = true; break }
                fromLabel = o.label
                // (0.10.3, iOS 0.42.4) on a bus or train already: no walk back to the stop it passed; the watching finds it
                if (nl.haltewekker.ride.WaitStore.atVehicleSpeed.value && here != null) { delay(10_000); continue }
                loading = true
                val n = Iso.now()
                // (iOS 0.42.8) at a station, NS's live board moves its trains to their live times first
                val at = whenAt
                val ask: suspend () -> Transit.Checked = {
                    if (at == null) Transit.planChecked("${from.lat},${from.lon}", d.planId, nl.haltewekker.data.LiveKeep.askAt(n, true), count = 9)
                    else Transit.planChecked("${from.lat},${from.lon}", d.planId, if (arriveBy) at else at - 60, count = 9, arriveBy = arriveBy)
                }
                // (0.21.2, iOS 0.54.2) a failed question is asked once more after a short pause, before anything is said
                var checked = ask()
                nl.haltewekker.travel.TripLoad.retryDelay(0, checked.failed, Transit.polite.coolingLeft)?.let { w ->
                    nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET, "plan · no answer · again in ${String.format(java.util.Locale.ROOT, "%.1f", w)} s")
                    delay((w * 1000).toLong())
                    checked = ask()
                }
                val answer = if (at == null) Transit.nsLive(context, checked.trips, here, answered = n) else checked.trips
                // (travel S8a, SPEC 4.14, plan-3/4/6) the core judges every way of the answer with the ways already on
                // screen (Reach from your best fix, the door start, the Arrive-by time) and keeps the ones you can still
                // take (a late bus with no live time you can reach; by door start, not first departure); a tight change
                // floored first against the ways the core calls open (`PlanAnswer.kept`), six at most. Main's own rule
                // only while the core is out (SPEC 2.5)
                val cands = TransitParse.candidates(answer)
                val tight: (DoorTrip) -> Boolean = nl.haltewekker.travel.HabitStore::tight
                val got = (if (checked.failed) null else nl.haltewekker.travel.PlanAnswer.kept(cands, more + alt, 6, tight) { nl.haltewekker.ui.PlanCore.judge(it, at, arriveBy, here) })
                    ?: TransitParse.keepUseful(answer, n, 6, tight = tight)
                val staleKey = PlanStale.key(here != null, d.planId, whenAt, arriveBy)
                if (got.isNotEmpty()) {
                    loadShow = nl.haltewekker.travel.TripLoad.Show.FRESH; staleAt = null; goodAt = n
                    PlanStale.put(context, staleKey, got, here)
                } else if (checked.failed) {
                    nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET, "plan · no answer twice")
                    if (trips.isNotEmpty()) { loadShow = nl.haltewekker.travel.TripLoad.Show.STALE; staleAt = goodAt ?: n }
                    else {
                        // (0.21.2) the last good answer for the same from and to stands in, marked with its age
                        val saved = PlanStale.get(context, staleKey)
                        val ok = nl.haltewekker.travel.TripLoad.staleUsable(saved?.stale, n, here?.lat, here?.lon)
                        val left = if (ok && saved != null) saved.trips.filter { nl.haltewekker.data.LiveKeep.keep(nl.haltewekker.data.LiveKeep.Way(it.first.departure, it.first.scheduledDeparture, it.start, it.first.cancelled), n) } else emptyList()
                        loadShow = nl.haltewekker.travel.TripLoad.decide(0, true, left.isNotEmpty())
                        if (left.isNotEmpty()) { trips = left; staleAt = saved?.at } else staleAt = null
                    }
                } else {
                    // (travel S8a, plan-13) none: No trips; (S8a review) the later pages and the other ways of the answer
                    // before go too, and no other ways are asked for this question (`PlanAnswer.dropsExtras`, as iOS)
                    loadShow = nl.haltewekker.travel.TripLoad.Show.NONE; staleAt = null
                    if (nl.haltewekker.travel.PlanAnswer.dropsExtras(got.isNotEmpty(), checked.failed)) {
                        more = emptyList(); moreAsked = null; alt = emptyList(); vias = emptyList()
                        pageCursor = null; moreEnd = false; moreFailed = false; moreLoading = false
                    }
                }
                failedAsk = checked.failed
                loading = false; asked = true; now = Iso.now()
                // (0.10.0) a way taken from the stops around ("Go") stays first until it has left. (travel S5, plan-12) by
                // its TripKey: a live move is the same ride, so the docked trip is never in the list twice, and the
                // answer's copy (the new time) is the one shown and kept (`PlanPick.replan`)
                val re = PlanPick.replan(goTrip, got, n)
                goTrip = re.go
                // (travel S8a, plan-13) a successful answer with no trips clears the old ones (`PlanAnswer`)
                if (nl.haltewekker.travel.PlanAnswer.replaces(got.isNotEmpty(), checked.failed, trips.isNotEmpty())) {
                    // (0.10.26) the pick stays on the same departure (its id changes with a live time), else the fastest with a note
                    val before = trips.firstOrNull { it.id == selected }?.let { PlanPick.way(it, Fmt.time(it.first.departure)) }
                    trips = re.trips
                    if (before != null) {
                        val k = PlanPick.afterReplan(before, trips.map { PlanPick.way(it, Fmt.time(it.first.departure)) }, nl.haltewekker.travel.WayWords.suggested(trips) ?: trips.firstOrNull()?.id)
                        selected = k.id; pickNote = k.note
                    }
                }
                // (travel S8a review) the ways now on screen go to the core before they are drawn: no row is drawn unjudged
                nl.haltewekker.ui.PlanCore.judge(nl.haltewekker.travel.PlanAnswer.onScreen(trips, more, alt), at, arriveBy, here, failed = checked.failed)
                // (travel S5, plan-18) the answer and its suggestion, to the core (a `ride plan · answer` line when it changed)
                if (!checked.failed) nl.haltewekker.ui.PlanCore.answer(got, nl.haltewekker.travel.WayWords.suggested(got))
                // (travel S6b, dock-16) "Time to go" is the core's, for the docked trip, posted by the service (`RideService.tell`)
                val leaveIn = got.firstOrNull()?.let { it.first.departure - now }
                delay(if (leaveIn != null && leaveIn < 12 * 60) 20_000 else 40_000)
            }
        }
    }
    // (0.10.3, iOS 0.42.4) the ways on screen are watched (the chosen one first): the trip starts by itself once you're
    // on board, wherever you get on, whatever is on screen (`RideService`, `WaitWatch`)
    // (travel S5, dock-9, plan-11, INV-22) none while a trip is docked (a chip only moves the page; the dock watches its
    // own trip); before a tap the card's suggestion first, never simply the earliest (`PlanWatch`). A trip planned for
    // later is not watched until 20 min before you leave, so it does not stop Plan watching the ways on screen now
    LaunchedEffect(dest, trips, selected, canStart, trainDay, dockedNow) {
        val d = dest ?: return@LaunchedEffect
        if (trainDay != null) return@LaunchedEffect
        if (!canStart || trips.isEmpty()) return@LaunchedEffect
        val n = Iso.now()
        val live = trips.filter { it.first.departure > n - 20 * 60 }
        val held = nl.haltewekker.travel.PlanWatch.counted(dockedNow?.trip, dockedNow?.planned == true)
        val ways = nl.haltewekker.travel.PlanWatch.watch(live, held, selected, nl.haltewekker.travel.WayWords.suggested(live)) ?: return@LaunchedEffect
        nl.haltewekker.ride.WaitStore.watch(context, nl.haltewekker.ride.WaitWatch.Request(d.name, d.planId, d.point, ways))
    }
    // (iOS 0.42.18) trains' crowd forecast for "Often full" (NS; iRail in Belgium), asked once the ways are in
    val crowdSeen by nl.haltewekker.travel.TrainCrowd.changed.collectAsState()
    LaunchedEffect(trips) { if (trips.any { t -> t.rides.any { it.isTrain } }) try { nl.haltewekker.travel.TrainCrowd.load(context, trips) } catch (_: Exception) {} }
    // at bus speed the stops around you make no sense: the cards (iOS: the overview closes)
    LaunchedEffect(atVehicleSpeed) { if (atVehicleSpeed) { showNearby = false; stopPicked = null } }
    LaunchedEffect(q) {
        if (q.trim().length < 3) { hits = emptyList(); return@LaunchedEffect }
        delay(400)
        hits = Transit.findPlaces(q.trim(), hereNow(context))
        hits = Transit.withStreets(hits)           // (0.21.4) then the places' streets
    }

    // (0.20.2, iOS 0.53.2) the planner by way of each of `vias` at `at`: the new ones you can still catch
    suspend fun viaTrips(from: GeoPoint, d: SavedPlace, at: Double, by: Boolean): List<DoorTrip> {
        val asks = vias ?: return emptyList()
        val got = asks.flatMap { v -> try { kotlinx.coroutines.withContext(nl.haltewekker.data.Polite.Extra) { Transit.planVia("${from.lat},${from.lon}", d.planId, v, at, arriveBy = by) } } catch (_: Exception) { emptyList() } }
        val n = Iso.now()
        val have = (trips + more + alt).map { it.id }.toSet()
        val fresh = got.filter { it.id !in have }.distinctBy { it.id }
        // (travel S8a) the core keeps the ones you can still take, as for the answer (main's rule while it is out)
        val keep = nl.haltewekker.ui.PlanCore.judge(trips + more + alt + fresh, whenAt, arriveBy, origin().takeIf { it.here }?.point, page = true)?.keep?.toSet()
        return fresh.filter { keep?.contains(it.id) ?: nl.haltewekker.data.LiveKeep.keep(nl.haltewekker.data.LiveKeep.Way(it.first.departure, it.first.scheduledDeparture, it.start, it.first.cancelled), n) }
    }
    // (0.20.2) the other ways, once per question: where the lines at the best trip's first stop end, the ones that head
    // your way and that the answer's first rides don't already go to (`TripVariety.vias`)
    LaunchedEffect(dest, whenAt, arriveBy, again, trips.isNotEmpty()) {
        val d = dest ?: return@LaunchedEffect
        if (trainDay != null || trips.isEmpty() || vias != null || loadShow != nl.haltewekker.travel.TripLoad.Show.FRESH) return@LaunchedEffect
        val from = origin().point ?: return@LaunchedEffect      // (travel S6a review) the same origin as the trips
        val first = trips.minByOrNull { it.end }?.first ?: return@LaunchedEffect
        val fLat = first.fromLat ?: return@LaunchedEffect
        val fLon = first.fromLon ?: return@LaunchedEffect
        if (first.fromId.isEmpty()) return@LaunchedEffect
        // (0.21.2, iOS 0.54.2) the extra lane: one at a time, never the last free place, silent when it fails
        val deps = try { kotlinx.coroutines.withContext(nl.haltewekker.data.Polite.Extra) { Transit.lineEnds(first.fromId, first.departure - 600) } } catch (_: Exception) { emptyList() }
        val covered = trips.mapNotNull { t -> t.first.toLat?.let { a -> t.first.toLon?.let { o -> a to o } } }
        vias = nl.haltewekker.travel.TripVariety.vias(deps, fLat, fLon, d.point.lat, d.point.lon, covered)
        val at = whenAt?.let { if (arriveBy) it else it - 60 } ?: nl.haltewekker.data.LiveKeep.askAt(Iso.now(), true)
        alt = alt + viaTrips(from, d, at, arriveBy)
    }

    // (0.19.6, iOS 0.53.0) later trips for the chart, asked once per page (`ResultsPaging`, 0.21.22: from the last
    // departure a page brought; one that doesn't come is asked again only from Later; nothing left today ends it)
    LaunchedEffect(moreAsked, moreTry) {
        val u = moreAsked ?: return@LaunchedEffect
        val d = dest ?: return@LaunchedEffect
        if (moreEnd) return@LaunchedEffect
        val from = origin().point ?: return@LaunchedEffect      // (travel S6a review) the same origin as the trips
        moreLoading = true
        moreFailed = false
        val at = nl.haltewekker.travel.ResultsPaging.nextAt(u)
        try {
            val checked = try { Transit.planChecked("${from.lat},${from.lon}", d.planId, at, count = 6) }
                catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { Transit.Checked(emptyList(), true) }
            val off = java.util.TimeZone.getDefault().getOffset((u * 1000).toLong()) / 1000
            val page = nl.haltewekker.travel.ResultsPaging.outcome(u, checked.trips.map { it.first.departure }, checked.failed, off)
            // (travel S8a) the page's ways judged by the core with the ones on screen, as the answer's
            val inPage = checked.trips.filter { it.first.departure < page.keepBefore }
            val cands = TransitParse.candidates(inPage)
            val tight: (DoorTrip) -> Boolean = nl.haltewekker.travel.HabitStore::tight
            val here = origin().takeIf { it.here }?.point
            val got = (if (checked.failed) null else nl.haltewekker.travel.PlanAnswer.kept(cands, trips + more + alt, 6, tight) { nl.haltewekker.ui.PlanCore.judge(it, whenAt, arriveBy, here, page = true) })
                ?: TransitParse.keepUseful(inPage, Iso.now(), 6, tight = tight)
            more = (more + got).distinctBy { it.id }
            pageCursor = maxOf(pageCursor ?: page.cursor, page.cursor)
            moreEnd = page.end
            moreFailed = page.failed
            nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET, "plan later page · from ${nl.haltewekker.travel.ResultsChart.hhmm(u, off)} · ${checked.trips.size} trips, ${more.size} later in all" +
                (if (page.failed) " · failed" else "") + (if (page.end) " · no more today" else ""))
            moreLoading = false
            // (0.20.2) the other ways at the same time
            if (!page.failed && !page.end) alt = alt + viaTrips(from, d, at, false)
        } finally { moreLoading = false }
    }
    // (travel S8a, SPEC 4.14) the ways on the chart: the answer, the later pages and the other ways, each departure once.
    // They go to the core as Plan's rows (`plan`): it judges each (Reach, the door start, the Arrive-by time), the chart
    // draws its states and opens at its window (`frame.plan`); a 15 s look judges them again at the new time. Closed: the
    // core lets them go (never kept). (travel S8b, LOW lastMainAsk) The main answer was judged as it came (with its
    // failure); this re-judge of the rows on screen is a page: it never moves the main ask's time
    val all = nl.haltewekker.travel.PlanAnswer.onScreen(trips, more, alt)
    LaunchedEffect(dest, trainDay, asked, failedAsk, whenAt, arriveBy, all.map { it.id }) {
        if (dest == null || trainDay != null || !asked) return@LaunchedEffect
        nl.haltewekker.ui.PlanCore.judge(all, whenAt, arriveBy, origin().takeIf { it.here }?.point, failed = failedAsk, page = true)
    }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { nl.haltewekker.ui.PlanCore.close() } }
    // (0.19.6, iOS 0.53.0, concept S3) the results: the chart over the map (`PlanResults`); searching, By train, the stops
    // around you and the open dock stay as they were
    val dc = dest
    if (!inSheet && dc != null && !searching && trainDay == null && !(showNearby && canStart) && canStart) {
        val tf = when (dc) { profile.school -> profile.home; profile.home -> profile.school; else -> null }
        val here = hereNow(context)
        val menu = listOfNotNull(
            profile.school?.takeIf { it != dc }?.let { s -> "To ${s.name}" to { dest = s; trips = emptyList(); selected = null } },
            profile.home?.takeIf { it != dc }?.let { h -> "To ${h.name}" to { dest = h; trips = emptyList(); selected = null } },
            "Somewhere else" to { searching = true },
            "All stops around you" to { showNearby = true })
        PlanResults(title = "To ${dc.name}", destName = dc.name, home = dc == profile.home, place = dc.point, me = here,
            trips = all, answer = trips, selected = selected, onSelect = { selected = it; pickNote = null; nl.haltewekker.ui.PlanCore.select(all.firstOrNull { t -> t.id == it }) }, now = now,
            loading = loading, loadingMore = moreLoading,
            error = if (asked && !loading && trips.isEmpty()) (nl.haltewekker.travel.TripLoad.note(loadShow) ?: "No trips found. Try again in a minute.") else null,
            show = if (asked) loadShow else nl.haltewekker.travel.TripLoad.Show.FRESH, staleAt = staleAt, onRetry = { again++ },
            onBoard = (here ?: profile.home?.point)?.let { start -> {
                scope.launch {
                    val s = try { Transit.nearStops(start)?.firstOrNull() } catch (_: Exception) { null }
                    if (s != null) nl.haltewekker.ui.MainActivity.stop.value = nl.haltewekker.widget.StopBoardCore.Stop(s.id, s.name, lat = s.lat, lon = s.lon, rail = s.rail)
                }
            } },
            anchor = whenAt, arriveBy = arriveBy,
            onMore = { u, retry -> if (retry) { moreAsked = u; moreTry++ } else if (moreAsked != u) moreAsked = u },
            loadedUntil = nl.haltewekker.travel.ResultsPaging.askFrom((trips + more).maxOfOrNull { it.first.departure }, pageCursor),
            moreEnd = moreEnd, moreFailed = moreFailed,
            // (Berlin) to or from Germany: the chart's room for long trips (`ResultsChart.cap`)
            german = dc.point?.let { nl.haltewekker.core.Country.german("", it.lat, it.lon) } == true ||
                nl.haltewekker.travel.PlanFrom.of(here, foundAt, profile.home?.point, Locator.granted(context)).point
                    ?.let { nl.haltewekker.core.Country.german("", it.lat, it.lon) } == true,
            onBack = back, onWhen = { whenOpen = true }, menu = menu,
            // Take docks it as Take always did; the page stays open on it and the button becomes the dock's next step.
            // (travel S5, plan-10, INV-22) through `TripDockStore.plan`: more than 3 h ahead it docks as planned
                onTake = { pick -> if (nl.haltewekker.ui.TripDockStore.plan(context, pick, dc.name, dc, all, verb = "take")) selected = pick.id else onStart(pick, dc.name) },
            dark = DS.t.isDark) {
            if (atVehicleSpeed) Note("You’re moving like a bus or train: finding the one you’re on…")
            // the bus standing with you, keep looking with the screen off: on the glass, in white
            if (standing != null || lookingOff != null || watching) Column(Modifier.fillMaxWidth()
                .clip(androidx.compose.foundation.shape.RoundedCornerShape(16.dp)).background(ResultsInk.glassBottom).padding(horizontal = 12.dp, vertical = 4.dp)) {
                nl.haltewekker.ui.LookRows(standing, lookingOff, watching, false, fill = true) { t -> onStart(t, dc.name) }
            }
        }
        if (whenOpen) WhenDialog(whenAt, arriveBy, trains = tf != null, onClose = { whenOpen = false }) { at, by, day ->
            whenOpen = false
            if (day != null) { trainDay = day } else { whenAt = at; arriveBy = by; trips = emptyList(); selected = null; again++ }
        }
        // a tick each 15 s: trips that have left go grey (travel S8a: the core judges the rows again at the new time)
        // (0.23.1) only on screen; (review fix) shown again: the rows judged again at once, so a trip that left while the
        // screen was away is not takeable for those 15 s
        nl.haltewekker.ui.WhileShown(Unit) {
            now = Iso.now(); if (asked) nl.haltewekker.ui.PlanCore.reread(whenAt, arriveBy, now)
            while (true) { delay(15_000); now = Iso.now(); if (asked) nl.haltewekker.ui.PlanCore.reread(whenAt, arriveBy, now) }
        }
        return
    }
    // (0.22.0, iOS 0.55.0, concept T2 "Leave-in hero") the dock, open: the chosen trip page (`ChosenTripPage`). The same
    // planning and watching as before run above; searching, the stops around you and By train keep their pages below
    val dkLive by nl.haltewekker.ui.TripDockStore.docked.collectAsState()
    if (inSheet && dc != null && !searching && !(showNearby && canStart) && trainDay == null) {
        val dk = dkLive?.takeIf { !it.planned && it.place.planId == dc.planId }
        fun w(t: DoorTrip) = PlanPick.way(t, "")
        // the ways on screen, then the docked one and the ways it was taken with (the answer it came from), each once
        val all = (listOfNotNull(dk?.trip) + dk?.ways.orEmpty().filter { it.first.departure > now - 60 }).fold(trips) { acc, m ->
            if (acc.none { PlanPick.sameDeparture(w(it), w(m)) }) acc + m else acc
        }
        val anchor = dk?.let { k -> all.firstOrNull { PlanPick.sameDeparture(w(it), w(k.trip)) } }
            ?: nl.haltewekker.travel.WayWords.suggested(all)?.let { s -> all.firstOrNull { it.id == s } } ?: all.firstOrNull()
        if (anchor != null) {
            val shown = all.firstOrNull { it.id == selected } ?: anchor
            nl.haltewekker.ui.WhileShown(Unit) { while (true) { now = Iso.now(); delay(15_000) } }   // (0.23.1) only on screen
            val step = dk?.let { nl.haltewekker.ui.rememberDockStep(it, now, riding = false) { t -> onStart(t, dc.name) } }
            val dockedShown = dk != null && shown.id == anchor.id
            val quiet = when {
                lookingOff != null -> ChosenQuiet("Stop looking with the screen off") { nl.haltewekker.ride.WaitStore.stopLookingOff() }
                dockedShown && watching && step?.state != nl.haltewekker.travel.TripDock.State.PICKED && nl.haltewekker.ride.BackgroundLook.offers(true, false, false) ->
                    ChosenQuiet(nl.haltewekker.ride.BackgroundLook.BUTTON) { nl.haltewekker.ride.WaitStore.keepLookingOff() }
                else -> null
            }
            val st = standing
            val menu = listOfNotNull(
                profile.school?.let { s -> "School" to { dest = s; trips = emptyList(); selected = null } },
                profile.home?.let { h -> "Home" to { dest = h; trips = emptyList(); selected = null } },
                "Somewhere else" to { searching = true })
            ChosenTripPage(title = "To ${dc.name}", menu = menu, trips = all, anchor = anchor, shown = shown,
                dockedId = if (dk != null) anchor.id else null, step = step, now = now, destination = dc.planId, destName = dc.name,
                home = dc == profile.home, onClose = back, onPick = { selected = it.id; pickNote = null; nl.haltewekker.ui.PlanCore.chip(it) },
                // Take docks it as Take always did; the page stays open on it and the button becomes the dock's next step.
                // (travel S5, plan-10, INV-22) through `TripDockStore.plan`: more than 3 h ahead it docks as planned
                onTake = { pick -> if (nl.haltewekker.ui.TripDockStore.plan(context, pick, dc.name, dc, all, verb = "take")) selected = pick.id else onStart(pick, dc.name) },
                onSwitch = { sw -> trips = PlanPick.first(sw, trips); selected = sw.id; nl.haltewekker.ui.PlanCore.chip(sw) },
                quiet = quiet,
                question = st?.let { nl.haltewekker.ride.StandingWith.question(it.first.line, Fmt.time(it.first.departure)) },
                onNo = st?.let { { nl.haltewekker.ride.WaitStore.standingNo() } },
                onYes = st?.let { s -> { onStart(s, dc.name) } })
            return
        }
    }
    Column(if (inSheet) Modifier.fillMaxSize().background(DS.t.page) else Modifier.fillMaxSize().background(DS.t.page).safeDrawingPadding()) {
    // (0.21.0, field: "the hard line") where the cards meet Your pick and Take at the bottom: a soft 24 dp fade into
    // the sheet's own colour, never an edge
    val pageColor = DS.t.page
    Column(Modifier.weight(1f).fillMaxWidth()
        .drawWithContent {
            drawContent()
            val h = 24.dp.toPx()
            drawRect(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(pageColor.copy(alpha = 0f), pageColor), startY = size.height - h, endY = size.height),
                topLeft = androidx.compose.ui.geometry.Offset(0f, size.height - h), size = androidx.compose.ui.geometry.Size(size.width, h))
        }
        .verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (inSheet) {
                // (0.15.0) the open dock: its chevron puts the trip back in the dock (DS round button)
                DS.Button("Close. It keeps watching, in the dock.", kind = nl.haltewekker.ui.ds.ButtonKind.ROUND,
                    icon = "chevron.down", onClick = back)
            } else nl.haltewekker.ui.ds.DSTextButton(onClick = back, modifier = Modifier.semantics { contentDescription = "Back to Trips" }) {
                DS.Symbol("chevron.left", size = 22.dp, tint = DS.t.accentText); Text("Trips")
            }
            Spacer(Modifier.weight(1f))
            if (loading) CircularProgressIndicator(Modifier.padding(12.dp).size(20.dp), color = DS.t.secondary, strokeWidth = 2.dp)
            else IconButton(onClick = { again++ }) { DS.Symbol("arrow.clockwise", size = 22.dp, tint = DS.t.accentText, label = "Plan again") }
        }
        // (0.20.0) the title as iOS draws it: large, under the bar
        val title = if (inSheet) nl.haltewekker.travel.OpenTrip.heading(dest?.name ?: "", home = dest != null && dest == profile.home, chosen = true, label = null)
            else "Plan"
        Text(title, style = nl.haltewekker.ui.theme.DSType.largeTitle, color = DS.t.text, modifier = Modifier.padding(start = 4.dp).semantics { heading() })
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            profile.school?.let { s -> nl.haltewekker.ui.ds.DSChip(dest == s && !searching, { dest = s; searching = false; trips = emptyList(); selected = null }, label = { Text("School") }) }
            profile.home?.let { h -> nl.haltewekker.ui.ds.DSChip(dest == h && !searching, { dest = h; searching = false; trips = emptyList(); selected = null }, label = { Text("Home") }) }
            nl.haltewekker.ui.ds.DSChip(searching, { searching = true }, label = { Text("Somewhere else") })
        }
        if (searching) {
            nl.haltewekker.ui.ds.DSTextField(q, { q = it }, Modifier.fillMaxWidth(), label = { Text("A place, address or stop") }, singleLine = true)
            hits.forEach { h ->
                Choice(h.name, h.sub) {
                    dest = SavedPlace(h.name, h.lat, h.lon); searching = false; trips = emptyList(); selected = null
                }
            }
        }
        val d = dest
        // (0.14.0) By train is for home and school
        val trainFrom = when (d) { null -> null; profile.school -> profile.home; profile.home -> profile.school; else -> null }
        if (d != null && !searching && trainFrom != null && !inSheet) {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                nl.haltewekker.ui.ds.DSChip(trainDay == null, { trainDay = null }, label = { Text("Leave now") })
                nl.haltewekker.ui.ds.DSChip(trainDay == 0, { trainDay = 0; showNearby = false }, label = { Text("By train · today") })
                nl.haltewekker.ui.ds.DSChip(trainDay == 1, { trainDay = 1; showNearby = false }, label = { Text("By train · tomorrow") })
            }
        }
        val day = trainDay
        if (d != null && !searching && trainFrom != null && day != null) {
            ByTrainList(trainFrom, d, out = d == profile.school, day = day) { t ->
                if (nl.haltewekker.ui.TripDockStore.plan(context, t, d.name, d)) onDocked()
            }
        } else if (d != null && !searching) {
            // (0.10.0, iOS 0.42.0/0.42.2) Fastest trip opens on the stops around you (not on board); "Your trip and other
            // times" shows the trip cards as before, "All stops around you" goes back
            if (showNearby && canStart) NearbyView(d.planId, d.name, trips, isHome = d == profile.home, onTrip = { showNearby = false; stopPicked = null },
                onGo = { t -> goTrip = t; trips = PlanPick.first(t, trips); selected = t.id; showNearby = false; stopPicked = null },
                picked = stopPicked, onPick = { stopPicked = it })
            else {
                if (canStart) nl.haltewekker.ui.ds.DSTextButton(onClick = { showNearby = true }) { Text("All stops around you") }
                Text("$fromLabel to ${d.name}", color = DS.t.secondary)
                if (canStart && atVehicleSpeed) Note("You’re moving like a bus or train: finding the one you’re on…")
                else if (canStart && watching) Text("Watching: the trip starts by itself once you’re on board, wherever you get on.",
                    color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                // (0.10.26, iOS 0.43.5) the bus standing with you (Yes / No), and keep looking with the screen off
                if (canStart) nl.haltewekker.ui.LookRows(standing, lookingOff, watching, false) { t -> onStart(t, d.name) }
                if (trips.isEmpty() && asked && !loading) Note(nl.haltewekker.travel.TripLoad.note(loadShow) ?: "No trips found. Try again in a minute.")
                // (A8, iOS 0.40 `GhostDepartures.order`) a first ride with no live data close to leaving on a live line: after the others
                val ordered = GhostDepartures.order(trips.map { GhostDepartures.Option(it.id, it.first.line, it.first.departure, it.first.scheduledDeparture, it.first.live, it.first.cancelled) }, now)
                    .mapNotNull { id -> trips.firstOrNull { it.id == id } }
                // (0.19.3, iOS 0.52.3) no pick yet: the fastest, unless its change is tight and a safe one is there within 10 min
                val suggested = nl.haltewekker.travel.WayWords.suggested(ordered)
                val tags = nl.haltewekker.travel.WayWords.tags(ordered)
                val big = ordered.firstOrNull { it.id == selected } ?: ordered.firstOrNull { it.id == suggested } ?: ordered.firstOrNull()
                ordered.forEach { t ->
                    TripRow(t, now, selected = big?.id == t.id, tag = tags[t.id], busy = nl.haltewekker.travel.BusyStore.note(context, t, trips, null) { r -> if (crowdSeen >= 0) nl.haltewekker.travel.TrainCrowd.of(r) else 0 }) {
                        selected = t.id; pickNote = null          // (0.10.26) a tap picks it: Go below starts it
                        nl.haltewekker.ui.PlanCore.select(t)       // (travel S5) the tap, to the core
                    }
                    // (A8.1, iOS 0.40) "From <stop>" under the big card: the next departures where you get on
                    if (big?.id == t.id) FromStopFold(t, trips.filter { it.id != t.id }, d.planId) { sw ->
                        trips = PlanPick.first(sw, trips); selected = sw.id; nl.haltewekker.ui.PlanCore.select(sw)
                    }
                    if (big?.id == t.id && selected == t.id) Card {
                        t.rides.forEach { LegRow(it) }
                        // (0.19.1) its train ends before your stop: planned again from now, and the first way without it picked
                        nl.haltewekker.ui.TrainNoticeLines(t.rides, onlyAction = true, onAnother = { num ->
                            val other = ordered.firstOrNull { o -> o.id != t.id && o.first.departure >= Iso.now() && o.rides.none { it.isTrain && it.num == num } }
                            if (other != null) { selected = other.id; pickNote = null }
                            again++
                        })
                        // (0.10.0, iOS 0.41) "Walk there": to the first stop with arrows, or in the maps app
                        t.first.from?.let { at -> WalkThere(WalkTarget(at, t.first.fromStop, t.first.platform, t.first.departure, walkWhat(t.first))) }
                        TripNotes(t, trips, now)
                        if (t.walkAfter > 0) Text("Walk ${t.walkAfter} min to ${d.name}", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                        // (0.12.0, iOS 0.45.0) "I'm on it" only on the trip you docked (this is it, open); else Take, below, docks it
                        if (canStart && docked != null) nl.haltewekker.ui.QuietButton("I'm on it") { onStart(t, d.name) }
                        else if (!canStart) Text("A ride is running: end it first.", color = DS.t.secondary)
                        // A3: as a card a friend can take
                        nl.haltewekker.ui.friends.SendTripButton { nl.haltewekker.ui.friends.TripCards.card(t, d.name, d.point, d == profile.home) }
                    }
                }
            }
        }
        if (d == null && !searching) Text("Pick where to go.", color = DS.t.secondary)
        Spacer(Modifier.height(24.dp))
    }
    // (0.10.26, iOS 0.43.5) your pick, docked at the bottom above Go: which one Go starts, its lines, the change, Other times
    val d2 = dest
    val pick = trips.firstOrNull { it.id == selected } ?: nl.haltewekker.travel.WayWords.suggested(trips)?.let { s -> trips.firstOrNull { it.id == s } } ?: trips.firstOrNull()
    if (d2 != null && !searching && !(showNearby && canStart) && pick != null && canStart && trainDay == null) {
        PickPanel(pick, trips, pickNote, onPick = { selected = it; pickNote = null; nl.haltewekker.ui.PlanCore.select(trips.firstOrNull { t -> t.id == it }) }) {
            // (travel S5, plan-10, INV-22) Go is a Take: through `TripDockStore.plan` (more than 3 h ahead: docked as planned)
            if (nl.haltewekker.ui.TripDockStore.plan(context, pick, d2.name, d2, trips, verb = "take")) onDocked() else onStart(pick, d2.name)
        }
    }
    }
}

/** (0.10.26, iOS 0.43.5 `pickBar`) Your pick and its Other times (the same lines, later), and Go: it docks the trip. */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun PickPanel(t: DoorTrip, trips: List<DoorTrip>, note: String?, onPick: (String) -> Unit, onGo: () -> Unit) {
    val w = PlanPick.way(t, Fmt.time(t.first.departure))
    val times = trips.filter { PlanPick.sameWay(PlanPick.way(it, ""), w) }.sortedBy { it.first.departure }
        .fold(mutableListOf<DoorTrip>()) { acc, x -> if (acc.none { kotlin.math.abs(it.first.departure - x.first.departure) < 60 }) acc.add(x); acc }.take(5)
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.fillMaxWidth().clip(androidx.compose.foundation.shape.RoundedCornerShape(18.dp)).background(DS.t.surface)
            .border(2.dp, DS.t.accent, androidx.compose.foundation.shape.RoundedCornerShape(18.dp)).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Your pick", color = DS.t.accentText, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodySmall)
                Text("${Fmt.time(t.first.departure)} → ${Fmt.time(t.end)}", color = DS.t.text, fontWeight = FontWeight.Bold)
            }
            androidx.compose.foundation.layout.FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                t.rides.forEach { nl.haltewekker.ui.RidePill(it) }
                Text("· ${Fmt.minutes(t.totalMinutes)}", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.align(Alignment.CenterVertically))
            }
            nl.haltewekker.travel.WayWords.via(t)?.let { Text(it, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
            nl.haltewekker.travel.WayWords.tightWords(t)?.let { Text(it, color = DS.t.warning, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodySmall) }
            note?.let { Text(it, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
            if (times.size > 1) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("Other times", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    times.forEach { x ->
                        val on = x.id == t.id
                        Text(Fmt.time(x.first.departure), Modifier.heightIn(min = DS.hit).clip(androidx.compose.foundation.shape.CircleShape)
                            .background(if (on) DS.t.accent else DS.t.surface3).clickable { onPick(x.id) }.padding(horizontal = 14.dp, vertical = 12.dp),
                            color = if (on) androidx.compose.ui.graphics.Color.White else DS.t.text, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
        BigButton(PlanPick.goTitle(Fmt.time(t.first.departure), t.last.toStop), onClick = onGo)
    }
}

/**
 * (0.14.0, iOS 0.47.0 `ByTrainCard`) The day's trains between your two places: each door-to-door trip that rides a
 * train, once per train, soonest first (`ByTrain.rows`). A tap on one is your trip: docked now when it leaves within
 * three hours, else waiting in the dock as Picked (`TripDockStore.plan`).
 */
@Composable
private fun ByTrainList(from: SavedPlace, to: SavedPlace, out: Boolean, day: Int, onTake: (DoorTrip) -> Unit) {
    var all by remember(from, to, day) { mutableStateOf<List<DoorTrip>>(emptyList()) }
    var cap by remember(from, to, day) { mutableIntStateOf(10) }
    var more by remember(from, to, day) { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(false) }
    var asked by remember(from, to, day) { mutableStateOf(false) }
    val now = Iso.now()
    val cal = java.util.Calendar.getInstance().apply {
        set(java.util.Calendar.HOUR_OF_DAY, 0); set(java.util.Calendar.MINUTE, 0); set(java.util.Calendar.SECOND, 0); set(java.util.Calendar.MILLISECOND, 0)
        add(java.util.Calendar.DAY_OF_YEAR, day)
    }
    val dayStart = cal.timeInMillis / 1000.0
    cal.add(java.util.Calendar.DAY_OF_YEAR, 1)
    val dayEnd = cal.timeInMillis / 1000.0
    fun train(t: DoorTrip) = t.rides.firstOrNull { it.isTrain }
    val sorted = all.filter { train(it) != null }.sortedWith(compareBy<DoorTrip>({ train(it)!!.departure }, { train(it)!!.arrival }))
    val byId = LinkedHashMap<String, DoorTrip>().also { m -> sorted.forEach { t -> m.putIfAbsent(train(t)!!.tripId, t) } }
    val rows = nl.haltewekker.travel.ByTrain.rows(sorted.map { t -> train(t)!!.let { nl.haltewekker.travel.ByTrain.Train(it.tripId, it.line, it.departure, it.arrival) } },
        out, now, dayStart, dayEnd, cap).mapNotNull { byId[it.id] }
    LaunchedEffect(from, to, day, more) {
        loading = true
        val at = if (more > 0 && rows.isNotEmpty()) rows.last().start + 60 else nl.haltewekker.travel.ByTrain.askAt(day, Iso.now(), dayStart)
        val got = Transit.plan(from.planId, to.planId, at, count = 10)
        all = all + got
        loading = false; asked = true
    }
    Card {
        val far = rows.firstOrNull()?.let { t -> train(t)?.let { if (out) it.toStop else it.fromStop } } ?: to.name
        Text(nl.haltewekker.travel.ByTrain.title(out, far, if (day == 0) "today" else "tomorrow"), color = DS.t.text, fontWeight = FontWeight.Bold,
            style = MaterialTheme.typography.titleMedium)
        if (rows.isEmpty() && loading) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp, color = nl.haltewekker.ui.theme.DS.t.secondary)
        else if (rows.isEmpty() && asked) Note(Transit.lastTrouble ?: "No trains found for that day. Try again in a moment.")
        rows.forEach { t ->
            val r = train(t)!!
            val label = nl.haltewekker.travel.ByTrain.a11y(r.line, Fmt.time(r.departure), r.fromStop, Fmt.time(r.arrival), r.toStop, null) +
                ". Leave ${Fmt.time(t.start)}, there ${Fmt.time(t.end)}."
            Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp)).clickable { onTake(t) }
                .rowLabel(label).padding(vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text("${Fmt.time(r.departure)} → ${Fmt.time(r.arrival)}", color = DS.t.text, fontWeight = FontWeight.Bold)
                    Text("${r.fromStop} → ${r.toStop}", color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium, maxLines = 2)
                    Text("Leave ${Fmt.time(t.start)} · there ${Fmt.time(t.end)}", color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
                }
                nl.haltewekker.ui.RidePill(r)
            }
        }
        if (rows.isNotEmpty()) {
            if (loading) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp, color = nl.haltewekker.ui.theme.DS.t.secondary)
            else nl.haltewekker.ui.ds.DSTextButton(onClick = { cap += 8; more++ }) { Text("Later trains") }
        }
        Text("Pick the train you want to be on. It waits at the bottom till it’s time to go, and is watched from 20 minutes before you leave.",
            color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
    }
}

private fun Modifier.rowLabel(label: String): Modifier =
    this.then(Modifier.semantics(mergeDescendants = true) { contentDescription = label })

/** (0.19.6, iOS 0.53.0) The range chip's choices: Leave now, Leave at, Arrive by (a 24-hour clock), By train. */
@Composable
private fun WhenDialog(at: Double?, arriveBy: Boolean, trains: Boolean, onClose: () -> Unit, onPick: (Double?, Boolean, Int?) -> Unit) {
    val context = LocalContext.current
    fun ask(by: Boolean) {
        val c = java.util.Calendar.getInstance().apply { at?.let { timeInMillis = (it * 1000).toLong() } }
        android.app.TimePickerDialog(context, { _, h, m ->
            val p = java.util.Calendar.getInstance().apply { set(java.util.Calendar.HOUR_OF_DAY, h); set(java.util.Calendar.MINUTE, m); set(java.util.Calendar.SECOND, 0) }
            // a time already gone today is tomorrow's
            if (p.timeInMillis < System.currentTimeMillis() - 30 * 60_000L) p.add(java.util.Calendar.DAY_OF_YEAR, 1)
            onPick(p.timeInMillis / 1000.0, by, null)
        }, c.get(java.util.Calendar.HOUR_OF_DAY), c.get(java.util.Calendar.MINUTE), true).show()
    }
    nl.haltewekker.ui.ds.DSAlert(onDismissRequest = onClose, confirmButton = {},
        dismissButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = onClose) { Text("Close") } },
        title = { Text("When") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Choice("Leave now", if (at == null) "Shown now" else "") { onPick(null, false, null) }
                Choice("Leave at…", if (at != null && !arriveBy) "Leave at ${Fmt.time(at)}" else "") { onClose(); ask(false) }
                Choice("Arrive by…", if (at != null && arriveBy) "There by ${Fmt.time(at)}" else "") { onClose(); ask(true) }
                if (trains) {
                    Choice("By train · today", "") { onPick(null, false, 0) }
                    Choice("By train · tomorrow", "") { onPick(null, false, 1) }
                }
            }
        })
}

/**
 * (travel S6a, plan-16) Where you are for "From where you are", the place search and the map: the core's one best-fix
 * rule (`Reach.best`: the newest fix within 100 m and 60 s, else within 300 m and 120 s) over the fixes the phone heard
 * and its newest known one, never a last-known fix of any age; null: none good enough (Plan plans from home then).
 */
private fun hereNow(context: android.content.Context): nl.haltewekker.core.GeoPoint? {
    val hs = nl.haltewekker.ui.DockFeed.known(context)
    val b = nl.haltewekker.travelcore.Reach.best(nl.haltewekker.travel.DockLooks.anywhere(hs, Iso.now())) ?: return null
    return hs[b.index].p
}
