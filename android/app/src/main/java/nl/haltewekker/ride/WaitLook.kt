package nl.haltewekker.ride

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.Ride
import nl.haltewekker.data.Transit
import nl.haltewekker.data.TransitParse
import nl.haltewekker.live.LiveFeeds
import nl.haltewekker.live.LiveNeed
import nl.haltewekker.live.RealPositions
import nl.haltewekker.logs.FieldFormat
import nl.haltewekker.match.ChooseGPS
import nl.haltewekker.match.Fix
import nl.haltewekker.match.MapPiece
import nl.haltewekker.match.OnBoardRules
import nl.haltewekker.match.Ranked
import nl.haltewekker.match.TimedPiece
import nl.haltewekker.match.VehicleGPS
import nl.haltewekker.match.VehicleMatch
import nl.haltewekker.match.VehicleTrack

/**
 * (0.10.3, iOS 0.42.4 `GoStore.candidates` / `takesYouOn`) One look while Fastest trip watches: the vehicles running
 * around you (Transitous's live map), each with its own GPS when the open data has a fresh one, judged on your fixes
 * by the ported matcher; the 4 best as `WaitStart` judges them (by their own GPS or their times, how long that GPS has
 * been with you, the watched ride or its line) and, for those about as good as the best, whether they take you on
 * (their stops, kept 2 minutes per trip).
 */
class WaitLook {
    /**
     * `plannedGpsAge`: (0.10.23) the planned ride judged by its own GPS fix this old (null: not by its GPS).
     * (travel S2a, SPEC 4.6 rule 9) for the start gate, each one on its own evidence: `live`, the trips whose times are
     * live ones; `noOwnAge`, the trips whose GPS came from NS's train positions, stamped when fetched (live-14), so their
     * age is not their own and they are never E3.
     */
    data class Seen(val cands: List<WaitStart.Candidate>, val ranked: List<Ranked>, val lines: Map<String, String>, val trains: Map<String, Boolean>,
                    val plannedGpsAge: Double? = null, val live: Set<String> = emptySet(), val noOwnAge: Set<String> = emptySet())

    private val reach = HashMap<String, Triple<Boolean, Boolean, Double>>()
    private val numbers = HashMap<String, Int?>()
    private var runs: Map<String, WrongBus.Run> = emptyMap()
    val stops = HashMap<String, Pair<TransitParse.LiveTrip, Double>>()

    fun reset() { reach.clear(); runs = emptyMap(); stops.clear(); numbers.clear(); why = null }

    /** (0.10.20, iOS 0.42.25) Why the last look found nothing by the vehicles' own GPS, per source (`rough`). */
    var why: String? = null
        private set

    /**
     * `goal`: the destination (a vehicle heading there fits when none takes you on to your stops: `VehicleSpeed.heading`);
     * `kind`: over 130 km/h only a train (`VehicleSpeed.kind`); `trainLike`: at train speed, so NS's positions of every
     * train around you are asked for (not only the planned one's): you may be on another train than planned.
     */
    suspend fun look(fixes: List<Fix>, planned: Ride?, targets: List<GeoPoint>, now: Double, real: Boolean, close: Double,
                     goal: GeoPoint? = null, kind: VehicleSpeed.Kind = VehicleSpeed.Kind.ANY, trainLike: Boolean = false,
                     fast: Boolean = false): Seen {
        val none = Seen(emptyList(), emptyList(), emptyMap(), emptyMap())
        why = null
        val newest = fixes.maxByOrNull { it.t } ?: return none
        // (0.10.20, iOS 0.42.25) too few fixes under 150 m (in a train often 165 m or worse), but moving like a bus or
        // train by every fix: what moves with you by its own GPS (`MovingWith`)
        if (!VehicleMatch.enoughFixes(fixes)) return if (fast) rough(fixes, planned, targets, now, real, close, goal, kind) else none
        val c = newest.p
        val r = 0.02
        val segs = Transit.vehicles(GeoPoint(c.lat - r, c.lon - r * 1.6), GeoPoint(c.lat + r, c.lon + r * 1.6), back = 150.0, ahead = 90.0, allTrips = true)
        if (segs.isEmpty()) return none
        var tracks = VehicleTrack.group(segs.map { MapPiece(it.tripId, it.line, it.isTrain, it.realTime, TimedPiece(it.departure, it.arrival, it.path)) })
            .filter { VehicleSpeed.fits(kind, it.isTrain) }
        val ns = HashSet<String>()
        // (Berlin, 0.24.0) each trip with what is known of it (the planned ride's stops, else where its path runs): you and
        // every trip around you in Germany, nothing to fetch (`LiveNeed.skipFeeds`); a German one never takes an NS position
        val known = tracks.associate { t -> t.tripId to (if (planned != null && t.tripId == planned.tripId) LiveNeed.stops(planned) else LiveNeed.pathStops(t.pieces.map { it.path })) }
        if (real && !LiveNeed.skipFeeds(c, tracks.map { LiveNeed.Asked(it.tripId, known[it.tripId].orEmpty()) })) {
            val buses = try { LiveFeeds.busFixes() } catch (_: Exception) { emptyMap() }
            val wantTrains = planned?.isTrain == true || (trainLike && tracks.any { it.isTrain })
            val trainFixes = if (wantTrains) try { LiveFeeds.trainFixes() } catch (_: Exception) { emptyMap() } else emptyMap()
            val num = planned?.let { RealPositions.trainNumber(it.num) }
            // (0.10.17) any train around you by its number (its trip's, 4 at most a look), not only the planned one
            if (trainLike && trainFixes.isNotEmpty()) {
                for (t in tracks.filter { it.isTrain && it.tripId != planned?.tripId && !numbers.containsKey(it.tripId) }.take(4)) {
                    val lt = trip(t.tripId, now) ?: continue
                    if (numbers.size > 200) numbers.clear()
                    numbers[t.tripId] = lt.takeIf { RealPositions.isRail(it.mode) }?.let { RealPositions.trainNumber(it.num) }
                }
            }
            tracks = tracks.map { t ->
                val n: Int? = if (t.tripId == planned?.tripId) num else if (t.isTrain) numbers[t.tripId] else null
                val f = RealPositions.usable(buses, t.tripId, now, RealPositions.MATCH_FRESH)
                    ?: n?.let { k -> trainFixes[k]?.let { RealPositions.usable(it, t.tripId, now, RealPositions.MATCH_FRESH, known[t.tripId].orEmpty()) } }?.also { ns.add(t.tripId) }
                if (f != null) t.copy(gps = VehicleGPS(f)) else t
            }
        }
        val judged = VehicleMatch.judgeAll(fixes, tracks)
        runs = WrongBus.note(runs, judged.filter { ChooseGPS.passedByGPS(it) }.map { it.id }, now)
        // the matcher's order, no planned head start (`WaitStart` prefers the planned ride itself); with one by its own
        // GPS, a timetable-only one never comes before it
        var ranked = OnBoardRules.rank(judged, null)
        val byId = judged.associateBy { it.id }
        if (judged.any { ChooseGPS.passedByGPS(it) }) ranked = ranked.filter { rk -> byId[rk.id]?.let { !OnBoardRules.timetableOnly(it) } ?: false }
        val lines = tracks.associate { it.tripId to it.line }
        val trains = tracks.associate { it.tripId to it.isTrain }
        val plannedGps = planned?.let { p -> byId[p.tripId]?.evidence?.takeIf { it.gps }?.gpsAge }
        val live = tracks.filter { it.realTime }.map { it.tripId }.toSet()
        val top = ranked.firstOrNull() ?: return Seen(emptyList(), ranked, lines, trains, plannedGps, live, ns)
        val out = ArrayList<WaitStart.Candidate>()
        for (rk in ranked.take(4)) {
            val j = byId[rk.id]
            val line = lines[rk.id] ?: ""
            val train = trains[rk.id] ?: false
            val ev = j?.evidence
            val gpsAge = if (ev?.gps == true) ev.gpsAge else null
            val run = runs[rk.id]?.takeIf { now - it.last <= WrongBus.FRESH }
            val r = if (rk.cost <= top.cost + close) takesYouOn(rk.id, newest.p, targets, goal, now) else null
            out.add(WaitStart.Candidate(
                id = rk.id, label = FieldFormat.vehicle(line, rk.id, train), line = line, cost = rk.cost,
                gpsAge = gpsAge, gpsFor = run?.let { it.last - it.first },
                reaches = r?.first, toward = r?.second,
                planned = planned?.tripId == rk.id,
                plannedLine = planned != null && planned.isTrain == train && WaitStart.sameLine(planned.line, line),
                otherKind = planned != null && planned.isTrain != train))
        }
        return Seen(out, ranked, lines, trains, plannedGps, live, ns)
    }

    /**
     * (0.10.23, iOS 0.43.2 `onItsRoute`) Whether you move along the planned bus's stops from its stop at about its time
     * (`BoardStart.onRoute`). Null: its stops couldn't be had.
     */
    suspend fun route(planned: Ride, fixes: List<Fix>, now: Double): BoardStart.Route? {
        val t = trip(planned.tripId, now) ?: return null
        if (t.stops.isEmpty()) return null
        val from = planned.from ?: t.stops.firstOrNull { it.name == planned.fromStop }?.point ?: return null
        return BoardStart.onRoute(t.stops.map { it.point }, from, planned.scheduledDeparture, WaitStart.startedMoving(fixes, now), fixes, now)
    }

    /**
     * (0.10.20, iOS 0.42.25 `roughMatches`) Your fixes too rough for the matcher, moving like a bus or train: every one
     * running in a wider box around you with a fresh fix of its own (NS's trains by their number, OVapi's buses by their
     * trip) near your newest fix and going your way. Nothing: why, per source, in `why`.
     */
    private suspend fun rough(fixes: List<Fix>, planned: Ride?, targets: List<GeoPoint>, now: Double, real: Boolean, close: Double,
                              goal: GeoPoint?, kind: VehicleSpeed.Kind): Seen {
        val none = Seen(emptyList(), emptyList(), emptyMap(), emptyMap())
        val y = MovingWith.you(fixes, now) ?: return none
        if (!real) { why = MovingWith.emptyLine("ns 0 (real positions off)", "ovapi 0 (real positions off)", "transitous -"); return none }
        val c = y.point
        val r = 0.04
        val segs = try {
            Transit.vehicles(GeoPoint(c.lat - r, c.lon - r * 1.6), GeoPoint(c.lat + r, c.lon + r * 1.6), back = 150.0, ahead = 90.0, allTrips = true)
        } catch (_: Exception) { emptyList() }
        var tracks = VehicleTrack.group(segs.map { MapPiece(it.tripId, it.line, it.isTrain, it.realTime, TimedPiece(it.departure, it.arrival, it.path)) })
            .filter { VehicleSpeed.fits(kind, it.isTrain) }
        if (tracks.isEmpty()) {
            why = MovingWith.emptyLine("ns 0", "ovapi 0", MovingWith.part("transitous", 0, why = if (segs.isEmpty()) "none near, or no answer" else "none of this kind"))
            return none
        }
        // the nearest first: the trains whose number it still has to ask for (4 a look) are the ones near you
        fun near(t: VehicleTrack): Double = t.pieces.minOfOrNull { p -> p.path.minOfOrNull { nl.haltewekker.core.Geo.metres(it, c) } ?: Double.MAX_VALUE } ?: Double.MAX_VALUE
        val nearBy = tracks.associate { it.tripId to near(it) }
        tracks = tracks.sortedBy { nearBy[it.tripId] ?: Double.MAX_VALUE }
        // (Berlin, 0.24.0) you and every trip around you in Germany: nothing to fetch; a German one never takes an NS position
        val known = tracks.associate { t -> t.tripId to LiveNeed.pathStops(t.pieces.map { it.path }) }
        val skip = LiveNeed.skipFeeds(c, tracks.map { LiveNeed.Asked(it.tripId, known[it.tripId].orEmpty()) })
        val buses = if (skip) emptyMap() else try { LiveFeeds.busFixes() } catch (_: Exception) { emptyMap() }
        val trainFixes = if (!skip && tracks.any { it.isTrain }) try { LiveFeeds.trainFixes() } catch (_: Exception) { emptyMap() } else emptyMap()
        if (trainFixes.isNotEmpty()) {
            for (t in tracks.filter { it.isTrain && !numbers.containsKey(it.tripId) }.take(4)) {
                val lt = trip(t.tripId, now) ?: continue
                if (numbers.size > 200) numbers.clear()
                numbers[t.tripId] = lt.takeIf { RealPositions.isRail(it.mode) }?.let { RealPositions.trainNumber(it.num) }
            }
        }
        val ns = ArrayList<MovingWith.Vehicle>(); val ov = ArrayList<MovingWith.Vehicle>()
        var nsNone = 0; var ovNone = 0
        for (t in tracks) {
            val n = if (t.isTrain) numbers[t.tripId] else null
            val byNS = n?.let { k -> trainFixes[k]?.let { RealPositions.usable(it, t.tripId, now, RealPositions.MATCH_FRESH, known[t.tripId].orEmpty()) } }
            val f = byNS ?: RealPositions.usable(buses, t.tripId, now, RealPositions.MATCH_FRESH)
            if (f == null) { if (t.isTrain) nsNone++ else ovNone++; continue }
            val v = MovingWith.Vehicle(t.tripId, t.isTrain, f.point, f.at, f.bearing, f.speed, null)
            if (byNS != null) ns.add(v) else ov.add(v)
        }
        val a = MovingWith.pick(ns, fixes, now)
        val b = MovingWith.pick(ov, fixes, now)
        // (0.21.31, iOS 0.54.29) the best two about as good: your rough fixes can't tell which (`MovingWith.settle`): none
        val (fits, tied) = MovingWith.settle(a.first + b.first)
        val lines = tracks.associate { it.tripId to it.line }
        val trains = tracks.associate { it.tripId to it.isTrain }
        if (fits.isEmpty()) {
            why = MovingWith.emptyLine(
                MovingWith.part("ns", 0, a.second, if (trainFixes.isEmpty()) "not in" else if (nsNone > 0) "$nsNone no fix" else null),
                MovingWith.part("ovapi", 0, b.second, if (buses.isEmpty()) "not in" else if (ovNone > 0) "$ovNone no fix" else null),
                MovingWith.part("transitous", tracks.size, why = if (tied > 0) "can't tell $tied apart" else null))
            return Seen(emptyList(), emptyList(), lines, trains)
        }
        val ranked = fits.map { Ranked(it.id, it.cost) }
        val live = tracks.filter { it.realTime }.map { it.tripId }.toSet()
        val top = fits.first()
        val out = ArrayList<WaitStart.Candidate>()
        for (f in fits.take(4)) {
            val line = lines[f.id] ?: ""
            val train = trains[f.id] ?: false
            val rr = if (f.cost <= top.cost + close) takesYouOn(f.id, y.point, targets, goal, now) else null
            out.add(WaitStart.Candidate(
                id = f.id, label = FieldFormat.vehicle(line, f.id, train), line = line, cost = f.cost, gpsAge = f.gpsAge,
                reaches = rr?.first, toward = rr?.second,
                planned = planned?.tripId == f.id,
                plannedLine = planned != null && planned.isTrain == train && WaitStart.sameLine(planned.line, line),
                otherKind = planned != null && planned.isTrain != train))
        }
        return Seen(out, ranked, lines, trains, live = live, noOwnAge = ns.map { it.id }.toSet())
    }

    /** Its trip's stops (asked again after a minute). */
    suspend fun trip(id: String, now: Double): TransitParse.LiveTrip? {
        stops[id]?.let { if (now - it.second < 60) return it.first }
        val t = try { Transit.trip(id, maxAge = 60.0) } catch (_: Exception) { null }
        if (t != null) { if (stops.size > 40) stops.clear(); stops[id] = t to now }
        return t ?: stops[id]?.first
    }

    /** The trip takes you on from here (`WaitStart.reaches`), and heads your way (`VehicleSpeed.heading`); kept 2 minutes per trip; null: its stops couldn't be had. */
    private suspend fun takesYouOn(id: String, here: GeoPoint, targets: List<GeoPoint>, goal: GeoPoint?, now: Double): Pair<Boolean, Boolean>? {
        reach[id]?.let { if (now - it.third < WaitStart.REACH_KEPT) return it.first to it.second }
        val t = trip(id, now) ?: return null
        if (t.stops.isEmpty()) return null
        val list = stopsOf(t)
        val goes = WaitStart.reaches(list, here, targets, now)
        val toward = goal?.let { VehicleSpeed.heading(list, here, it, now) } ?: false
        if (reach.size > 60) reach.clear()
        reach[id] = Triple(goes, toward, now)
        return goes to toward
    }

    companion object {
        fun stopsOf(t: TransitParse.LiveTrip): List<WaitStart.Stop> = t.stops.map { WaitStart.Stop(it.name, it.point, it.arrival ?: it.departure) }
    }
}
