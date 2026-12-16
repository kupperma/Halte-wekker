package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.match.Fix

/**
 * (0.23.1, power P2 item 1.6) Less waste on a ride, as plain rules. None of them reads or writes a wake input: the good
 * GPS fixes the wake rules use stay as they were, and near the stop (`RideNet.near`: within 10 minutes, or the wake
 * distance (with the time rule's reach) plus 5 km, or awake) nothing changes.
 */
object RideThrift {
    // MARK: (miss-L1, iOS `matchByJudging`'s `guard speed > 2.5`) no bus search while you stand

    const val STAND_SPEED = 2.5                 // m/s: at most this by your good fixes is standing
    const val STAND_WINDOW = 120.0              // s of fixes looked at
    const val STAND_ACCURACY = 150.0            // m: better than this is a good fix

    /**
     * Standing, by your good fixes: the newest fix is good (better than 150 m), there are at least 2 good ones in the
     * last 2 minutes, and their speed (the higher of the newest's own and the speed from the oldest to the newest) is
     * 2.5 m/s or less. Rough fixes (a train's 165 m), too few or none: not known (false), so the look runs as before.
     */
    fun standing(fixes: List<Fix>, now: Double): Boolean {
        val newest = fixes.maxByOrNull { it.t } ?: return false
        fun good(f: Fix) = f.accuracy.isFinite() && f.accuracy >= 0 && f.accuracy < STAND_ACCURACY
        if (!good(newest)) return false
        val w = fixes.filter { good(it) && now - it.t <= STAND_WINDOW && now - it.t >= -1 }.sortedBy { it.t }
        if (w.size < 2) return false
        val a = w.first(); val b = w.last()
        val own = if (b.speed.isFinite() && b.speed >= 0) b.speed else 0.0
        val track = Geo.metres(a.p, b.p) / maxOf(1.0, b.t - a.t)
        return maxOf(own, track) <= STAND_SPEED
    }

    /**
     * The ride's (and the region look's) search for the vehicle you're on runs now: moving like a vehicle (by your track,
     * the step detector), or with at least 3 fixes unless your good fixes say you stand. Only the standing looks go.
     */
    fun looks(movingLikeVehicle: Boolean, fixCount: Int, fixes: List<Fix>, now: Double): Boolean =
        movingLikeVehicle || (fixCount >= 3 && !standing(fixes, now))

    // MARK: (and-gps-L5) the network provider only as the best GPS's backup, far from the stop

    /** s with no good GPS fix before the network provider is asked again (as `DeadReckon.QUIET_AFTER`). */
    const val NET_QUIET = 15.0
    /** m: a GPS fix this good or better makes the network's fixes useless (the ride drops them then). */
    const val NET_GOOD = 60.0

    /**
     * The network provider beside the best GPS now. `gps`: the GPS chip is asked (without it, the network always);
     * `goodAge`: seconds since the last GPS fix of 60 m or better (null: none yet); `near`: near the stop (`RideNet.near`),
     * or a ride's wake not known: the network as before. Else only before the first good fix, and after 15 s without one.
     */
    fun networkWanted(gps: Boolean, goodAge: Double?, near: Boolean, quiet: Double = NET_QUIET): Boolean {
        if (!gps || near) return true
        val a = goodAge ?: return true
        return !(a.isFinite() && a < quiet)
    }

    /**
     * (review fix) The wait without a good GPS fix before the network is asked again, for the GPS asked every
     * `gpsMs`: 15 s, or the GPS's own gap and 10 s more when that is longer (the far tier's fix every 25 s: 35 s), so the
     * network isn't asked again between two of its fixes (it was, every 25 s: no saving, only churn).
     */
    fun netQuiet(gpsMs: Long): Double = maxOf(NET_QUIET, gpsMs / 1000.0 + 10.0)

    /**
     * (second review) The network backup's wait: seconds until it is asked again (0: now), or null: no wait (not a backup,
     * on already, or no good GPS fix yet). Every look at the network starts it when the network rests (`RideService.applyNet`),
     * so a change of pace right after a good fix (which drops the old wait) never leaves it off until the next tick: it
     * comes back `quiet` s after the last good fix, as the guard says.
     */
    fun netWait(backup: Boolean, on: Boolean, goodAge: Double?, quiet: Double): Double? {
        if (!backup || on) return null
        val a = goodAge?.takeIf { it.isFinite() } ?: return null
        return maxOf(0.0, quiet - a)
    }

    /** A GPS fix that makes the network's fixes useless for the next 15 s. */
    fun goodGps(accuracy: Double): Boolean = accuracy.isFinite() && accuracy >= 0 && accuracy <= NET_GOOD

    // MARK: (and-gps-L8) no place-guessing in the cheap GPS tiers

    /**
     * Dead reckoning runs only on the best GPS: not on the far tier (a fix every 25 s), the reduced one (the network
     * provider) or waiting at a change, while [reckonMayPause] (`mayPause`) says its time rule could not ring there; once
     * it could, or the best is back, the reckoning's next step (every 5 s) guesses again from your last good fix, as before.
     */
    fun reckons(roughGPS: Boolean, reducedGPS: Boolean, changeLowGPS: Boolean, mayPause: Boolean): Boolean =
        !(roughGPS || reducedGPS || changeLowGPS) || !mayPause

    /** m of room on top of the time rule's reach before the reckoning may pause (as `RideNet.NEAR_MARGIN`). */
    const val RECKON_ROOM = RideNet.NEAR_MARGIN
    /**
     * m/s no train or bus goes faster than (a high-speed line's 300 km/h; a bus on the motorway with room): the bound of
     * how far you can have gone since your last good fix (a reckoned place can follow the vehicle's own GPS, which is
     * where it really is, so the reckoning's own top speed is not a bound there).
     */
    const val BOUND_TRAIN = 85.0
    const val BOUND_BUS = 35.0

    /**
     * (review fix: never later) A cheap tier may pause the reckoning only while its time rule could not ring, whatever the
     * wake setting: a reckoned place rings only by the time rule (`DeadReckon.decide`, your minutes even with wake by
     * distance), and that rule needs the distance left within its reach (your minutes, learned ones included, at the top
     * speed: `WakeRule.reach`). So: the nearest you can be by your last good fix (`goodMetres` from the stop, less its
     * accuracy and [BOUND_TRAIN] / [BOUND_BUS] (or its own speed, if faster) over its age and two steps) is more than that
     * reach and [RECKON_ROOM] more (the route's side step, the timetable's 50 m);
     * and the stop is not within 10 minutes (or your minutes and a step, if more) by its live time. Anything not known:
     * it reckons, as before.
     */
    fun reckonMayPause(secondsToStop: Double?, goodMetres: Double?, goodAccuracy: Double?, goodAge: Double?, goodSpeed: Double?,
                       minutes: Int, isTrain: Boolean): Boolean {
        if (secondsToStop != null && (!secondsToStop.isFinite() || secondsToStop <= maxOf(RideNet.NEAR_WITHIN, minutes * 60.0 + 2 * DeadReckon.EVERY))) return false
        val d = goodMetres?.takeIf { it.isFinite() && it >= 0 } ?: return false
        val a = goodAccuracy?.takeIf { it.isFinite() && it >= 0 } ?: return false
        val age = goodAge?.takeIf { it.isFinite() && it >= 0 } ?: return false
        val top = maxOf(if (isTrain) BOUND_TRAIN else BOUND_BUS, goodSpeed?.takeIf { it.isFinite() && it > 0 } ?: 0.0)
        val nearest = d - a - top * (age + 2 * DeadReckon.EVERY)
        return nearest > WakeRule.reach(isTrain, minutes) + RECKON_ROOM
    }

    // MARK: (and-gps-L9, iOS `GPSPolicy` .finished -> .off) GPS off after the last stop

    /** The GPS "interval" key after the last stop: only the fixes others ask for (the passive provider), until the end. */
    const val FINISHED_MS = 63_000L

    /** The trip's GPS after the last stop: none of its own (no alarm is due; the arrival fix stays for auto-start). */
    fun ownGps(finished: Boolean): Boolean = !finished
}
