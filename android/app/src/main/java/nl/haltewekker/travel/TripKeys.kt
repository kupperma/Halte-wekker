package nl.haltewekker.travel

import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.travelcore.Keys
import nl.haltewekker.travelcore.PlanRide
import nl.haltewekker.travelcore.PlanTrip

/**
 * (travel S5, SPEC 4.11) A trip's identity on the phone: its rides' keys (`trip|scheduled departure|from`, `Keys.rideKey`)
 * joined with "+" (`Keys.tripKey`). A live time never moves it (plan-12, dock-21) and two ways that share their first
 * ride are two trips (plan-7). `DoorTrip.id` (the live departures) stays for list identity only. The trip as the core's
 * events carry it is [trip]. The iOS twin is `DoorTrip.key` / `tripIn`.
 */
object TripKeys {
    /** The ride as the core's events carry it: its key's parts, its current departure and its scheduled arrival. */
    fun ride(r: Ride): PlanRide = PlanRide(r.tripId, r.line, r.fromId, r.scheduledDeparture, at = r.departure, arr = r.scheduledArrival,
        kind = if (r.isTrain) "train" else "bus")

    /** The trip as the core's events carry it (door start and end). */
    fun trip(t: DoorTrip): PlanTrip = PlanTrip(t.rides.map(::ride), start = t.start, end = t.end)

    /** The trip's key. */
    fun of(t: DoorTrip): String = Keys.tripKey(trip(t))

    /** Both there and the same trip by key (a live move is the same trip). */
    fun same(a: DoorTrip?, b: DoorTrip?): Boolean = a != null && b != null && of(a) == of(b)
}
