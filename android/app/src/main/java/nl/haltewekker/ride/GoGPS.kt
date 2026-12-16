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
     * brings the best at once, before the rough fixes show it. (Review fix) Moving like a bus or train by the watch's own
     * rule (`fast`: `WaitStart.movingRule`) brings the best at once too.
     */
    fun watchRough(leaveIn: Double?, standing: Boolean, suspect: Boolean, walking: Boolean, fast: Boolean = false): Boolean =
        !walking && !fast && rough(leaveIn, standing, suspect)

    /** s the network gets, once the watch went rough, to send a fix; none by then: the best again (`trusted`). */
    const val HEARD_WITHIN = 30.0

    /**
     * (Android only, review fix; not in the shared vectors) [standing] reads "no new fix" as "you didn't move". On iOS the
     * rough fixes are GPS-fused and Motion says "in a vehicle"; on Android the rough tier is the network provider alone,
     * so that holds only while the network sends fixes that can show a move. Trusted: the newest fix that came (`last`,
     * any provider) is usable (better than 200 m: rough cell fixes are dropped by [standing], so they could never end it
     * while you ride off), and, once rough for [HEARD_WITHIN] s (`roughFor`), a fix came since it went rough (`heard`).
     * Not trusted: the best again at the next look, as before P2.
     */
    fun trusted(last: Fix?, roughFor: Double?, heard: Boolean): Boolean {
        val f = last ?: return false
        if (!(f.accuracy.isFinite() && f.accuracy >= 0 && f.accuracy < MAX_ACCURACY)) return false
        val r = roughFor ?: return true
        return heard || r < HEARD_WITHIN
    }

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

    /**
     * When you leave: the start of the way the watch waits for (null: none). (Review fix) The watched way alone (the one
     * the core and the watch's asks anchor on: `WatchedRide.watched`, the first not left), as iOS keys on `GoStore.best`:
     * a way of the request that already left, or another one leaving sooner, no longer keeps the best GPS on all watch
     * long. An earlier bus may be seen 20-40 s later (PLAN 1.2); you moving brings the best at once.
     */
    fun leaveIn(watchedStart: Double?, now: Double): Double? = watchedStart?.takeIf { it.isFinite() }?.let { it - now }

    /** [leaveIn] of a watch request's ways: the watched one's start (`WatchedRide.watched`). */
    fun watchLeaveIn(ways: List<nl.haltewekker.data.DoorTrip>, live: Map<String, nl.haltewekker.travel.DockFresh.Live>,
                     here: nl.haltewekker.travel.WatchedRide.Fix?, now: Double): Double? =
        leaveIn(nl.haltewekker.travel.WatchedRide.watched(ways, live, here, now)?.start, now)

    /** The watch's next look while rough: never sooner than [LOOK_EVERY]; the watch's own pace otherwise. */
    fun lookWait(base: Double, rough: Boolean): Double = if (rough) maxOf(base, LOOK_EVERY) else base

    /** The field log's line when the watch's GPS goes rough or back to the best. */
    fun line(rough: Boolean): String =
        if (rough) "gps · watching, standing with more than 12 min to go: network location, every 20 s"
        else "gps · watching: the best again"
}
