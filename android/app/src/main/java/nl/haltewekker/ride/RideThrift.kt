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
    fun networkWanted(gps: Boolean, goodAge: Double?, near: Boolean): Boolean {
        if (!gps || near) return true
        val a = goodAge ?: return true
        return !(a.isFinite() && a < NET_QUIET)
    }

    /** A GPS fix that makes the network's fixes useless for the next 15 s. */
    fun goodGps(accuracy: Double): Boolean = accuracy.isFinite() && accuracy >= 0 && accuracy <= NET_GOOD

    // MARK: (and-gps-L8) no place-guessing in the cheap GPS tiers

    /**
     * Dead reckoning runs only on the best GPS: not on the far tier (a fix every 25 s), the reduced one (the network
     * provider) or waiting at a change. Those hold only far from the stop and end by time on the ride's tick; once the
     * best is back the reckoning's next step (every 5 s) guesses again from your last good fix, as before.
     */
    fun reckons(roughGPS: Boolean, reducedGPS: Boolean, changeLowGPS: Boolean): Boolean = !roughGPS && !reducedGPS && !changeLowGPS

    // MARK: (and-gps-L9, iOS `GPSPolicy` .finished -> .off) GPS off after the last stop

    /** The GPS "interval" key after the last stop: only the fixes others ask for (the passive provider), until the end. */
    const val FINISHED_MS = 63_000L

    /** The trip's GPS after the last stop: none of its own (no alarm is due; the arrival fix stays for auto-start). */
    fun ownGps(finished: Boolean): Boolean = !finished
}
