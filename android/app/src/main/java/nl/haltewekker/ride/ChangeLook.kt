package nl.haltewekker.ride

/**
 * (0.21.31) The look for the bus or train of the next leg, after a change. From another Android install's field log of 8
 * December: off bus 158 at the station for the Intercity, 16 s later the look "found" the 158 (still a few hundred
 * metres away, leaving the stop, by its live times) as the train leg's vehicle, then chose between buses for minutes.
 * `RideState.changeFromVehicle` was written at the change and never read. Now (as iOS `startDetecting(forNextLeg:
 * excluding:)`):
 * - the one you got off is left out for the rest of the next leg, unless that leg was planned on it too (stay on);
 * - one of another kind than the leg's (a bus for a train leg, or the reverse) counts only by its own GPS.
 * Plain values, tested against docs/night-match-vectors.json.
 */
object ChangeLook {
    /** The vehicles the leg's look leaves out (`index`: the leg; 0 has no change before it). */
    fun excluded(changeFrom: String?, legTripId: String?, index: Int): Set<String> =
        if (index > 0 && changeFrom != null && changeFrom != legTripId) setOf(changeFrom) else emptySet()

    /** A found one may be the leg's vehicle. */
    fun accepts(foundIsTrain: Boolean, byGPS: Boolean, legIsTrain: Boolean, index: Int): Boolean =
        index == 0 || foundIsTrain == legIsTrain || byGPS
}
