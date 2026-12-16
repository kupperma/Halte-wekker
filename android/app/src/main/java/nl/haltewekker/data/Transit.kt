package nl.haltewekker.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.withContext
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.core.obj
import nl.haltewekker.core.s
import java.util.concurrent.ConcurrentHashMap

/** Talks to Transitous (free, volunteer-run: keep requests light). The network half of iOS `Transit.swift`. */
object Transit {
    const val BASE = "https://api.transitous.org/api"

    @Volatile var lastTrouble: String? = null
        private set

    /** (0.10.0, iOS `Net.Polite.transitous`) a few at a time, a pause after a 429 (see `Polite`). */
    val polite = Polite()

    /** Transitous asked to slow down and the pause is on: background requests (the nearby stops) aren't sent. */
    val cooling: Boolean get() = polite.coolingLeft != null

    private suspend fun ask(path: String, params: List<Pair<String, String>>): String? = asked(path, params).text

    /** An answer's body (null: none), and whether the question failed (no place in time, a pause, no connection, a 429
     *  or a 5xx: `TripLoad.failed`), not an answer that said no (a 4xx). */
    private class Asked(val text: String?, val failed: Boolean)

    private suspend fun asked(path: String, params: List<Pair<String, String>>): Asked {
        val lane = kotlin.coroutines.coroutineContext[Polite.LaneElement]?.lane ?: Polite.Lane.URGENT
        // (0.21.2) an extra (Plan's other ways) is never the screen's trouble, and its 429 pauses nothing
        val extra = lane == Polite.Lane.EXTRA
        val placed = try { polite.enter(lane, 30.0) } catch (_: Polite.Refused) {
            if (!extra) lastTrouble = "The trip planner asked to slow down (cooling down)"
            nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET, "$path · ${Polite.COOLING_NOTE}")
            return Asked(null, true)
        }
        if (!placed) { if (!extra) lastTrouble = "The trip planner is busy (no answer in time)"; return Asked(null, true) }
        val sent = polite.sending()
        val a = try { Net.get(BASE + path, params) } finally { polite.exit(lane) }
        if (a.status == 429) {
            if (!extra) polite.slowDown(a.retryAfter, sent)
            nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET, "$path · 429 · " + (if (extra) "extra, no pause" else "paused ${Math.round(polite.coolingLeft ?: 0.0)} s"))
        } else if (a.status in 200..399) polite.answered()
        // (0.21.2) said without a vendor's name: it's what the screen shows
        if (!extra) lastTrouble = when {
            a.status == -1 -> "No connection to the trip planner"
            a.status == 429 -> "The trip planner asked to slow down (HTTP 429)"
            a.status >= 500 -> "The trip planner had a problem (HTTP ${a.status})"
            a.status >= 400 -> "The trip planner said no (HTTP ${a.status})"
            else -> null
        }
        return Asked(if (a.ok) a.text else null, a.status == -1 || a.status == 429 || a.status >= 500)
    }

    /** The same question asked to the minute within 45 s gets the same answer (iOS `PlanMemo`). */
    private class Kept(val at: Double, val trips: List<DoorTrip>)
    private val plans = ConcurrentHashMap<String, Kept>()

    /** `detailed` false (0.10.9, iOS 0.42.12): without the legs' shapes (`detailedLegs=false`, half the bytes), for a ride's
     *  own plans that never draw them. */
    suspend fun plan(from: String, to: String, at: Double, count: Int = 5, maxTransfers: Int = 4, arriveBy: Boolean = false, detailed: Boolean = true): List<DoorTrip> =
        withContext(Dispatchers.Default) { planHere(from, to, at, count, maxTransfers, arriveBy, detailed).trips }

    /** (0.21.2, iOS 0.54.2 `planChecked`) `plan`, and whether it failed (`TripLoad.failed`), so Plan can try once more. */
    class Checked(val trips: List<DoorTrip>, val failed: Boolean)

    suspend fun planChecked(from: String, to: String, at: Double, count: Int = 5, maxTransfers: Int = 4, arriveBy: Boolean = false): Checked =
        withContext(Dispatchers.Default) { planHere(from, to, at, count, maxTransfers, arriveBy, true) }

    private suspend fun planHere(from: String, to: String, at: Double, count: Int, maxTransfers: Int, arriveBy: Boolean, detailed: Boolean): Checked {
        val minute = Math.floor(at / 60) * 60
        // (A6, iOS 0.34) your walking speed, when it's learned and clearly not the planner's own
        val walk = nl.haltewekker.travel.HabitStore.pedestrianSpeed()
        val key = "$from>$to@$minute|$count|$maxTransfers|$arriveBy|$walk|$detailed"
        val now = Iso.now()
        plans[key]?.let { if (now - it.at < 45) return Checked(it.trips, false) }
        val q = mutableListOf("fromPlace" to from, "toPlace" to to, "numItineraries" to "$count", "maxTransfers" to "$maxTransfers",
            "time" to Iso.format(minute), "detailedTransfers" to "false")
        if (arriveBy) q.add("arriveBy" to "true")
        if (!detailed) q.add("detailedLegs" to "false")
        walk?.let { q.add("pedestrianSpeed" to String.format(java.util.Locale.ROOT, "%.1f", it)) }
        val a = asked("/v5/plan", q)
        val parsed = a.text?.let(TransitParse::parsePlan) ?: return Checked(emptyList(), nl.haltewekker.travel.TripLoad.failed(0, if (a.failed) 1 else 0))
        // (0.21.29, iOS 0.54.27) to School: off at your own stop when its bus calls there (`MyStop`)
        val trips = myStopAlight(parsed, to, arriveBy, minute)
        if (trips.isNotEmpty()) {
            if (plans.size > 80) plans.clear()
            plans[key] = Kept(now, trips)
        }
        return Checked(trips, false)
    }

    /** (0.20.2, iOS 0.53.2 `lineEnds`) Where the lines at a stop go from `at`: each departure's line and last stop (`TripVariety.vias`). */
    suspend fun lineEnds(stopId: String, at: Double, n: Int = 30): List<nl.haltewekker.travel.TripVariety.Departure> = withContext(Dispatchers.Default) {
        val body = ask("/v6/stoptimes", listOf("stopId" to stopId, "time" to Iso.format(Math.floor(at / 60) * 60), "n" to "$n")) ?: return@withContext emptyList()
        TransitParse.parseLineEnds(body)
    }

    /**
     * (0.20.2, iOS 0.53.2 `planVia`) The planner's ways by way of a stop: another line's corridor its own answer leaves
     * out (the 306 via Den Bosch next to the 305 via Eindhoven). The same question within 45 s gets the same answer.
     */
    suspend fun planVia(from: String, to: String, via: String, at: Double, count: Int = 4, maxTransfers: Int = 4, arriveBy: Boolean = false): List<DoorTrip> =
        withContext(Dispatchers.Default) {
            val minute = Math.floor(at / 60) * 60
            val walk = nl.haltewekker.travel.HabitStore.pedestrianSpeed()
            val key = "$from>$to|via $via@$minute|$count|$maxTransfers|$arriveBy|$walk"
            val now = Iso.now()
            plans[key]?.let { if (now - it.at < 45) return@withContext it.trips }
            val q = mutableListOf("fromPlace" to from, "toPlace" to to, "via" to via, "numItineraries" to "$count", "maxTransfers" to "$maxTransfers",
                "time" to Iso.format(minute), "detailedTransfers" to "false", "detailedLegs" to "false")
            if (arriveBy) q.add("arriveBy" to "true")
            walk?.let { q.add("pedestrianSpeed" to String.format(java.util.Locale.ROOT, "%.1f", it)) }
            val trips = ask("/v5/plan", q)?.let(TransitParse::parsePlan)?.let { myStopAlight(it, to, arriveBy, minute) } ?: return@withContext emptyList()
            if (trips.isNotEmpty()) {
                if (plans.size > 80) plans.clear()
                plans[key] = Kept(now, trips)
            }
            trips
        }

    /**
     * (0.21.29, iOS 0.54.27 `myStopAlight`) The ways to School with their last bus got off at your own stop (Settings ›
     * School & mornings › My stop, `MyStop`) when it calls there after you got on and that gets you to School at most
     * 2 min later (arriving by a time: not after it). Only where you get off changes: the same buses. The first 6 ways,
     * their trips asked all at once (3 s at most each). No stop of your own, or not to School: as they were.
     */
    private suspend fun myStopAlight(trips: List<DoorTrip>, to: String, arriveBy: Boolean, at: Double): List<DoorTrip> {
        val m = MyStopNow.target ?: return trips
        if (trips.isEmpty() || m.planId != to) return trips
        val speed = nl.haltewekker.travel.HabitStore.pedestrianSpeed() ?: WalkFirst.PLANNER_SPEED
        val latest = if (arriveBy) at else null
        val look = trips.indices.take(6).filter { k ->
            val r = trips[k].last
            !r.isTrain && r.fromId != "onboard" && r.tripId.isNotEmpty() && !MyStop.isMine("", r.toStop, r.to ?: GeoPoint(0.0, 0.0), m.stop)
        }
        if (look.isEmpty()) return trips
        val found = coroutineScope {
            look.map { k ->
                async {
                    val stops = try { withTimeoutOrNull(3000) { trip(trips[k].last.tripId, 60.0)?.stops } } catch (_: Exception) { null }
                    stops?.let { MyStop.apply(trips[k], it, m.stop, m.place, speed, latest) }?.let { k to it }
                }
            }.awaitAll().filterNotNull()
        }
        if (found.isEmpty()) return trips
        val out = trips.toMutableList()
        for ((k, t) in found) out[k] = t
        val (k0, t0) = found.first()
        nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET,
            MyStop.switchLine(t0.last.toStop, t0.walkAfter, trips[k0].last.toStop) + if (found.size > 1) " (${found.size} ways)" else "")
        return out
    }

    /** (0.10.0, iOS `Transit.planPage`) one page of a plan, its next page's cursor and its size; `failed`: no answer. */
    class Page(val trips: List<DoorTrip>, val cursor: String?, val bytes: Int, val failed: Boolean)

    /**
     * The nearby stops' plan (iOS 0.42.2): 8 itineraries (12 at most) in the next hour, 3 transfers at most, the walk
     * to the first stop up to `preTransit` seconds (0: the planner's own), without transfer details; your walking speed
     * once learned. `cursor`: the next page of an earlier one.
     */
    suspend fun planPage(from: String, to: String, at: Double, preTransit: Int, cursor: String?, count: Int = nl.haltewekker.travel.Nearby.ITINERARIES): Page =
        withContext(Dispatchers.Default) {
            val walk = nl.haltewekker.travel.HabitStore.pedestrianSpeed()
            val q = mutableListOf("fromPlace" to from, "toPlace" to to, "numItineraries" to "$count",
                "maxItineraries" to "${nl.haltewekker.travel.Nearby.MAX_ITINERARIES}", "searchWindow" to "${nl.haltewekker.travel.Nearby.SEARCH_WINDOW}",
                "maxTransfers" to "3", "time" to Iso.format(Math.floor(at / 60) * 60), "detailedTransfers" to "false")
            if (preTransit > 0) q.add("maxPreTransitTime" to "$preTransit")
            if (cursor != null) q.add("pageCursor" to cursor)
            walk?.let { q.add("pedestrianSpeed" to String.format(java.util.Locale.ROOT, "%.1f", it)) }
            val body = ask("/v5/plan", q) ?: return@withContext Page(emptyList(), null, 0, true)
            val next = TransitParse.json(body).obj?.s("nextPageCursor")
            Page(TransitParse.parsePlan(body), next, body.length, false)
        }

    /** Trips from a spot to a place, soonest first, without the ones a later trip beats. */
    suspend fun tripsFrom(here: GeoPoint, to: String, keep: Int = 5, homeStops: List<NearStop> = emptyList(), home: GeoPoint? = null): List<DoorTrip> {
        val now = Iso.now()
        // (iOS 0.42.8) from 15 minutes back: a late train or bus whose timetable time has passed is in the answer
        val all = plan("${here.lat},${here.lon}", to, LiveKeep.askAt(now, true), count = LiveKeep.count(5, true))
        val speed = nl.haltewekker.travel.HabitStore.pedestrianSpeed() ?: WalkFirst.PLANNER_SPEED
        val kept = TransitParse.keepUseful(all, now, keep, here, speed, log = { nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET, it) },
            tight = nl.haltewekker.travel.HabitStore::tight)
        // (iOS 0.42.13) home: off at your own home stop when the last ride calls there
        if (home == null || homeStops.isEmpty()) return kept
        val own = homeStops.map { HomeAlight.Own(it.id, GeoPoint(it.lat, it.lon)) }
        return kept.mapIndexed { i, t ->
            if (i >= 4 || t.last.fromId == "onboard") return@mapIndexed t
            val stops = try { trip(t.last.tripId)?.stops } catch (_: Exception) { null } ?: return@mapIndexed t
            HomeAlight.apply(t, stops, own, home, speed)?.also {
                nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET, "home · off at ${it.last.toStop} (your stop) instead of ${t.last.toStop}")
            } ?: t
        }
    }

    // (iOS 0.42.8) the train station you're at (within 350 m), ten minutes per spot of about 200 m; its live board 45 s
    private val stationsAt = ConcurrentHashMap<String, Pair<Double, NearStop?>>()
    private val nsBoards = ConcurrentHashMap<String, Pair<Double, List<NSLiveMerge.Dep>>>()

    suspend fun stationAt(here: GeoPoint): NearStop? {
        val key = "${Math.round(here.lat * 500)},${Math.round(here.lon * 300)}"
        val now = Iso.now()
        stationsAt[key]?.takeIf { now - it.first < 600 }?.let { return it.second }
        val got = nearStops(here) ?: return null
        val st = got.firstOrNull { it.rail && it.meters < 350 }
        if (stationsAt.size > 50) stationsAt.clear()
        stationsAt[key] = now to st
        return st
    }

    /** (travel S8b, live-13) The board with when it was fetched: a failed fetch gives the last one with its own age (up to
     *  `TC.Time.LAST_LIVE`), never stamped now. */
    private suspend fun nsBoard(code: String): Pair<Double, List<NSLiveMerge.Dep>>? {
        val now = Iso.now()
        nsBoards[code]?.takeIf { now - it.first < 45 }?.let { return it }
        val be = nl.haltewekker.core.Country.liveboardParams(code)
        val list = if (be != null) {
            val a = Net.get(nl.haltewekker.friends.FriendRelay.BASE + "/be/liveboard", be)
            if (a.status == 200) IRail.departures(a.text)?.map { NSLiveMerge.Dep(it.num, it.planned, it.actual) } else null
        } else {
            val a = Net.get(nl.haltewekker.friends.FriendRelay.BASE + "/ns/departures", listOf("station" to code))
            if (a.status == 200) NSLiveMerge.parse(a.text) else null
        } ?: return nsBoards[code]?.takeIf { now - it.first <= nl.haltewekker.travelcore.Time.LAST_LIVE }
        if (nsBoards.size > 20) nsBoards.clear()
        nsBoards[code] = now to list
        return now to list
    }

    /**
     * (iOS 0.42.8 `nsLive`) Fastest trip's ways at a station with NS's live times (iRail's in Belgium), by train
     * number: a late train is moved to its live time, and a way whose changes it no longer makes goes. `answered`: when
     * the ways' question went (travel S8b: a board fetched before it is not laid over a train already live in the answer).
     */
    suspend fun nsLive(c: android.content.Context, trips: List<DoorTrip>, here: GeoPoint?, answered: Double? = null): List<DoorTrip> {
        if (here == null || trips.none { it.first.isTrain && it.first.num.isNotEmpty() }) return trips
        val st = try { stationAt(here) } catch (_: Exception) { null } ?: return trips
        val code = nl.haltewekker.friends.NSCodes.get(c).railCode(st.id, st.name, st.lat, st.lon) ?: return trips
        val (boardAt, board) = try { nsBoard(code) } catch (_: Exception) { null } ?: return trips
        val ways = trips.map { t ->
            NSLiveMerge.Way(t.start, t.end, t.rides.map { r ->
                NSLiveMerge.Leg(r.tripId, r.num, r.isTrain, r.departure, r.scheduledDeparture, r.arrival, r.scheduledArrival, r.live, r.toStop, r.walkBefore)
            })
        }
        val out = NSLiveMerge.apply(ways, board, Iso.now(), boardAsOf = boardAt, answered = answered)
        var moved = 0
        val kept = trips.zip(out).mapNotNull { (t, w) ->
            if (w == null) return@mapNotNull null
            if (w.legs.zip(t.rides).none { (l, r) -> l.departure != r.departure || l.arrival != r.arrival }) return@mapNotNull t
            moved++
            DoorTrip(t.rides.zip(w.legs).map { (r, l) -> r.copy(departure = l.departure, arrival = l.arrival, live = l.live) }, w.start, w.end)
        }
        if (moved > 0 || kept.size < trips.size) nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET,
            "ns live · ${st.name}: $moved moved, ${trips.size - kept.size} gone (missed changes)")
        return kept
    }

    /** (0.21.4) The bundled schools' names (`App` sets it), to write out a short one in a search ("KW1C" → "Koning Willem I College"). */
    @Volatile var schoolAliases: () -> List<List<String>> = { emptyList() }
    /** (0.21.4) Your home, for a search's "nearest first" when where you are isn't known (`App` sets it). */
    @Volatile var homeSpot: () -> GeoPoint? = { null }

    /**
     * Search for an address, a named place, a stop or a station. (0.21.4, iOS `Transit.searchPlaces` 0.54.4) What's typed
     * and, for a school's short name, its full name too ("KW1C Veghel"); then `PlaceSearchCore`: every place of that
     * name (never one per name), nearest to `near` first and one per town first, a town in the search narrowing them, at
     * most 8, each with its town ("Veghel", not "Meierijstad") and street when known (`withStreets` for the rest).
     */
    suspend fun findPlaces(text: String, near: GeoPoint?): List<PlaceHit> = coroutineScope {
        val near = near ?: homeSpot()          // (near you, else near your home)
        val aliases = schoolAliases()
        val asks = nl.haltewekker.core.PlaceSearchCore.queries(text, aliases)
        val answers = asks.map { a ->
            async {
                val q = mutableListOf("text" to a, "numResults" to "20")
                near?.let { q.add("place" to "${it.lat},${it.lon}") }
                ask("/v1/geocode", q)?.let { TransitParse.parseCandidates(it) } ?: emptyList()
            }
        }.awaitAll()
        val ranked = nl.haltewekker.core.PlaceSearchCore.rank(text, answers.flatten(), near, aliases)
        // (the streets already known; `withStreets` asks for the rest once the list is on screen)
        ranked.map { PlaceHit(it.id, it.name, it.town, it.lat, it.lon, it.kind, it.street.ifEmpty { streets[streetKey(it.lat, it.lon)] ?: "" }) }
    }

    /**
     * (0.21.4) The places of a list that have no street yet, with one: a reverse search each (at most 6), in the
     * background lane and asked after the list is on screen, so it never holds up the search or a plan.
     */
    suspend fun withStreets(hits: List<PlaceHit>): List<PlaceHit> = coroutineScope {
        val c = hits.map { nl.haltewekker.core.PlaceSearchCore.Candidate(it.id, it.name, it.town, "", it.street, it.lat, it.lon, it.kind) }
        val need = nl.haltewekker.core.PlaceSearchCore.needStreet(c)
        if (need.isEmpty()) return@coroutineScope hits
        val got = withContext(Polite.Background) { need.map { i -> async { i to streetAt(hits[i].lat, hits[i].lon) } }.awaitAll() }.toMap()
        hits.mapIndexed { i, h -> got[i]?.let { h.copy(street = it) } ?: h }
    }

    private fun streetKey(lat: Double, lon: Double) = String.format(java.util.Locale.ROOT, "%.5f,%.5f", lat, lon)

    /** (0.21.4) Streets by spot ("" when none is near): a place's street doesn't change; one reverse search per place. */
    private val streets = ConcurrentHashMap<String, String>()

    /** The street at a spot (Transitous's reverse search, within 150 m), or null. */
    private suspend fun streetAt(lat: Double, lon: Double): String? {
        val key = streetKey(lat, lon)
        streets[key]?.let { return it.ifEmpty { null } }
        val body = ask("/v1/reverse-geocode", listOf("place" to "$lat,$lon")) ?: return null
        val s = nl.haltewekker.core.PlaceSearchCore.streetNear(TransitParse.parseCandidates(body), lat, lon) ?: ""
        if (streets.size > 300) streets.clear()
        streets[key] = s
        return s.ifEmpty { null }
    }

    private fun box(c: GeoPoint, dLat: Double, dLon: Double) =
        listOf("min" to "${c.lat - dLat},${c.lon - dLon}", "max" to "${c.lat + dLat},${c.lon + dLon}")

    /**
     * The stops within about 1.3 km, nearest first (null: no answer). (0.23.1, power P2 and-net-L19) Asked around the
     * middle of your ~150 m square and kept an hour per square (stops don't move); nearest first from where you are.
     */
    suspend fun nearStops(c: GeoPoint): List<NearStop>? {
        val (cell, mid) = nl.haltewekker.core.PowerKeep.cell(c)
        val now = Iso.now()
        val text = nearKept[cell]?.takeIf { nl.haltewekker.core.PowerKeep.fresh(now - it.first, nl.haltewekker.core.PowerKeep.NEAR_STOPS) }?.second
            ?: ask("/v1/map/stops", box(mid, 0.012, 0.019))?.also { if (nearKept.size > 30) nearKept.clear(); nearKept[cell] = now to it }
            ?: return null
        return TransitParse.parseNearStops(text, c)
    }
    private val nearKept = ConcurrentHashMap<String, Pair<Double, String>>()

    /** The setup's home stops: one per stop area or name, nearest first. */
    suspend fun stopChoices(c: GeoPoint): List<NearStop>? = ask("/v1/map/stops", box(c, 0.008, 0.012))?.let { TransitParse.stopChoices(it, c) }

    /**
     * The departure boards of stops, soonest first. (0.23.1, power P2 and-net-L19) A stop's board answered under `keep` s
     * ago ([PowerKeep.BOARD]: 25 s) is handed out again, kept per stop with how many departures it asked for; an ask for as
     * many or fewer gets its soonest ones ([PowerKeep.board]), so the home, Nearby, FromStop and the school checks share
     * it. The ride's change board and the look after leaving a place pass 0 (asked as before). A failed ask is not kept.
     */
    suspend fun board(stopIds: List<String>, n: Int = 20, keep: Double = nl.haltewekker.core.PowerKeep.BOARD): List<BoardDeparture> = withContext(Dispatchers.Default) {
        stopIds.distinct().map { id ->
            async {
                val now = Iso.now()
                nl.haltewekker.core.PowerKeep.board(boardKept[id], n, now, keep)
                    ?: ask("/v6/stoptimes", listOf("stopId" to id, "n" to "$n"))?.let { TransitParse.parseStopTimes(it, id) }
                        ?.also { if (boardKept.size > 60) boardKept.clear(); boardKept[id] = nl.haltewekker.core.PowerKeep.Kept(now, n, it) }
                    ?: emptyList()
            }
        }.awaitAll().flatten().sortedBy { it.time }
    }
    private val boardKept = ConcurrentHashMap<String, nl.haltewekker.core.PowerKeep.Kept<BoardDeparture>>()

    /** (0.13.1, iOS 0.46.1) At a change: the station of `stopId`'s board with next stops, the ones that get to the next leg's stop. */
    suspend fun reachBoard(stopId: String, from: Double, n: Int, toIds: List<String>, to: GeoPoint): List<nl.haltewekker.ride.ChangeChoices.Option> =
        withContext(Dispatchers.Default) {
            ask("/v6/stoptimes", listOf("stopId" to stopId, "n" to "$n", "time" to Iso.format(from), "fetchStops" to "true"))
                ?.let { TransitParse.parseReach(it, stopId, toIds, to) } ?: emptyList()
        }

    /** Vehicles running in a box now and in the next minutes (the live map; matching). */
    suspend fun vehicles(min: GeoPoint, max: GeoPoint, back: Double = 60.0, ahead: Double = 240.0, allTrips: Boolean = false): List<VehicleSegment> =
        withContext(Dispatchers.Default) {
        val now = Iso.now()
        val q = listOf("min" to "${min.lat},${min.lon}", "max" to "${max.lat},${max.lon}",
            "startTime" to Iso.format(now - back), "endTime" to Iso.format(now + ahead), "zoom" to "15")
        ask("/v1/map/trips", q)?.let { TransitParse.parseMapTrips(it, allTrips) } ?: emptyList()
    }

    /**
     * (travel S1c, SPEC 3.4, live-7) A trip answer with its own age: `asOf` when it was fetched, `cached` when the ask
     * gave a kept answer instead of a new one (one younger than `maxAge`, or the old one when the ask failed), which
     * keeps the age it had: a stale kept answer is never stamped as fetched now.
     */
    data class Aged(val trip: TransitParse.LiveTrip, val asOf: Double, val cached: Boolean) {
        companion object {
            /**
             * The answer for one ask at `now` (pure): `kept` when it is younger than `maxAge`; else what `fetch` gets
             * (fetched now); else, when that fails, `kept` however old. A kept answer comes back `cached`, with its age.
             */
            inline fun of(kept: Aged?, now: Double, maxAge: Double, fetch: () -> TransitParse.LiveTrip?): Aged? {
                if (kept != null && now - kept.asOf < maxAge) return kept.copy(cached = true)
                val t = fetch() ?: return kept?.copy(cached = true)
                return Aged(t, now, false)
            }
        }
    }
    private val trips = ConcurrentHashMap<String, Aged>()
    /** (travel S1c, rule 11) The trips whose answer `IRail.overlay` patched: the ride's vehicle then has source irail. */
    private val overlaidTrips: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** One trip with its live times, remembered for `maxAge` seconds. */
    suspend fun trip(tripId: String, maxAge: Double = 20.0): TransitParse.LiveTrip? = withContext(Dispatchers.Default) { tripHere(tripId, maxAge)?.trip }

    /**
     * (travel S1c, SPEC 3.4, live-7) [trip] with the answer's own age: when it was fetched and whether it was a kept one
     * (`Aged`). The same asks and the same kept answers as [trip].
     */
    suspend fun tripAged(tripId: String, maxAge: Double = 20.0): Aged? = withContext(Dispatchers.Default) { tripHere(tripId, maxAge) }

    /**
     * (travel S1b, SPEC 3.4) When `t`, an answer [trip] gave for `tripId`, was fetched: its age for the travel core (a
     * kept answer, or the old one given when the ask failed, is older than the ask). Null when the kept answer is
     * another one by now. Reads the kept answers only; never asks.
     */
    fun tripAt(tripId: String, t: TransitParse.LiveTrip): Double? = trips[tripId]?.takeIf { it.trip === t }?.asOf

    /**
     * (travel S1b review, K15) The answer kept for `tripId` and when it was fetched, whatever its age: the trip a look
     * just asked for, read again without a new ask. Null when none is kept.
     */
    fun tripKept(tripId: String): Pair<TransitParse.LiveTrip, Double>? = trips[tripId]?.let { it.trip to it.asOf }

    /** (travel S1c, rule 11) `IRail.overlay` patched an answer of `tripId` (a Belgian train with iRail's times). Never asks. */
    fun overlaid(tripId: String): Boolean = tripId in overlaidTrips

    /**
     * (S1c review) Marks whether `tripId`'s newest fetched answer is iRail's overlay (`laid`): one that isn't (iRail had
     * nothing, or its ask failed) unmarks it, so the source follows the answer kept. Kept answers change nothing.
     */
    fun markOverlaid(tripId: String, laid: Boolean) {
        if (!laid) { overlaidTrips.remove(tripId); return }
        if (overlaidTrips.size >= 200) overlaidTrips.clear()
        overlaidTrips.add(tripId)
    }

    private suspend fun tripHere(tripId: String, maxAge: Double): Aged? {
        val now = Iso.now()
        var laid = false
        val a = Aged.of(trips[tripId], now, maxAge) {
            var body = ask("/v5/trip", listOf("tripId" to tripId))
            // (0.10.13, iOS 0.42.17) a train in Belgium: iRail's platforms, cancellations and (when Transitous has none)
            // live times laid over it (`IRail.overlay`)
            if (body != null) IRail.trainNumber(body)?.let { n -> IRail.vehicleParams(tripId, n) }?.let { p ->
                val v = Net.get(nl.haltewekker.friends.FriendRelay.BASE + "/be/vehicle", p)
                if (v.ok) IRail.overlay(body, v.text)?.let {
                    body = it
                    laid = true                                // (travel S1c) its source is irail
                }
            }
            body?.let(TransitParse::parseTrip)
        } ?: return null
        if (!a.cached) {
            if (trips.size > 50) trips.clear()
            trips[tripId] = a
            markOverlaid(tripId, laid)
        }
        return a
    }
}
