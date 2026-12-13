package nl.haltewekker.ride

import nl.haltewekker.data.Ride
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.EditLeg
import nl.haltewekker.travelcore.GateIn
import nl.haltewekker.travelcore.ItinFrame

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
     * Whether the host runs its write for an edit: on the core's `edit` effect; when the core failed (null: SPEC 2.5,
     * the rebuild as main does it); and always for your own tap (a refusal of it can only be the core out of step with
     * the trip; the tap is never lost, the refusal is logged, and the next snapshot seeds the core again). An automatic
     * rebuild the core refused (the RebuildGate, INV-32) is not written.
     */
    fun runs(effects: List<Effect>?, by: String): Boolean =
        effects == null || by == "user" || effects.any { it is Effect.Edit }

    /** Whether an offer is shown: on the core's `offer` effect, or when the core failed (main shows it). */
    fun offered(effects: List<Effect>?): Boolean = effects == null || effects.any { it is Effect.Offer }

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
