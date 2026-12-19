package nl.haltewekker.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import nl.haltewekker.App
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.BoardDeparture
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.NearStop
import nl.haltewekker.data.Transit
import nl.haltewekker.data.TransitParse
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.data.VehicleSegment
import nl.haltewekker.live.FocusPick
import nl.haltewekker.live.LiveFeeds
import nl.haltewekker.live.RealPositions
import nl.haltewekker.map.MapDot
import nl.haltewekker.profile.SavedPlace
import nl.haltewekker.ui.theme.Tokens
import java.util.Calendar
import androidx.compose.ui.graphics.toArgb

/** Which way the next trip goes: before noon to school, after it home (iOS `savedDirection`); a pick sticks 3 hours. */
enum class Direction { TO_SCHOOL, HOME }

/**
 * The home screen's data. Everything is fetched only while the screen is in front (the screen's own loops, tied to
 * its lifecycle): no polling in the background, as iOS Thrift.
 */
class HomeModel(app: Application) : AndroidViewModel(app) {
    private val store = (app as App).store

    val here = MutableStateFlow<GeoPoint?>(null)
    private val _departures = MutableStateFlow<List<BoardDeparture>>(emptyList())
    val departures: StateFlow<List<BoardDeparture>> = _departures
    private val _stops = MutableStateFlow<List<NearStop>>(emptyList())
    val stops: StateFlow<List<NearStop>> = _stops
    private val _next = MutableStateFlow<List<DoorTrip>>(emptyList())
    val next: StateFlow<List<DoorTrip>> = _next
    private val _nextLoading = MutableStateFlow(false)
    val nextLoading: StateFlow<Boolean> = _nextLoading
    private val _dots = MutableStateFlow<List<MapDot>>(emptyList())
    val dots: StateFlow<List<MapDot>> = _dots
    val direction = MutableStateFlow(autoDirection())
    /** (A8) the departures that may not run (no live data close to leaving on a line that has it), by `ghost` id. */
    private val _unsure = MutableStateFlow<Set<String>>(emptySet())
    val unsure: StateFlow<Set<String>> = _unsure
    /** Lines seen live today (normalized), for the ghost rule. */
    val liveToday = HashSet<String>()

    fun ghostId(d: BoardDeparture) = d.tripId + "|" + d.stopId + "|" + d.time

    fun ghost(d: BoardDeparture) = nl.haltewekker.travel.GhostDepartures.Dep(ghostId(d), d.tripId, d.line, d.headsign, d.stopName.ifEmpty { d.stopId },
        d.time, d.scheduled, d.live, d.cancelled)
    private var pickedAt = 0.0

    private var boardAt: GeoPoint? = null
    private var boardTime = 0.0
    private var nextFrom: GeoPoint? = null
    private var nextTime = 0.0
    private var nextDir: Direction? = null
    private var box: Pair<GeoPoint, GeoPoint>? = null
    private var zoom = 14.0
    private var segments: List<VehicleSegment> = emptyList()
    private var segmentsAt = 0.0
    private var segmentsBox: Pair<GeoPoint, GeoPoint>? = null

    /** Your recent fixes on the home (for "Continue your trip": moving like a bus or train). */
    private val fixes = ArrayDeque<nl.haltewekker.match.Fix>()
    fun noteFix(l: android.location.Location) {
        fixes.addLast(nl.haltewekker.match.Fix(l.time / 1000.0, GeoPoint(l.latitude, l.longitude), if (l.hasAccuracy()) l.accuracy.toDouble() else -1.0,
            if (l.hasSpeed()) l.speed.toDouble() else -1.0, if (l.hasBearing()) l.bearing.toDouble() else -1.0))
        while (fixes.size > 30) fixes.removeFirst()
    }
    fun moving(now: Double): Boolean = nl.haltewekker.match.OnBoardRules.movingByTrack(fixes.toList(), now)

    private fun autoDirection(): Direction = if (Calendar.getInstance().get(Calendar.HOUR_OF_DAY) < 12) Direction.TO_SCHOOL else Direction.HOME

    fun pick(d: Direction) { direction.value = d; pickedAt = Iso.now(); userPickedAt = pickedAt; nextTime = 0.0 }
    /** (0.19.5) When you last picked the way yourself (not the time of day's guess, not the flip at a place). */
    private var userPickedAt = 0.0
    /** (0.19.5) The way shown is one you picked in the last 3 hours: its chip is filled; a guess's is not. */
    fun picked(): Boolean = userPickedAt > 0 && Iso.now() - userPickedAt <= 3 * 3600

    fun target(d: Direction): SavedPlace? = store.profile.value.let { if (d == Direction.TO_SCHOOL) it.school else it.home }
    fun origin(d: Direction): SavedPlace? = store.profile.value.let { if (d == Direction.TO_SCHOOL) it.home else it.school }

    /** (Berlin, 0.24.0, B12) Far away in Germany from this way's place (`Country.farInGermany`): no automatic plan to it. */
    fun farInGermany(d: Direction): Boolean = nl.haltewekker.core.Country.farInGermany(here.value, target(d)?.point)

    fun setBounds(sw: GeoPoint, ne: GeoPoint, z: Double) { box = sw to ne; zoom = z }

    /** The departures near you (your home stops when you're home), each minute or after 300 m. */
    suspend fun refreshBoard(force: Boolean = false) {
        val p = here.value ?: store.profile.value.home?.point ?: return
        val now = Iso.now()
        if (!force && boardAt?.let { Geo.metres(it, p) < 300 } == true && now - boardTime < 60) return
        boardAt = p; boardTime = now
        val prof = store.profile.value
        val atHome = prof.home?.let { Geo.metres(it.point, p) < 600 } == true && prof.homeStops.isNotEmpty()
        // (0.19.2, iOS 0.52.2 `NearCardPick`) the six nearest asked, the three nearest with a departure in the next 90
        // minutes kept first: not the nearest stop whose first bus is tomorrow morning
        val near = if (atHome) prof.homeStops else (Transit.nearStops(p) ?: return).take(6)
        val asked = Transit.board(near.map { it.id }, n = 10)
        val first = asked.filter { !it.cancelled && it.time >= now - 60 }.groupBy { it.stopId }.mapValues { e -> e.value.minOf { it.time } - now }
        val keep = if (atHome) near.map { it.id } else nl.haltewekker.core.NearCardPick.order(near.map { nl.haltewekker.core.NearCardPick.Stop(it.id, first[it.id]) }, 3)
        val stops = keep.mapNotNull { id -> near.firstOrNull { it.id == id } }
        _stops.value = stops
        // (Improve wave 1, B16) a German board's VBB/DELFI twins listed once (display only)
        val list = nl.haltewekker.travel.BoardDedupe.departures(asked.filter { d -> keep.contains(d.stopId) })
        // (A8, iOS 0.40 `GhostDepartures`) each journey once, no cancelled ones, "may not run" ranked lower, gone ones gone
        list.filter { it.live && !it.cancelled }.forEach { liveToday.add(nl.haltewekker.travel.GhostDepartures.normalized(it.line)) }
        val rows = nl.haltewekker.travel.GhostDepartures.clean(list.map { ghost(it) }, now, liveToday)
        val byId = list.associateBy { it.tripId + "|" + it.stopId + "|" + it.time }
        _unsure.value = rows.filter { it.status == nl.haltewekker.travel.GhostDepartures.Status.UNSURE }.map { it.dep.id }.toSet()
        _departures.value = rows.mapNotNull { byId[it.dep.id] }.filter { it.time >= now - 60 }.take(12)
    }

    /** The next trip to school or home, from where you are (or the other place), every 2 minutes or after 400 m. */
    suspend fun refreshNext(force: Boolean = false, flipped: Boolean = false) {
        if (Iso.now() - pickedAt > 3 * 3600) direction.value = autoDirection()
        val d = direction.value
        val to = target(d) ?: return
        // (Berlin, 0.24.0, B12) far away in Germany (more than 400 km): no automatic plan home or to school (the card says
        // so, with Plan; Plan by hand works). Köln, Düsseldorf, Münster, Frankfurt: as before
        if (farInGermany(d)) { if (_next.value.isNotEmpty()) _next.value = emptyList(); nextDir = null; return }
        val from = here.value ?: origin(d)?.point ?: return
        val now = Iso.now()
        if (Geo.metres(from, to.point) < 400) {
            // you're there already: the other way
            if (!flipped && (pickedAt == 0.0 || now - pickedAt > 3 * 3600)) { direction.value = if (d == Direction.HOME) Direction.TO_SCHOOL else Direction.HOME; pickedAt = now; return refreshNext(true, flipped = true) }
            _next.value = emptyList(); return
        }
        if (!force && nextDir == d && nextFrom?.let { Geo.metres(it, from) < 400 } == true && now - nextTime < 120) return
        val sameWay = nextDir == d
        nextFrom = from; nextTime = now; nextDir = d
        _nextLoading.value = true
        // (iOS 0.42.13) home: off at your own home stop (the setup's) when the last ride calls there
        val prof = store.profile.value
        val trips = if (d == Direction.HOME) Transit.tripsFrom(from, to.planId, keep = 4, homeStops = prof.homeStops, home = to.point)
            else Transit.tripsFrom(from, to.planId, keep = 4)
        _nextLoading.value = false
        _next.value = sticky(if (sameWay) _next.value else emptyList(), trips, now)
    }

    /**
     * (A8, iOS 0.40 `StickyTrips`) a failed or empty answer keeps what's still to come; a whole one replaces the list but
     * keeps the trip you're heading for (the one shown first) until it has left.
     */
    private fun sticky(kept: List<DoorTrip>, answer: List<DoorTrip>, now: Double): List<DoorTrip> {
        fun item(t: DoorTrip) = nl.haltewekker.travel.StickyTrips.Item(t.id, t.first.tripId, t.first.departure, t.start, t.first.cancelled)
        val held = nl.haltewekker.travel.StickyTrips.held(kept.firstOrNull()?.let(::item), now)
        val kind = if (answer.isEmpty()) nl.haltewekker.travel.StickyTrips.Answer.FAILED else nl.haltewekker.travel.StickyTrips.Answer.WHOLE
        val onIt = held != null && nl.haltewekker.ride.RideStore.state.value?.vehicleTripId == held
        val ids = nl.haltewekker.travel.StickyTrips.merge(kept.map(::item), answer.map(::item), kind, held, onIt, now)
        val all = (answer + kept).associateBy { it.id }
        val list = ids.mapNotNull { all[it] }
        // the card holds the one you're heading for while you can still reach its stop
        val here = here.value
        val hi = held?.let { h -> list.indexOfFirst { it.first.tripId == h } }?.takeIf { it >= 0 }
        val reach = if (hi != null) nl.haltewekker.travel.StickyTrips.reachable(here?.let { p -> list[hi].first.from?.let { Geo.metres(p, it) } }, list[hi].first.departure, now) else null
        val pick = nl.haltewekker.travel.StickyTrips.pick(list.map(::item), hi, reach, now) ?: return list
        return if (pick == 0) list else listOf(list[pick]) + list.filterIndexed { i, _ -> i != pick }
    }

    /** (A8) A trip put first ("From <stop>": switched to that departure). */
    fun putFirst(t: DoorTrip) { _next.value = listOf(t) + _next.value.filter { it.id != t.id } }

    /** The live map: buses and trains in view (Transitous's map; OVapi and NS positions where fresh). */
    suspend fun refreshVehicles(realPositions: Boolean) {
        val b = box ?: return
        val now = Iso.now()
        val (sw, ne) = b
        val tooBig = ne.lat - sw.lat > 0.12 || ne.lon - sw.lon > 0.2 || zoom < 11.5
        if (tooBig) { _dots.value = stopDots(); return }
        val moved = segmentsBox?.let { (a, c) -> sw.lat < a.lat || sw.lon < a.lon || ne.lat > c.lat || ne.lon > c.lon } ?: true
        if (moved || now - segmentsAt > 60) {
            val pad = 0.3
            val dLat = (ne.lat - sw.lat) * pad; val dLon = (ne.lon - sw.lon) * pad
            val a = GeoPoint(sw.lat - dLat, sw.lon - dLon); val c = GeoPoint(ne.lat + dLat, ne.lon + dLon)
            val got = Transit.vehicles(a, c, back = 60.0, ahead = 240.0)
            if (got.isNotEmpty() || segments.isEmpty()) { segments = got; segmentsAt = now; segmentsBox = a to c }
        }
        // (Berlin, 0.24.0) a map of Germany with only German trips in it: in neither feed, so no download (`LiveNeed`); its
        // trains go by their times
        val centre = GeoPoint((sw.lat + ne.lat) / 2, (sw.lon + ne.lon) / 2)
        val skip = realPositions && nl.haltewekker.live.LiveNeed.skipFeeds(centre,
            segments.distinctBy { it.tripId }.map { nl.haltewekker.live.LiveNeed.Asked(it.tripId, nl.haltewekker.live.LiveNeed.pathStops(listOf(it.path))) })
        val buses = if (realPositions && !skip) LiveFeeds.busFixes() else emptyMap()
        val trains = if (realPositions && !skip) LiveFeeds.trainFixes() else emptyMap()
        place(buses, trains, sw, ne)
    }

    /** Between fetches, the vehicles move on along their roads by their times (cheap: no network). */
    fun moveOn() {
        val b = box ?: return
        place(LiveFeeds.buses.fixes, LiveFeeds.trains, b.first, b.second)
    }

    private fun place(buses: Map<String, nl.haltewekker.live.GPSFix>, trains: Map<Int, nl.haltewekker.live.GPSFix>, sw: GeoPoint, ne: GeoPoint) {
        val now = Iso.now()
        val out = ArrayList<MapDot>()
        // (0.19.9) what the dock's "On the 306 now?" and its short list read (`NearVehicles`): each one, where, its next stop
        val near = ArrayList<Triple<nl.haltewekker.travel.BoardAsk.Vehicle, GeoPoint, String>>()
        // (A8.1) the one you wait for or ride is drawn on its own (`focus`), once
        val own = _focus.value?.ride
        val ownTrain = own?.takeIf { it.isTrain }?.let { RealPositions.trainNumber(it.num) }
        for ((_, segs) in segments.groupBy { it.tripId }) {
            if (own != null && segs.first().tripId == own.tripId) continue
            val s = segs.firstOrNull { it.position(now) != null } ?: segs.first()
            // trains: NS's own positions below; (Berlin, 0.24.0, B11) a German rail ride (RE, ICE, night train) has none, so
            // it is drawn by its times here, as a bus, whatever NS has (and can be offered by the dock)
            val germanRail = nl.haltewekker.live.LiveNeed.germanRail(s.isTrain && RealPositions.isRail(s.mode), s.position(now))
            if (s.isTrain && RealPositions.isRail(s.mode) && !germanRail) continue
            val fix = RealPositions.usable(buses, s.tripId, now)
            val p = fix?.point ?: s.position(now) ?: continue
            if (p.lat < sw.lat || p.lat > ne.lat || p.lon < sw.lon || p.lon > ne.lon) continue
            out.add(MapDot(s.tripId, p, Tokens.light.kind(s.kind).toArgb(), if (germanRail) TransitParse.trainLabel(s.line) else s.line))
            near.add(Triple(nl.haltewekker.travel.BoardAsk.Vehicle(s.tripId, s.line, s.isTrain), p, s.toName))
        }
        val distinct = out.distinctBy { it.id }.toMutableList()
        if (trains.isNotEmpty()) {
            for ((n, f) in trains) {
                if (now - f.at > RealPositions.FRESH || n == ownTrain) continue
                if (f.lat < sw.lat || f.lat > ne.lat || f.lon < sw.lon || f.lon > ne.lon) continue
                val kind = VehicleKind.of("RAIL", f.type ?: "", true)
                distinct.add(MapDot("ns$n", f.point, Tokens.light.kind(kind).toArgb(), f.type?.take(3) ?: "NS"))
                near.add(Triple(nl.haltewekker.travel.BoardAsk.Vehicle("ns$n", f.type?.take(3) ?: "", true), f.point, ""))
            }
        } else {
            // no NS positions: trains by their times
            for (s in segments) if (s.isTrain && RealPositions.isRail(s.mode) && s.tripId != own?.tripId) {
                val p = s.position(now) ?: continue
                if (p.lat < sw.lat || p.lat > ne.lat || p.lon < sw.lon || p.lon > ne.lon) continue
                if (distinct.none { it.id == s.tripId }) {
                    distinct.add(MapDot(s.tripId, p, Tokens.light.kind(s.kind).toArgb(), TransitParse.trainLabel(s.line)))
                    near.add(Triple(nl.haltewekker.travel.BoardAsk.Vehicle(s.tripId, s.line, true), p, s.toName))
                }
            }
        }
        _dots.value = stopDots() + distinct.take(300)
        publishNear(near, now)
    }

    /** (0.19.9) The vehicles around you with how far each is (the one you wait for where it's drawn), for the dock. */
    private fun publishNear(near: List<Triple<nl.haltewekker.travel.BoardAsk.Vehicle, GeoPoint, String>>, now: Double) {
        val me = here.value ?: return
        val f = _focus.value
        val all = near + listOfNotNull(f?.placed?.point?.let { Triple(nl.haltewekker.travel.BoardAsk.Vehicle(f.ride.tripId, f.ride.line, f.ride.isTrain, f.ride.headsign), it, "") })
        val list = all.map { (v, p, _) -> v.copy(metres = Geo.metres(me, p)) }
        val stops = all.filter { it.third.isNotEmpty() }.associate { it.first.tripId to it.third }
        NearVehicles.set(NearVehicles.Seen(list, stops, moving(now), now))
    }

    // MARK: (A8.1, iOS 0.40.3 `RealFirst`) the bus or train you wait for or ride, where it really is

    /** The vehicle you wait for (the next trip's first ride) or ride, placed; its stop for the pin. */
    data class Focus(val ride: nl.haltewekker.data.Ride, val placed: nl.haltewekker.live.WaitVehicle.Placed, val color: Int,
                     val label: String, val stop: GeoPoint?, val onBoard: Boolean,
                     /** (0.21.18) why it has no live position (`LiveReason`), while it isn't drawn by its own GPS */
                     val reason: String? = null)
    private val reasons = HashMap<String, nl.haltewekker.live.LiveReason?>()
    private val _focus = MutableStateFlow<Focus?>(null)
    val focus: StateFlow<Focus?> = _focus
    private val placer = nl.haltewekker.live.WaitVehicle()
    private var focusTrip: TransitParse.LiveTrip? = null
    private var focusTripId: String? = null
    private var focusTripAt = 0.0
    /** Your phone's last fix, for drawing the vehicle you're on where you are. */
    @Volatile var meFix: nl.haltewekker.live.WaitVehicle.Me? = null

    /** The ride it follows: the vehicle of the ride running (on board), else the next trip's first ride (leaving within an hour). */
    private fun focusRide(now: Double): Pair<nl.haltewekker.data.Ride, Boolean>? {
        val r = nl.haltewekker.ride.RideStore.state.value
        if (r != null) {
            val leg = r.leg ?: return null
            val id = r.vehicleTripId ?: return null
            return leg.copy(tripId = id, line = r.vehicleLine ?: leg.line) to (r.vehicleSource != nl.haltewekker.ride.VehicleSource.NONE)
        }
        // (0.21.17) the trip in the dock first: the one it watches is the one followed (`FocusPick`)
        val dk = nl.haltewekker.ui.TripDockStore.docked.value?.takeIf { !it.planned }?.trip?.first?.takeIf { it.fromId != "onboard" }
        val f = FocusPick.waitingFor(dk, _next.value.firstOrNull()?.first, { it.departure }, { it.cancelled }, now) ?: return null
        return f to false
    }

    /** Its whole trip (`/v5/trip`) every 30 s while it's shown, not only the map's pieces of it. */
    suspend fun refreshFocus(realPositions: Boolean = true) {
        val now = Iso.now()
        val (ride, _) = focusRide(now) ?: run { focusTrip = null; focusTripId = null; _focus.value = null; return }
        // (0.21.17) its positions whatever the map's zoom (the map's own vehicles fetch them only zoomed in); each feed
        // at most every 30 s with its ETag, as before
        val pm = getApplication<Application>().getSystemService(android.content.Context.POWER_SERVICE) as? android.os.PowerManager
        // (Berlin, 0.24.0) a ride in Germany is in neither feed: no download
        if (FocusPick.fetchFeed(realPositions, true, pm?.isPowerSaveMode == true) &&
            !nl.haltewekker.live.LiveNeed.skipFeeds(null, listOf(nl.haltewekker.live.LiveNeed.Asked(ride.tripId, nl.haltewekker.live.LiveNeed.stops(ride))))) {
            if (ride.isTrain) LiveFeeds.trainFixes() else LiveFeeds.busFixes()
        }
        if (ride.tripId == focusTripId && now - focusTripAt < 30) return
        val t = Transit.trip(ride.tripId, maxAge = 25.0)
        if (t != null || ride.tripId != focusTripId) { focusTrip = t; focusTripId = ride.tripId; focusTripAt = now }
    }

    /** Placed again (every second or two, no network): its own fix from the last feeds, gliding. */
    fun stepFocus(realPositions: Boolean, estimated: Boolean) {
        val now = Iso.now()
        val (ride, onBoard) = focusRide(now) ?: run { _focus.value = null; return }
        val t = focusTrip?.takeIf { focusTripId == ride.tripId } ?: run { _focus.value = null; return }
        val train = ride.isTrain || RealPositions.isRail(t.mode)
        var feed = "ovapi"
        val gps = if (!realPositions) null else if (train) {
            feed = "ns"
            val n = RealPositions.trainNumber(ride.num.ifEmpty { t.num })
            // (Berlin, 0.24.0) never a Dutch train's position on a ride in Germany (its number is an NS number too); only
            // that veto here, so Dutch and Belgian rides keep today's answer
            n?.let { LiveFeeds.trains[it] }?.takeIf { now - it.at <= RealPositions.FRESH }
                ?.takeIf { !nl.haltewekker.core.Country.onlyGermany(nl.haltewekker.live.LiveNeed.stops(ride)) }
        } else RealPositions.usable(LiveFeeds.buses.fixes, ride.tripId, now)
        val mine = if (onBoard) null else nl.haltewekker.live.WaitVehicle.mine(t, ride.from, ride.fromStop)
        val placed = placer.place(t, ride.tripId, ride.line, train, mine, if (onBoard) null else ride.departure, focusTripAt, now, gps, feed,
            if (onBoard) meFix else null, estimated) {
                RealPositions.noGPSReason(realPositions, ride.tripId, if (train) RealPositions.trainNumber(ride.num.ifEmpty { t.num }) else null,
                    LiveFeeds.buses.fixes, LiveFeeds.trains, now, nl.haltewekker.live.LiveNeed.stops(ride))
            }
        val label = if (train) TransitParse.trainLabel(ride.name.ifEmpty { ride.line }) else ride.line
        val why = if (onBoard) null else reason(ride, t, train, placed.shown.source, realPositions, now, mine == 0)
        _focus.value = Focus(ride, placed, Tokens.light.kind(ride.kind).toArgb(), label, if (onBoard) null else (ride.from ?: mine?.let { t.stops[it].point }), onBoard,
            why?.text(train))
    }

    /** (0.21.18) Why it has no live position (nil: drawn by its own GPS), logged each time it changes. */
    private fun reason(ride: nl.haltewekker.data.Ride, t: TransitParse.LiveTrip, train: Boolean, src: nl.haltewekker.live.RealFirst.Source,
                       realPositions: Boolean, now: Double, firstIsMine: Boolean = false): nl.haltewekker.live.LiveReason? {
        val live = src == nl.haltewekker.live.RealFirst.Source.GPS || src == nl.haltewekker.live.RealFirst.Source.ON_BOARD
        val why = if (live) null else {
            val pm = getApplication<Application>().getSystemService(android.content.Context.POWER_SERVICE) as? android.os.PowerManager
            val key = RealPositions.key(ride.tripId)
            val rail = train && key == null
            // (Berlin, 0.24.0) a German train is in no feed: "Not a GPS train", never "No GPS from this train"
            val inFeed = nl.haltewekker.live.LiveNeed.inFeed(ride.tripId, train, nl.haltewekker.live.LiveNeed.stops(ride))
            val h = if (rail) LiveFeeds.trainHealth() else LiveFeeds.busHealth()
            val first = t.stops.firstOrNull()?.let { it.departure ?: it.arrival } ?: RealPositions.startTime(ride.tripId)?.first
            nl.haltewekker.live.LiveReason.pick(nl.haltewekker.live.LiveReason.Input(realPositions && pm?.isPowerSaveMode != true, inFeed,
                h.failures, h.okAt?.let { now - it }, h.feedAt?.let { now - it }, first, now,
                // (0.21.24) it starts at your stop: by its whole trip, else its first departure is the one you take here
                firstIsMine || (first != null && kotlin.math.abs(first - ride.departure) < 60)))
        }
        if (reasons[ride.tripId] != why || !reasons.containsKey(ride.tripId)) {
            if (reasons.size > 50) reasons.clear()
            reasons[ride.tripId] = why
            nl.haltewekker.logs.FieldLog.match("live reason · ${ride.line}·${ride.tripId.takeLast(4)} · " +
                (why?.let { "${it.logText} · \"${it.text(train)}\"" } ?: "live again"))
        }
        return why
    }

    private fun stopDots(): List<MapDot> = _stops.value.map { MapDot("stop:${it.id}", GeoPoint(it.lat, it.lon), 0xFF5B636B.toInt(), "", "stop") }
}
