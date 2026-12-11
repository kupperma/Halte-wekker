package nl.haltewekker.ride

import nl.haltewekker.core.GeoPoint

/**
 * (U1, SPEC 7.3; the user's yes of 10 Dec) A change of the vehicle you're on, as `RideService.setVehicle` takes it: the
 * old one's times are not the new one's (iOS `TripManager.vehicle` didSet, TripManager.swift:48-51). ride-3: a bus found
 * that isn't the planned one kept the planned one's live arrival, road, next stop and delay until its own answer, and the
 * wake-up went by them.
 *
 * Pure (no Android, no clock): `VehicleChangeTest`.
 */
object VehicleChange {
    /**
     * Whose trip the leg's wake inputs were asked for: the vehicle's, else the planned ride's (the tick asks
     * `vehicleTripId ?: leg.tripId`). Null: no leg.
     */
    fun owner(s: RideState): String? = s.vehicleTripId ?: s.leg?.tripId

    /**
     * True when writing `id` (null: no vehicle, the planned ride's again) makes another trip the owner of the leg's wake
     * inputs. Finding the planned ride itself, or the same vehicle again, is no change: its times stay. (iOS clears on
     * every trip id change, the planned ride found too; Android's answers before a vehicle are the planned ride's own,
     * so they are kept then.)
     */
    fun real(s: RideState, id: String?): Boolean = owner(s) != (id ?: s.leg?.tripId)

    /**
     * True when a trip answer asked for `v` on leg `index`, for its stop `to`, is still that leg's own now (`s`: the ride
     * as it is when the answer came): the same leg, `v` still owns its wake inputs, and the leg still ends at `to`. False
     * after a real vehicle change or the leg's end while it was asked, and after the leg's stop moved meanwhile (a stay-on,
     * a better stop, the home stop, the last stop moved): the answer is another one's, so none of it is written. False
     * with no ride.
     */
    fun answerFor(s: RideState?, v: String, index: Int?, to: GeoPoint): Boolean =
        s != null && s.index == index && owner(s) == v && s.leg?.to == to

    /**
     * The ride state without the old vehicle's own times: its arrival at your stop (`eta`), its next stop and its delay.
     * Everything else stays: the plan's arrival is the leg's time again (`legArrival`) until the new one's answer.
     */
    fun cleared(s: RideState): RideState = s.copy(eta = null, nextStop = null, delayMin = null)
}
