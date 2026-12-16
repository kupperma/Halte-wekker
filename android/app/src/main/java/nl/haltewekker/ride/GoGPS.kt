package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.match.Fix

/**
 * (0.23.1, power P2 and-gps-L1; iOS 0.20.7 `GoGPS` in Thrift.swift) Watching before a trip (Fastest trip, a docked trip,
 * Plan watching) runs rough location while you stand and leave more than 12 minutes from now: the network provider (and
 * the passive one) every 20 s, the GPS chip only without a network provider (then once a minute). The best again the
 * moment you move (a fix at 2 m/s or more, or one further than 100 m plus accuracy from the newest), at 12 minutes before
 * you leave, on a bus or train's speed (`VehicleSpeed.suspect`) or on walking by the step detector (when on). No ride
 * runs during a watch, and a ride that starts asks for its own GPS (the watch's end sets the pace back to none), so the
 * wake alarm is not touched. docs/power-save-vectors.json `goGPS`.
 */
object GoGPS {
    /** Further than this from when you leave: rough is enough while you stand. */
    const val FAR_LEAD = 12 * 60.0
    const val MOVING_SPEED = 2.0            // m/s
    const val SPREAD = 100.0                // m beyond the fixes' accuracy
    const val WINDOW = 180.0
    const val MAX_ACCURACY = 200.0

    /**
     * The "interval" Android asks for the watch's rough tier (a key of its own, as `RideAccuracy.REDUCED_MS` is the ride's):
     * the network provider every [NETWORK_MS] and the passive one, both with a [FILTER] m distance filter, and the GPS chip
     * at this pace only when there is no network provider.
     */
    const val ROUGH_MS = 62_000L
    const val NETWORK_MS = 20_000L
    const val FILTER = 50.0
    /** The watch looks this often while rough (instead of every 6 s: `MotionRules.SLOW_LOOK`). */
    const val LOOK_EVERY = 15.0

    /** Rough GPS now: you leave more than 12 minutes from now and you're standing. */
    fun coarse(leaveIn: Double?, standing: Boolean): Boolean {
        if (!standing) return false
        val l = leaveIn ?: return false
        if (!l.isFinite()) return false
        return l > FAR_LEAD
    }

    /** Rough GPS for the watch: [coarse], and no bus or train's speed suspected (the best at once then, as iOS). */
    fun rough(leaveIn: Double?, standing: Boolean, suspect: Boolean): Boolean = !suspect && coarse(leaveIn, standing)

    /**
     * (Android) The watch's rough tier, with the step detector's walking (when on) as moving too: a walk to the stop
     * brings the best at once, before the rough fixes show it.
     */
    fun watchRough(leaveIn: Double?, standing: Boolean, suspect: Boolean, walking: Boolean): Boolean = !walking && rough(leaveIn, standing, suspect)

    /**
     * Standing, by your fixes (newest last): none of the last 3 minutes with a speed of 2 m/s or more, and none further
     * from the newest than 100 m beyond their accuracy. No fix in those 3 minutes after earlier ones: nothing moved you far
     * enough for a new one, so still standing. No usable fixes at all: not known (not standing).
     */
    fun standing(fixes: List<Fix>, now: Double): Boolean {
        val usable = fixes.filter { it.accuracy.isFinite() && it.accuracy >= 0 && it.accuracy < MAX_ACCURACY }
        if (usable.isEmpty()) return false
        val recent = usable.filter { now - it.t <= WINDOW }
        val last = recent.lastOrNull() ?: return true
        if (recent.any { it.speed.isFinite() && it.speed >= MOVING_SPEED }) return false
        return recent.none { Geo.metres(it.p, last.p) > SPREAD + maxOf(it.accuracy, last.accuracy) }
    }

    /** When you leave: the soonest start of the watched ways (null: none). The soonest, so any way near brings the best. */
    fun leaveIn(starts: List<Double>, now: Double): Double? = starts.filter { it.isFinite() }.minOrNull()?.let { it - now }

    /** The watch's next look while rough: never sooner than [LOOK_EVERY]; the watch's own pace otherwise. */
    fun lookWait(base: Double, rough: Boolean): Double = if (rough) maxOf(base, LOOK_EVERY) else base

    /** The field log's line when the watch's GPS goes rough or back to the best. */
    fun line(rough: Boolean): String =
        if (rough) "gps · watching, standing with more than 12 min to go: network location, every 20 s"
        else "gps · watching: the best again"
}
