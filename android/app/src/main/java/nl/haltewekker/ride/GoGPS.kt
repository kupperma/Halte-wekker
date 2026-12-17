package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.match.Fix

/**
 * (0.23.1, power P2 and-gps-L1; iOS 0.20.7 `GoGPS` in Thrift.swift) Watching before a trip (Fastest trip, a docked trip,
 * Plan watching) runs rough location while you stand and leave more than 3 minutes from now (0.23.2, power P3 2.1; P2: 12): the network provider (and
 * the passive one) every 20 s, the GPS chip only without a network provider (then once a minute). The best again the
 * moment you move (a fix at 2 m/s or more, or one further than 100 m plus accuracy from the newest), at 3 minutes before
 * you leave, on a bus or train's speed (`VehicleSpeed.suspect`) or on walking by the step detector (when on). No ride
 * runs during a watch, and a ride that starts asks for its own GPS (the watch's end sets the pace back to none), so the
 * wake alarm is not touched. docs/power-save-vectors.json `goGPS`.
 */
object GoGPS {
    /** Further than this from when you leave: rough is enough while you stand. (0.23.2, power P3 2.1: 3 minutes, was 12) */
    const val FAR_LEAD = 3 * 60.0
    const val MOVING_SPEED = 2.0            // m/s
    const val SPREAD = 100.0                // m beyond the fixes' accuracy
    const val WINDOW = 180.0
    const val MAX_ACCURACY = 200.0

    /**
     * The "interval" Android asks for the watch's rough tier (a key of its own, as `RideAccuracy.REDUCED_MS` is the ride's):
     * the network provider every [NETWORK_MS] (second review: with no distance filter, [NETWORK_FILTER]) and the passive one,
     * and the GPS chip at this pace with a [FILTER] m distance filter only when there is no network provider.
     */
    const val ROUGH_MS = 62_000L
    const val NETWORK_MS = 20_000L
    const val FILTER = 50.0
    /** The watch looks this often while rough (instead of every 6 s: `MotionRules.SLOW_LOOK`). */
    const val LOOK_EVERY = 15.0

    /** Rough GPS now: you leave more than 3 minutes from now (P2: 12) and you're standing. */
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

    /**
     * (Android only, second review) s: the longest silence trusted on the watch's network rough tier, by the phone's clock
     * (two of its fixes' time). The network provider is asked with no distance filter there ([NETWORK_FILTER]), so a
     * standing phone still hears it every 20 s; a provider gone quiet (no Wi-Fi scan, a stub or cache-only provider, no
     * known masts) can no longer show a move, so the best again.
     */
    const val QUIET_MOST = 2 * NETWORK_MS / 1000.0
    /** m: the watch's rough tier asks the network provider with no distance filter (its fixes are what show you stand). */
    const val NETWORK_FILTER = 0f

    /**
     * (Android only, review fix; not in the shared vectors) [standing] reads "no new fix" as "you didn't move". On iOS the
     * rough fixes are GPS-fused and Motion says "in a vehicle"; on Android the rough tier is the network provider alone,
     * so that holds only while the network sends fixes that can show a move. Trusted: the newest fix that came (`last`,
     * any provider) is usable (better than 200 m: rough cell fixes are dropped by [standing], so they could never end it
     * while you ride off), and (second review) with the network provider as the rough tier (`network`) it came at most
     * [QUIET_MOST] s ago by the phone's clock (`sinceHeard`; null: none heard). Without a network provider the rough tier
     * is the GPS chip itself (once a minute, 50 m): its silence means you did not move, as on iOS.
     * Not trusted: the best again at the next look, as before P2.
     */
    fun trusted(last: Fix?, sinceHeard: Double?, network: Boolean): Boolean {
        val f = last ?: return false
        if (!(f.accuracy.isFinite() && f.accuracy >= 0 && f.accuracy < MAX_ACCURACY)) return false
        if (!network) return true
        val q = sinceHeard?.takeIf { it.isFinite() } ?: return false
        return q <= QUIET_MOST
    }

    /**
     * (Android only, second review) Where the network's fixes can't show a move (cell-only, 500 m, or it goes quiet), the
     * watch went rough at a good GPS fix and back to the best at the network's first fix, every 20 s or so, all watch
     * long. Rough that ended only for that is held off (the best GPS, as before P2) for [HOLD], doubling each time in a
     * watch, at most [HOLD_MOST]: a few tries a watch, never less GPS than before.
     */
    const val HOLD = 5 * 60.0
    const val HOLD_MOST = 30 * 60.0

    /** The hold: how many times rough ended untrusted this watch, and until when the best GPS is held (phone clock). */
    data class Hold(val fails: Int = 0, val until: Double? = null) {
        fun held(now: Double): Boolean = until?.let { now < it } == true
    }

    /** The hold after `fails` times: [HOLD], doubling, at most [HOLD_MOST]. */
    fun holdFor(fails: Int): Double = if (fails <= 0) 0.0 else minOf(HOLD_MOST, HOLD * Math.pow(2.0, (fails - 1).toDouble()))

    /** One look's rough tier and hold: rough by [watchRough], trusted ([trusted]) and not held; rough that ends only
     *  because it is no longer trusted holds the best GPS ([holdFor]). */
    data class Step(val rough: Boolean, val hold: Hold, val untrusted: Boolean)

    fun step(wasRough: Boolean, hold: Hold, leaveIn: Double?, standing: Boolean, suspect: Boolean, walking: Boolean, fast: Boolean,
             trusted: Boolean, now: Double): Step {
        val roughElse = watchRough(leaveIn, standing, suspect, walking, fast)
        val failed = wasRough && roughElse && !trusted
        val h = if (failed) Hold(hold.fails + 1, now + holdFor(hold.fails + 1)) else hold
        return Step(roughElse && trusted && !h.held(now), h, failed)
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

    /** The watch's next look while rough: never sooner than [LOOK_EVERY]; the watch's own pace otherwise. (Second review)
     *  While rough on the network (`quietLeft`: s until its silence is [QUIET_MOST]), never later than that: a network
     *  gone quiet brings the best GPS back at once, not a look later. */
    fun lookWait(base: Double, rough: Boolean, quietLeft: Double? = null): Double {
        if (!rough) return base
        val w = maxOf(base, LOOK_EVERY)
        val q = quietLeft?.takeIf { it.isFinite() } ?: return w
        return minOf(w, maxOf(1.0, q + 0.5))
    }

    /** The field log's line when the watch's GPS goes rough or back to the best. */
    fun line(rough: Boolean): String =
        if (rough) "gps · watching, standing with more than 3 min to go: network location, every 20 s"
        else "gps · watching: the best again"

    // MARK: (0.23.2, power P3 2.1: and-gps-L6, iOS ios-gps-L6) the first stop waits as at a change

    /** m beyond the wake distance (with the time rule's reach) the leg's stop must be for the first stop's rough wait. */
    const val FIRST_STOP_ROOM = 2000.0

    /**
     * A trip waiting at its FIRST stop (the first leg, no vehicle found yet, asleep, "Save battery on long rides" on: the
     * host's part) waits on rough location as at a change: the leg's stop more than the wake distance and 2 km from your
     * newest fix (both known), and `ChangeWait.low` (stood still 3 minutes by your fixes, the leg leaving more than 3
     * minutes from now, not moving, not in a vehicle). The best again at once on any of those, and from 3 minutes before
     * it leaves: an earlier bus is seen a network fix later (20-40 s). (Review fix) The leg's alarm does NOT need the
     * vehicle first on Android (any good fix may ring it), so on a bus you boarded the best comes back by your fixes: a
     * move (a fix 60 m off or at 2 m/s, which a network fix every 20 s with no distance filter shows), walking, a bus or
     * train's speed, within the wake distance and 2 km of the leg's stop (2 km of warning before the wake point), and on
     * Android whenever the network can no longer show a move ([firstStopStep]). docs/power-save-vectors.json `goGPS.firstStop`.
     */
    fun firstStop(standingFor: Double?, departIn: Double?, moving: Boolean, inVehicle: Boolean, metresToStop: Double?, wakeMetres: Double?): Boolean {
        val m = metresToStop?.takeIf { it.isFinite() } ?: return false
        val w = wakeMetres?.takeIf { it.isFinite() } ?: return false
        if (m <= w + FIRST_STOP_ROOM) return false
        return ChangeWait.low(standingFor, departIn, moving, inVehicle)
    }

    /**
     * (Android only, review fix; as the watch's [step], DECISIONS D12) One look at the first stop's rough wait: [firstStop]
     * (`wait`), only with a network provider (`network`: the rough tier is the network every 20 s with no distance filter,
     * [ROUGH_MS], so a standing phone still hears it) whose fixes can show a move ([trusted] on a fix heard within
     * [QUIET_MOST], better than 200 m: so the distance `wait` was worked out from is fresh), and not held. A wait that ends
     * only because the network went quiet holds the best GPS ([holdFor]: 5 minutes, doubling, at most 30). Without a network
     * provider: the best, as before P3.
     */
    fun firstStopStep(wasLow: Boolean, hold: Hold, wait: Boolean, network: Boolean, trusted: Boolean, now: Double): Step {
        val ok = network && trusted
        val failed = wasLow && wait && !ok
        val h = if (failed) Hold(hold.fails + 1, now + holdFor(hold.fails + 1)) else hold
        return Step(wait && ok && !h.held(now), h, failed)
    }

    /**
     * (0.23.3, power wave P4, carry-over from P3; Android only, as D12 / D18) The change's own rough wait (0.10.9,
     * `ChangeWait.low`: stood 3 minutes at a change, the next ride more than 3 minutes off, not around one of its
     * departures) gets the first stop's guard ([firstStopStep]): the network every 20 s with no distance filter
     * ([ROUGH_MS]; it was the long ride's 300 m `RideAccuracy.REDUCED_MS`, whose silence can't tell a move), only with a
     * network provider whose fixes can show a move ([trusted]), and a wait that ends only because the network went quiet
     * holds the best GPS ([holdFor]: 5 minutes, doubling, at most 30). It only adds GPS: `low` false is the best as before;
     * `low` true is rough only while trusted and not held. Not in the shared vectors (iOS's rough wait is GPS-fused).
     */
    fun changeStep(wasLow: Boolean, hold: Hold, low: Boolean, network: Boolean, trusted: Boolean, now: Double): Step =
        firstStopStep(wasLow, hold, low, network, trusted, now)

    /** The field log's line when the change's wait goes rough or back to the best. */
    fun changeLine(low: Boolean): String =
        if (low) "gps · waiting at a change: network location every 20 s until 3 min before the next one" else "gps · the best again at the change"

    /** The field log's line when the first stop's wait goes rough or back to the best. */
    fun firstStopLine(low: Boolean): String =
        if (low) "gps · waiting at the first stop: network location every 20 s until 3 min before it leaves" else "gps · the best again at the first stop"
}
