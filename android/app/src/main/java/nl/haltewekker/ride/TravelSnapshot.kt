package nl.haltewekker.ride

import nl.haltewekker.data.TransitParse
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

    /** A trip answer's stops as the vehicle's calls, owned by `owner` (the trip asked for). */
    fun calls(owner: String, t: TransitParse.LiveTrip, saved: Boolean, asOf: Double?): CallsIn = CallsIn(owner, asOf,
        if (saved) Origin.SAVED else Origin.FETCHED,
        t.stops.map { CallIn(it.name, it.stopId.ifEmpty { it.name }, it.point.lat, it.point.lon, it.arrival ?: it.departure,
            it.scheduledArrival ?: it.scheduledDeparture) })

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
        )
    }
}
