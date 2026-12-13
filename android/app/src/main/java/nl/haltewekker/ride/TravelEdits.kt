package nl.haltewekker.ride

import nl.haltewekker.data.Ride
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.EditLeg
import nl.haltewekker.travelcore.GateIn
import nl.haltewekker.travelcore.ItinFrame
import nl.haltewekker.travelcore.Itinerary

/**
 * (travel S7, SPEC 4.13, U9) The host's side of the itinerary edits, pure (no Android, no clock): what an edit of the
 * trip's rides says to the core, whether the host's existing write of `trip.rides` runs, and the RebuildGate's inputs.
 * The writes themselves stay where they are in `RideService` (A0: same values, same order, same file); each is reached
 * only through the core's answer here. Tests: `TravelEditsTest`.
 */
object TravelEdits {
    /** The automatic edits made for the vehicle you are on; a vehicle switch takes them back to your plan (SPEC 4.13). */
    val VEHICLE_BOUND = setOf("stayOn", "betterStop", "ownCallsReroute")

    /** The rides as the core's edit legs: the trip id, the line, the stop's key (the ride frame's target key). */
    fun legs(rides: List<Ride>): List<EditLeg> =
        rides.map { EditLeg(it.tripId, it.line, TravelSnapshot.stopKey(it.toStop, it.toLat, it.toLon)) }

    /**
     * The core's itinerary holds these rides (trip ids and stops, by leg number); false: it holds none (a trip just
     * started, or the first ride on this version) or another trip's, and the host seeds it with a `take` of the trip.
     */
    fun inSync(itin: ItinFrame?, rides: List<Ride>): Boolean {
        val legs = itin?.legs ?: return false
        val mine = legs(rides)
        if (legs.size != mine.size) return false
        return legs.indices.all { i -> legs[i].no == i + 1 && legs[i].ride == mine[i].ride && legs[i].to == mine[i].to }
    }

    /**
     * Whether the host runs its write for an edit: on the core's `edit` effect, and always for your own tap (a refusal
     * of it can only be the core out of step with the trip; the tap is never lost, the refusal is logged, and the next
     * snapshot seeds the core again). An automatic rebuild the core refused (the RebuildGate, INV-32) is not written,
     * nor one the core failed on (null): (S7 fix) it degrades as iOS does (SPEC 2.5), the trip stays as it was.
     */
    fun runs(effects: List<Effect>?, by: String): Boolean =
        by == "user" || effects?.any { it is Effect.Edit } == true

    /** Whether an offer is shown: only on the core's `offer` effect ((S7 fix) none when the core failed, as iOS). */
    fun offered(effects: List<Effect>?): Boolean = effects?.any { it is Effect.Offer } == true

    /**
     * (S7 fix, match-5) How a trip goes to the core when it does not hold it: your `take` of these legs, then (`then`,
     * null: none) the way it started on as the engine's `vehicleSwitch` from leg 1 in the same pass.
     */
    data class Seed(val take: List<EditLeg>, val then: List<EditLeg>? = null)

    /**
     * (S7 fix, match-5; an automatic start on a guessed vehicle never becomes meant; iOS `ItinStart.edits`) The trip as the
     * core first gets it, from `started` (its legs as they run). Yours (you started it or picked its vehicle, or edited it
     * since), or the core already past leg 1 (`canSwitch` false: an engine edit from leg 1 would rewrite a done leg): your
     * take of it, taken again as it is. Started by the app itself with your docked plan (`plan`): your plan as your take,
     * then the started legs as the engine's switch (only your take when they are your plan). With nothing planned: your
     * take of the trip's stops with no rides ([bare]: no ride meant, so nothing is compared with it), then the switch.
     */
    fun seed(started: List<EditLeg>, yours: Boolean, plan: List<EditLeg>?, canSwitch: Boolean): Seed = when {
        yours || !canSwitch -> Seed(started)
        !plan.isNullOrEmpty() -> if (same(plan, started)) Seed(started) else Seed(plan, started)
        bare(started) == started -> Seed(started)
        else -> Seed(bare(started), started)
    }

    /** The legs with no rides: their stops only (iOS `ItinStart.bare`). */
    fun bare(legs: List<EditLeg>): List<EditLeg> = legs.map { EditLeg("", "", it.to) }

    /** The same rides to the same stops (a line may be written otherwise; iOS `ItinStart.same`). */
    fun same(a: List<EditLeg>, b: List<EditLeg>): Boolean = a.map { it.ride } == b.map { it.ride } && a.map { it.to } == b.map { it.to }

    /**
     * (S7 fix, match-5, INV-30) The ride you meant for leg `k` (0-based), for the wrong-bus check and your usual line:
     * the core's `meant(k + 1)` with the details of your plan's ride (else the trip's own ride on that leg when it is the
     * same one). Null: nothing meant (a trip the app started by itself), and the check stays silent. While the core does
     * not hold these rides yet (a pass behind a write): the trip's own ride, as iOS `meantRide`.
     */
    fun meantRide(itin: ItinFrame?, k: Int, rides: List<Ride>, plan: List<Ride>?): Ride? {
        if (!inSync(itin, rides)) return rides.getOrNull(k)
        val id = Itinerary.meant(itin, k + 1)?.takeIf { it.isNotEmpty() } ?: return null
        return plan?.getOrNull(k)?.takeIf { it.tripId == id } ?: rides.getOrNull(k)?.takeIf { it.tripId == id }
    }

    /**
     * (S7 fix, INV-32) The leg's age for the RebuildGate: from when you got on it, the later of the leg's start (the
     * trip's start, or your arrival at the change) and when the vehicle you are on was found (`found` at `foundAt`, the
     * ride's own record that the GPS tier reads); 0 while that record is of another vehicle (just switched).
     */
    fun legAge(now: Double, legStart: Double, vehicle: String?, found: String?, foundAt: Double): Double =
        if (vehicle == null || vehicle != found) 0.0 else now - maxOf(legStart, foundAt)

    /**
     * The RebuildGate's inputs (SPEC 4.13, INV-32) as the host knows them: the leg's age, how long the vehicle you are
     * on has been confirmed by its own GPS (null: not), the metres and seconds to the leg's stop, the new way's end and
     * the trip's end as planned (the core prefers its own live end, `frame.trip.end`). Non-finite values are unknown.
     */
    fun gate(legAgeS: Double, newEnd: Double, confirmedS: Double?, toStopM: Double?, toStopS: Double?, plannedEnd: Double?, how: String?): GateIn =
        GateIn(legAgeS = legAgeS, newEnd = newEnd, confirmedS = confirmedS?.takeIf { it.isFinite() },
            toStopM = toStopM?.takeIf { it.isFinite() }, toStopS = toStopS?.takeIf { it.isFinite() },
            liveEnd = plannedEnd?.takeIf { it.isFinite() }, how = how)

    /**
     * Since when the vehicle you are on has been confirmed by its own GPS (`vehicleOwnGps` is it, found by GPS): the
     * vehicle and the time it was first seen so, kept while it stays; null when it is not.
     */
    fun ownGpsSince(prev: Pair<String, Double>?, vehicle: String?, ownGps: String?, byGps: Boolean, now: Double): Pair<String, Double>? {
        val v = vehicle?.takeIf { byGps && it == ownGps } ?: return null
        return if (prev?.first == v) prev else v to now
    }

    /**
     * The trip back on your plan after a vehicle switch (the core's `revert`): the legs before this one as they are, then
     * your plan's rides from this leg on; this leg keeps where you got on when it is still the same ride. Null when your
     * plan does not reach this leg.
     */
    fun revertRides(cur: List<Ride>, user: List<Ride>, index: Int): List<Ride>? {
        if (index < 0 || index >= user.size || index >= cur.size) return null
        val here = cur[index]
        val u = user[index]
        val mine = if (u.tripId == here.tripId) u.copy(fromStop = here.fromStop, fromId = here.fromId, fromLat = here.fromLat,
            fromLon = here.fromLon, departure = here.departure, scheduledDeparture = here.scheduledDeparture,
            walkBefore = here.walkBefore, platform = here.platform) else u
        return cur.subList(0, index) + mine + user.subList(index + 1, user.size)
    }

    /** The wake distances for [revertRides]: as they are before this leg, your plan's from this leg on (else `fallback`). */
    fun revertKms(cur: List<Double>, user: List<Double>?, index: Int, size: Int, fallback: (Int) -> Double): List<Double> =
        (0 until size).map { i -> if (i < index) cur.getOrNull(i) ?: fallback(i) else user?.getOrNull(i) ?: fallback(i) }
}
