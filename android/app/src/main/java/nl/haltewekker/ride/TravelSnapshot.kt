package nl.haltewekker.ride

import nl.haltewekker.data.TransitParse
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.live.GPSFix
import nl.haltewekker.travelcore.AnchorIn
import nl.haltewekker.travelcore.CallIn
import nl.haltewekker.travelcore.CallsIn
import nl.haltewekker.travelcore.CutAtIn
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.EtaStopsIn
import nl.haltewekker.travelcore.Feed
import nl.haltewekker.travelcore.LegIn
import nl.haltewekker.travelcore.NextStopIn
import nl.haltewekker.travelcore.Origin
import nl.haltewekker.travelcore.Ride as TCRide
import nl.haltewekker.travelcore.RideIn
import nl.haltewekker.travelcore.RidePhase
import nl.haltewekker.travelcore.StopRef
import nl.haltewekker.travelcore.TimeIn
import nl.haltewekker.travelcore.TimeKind
import nl.haltewekker.travelcore.VehicleIn
import nl.haltewekker.travelcore.WayOnIn
import nl.haltewekker.travelcore.ArriveIn
import nl.haltewekker.travelcore.ChangeIn
import nl.haltewekker.travelcore.ChangeRide
import nl.haltewekker.travelcore.ChangeStop
import nl.haltewekker.travelcore.TripIn
import nl.haltewekker.travelcore.WalkIn
import nl.haltewekker.travelcore.YouIn

/**
 * (travel S1b, SPEC 3.4 "snapshot building rule", 4.3) The leg as the travel core reads it (`RideIn`), built from the
 * ride's state and what `RideService` keeps beside its legacy values: every value with its owner (the trip it is of)
 * and its age. It only reads; nothing here decides, and no alarm or wake input changes (rule A0). The iOS twin is
 * `TripManager.travelSnapshot()`.
 */
object TravelSnapshot {
    /**
     * What `RideService` keeps beside the legacy values. `live`: the trip answer's live time at your stop with when it
     * was asked (`wakeLive`), `liveOwner` whose answer it was, `liveAsOf` when that answer was fetched (a kept answer is
     * older than the ask). `answerOwner`: whose trip `schedAt` (the timetable's time at your stop), `mine` (your stop's
     * call in it) and `etaStops` are, `answerSaved` from the copy saved on the phone. `ov`: OVapi's time with when it
     * was asked, `ovOwner` whose. `along`/`road`: the road left and its length at the last reconcile, `roadOwner` whose
     * road. `nextStopOwner`: whose answer the next stop came from. (S1c) `liveCached`: the live time's answer was a kept
     * one (`Transit.Aged.cached`, live-7); `overlaid`: iRail laid its times over the vehicle's answer (`Transit.overlaid`,
     * rule 11); `cutAt`: NS's "ends early" for the leg's planned train ([cutAt], rule 2).
     */
    data class Kept(
        val live: Pair<Double, Double>? = null,
        val liveOwner: String? = null,
        val liveAsOf: Double? = null,
        val answerOwner: String? = null,
        val answerSaved: Boolean = false,
        val schedAt: Double? = null,
        val mine: Int? = null,
        val etaStops: List<RideEta.Stop> = emptyList(),
        val ov: Pair<Double, Double>? = null,
        val ovOwner: String? = null,
        val calls: CallsIn? = null,
        val along: Double? = null,
        val road: Double? = null,
        val roadOwner: String? = null,
        val stopsLeft: Int? = null,
        val nextStopOwner: String? = null,
        val routeVersion: Int = 0,
        val liveCached: Boolean = false,
        val overlaid: Boolean = false,
        val cutAt: CutAtIn? = null,
        /** (travel S4) the vehicle's own GPS on its road ([anchor]). */
        val anchor: AnchorIn? = null,
    )

    /** The road left along the vehicle's road at the last reconcile, its length, whose road it is, the stops left. */
    data class Road(val along: Double?, val total: Double?, val owner: String?, val left: Int)

    /** A stop's key: its rounded place (`ArrivalAlert.stopKey`), else its name. Never logged. */
    fun stopKey(name: String, lat: Double?, lon: Double?): String =
        if (lat != null && lon != null) ArrivalAlert.stopKey(lat, lon) else name

    /** SPEC 4.3 `phase`: asleep, awake and ringing are all riding; a finished trip has ended. */
    fun phase(p: Phase): RidePhase = if (p == Phase.FINISHED) RidePhase.ENDED else RidePhase.RIDING

    /**
     * How the vehicle was found (SPEC 3.3 `vehicle.how`, the iOS words): by hand; by GPS only when its own GPS fitted you
     * (`ownGps`, S1u: the core takes the way on by itself only then, U3); else by its timetable, also when `BY_GPS` was
     * written for a find by its times while you moved, or for the planned bus by its route alone.
     */
    fun how(v: VehicleSource, ownGps: Boolean): String = when {
        v == VehicleSource.BY_HAND -> "hand"
        v == VehicleSource.BY_GPS && ownGps -> "gps"
        else -> "timetable"
    }

    /**
     * (S1u) The core's frame `f` says the vehicle you're on (`tripId`, on leg `index`) doesn't call at this leg's stop
     * (rule 4, on its own calls), the planned ride too, which the legacy look passes over (A0). Its way on is then
     * planned from its calls, as iOS does for any known vehicle (`TravelSnap.notCalling`); rule 13 alone decides whether
     * it is taken by itself, else it stays a "Do this".
     */
    fun coreSkips(f: nl.haltewekker.travelcore.RideFrame?, index: Int, tripId: String): Boolean =
        f != null && f.known && f.notCalling && f.legNo == index + 1 && f.vehicle.key == tripId

    /**
     * A trip answer's stops as the vehicle's calls, owned by `owner` (the trip asked for). (travel S4) `live`: its times
     * are the vehicle's own live ones per stop (a live answer, not the copy saved on the phone).
     */
    fun calls(owner: String, t: TransitParse.LiveTrip, saved: Boolean, asOf: Double?): CallsIn = CallsIn(owner, asOf,
        if (saved) Origin.SAVED else Origin.FETCHED,
        t.stops.map { CallIn(it.name, it.stopId.ifEmpty { it.name }, it.point.lat, it.point.lon, it.arrival ?: it.departure,
            it.scheduledArrival ?: it.scheduledDeparture) }, live = t.live && !saved)

    /** (travel S4) How far off the vehicle's road a call or the vehicle's own fix may be and still be placed on it (m). */
    const val ON_ROAD = 150.0

    /**
     * (travel S4 fix) How far off the road a call between where you got on and your stop may be and still be placed on
     * it, between its neighbours: the most `WakeRoad.cut` accepts for the road's end stops (m).
     */
    const val OFF_ROAD = 500.0

    /**
     * (travel S4, SPEC 4.10) The calls with their metres along the vehicle's road (`wakeRoute`: from where you got on to
     * your stop), each within [ON_ROAD] of it; only when the road is the calls' own vehicle's (`roadOwner`). The same
     * origin as [anchor] and as the road left (`alongM`). Calls off the road (before you got on, after your stop) get none.
     * S4 fix: a stop further off its road shape (a bus station's bay, a stop on a side street) up to [OFF_ROAD] still gets
     * metres: your stop's call (`mine`) the road's end (the road was cut at it, as the stops' remaining metres count it),
     * another call its own place held between the placed calls around it (never out of order). Before, they got none,
     * and your stop's none lost "you" (your own position on the vehicle) for the whole ride.
     */
    fun alongCalls(c: CallsIn?, road: List<GeoPoint>, roadOwner: String?, mine: Int? = null): CallsIn? {
        if (c == null || road.size < 2 || roadOwner != c.owner) return c
        val proj = c.list.map { x -> Geo.project(GeoPoint(x.lat, x.lon), road) }
        val m = proj.map { p -> p?.takeIf { it.crossTrack <= ON_ROAD }?.along }.toMutableList()
        val total = Geo.length(road)
        // your stop is the road's end (the road was cut at it): placed there only when it projects onto the end
        val end = mine?.takeIf { k -> k in m.indices && proj[k]?.let { it.along >= total - ON_ROAD } == true }
        if (end != null && m[end] == null && proj[end]!!.crossTrack <= OFF_ROAD) m[end] = total
        val placed = m.toList()
        for (k in m.indices) {
            if (placed[k] != null || (end != null && k > end)) continue
            val p = proj[k]?.takeIf { it.crossTrack <= OFF_ROAD } ?: continue
            val lo = (k - 1 downTo 0).firstNotNullOfOrNull { placed[it] } ?: continue
            val hi = (k + 1 until placed.size).firstNotNullOfOrNull { placed[it] } ?: continue
            if (lo <= hi) m[k] = p.along.coerceIn(lo, hi)
        }
        return c.copy(list = c.list.mapIndexed { k, x -> x.copy(alongM = m[k]) })
    }

    /**
     * (travel S4, SPEC 4.10) The vehicle's own GPS on its road (`RideIn.anchor`): its fix from the feeds as last read
     * (`RealPositions.usable`, no new ask) placed on the road within [ON_ROAD], owned by the vehicle; null without a fix,
     * a road of its own or off it.
     */
    fun anchor(owner: String?, fix: GPSFix?, road: List<GeoPoint>, roadOwner: String?): AnchorIn? {
        if (owner == null || fix == null || road.size < 2 || owner != roadOwner) return null
        val p = Geo.project(GeoPoint(fix.lat, fix.lon), road)?.takeIf { it.crossTrack <= ON_ROAD } ?: return null
        return AnchorIn(owner, p.along, fix.at)
    }

    /**
     * (S1b review, K15) The vehicle's calls when the trip look found no call of it near your stop (`wakeTrip` gives
     * nothing then): from the answer that look just kept, fetched at `kept.second` (no new ask), else from the copy saved
     * on the phone. So a planned ride that doesn't call at your stop on the trip's last leg says so (calls `no`) instead
     * of counting down to it by the plan. Null without either.
     */
    fun keptCalls(owner: String, kept: Pair<TransitParse.LiveTrip, Double>?, saved: TransitParse.LiveTrip?): CallsIn? =
        kept?.let { calls(owner, it.first, false, it.second) } ?: saved?.let { calls(owner, it, true, null) }

    /**
     * The times at your stop, each with its owner: the trip answer's live time (fetched, its age from when the answer
     * was fetched; asked at as `fetchedAt` when that is unknown), else its timetable's time there; OVapi's time. A time
     * of another trip than the answer's carries no call index (it binds by the stop only).
     */
    fun times(k: Kept, toKey: String): List<TimeIn> {
        val out = ArrayList<TimeIn>()
        val answer = k.answerOwner
        val live = k.live
        val liveOwner = k.liveOwner
        // (S1c, live-7) a kept answer was not got at the ask: it lends no fetch time of the ask's (its own age is asOf)
        if (live != null && liveOwner != null) out += TimeIn(liveOwner, k.mine.takeIf { liveOwner == answer }, toKey, live.first,
            k.schedAt.takeIf { liveOwner == answer }, TimeKind.ARR, Feed.TRANSITOUS, k.liveAsOf, Origin.FETCHED,
            if (k.liveCached) k.liveAsOf else live.second)
        if (answer != null && k.schedAt != null && (live == null || liveOwner != answer)) out += TimeIn(answer, k.mine, toKey, null,
            k.schedAt, TimeKind.ARR, Feed.TRANSITOUS, null, if (k.answerSaved) Origin.SAVED else Origin.FETCHED)
        val ov = k.ov
        val ovOwner = k.ovOwner
        if (ov != null && ovOwner != null) out += TimeIn(ovOwner, k.mine.takeIf { ovOwner == answer }, toKey, ov.first,
            k.schedAt.takeIf { ovOwner == answer }, TimeKind.ARR, Feed.OVAPI, ov.second, Origin.FETCHED)
        return out
    }

    /**
     * (S1u, U3) The way on for the core's rule 13: the off-plan better-stop card ("Get off at X · then the next ride"),
     * owned by the trip whose calls it was planned from, while asleep or awake (never while it rings). Null without one.
     * The core decides whether to take it; this only reads.
     */
    fun wayOn(s: RideState): WayOnIn? {
        val b = s.better ?: return null
        if (!b.offPlan || !(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE)) return null
        val owner = b.owner ?: return null
        return WayOnIn(owner, b.stop, b.stop, stopKey(b.stop, b.lat, b.lon), b.lat, b.lon)
    }

    /** (S1u) The way-on stop must still be at least this far ahead (s) to be taken by itself. */
    const val WAY_ON_AHEAD = 60.0

    /**
     * (S1u, U3) The core's `adoptWayOn` still fits the ride as it stands when the host runs it (`now`): the same leg and
     * vehicle, asleep or awake, the off-plan card for that vehicle at that stop, and the vehicle still at least
     * [WAY_ON_AHEAD] before that stop by the card's time there (an offer made early and taken late would aim the wake-up
     * at a stop already behind you). Else nothing is taken (the card stays a "Do this", and no notice comes).
     */
    fun adoptable(s: RideState, e: Effect.AdoptWayOn, now: Double): Boolean {
        val b = s.better ?: return false
        return (s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE) && s.index == e.legNo && s.vehicleTripId == e.vehicleKey &&
            b.offPlan && b.owner == e.vehicleKey && stopKey(b.stop, b.lat, b.lon) == e.stopKey && b.reachesAt > now + WAY_ON_AHEAD
    }

    /**
     * (S1c, rule 8, INV-07, match-12) The vehicle's own kind (`Ride.kindOf`): by what it is (`isTrain`, written with it by
     * `RideService.setVehicle`; null: not known, the leg's), and a bus on a train leg that carries that train's own line
     * (a bus "IC" on an IC leg) is the bus that runs instead of it (`replacementBus`), as iOS. Android knows no route
     * type of the vehicle or NS "bus instead of train" flag; another bus taken instead (the 305) stays a bus.
     */
    fun kind(isTrain: Boolean?, line: String, legIsTrain: Boolean, legLine: String): String =
        TCRide.kindOf(if (legIsTrain) "train" else "bus", null, null, busInstead(isTrain, line, legIsTrain, legLine), isTrain)

    /** (S1c) A bus that runs instead of the leg's train: a bus (not a train, and known) on a train leg with its own line. */
    fun busInstead(isTrain: Boolean?, line: String, legIsTrain: Boolean, legLine: String): Boolean {
        if (isTrain != false || !legIsTrain) return false
        val a = line.trim().uppercase()
        return a.isNotEmpty() && a == legLine.trim().uppercase()
    }

    /**
     * (S1c, rule 11) Where the vehicle `owner`'s own times come from: the feed of its newest own time at your stop (by
     * `asOf`; not the plan's); null: none of its own.
     */
    fun ownFeed(times: List<TimeIn>, owner: String): String? =
        times.filter { it.owner == owner && it.source != Feed.PLAN }.maxByOrNull { it.asOf ?: -1.0 }?.source?.key

    /**
     * (S1c, rule 2) NS's "ends early" (`TrainNotice.early`) among the notices of the leg's planned train, owned by the
     * planned trip (`plannedTripId`): the core cuts the calls only while that trip is the one you're on. The call is found
     * by NS's station name (no key). Null without one.
     */
    fun cutAt(notices: List<TrainNotice.Notice>, plannedTripId: String): CutAtIn? {
        if (plannedTripId.isEmpty()) return null
        val st = TrainNotice.early(notices)?.station?.trim()
        return if (st.isNullOrEmpty()) null else CutAtIn(plannedTripId, null, st)
    }

    /** (S1c review) The cut kept for one leg (`key`: its index, planned trip and planned time). */
    data class KeptCut(val key: String, val cut: CutAtIn?)

    /**
     * (S1c review, rule 2) The leg's cut over board reads. The planned train's row ([TrainNoticeStore.row]) decides: its
     * "ends early" ([cutAt]), or none once NS lifts it. With no row (NS drops a train from its board once it has left, or
     * the board isn't read yet) the cut kept for the same leg stays; another leg starts from none.
     */
    fun keepCut(kept: KeptCut?, key: String, row: TrainNoticeStore.Row?, plannedTripId: String): KeptCut {
        if (row != null) return KeptCut(key, cutAt(row.notices, plannedTripId))
        return if (kept != null && kept.key == key) kept else KeptCut(key, null)
    }

    /**
     * The snapshot at `now` (null without a leg). (S1c) The vehicle's own kind ([kind]), its title by that kind, and the
     * source of its own times: `irail` when iRail laid them over its answer (`Kept.overlaid`), else [ownFeed]. `offPlan`
     * stays null: a taken off-plan way on rewrites the leg to that stop (`takeBetterStop`), so the leg's own stop is the
     * pick (rule 4 finds it in the vehicle's calls), and an offer not taken is the way on (rule 13), never a target.
     */
    fun build(s: RideState, k: Kept, now: Double, tz: Int): RideIn? {
        val leg = s.leg ?: return null
        val toKey = stopKey(leg.toStop, leg.toLat, leg.toLon)
        val legKind = if (leg.isTrain) "train" else "bus"
        val line = s.vehicleLine ?: leg.line
        val times = times(k, toKey)
        val vehicle = s.vehicleTripId?.let { id ->
            val sign = s.headsign ?: leg.headsign.takeIf { id == leg.tripId }.orEmpty()
            val kind = kind(s.vehicleIsTrain, line, leg.isTrain, leg.line)
            VehicleIn(id, line, kind, sign, TCRide.plannedTitle(line, kind), how(s.vehicleSource, s.vehicleOwnGps == id),
                TCRide.sourceOf(ownFeed(times, id), if (k.overlaid) Feed.IRAIL.key else null))
        }
        val answer = k.answerOwner
        val next = s.nextStop
        val nextOwner = k.nextStopOwner
        return RideIn(
            t = now,
            tz = tz,
            phase = phase(s.phase),
            legNo = s.index,
            legCount = s.trip.rides.size,
            leg = LegIn(
                StopRef(leg.fromStop, key = stopKey(leg.fromStop, leg.fromLat, leg.fromLon), lat = leg.fromLat, lon = leg.fromLon),
                StopRef(leg.toStop, key = toKey, lat = leg.toLat, lon = leg.toLon),
                legKind, leg.line, leg.tripId, leg.departure, leg.arrival, leg.headsign,
            ),
            vehicle = vehicle,
            calls = k.calls,
            times = times,
            alongM = k.along,
            roadOwner = k.roadOwner,
            roadM = k.road,
            straightM = s.distance,
            startStraightM = s.legStartMetres,
            fixAcc = s.accuracy,
            fixAge = s.lastFixAt?.let { now - it },
            speed = s.speed?.takeIf { it > RideEta.MOVING_FROM },
            stopsLeft = k.stopsLeft,
            etaStops = answer?.let { EtaStopsIn(it, k.etaStops) },
            nextStop = if (next != null && nextOwner != null) NextStopIn(nextOwner, next, null) else null,
            legacyArrival = s.shownArrival,
            routeVersion = k.routeVersion,
            choosing = maxOf(1, s.choosing.size),
            stayOnTo = s.stayOnTo,
            wayOn = wayOn(s),
            cutAt = k.cutAt,
            tripIn = trip(s),
            anchor = k.anchor,
            fromBoardM = fromBoardM(s),
        )
    }

    /**
     * (travel S6b, logs-13) `RideIn.fromBoardM`: metres from your last fix to the leg's first stop (where you get on); null
     * without either. The core's resume rule offers "Continue your trip" only after a confirmed vehicle or beyond 500 m.
     */
    fun fromBoardM(s: RideState): Double? {
        val from = s.leg?.from ?: return null
        val la = s.lastLat ?: return null
        val lo = s.lastLon ?: return null
        return Geo.metres(GeoPoint(la, lo), from)
    }

    /** (travel S6b) Beyond the resume rule's 500 m from the leg's first stop (`Project.FAR_FROM_BOARD`): a new snapshot. */
    fun farFromBoard(s: RideState): Boolean = (fromBoardM(s) ?: 0.0) > nl.haltewekker.travelcore.Project.FAR_FROM_BOARD

    /**
     * (travel S3a, SPEC 4.9) `RideIn.trip`: the planned last leg's arrival (as the trip was planned) and the walk after
     * it, the planned trip's end minus that arrival (what `RideTabsUi` computed). The core's `frame.trip` gives the one
     * trip end every surface shows (INV-36).
     */
    fun trip(s: RideState): TripIn? {
        val last = s.trip.rides.lastOrNull() ?: return null
        return TripIn(last.arrival, (s.trip.end - last.arrival).coerceAtLeast(0.0))     // as `DoorTrip.walkAfter`, never below 0
    }

    /** (travel S3a) A ride's RideKey (SPEC 4.8): trip, scheduled departure, the stop it leaves from. */
    fun rideKey(tripId: String, scheduledDeparture: Double, fromId: String): String = "$tripId|${scheduledDeparture.toLong()}|$fromId"

    /**
     * (travel S3a, SPEC 4.8, change-2/18) The change snapshot for the core, from the trip and the next ride's board as
     * the change guide already read it (no new ask). `atChange`: Android's leg index has already moved to the next ride
     * ([RideTick.atChange]); the next ride is then the leg itself. `arriveAt`: when you get there (the frame's arrival),
     * or, at the change, when you got off. The planned ride is the trip's own (an explicit Switch already replaced it
     * there), its departure its board row's live time when the board has it live (fetched, no age of its own:
     * `fetchedAt`, so it lends its delay, never "live"); the options are the board's other rides of its line (the
     * guide's later pool). No ride after this one: `isLastLeg`.
     *
     * (S3a fix) The planned ride's arrival is the planner's (`arrival`, as `trip`'s `lastArr`), so the trip end does not
     * jump from the planner time to the timetable time at the leg boundary. An option calls at the leg's end only when
     * it runs the planned ride's way (the same headsign; unknown: not offered), never the same line the other way.
     * `needS`: the time you need at the change ([ChangeGuide.need]: the walk, or your learned change time, at least a
     * minute), so a ride offered instead is one you make; null: the planned walk.
     *
     * (travel S3b) `x`: what the call reads beyond the board ([ChangeExtra]). The options are the planned line's board
     * rows (calling at the leg's end when they run its way, or when the choices pool has them) and the choices pool's
     * other rides, which all get there (change-15). `boardedNextKey` stays null: once you are on leg k+1 Android's leg
     * index has moved on and the next snapshot is of the change after it (or the last leg's, `isLastLeg`).
     */
    fun change(s: RideState, atChange: Boolean, board: List<nl.haltewekker.data.BoardDeparture>, boardAt: Double?, arriveAt: Double?, tz: Int,
               needS: Double? = null, x: ChangeExtra = ChangeExtra()): ChangeIn {
        val n = s.trip.rides.size
        val k = if (atChange) s.index else s.index + 1
        val next = s.trip.rides.getOrNull(k)
            ?: return ChangeIn(tz, nextLeg = maxOf(0, n - 1), legCount = n, isLastLeg = true, planned = ChangeRide(""))
        val key = rideKey(next.tripId, next.scheduledDeparture, next.fromId)
        val row = board.firstOrNull { it.tripId == next.tripId }
        fun dep(owner: String, b: nl.haltewekker.data.BoardDeparture?) = listOfNotNull(b?.takeIf { it.live }?.let {
            TimeIn(owner, null, next.fromId, it.time, it.scheduled, TimeKind.DEP, Feed.TRANSITOUS, null, Origin.FETCHED, boardAt)
        })
        val from = ChangeStop(next.fromStop, null, next.fromId)
        // (S3b) its own GPS read at the change (`RideService.nextSeen`), with that fix's age; the trip it is, for the outcome
        // (`ChangeRide`'s S3b fields by position: here a named `trip` argument reads as the wake target to check-a0)
        val planned = ChangeRide(key, next.line, if (next.isTrain) "train" else "bus", from, next.scheduledDeparture, dep(key, row),
            next.arrival, emptyList(), next.cancelled || row?.cancelled == true, true, x.seenLeft, x.seenAgeS?.takeIf { x.seenLeft != null }, null, next.tripId)
        val line = WrongBus.norm(next.line)
        val way = WrongBus.norm(next.headsign)
        // (S3b, change-15) the change's own choices pool (`updateChoices`: the station's rides that get to the leg's end)
        // calls there whatever its line; a board row of the planned line only when it runs the planned ride's way
        val pool = x.pool.filter { it.tripId != next.tripId }.associateBy { rideKey(it.tripId, it.scheduled, it.stopId) }
        val boardRides = board.filter { it.tripId != next.tripId && WrongBus.norm(it.line) == line }.map { b ->
            val bk = rideKey(b.tripId, b.scheduled, b.stopId)
            val p = pool[bk]
            ChangeRide(bk, b.line, if (b.train) "train" else "bus", ChangeStop(b.stopName, null, b.stopId), b.scheduled, dep(bk, b),
                p?.arrival, emptyList(), b.cancelled, p != null || (way.isNotEmpty() && WrongBus.norm(b.headsign) == way), null, null, null, b.tripId)
        }
        val onBoard = boardRides.map { it.key }.toSet()
        val poolRides = pool.filterKeys { it !in onBoard }.map { (pk, o) ->
            val t = listOfNotNull(o.takeIf { it.live }?.let {
                TimeIn(pk, null, o.stopId, it.departure, it.scheduled, TimeKind.DEP, Feed.TRANSITOUS, null, Origin.FETCHED, x.poolAt)
            })
            ChangeRide(pk, o.line, if (o.isTrain) "train" else "bus", ChangeStop(o.stop, null, o.stopId), o.scheduled, t, o.arrival, emptyList(),
                o.cancelled, true, null, null, metres(x.you, o.lat, o.lon), o.tripId)
        }
        val options = boardRides + poolRides
        // (S3b, change-8) the ride you move with by its own GPS, by its key; where you are, from a fresh fix
        val moving = x.movingWithTrip?.let { t -> (listOf(planned) + options).firstOrNull { it.trip == t }?.key }
        val metres = metres(x.you, next.fromLat, next.fromLon)
        return ChangeIn(tz, nextLeg = k, legCount = n, arrive = arriveAt?.let { ArriveIn(it, atChange, x.arriveGpsAgeS) }, planned = planned,
            options = options, walkS = needS ?: (next.walkBefore * 60.0),
            you = if (metres != null || moving != null) YouIn(metres, false, moving) else null, walk = x.walk)
    }

    private fun metres(you: nl.haltewekker.core.GeoPoint?, lat: Double?, lon: Double?): Double? {
        if (you == null || lat == null || lon == null) return null
        return nl.haltewekker.core.Geo.metres(you, nl.haltewekker.core.GeoPoint(lat, lon)).takeIf { it.isFinite() }
    }

    /**
     * (travel S3b, SPEC 4.7, 4.8) What the change reads beyond the board, from what the ride already has (no new ask):
     * `seenLeft`/`seenAgeS` the next ride's own GPS read at the change (`RideService.nextSeen`: past its stop, not left
     * it, null none) and that fix's age; `you` your fix while fresh (2 min); `movingWithTrip` the trip you move with by
     * its own GPS (the detect look at the change, kept 90 s); `walk` your walk as `WalkPlan` reads it; `arriveGpsAgeS`
     * the age of the feeding vehicle's own fix (the positions feed as last read); `pool` the change's choices
     * (`updateChoices`: the station's rides that get to the leg's end, each trip once), asked at `poolAt`.
     */
    data class ChangeExtra(
        val seenLeft: Boolean? = null,
        val seenAgeS: Double? = null,
        val you: nl.haltewekker.core.GeoPoint? = null,
        val movingWithTrip: String? = null,
        val walk: WalkIn? = null,
        val arriveGpsAgeS: Double? = null,
        val pool: List<ChangeChoices.Option> = emptyList(),
        val poolAt: Double? = null,
    )

    /**
     * (travel S3b, INV-18, change-5, logs-9) The change's choices as the core keeps them (`frame.change.choices`, in its
     * order: Reach in place of "leaves after now + walk", the planned ride kept while it can still come), each shown by
     * its row of the choices pool (its stop letter, walk and arrival) with "run" when the core says so. A choice the pool
     * has no row for (a board row of the planned line) is left out; no choices from the core: none.
     */
    fun choiceRows(pool: List<ChangeChoices.Option>, choices: List<nl.haltewekker.travelcore.ChoiceRow>?): List<ChangeChoices.Option> {
        if (choices.isNullOrEmpty()) return emptyList()
        val byKey = LinkedHashMap<String, ChangeChoices.Option>()
        for (o in pool) byKey.putIfAbsent(rideKey(o.tripId, o.scheduled, o.stopId), o)     // the board's own (live) row first
        val seen = HashSet<String>()
        return choices.mapNotNull { c -> byKey[c.key]?.takeIf { seen.add(it.tripId) }?.copy(run = c.run) }
    }

    /**
     * (travel S3b, change-15, SPEC 4.8) The ride the core offers instead (`frame.change.instead`'s first, by its RideKey)
     * as the switch target: the board row or the choices pool row it was sent from. Null: not one of those.
     */
    fun switchTarget(key: String, board: List<nl.haltewekker.data.BoardDeparture>, pool: List<ChangeChoices.Option>,
                     next: nl.haltewekker.data.Ride): ChangeGuide.Ride? {
        board.firstOrNull { rideKey(it.tripId, it.scheduled, it.stopId) == key }?.let {
            return ChangeGuide.Ride(it.tripId, it.line, it.train, it.time, it.platform, next.walkBefore, next.from, key = key, stopId = it.stopId)
        }
        val o = pool.firstOrNull { rideKey(it.tripId, it.scheduled, it.stopId) == key } ?: return null
        val at = if (o.lat != null && o.lon != null) nl.haltewekker.core.GeoPoint(o.lat, o.lon) else next.from
        return ChangeGuide.Ride(o.tripId, o.line, o.isTrain, o.departure, o.letter.ifEmpty { null }, Math.round(o.walk / 60).toInt(), at,
            key = key, stopId = o.stopId)
    }

    /**
     * (travel S3b, SPEC 4.8) The change guide's call by the core's (`frame.change.call`): pending (the guide's fine) and
     * tight are counted down; look out and maybe as the guide says them; missed and cancelled are a miss; made is no
     * call (no countdown words: `TravelScreens.changeWords` says it). No frame change: the guide counts down (FINE).
     */
    fun guideCall(c: nl.haltewekker.travelcore.ChangeFrame?): MissCall.Call = when (c?.call) {
        nl.haltewekker.travelcore.Change.TIGHT -> MissCall.Call.TIGHT
        nl.haltewekker.travelcore.Change.LOOK_OUT -> MissCall.Call.LOOK_OUT
        nl.haltewekker.travelcore.Change.MAYBE -> MissCall.Call.MAYBE
        nl.haltewekker.travelcore.Change.MISSED, nl.haltewekker.travelcore.Change.CANCELLED -> MissCall.Call.MISSED
        else -> MissCall.Call.FINE
    }
}
