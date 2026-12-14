package nl.haltewekker.travelcore

import nl.haltewekker.ride.WalkPlan
import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft
import nl.haltewekker.travel.TripDock

/**
 * The walk inputs (SPEC 4.7, all steps), built as `WalkPlan.mine` builds them: your learned speed (`Habits.walkSpeed`),
 * how many walks it is learned from, and the planner's pace (`HabitStore.pedestrianSpeed() ?: Habits.PLANNER_WALK`).
 */
data class WalkIn(val speedMps: Double? = null, val walks: Int = 0, val plannerSpeedMps: Double? = null)

/** (S6a) One fix the host heard: metres to the docked trip's first stop, its accuracy (m) and age (s) at the look. */
data class FixIn(val metres: Double, val acc: Double, val age: Double)

/**
 * TCReach (SPEC 4.7, S3b; iOS `TC.Reach`): may you still catch a ride. Vectors: docs/travel/tc-reach-vectors.json (its
 * `about` holds the rules). Pure: DueLeft's and DockHold's constants, no clock, no I/O.
 */
object Reach {
    const val CANCELLED = "cancelled"
    const val LEFT = "left"
    const val MAY_BE_LATE = "mayBeLate"
    const val TOO_LATE = "tooLate"
    const val CAN_RUN = "canRun"
    const val TO_COME = "toCome"

    /** Its own GPS read (fresh): past its stop, or not left it. */
    const val SEEN_LEFT = "left"
    const val SEEN_NOT_LEFT = "notLeft"

    /** m/s: your pace: the learned one once `WalkPlan.WALKS_NEEDED` walks, else the planner's, else a brisk walk. */
    fun pace(walk: WalkIn?): Double {
        if (walk == null) return DockHold.BRISK
        val sp = walk.speedMps
        if (walk.walks >= WalkPlan.WALKS_NEEDED && sp != null && sp.isFinite() && sp > 0) return sp
        val p = walk.plannerSpeedMps
        return if (p != null && p.isFinite() && p > 0) p else DockHold.BRISK
    }

    /**
     * Still to come, by `d`: too late at a brisk walk, only at a run (above your pace), or at your pace. A distance that
     * is not a finite number counts as unknown (to come), as iOS `TC.Reach.by` (S3b review). (S8a review) Plan asks it
     * at a no-live departure's timetable time (`Plan.rowState`: there only if it runs late is may be late).
     */
    fun by(t: Double, d: Double, metres: Double?, walk: WalkIn?): String {
        if (metres == null || !metres.isFinite() || metres <= DueLeft.NEAR_METRES) return TO_COME
        val left = d - t
        if (metres * DockHold.STREETS / DockHold.BRISK > left) return TOO_LATE
        if (metres * DockHold.STREETS / pace(walk) > left) return CAN_RUN
        return TO_COME
    }

    /** (S6a, dock-20, plan-16) The fix to trust: its index in the list and whether it is only rough. */
    data class Best(val index: Int, val rough: Boolean)

    const val BEST_ACC = 100.0
    const val BEST_AGE = 60.0
    const val ROUGH_ACC = 300.0
    const val ROUGH_AGE = 120.0

    /**
     * (S6a, SPEC 4.7) The newest fix (smallest age; ties: list order) with acc <= 100 m and age <= 60 s; else the newest
     * with acc <= 300 m and age <= 120 s, marked rough; else none. It replaces Android `Locator.last` (the dock and Plan):
     * a 900 m network fix never wins over a good GPS fix, and a 3 min old one is no fix at all. A fix whose numbers are
     * not finite is skipped.
     */
    fun best(fixes: List<FixIn>): Best? {
        fun pick(acc: Double, age: Double): Int? = fixes.indices
            .filter { val f = fixes[it]; f.metres.isFinite() && f.acc.isFinite() && f.age.isFinite() && f.acc <= acc && f.age <= age }
            .minWithOrNull(compareBy<Int>({ fixes[it].age }, { it }))
        pick(BEST_ACC, BEST_AGE)?.let { return Best(it, false) }
        return pick(ROUGH_ACC, ROUGH_AGE)?.let { Best(it, true) }
    }

    /**
     * (S6a, SPEC 4.7, INV-26) The one at-stop rule: on at `TripDock.AT_STOP_METRES` (120 m), kept while within
     * `DueLeft.NEAR_METRES` (200 m), off above that or with no best fix. `bit`: at the stop before.
     */
    fun atStop(bit: Boolean, metres: Double?): Boolean {
        if (metres == null || !metres.isFinite()) return false
        return metres <= TripDock.AT_STOP_METRES || (bit && metres <= DueLeft.NEAR_METRES)
    }

    fun verdict(t: Double, dep: TimeView?, cancelled: Boolean, metres: Double?, movingToward: Boolean, walk: WalkIn?, seen: String?): String {
        if (cancelled) return CANCELLED
        if (seen == SEEN_LEFT) return LEFT
        if (dep == null) return TO_COME
        val at = dep.at.toDouble()
        if (seen == SEEN_NOT_LEFT) return if (t > at) TO_COME else by(t, at, metres, walk)
        if (dep.source == Source.LIVE) {
            if (t > at + DueLeft.PASS_GRACE) return LEFT
            return by(t, at, metres, walk)
        }
        if (t > at + DueLeft.GRACE) return LEFT
        if (t > at + DueLeft.PASS_GRACE) {
            // K10: on your way there counts; moving toward the stop never disqualifies (`movingToward` is not read)
            val m = metres?.takeIf { it.isFinite() } ?: return LEFT
            return if (DockHold.reach(m, at + DueLeft.GRACE, t)) MAY_BE_LATE else LEFT
        }
        return by(t, at + DueLeft.GRACE, metres, walk)
    }

    // ---------------------------------------------------------------- S6b: the one leave clock (SPEC 4.7, INV-27)

    /** The planner's walking pace when the host passes none (`Habits.PLANNER_WALK`). */
    const val PLANNER_WALK = 1.2

    /** (S6b fix, SPEC 4.7) The walk over streets from the best fix's straight line: `round(metres × DockHold.STREETS)`. */
    fun streets(metres: Long?): Long? = metres?.let { Num.round(it * DockHold.STREETS) }

    /**
     * `WalkPlan.shown` over the host-passed walk inputs (never `WalkPlan.mine`) and the best fix's metres walked over
     * streets (× 1.3, as `DockHold.STREETS` and `Reach.verdict`): the straight line alone made the learned walk short.
     */
    fun shown(walkBefore: Int, metres: Long?, walk: WalkIn?): WalkPlan.Shown =
        WalkPlan.shown(walkBefore, streets(metres)?.toDouble(), walk?.speedMps, walk?.walks ?: 0, walk?.plannerSpeedMps ?: PLANNER_WALK)

    /**
     * (S6b) `leaveAt = WalkPlan.leave(depAt - walkBefore * 60, WalkPlan.shown(walkBefore, metres, walk))`: the planner's
     * walk before the departure, later by what your learned walk saves beyond the 2 min spare. Whole seconds.
     */
    fun leaveAt(depAt: Long, walkBefore: Int, metres: Long?, walk: WalkIn?): Long =
        Num.round(WalkPlan.leave((depAt - walkBefore * 60L).toDouble(), shown(walkBefore, metres, walk)))

    /** (S6b) The words of the leave clock: `TripDock.leaveWords(leaveAt, t, HH:MM of leaveAt)`. */
    fun leaveWords(leaveAt: Long, t: Double, tz: Int): String =
        TripDock.leaveWords(leaveAt.toDouble(), t, Num.hhmm(leaveAt.toDouble(), tz))
}
