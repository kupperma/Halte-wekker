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
     * no ask for it in the last `retry` seconds, the pass's trip-fetch gate (`RideNet.tripEvery`: 120 s far from the
     * stop, 45 s near it), so a failed ask (nothing kept) is not repeated on every 15 s pass and never sooner than the
     * trip fetch's gate asked it before S3a (S3a fix: far, a failed ask waited 45 s, under the old 120 s gate).
     */
    fun boardDue(now: Double, keptAt: Double?, askedAt: Double?, retry: Double): Boolean =
        (keptAt == null || now - keptAt >= BOARD_KEEP) && (askedAt == null || now - askedAt >= retry)

    const val BOARD_KEEP = 120.0

    /**
     * (S3a fix) The window's miss (`frame.change` missed outside the window) through the guide's hold (`MissCall.step`,
     * `key` one per next ride): null when it is not outside; else `MAYBE` for the first minute ("May have left · Look out
     * for it", no switch), then `MISSED` (told: the core's words and the switch to the ride instead). When the ride comes
     * back in the window the guide's own call takes the same hold and takes a told miss back.
     */
    fun windowMiss(hold: MissCall.Hold, outside: Boolean, key: String, now: Double): MissCall.Step? =
        if (outside) MissCall.step(hold, MissCall.Call.MISSED, key, now) else null

    /**
     * (travel S3b, change-8) s: the ride you move with by its own GPS (a detect look's find) counts this long for the
     * change call (`YouIn.movingWithKey`), as `MissCall.GPS_FRESH`.
     */
    const val MOVING_KEEP = 90.0

    /**
     * (travel S3b review, change-8, logs-7) The in-ride detect look's find is the ride you move with (`YouIn.movingWithKey`):
     * by its own GPS anywhere; at a change also by its live times or by its timetable while you move like a vehicle, as
     * iOS (`nextMovingWith`: a fitting look while going from the change, or away at speed on the planned ride inside
     * `TimetableStart.allowed`, a gate the look's timetable find already passed). So bus 1 with no GPS of its own (F10)
     * is "made" once you ride it, never "May have missed" until the start gate's third look.
     */
    fun movesWith(byGPS: Boolean, atChange: Boolean, moving: Boolean): Boolean = byGPS || (atChange && moving)

    /** (travel S4, carried over from S3b) How far from the stop you left and how fast, to be clearly away on a ride. */
    const val LEFT_METRES = 400.0
    const val LEFT_SPEED = 4.0
    const val LEFT_FRESH = 30.0
    const val LEFT_ACCURACY = 150.0

    /**
     * (travel S4, as iOS `leftAtSpeed(from:)`) Clearly away at speed from the stop you get on at: the last 3 fixes all at
     * [LEFT_SPEED] m/s or more, the last one at most [LEFT_FRESH] s old, better than [LEFT_ACCURACY] m and more than
     * [LEFT_METRES] from the stop. Fixes are `t, p, accuracy, speed` (VehicleMatch's).
     */
    fun leftAtSpeed(fixes: List<nl.haltewekker.match.Fix>, from: nl.haltewekker.core.GeoPoint?, now: Double): Boolean {
        val f = from ?: return false
        val last3 = fixes.takeLast(3)
        val last = last3.lastOrNull() ?: return false
        if (last3.size < 3 || last.t < now - LEFT_FRESH || !(last.accuracy >= 0 && last.accuracy < LEFT_ACCURACY)) return false
        if (!last3.all { it.speed >= LEFT_SPEED }) return false
        return nl.haltewekker.core.Geo.metres(last.p, f) > LEFT_METRES
    }

    /**
     * (travel S4, carried over from S3b; iOS `nextMovingWith` in the no-match branch) At a change the detect look found
     * nothing, and you're clearly away at speed from the stop while the planned ride may be started by its timetable
     * (`TimetableStart.allowed`): you move with the planned ride, so the change call says made, never "maybe missing".
     */
    fun movesWithPlanned(found: Boolean, atChange: Boolean, left: Boolean, allowed: Boolean): Boolean = !found && atChange && left && allowed

    /**
     * (travel S4 review fix, as iOS `liveDeparture(of:leg:)`) When the leg's ride leaves for [movesWithPlanned]'s
     * timetable gate: the core's departure of the change's ride (`frame.change.ride.dep`, live when known) when that ride
     * is this leg's ([legKey], `TravelSnapshot.rideKey`), else the leg's planned departure. A bus 6 min late is not "may
     * start by its timetable" 2 min before its planned time.
     */
    fun liveDeparture(changeRide: nl.haltewekker.travelcore.NextRideFrame?, legKey: String, planned: Double): Double =
        changeRide?.takeIf { it.key == legKey }?.dep?.at?.toDouble() ?: planned

    /** (travel S3b change-22; S4 kept in `RideState.switchedLegs`) The key of leg [k] when a Switch or Faster rewrote it. */
    fun switchedKey(k: Int, tripId: String?): String = "$k|$tripId"

    /** Leg [k] runs the ride a Switch or Faster chose: the core is told the ride was chosen (`switchedTo`). */
    fun switched(legs: List<String>, k: Int, tripId: String?): Boolean = switchedKey(k, tripId) in legs

    /**
     * (travel S4, carried over from S3b) The change's choices pool is asked before the `change` event reads it: at a change
     * onto a bus while the core's last call there isn't "made" ([madeBefore]), so the first pass at a change sends the
     * options too. The ask keeps its own 2-minute gate (`updateChoices`): no new ask. S4 review fix: "made" on Android
     * comes only from moving with the next ride ([movingWithNext]: the trip you move with, fresh, is the next ride's);
     * once that is gone this pass's call can't be "made", so the pool is asked first on that pass too, not one pass late.
     */
    fun choicesFirst(atChange: Boolean, nextIsTrain: Boolean, madeBefore: Boolean, movingWithNext: Boolean = true): Boolean =
        atChange && !nextIsTrain && !(madeBefore && movingWithNext)

    /** At a change (Android): the leg index has moved on to the next ride, no vehicle yet, the arrival kept, asleep. */
    fun atChange(index: Int, vehicle: String?, changeArrived: Double?, asleep: Boolean): Boolean =
        index > 0 && vehicle == null && changeArrived != null && asleep
}
