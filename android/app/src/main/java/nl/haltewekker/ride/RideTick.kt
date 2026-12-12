package nl.haltewekker.ride

/**
 * (travel S3a, change-18, SPEC 6 S3a task 2) What one pass of the ride loop (`RideService.tickLoop`, every 15 s without
 * a vehicle, every 30 s with one) runs. The trip fetch keeps its own gate ([tripDue]: every 45 to 120 s, `RideNet`);
 * the change guide and the core's `change` event run on every pass while a next ride exists ([changeDue]), so the
 * change countdown never waits for the trip fetch. The guide's board is kept 120 s and its choices ask at most every
 * 2 minutes, so this adds no ask (SPEC 3.5). Pure.
 */
object RideTick {
    /** The trip's live times are asked again: `tripEvery` seconds after the last ask, for a leg with a stop. */
    fun tripDue(now: Double, lastAsk: Double, tripEvery: Double, hasStop: Boolean): Boolean = hasStop && now - lastAsk >= tripEvery

    /**
     * The change guide and the `change` event run on this pass: always while the trip has a ride after the one you're
     * on (at a change, `index` already is the next ride's leg), and on the last leg too, where the guide asks nothing
     * and the `change` event (`isLastLeg`) makes the core drop its change section. A one-ride trip has no change.
     */
    fun changeDue(index: Int, rideCount: Int, atChange: Boolean): Boolean = rideCount > 1 && (if (atChange) index else index + 1) <= rideCount

    /**
     * The next ride's board is asked again on this pass: none kept for its stop younger than [BOARD_KEEP] seconds, and
     * no ask for it in the last [BOARD_RETRY] seconds, so a failed ask (nothing kept) is not repeated on every 15 s pass
     * but no sooner than the trip fetch's fastest gate (`RideNet.TRIP_NEAR`) asked it before S3a.
     */
    fun boardDue(now: Double, keptAt: Double?, askedAt: Double?): Boolean =
        (keptAt == null || now - keptAt >= BOARD_KEEP) && (askedAt == null || now - askedAt >= BOARD_RETRY)

    const val BOARD_KEEP = 120.0
    const val BOARD_RETRY = RideNet.TRIP_NEAR

    /** At a change (Android): the leg index has moved on to the next ride, no vehicle yet, the arrival kept, asleep. */
    fun atChange(index: Int, vehicle: String?, changeArrived: Double?, asleep: Boolean): Boolean =
        index > 0 && vehicle == null && changeArrived != null && asleep
}
