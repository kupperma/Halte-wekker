package nl.haltewekker.travelcore

import nl.haltewekker.ride.WalkPlan
import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft

/**
 * The walk inputs (SPEC 4.7, all steps), built as `WalkPlan.mine` builds them: your learned speed (`Habits.walkSpeed`),
 * how many walks it is learned from, and the planner's pace (`HabitStore.pedestrianSpeed() ?: Habits.PLANNER_WALK`).
 */
data class WalkIn(val speedMps: Double? = null, val walks: Int = 0, val plannerSpeedMps: Double? = null)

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
     * is not a finite number counts as unknown (to come), as iOS `TC.Reach.by` (S3b review).
     */
    private fun by(t: Double, d: Double, metres: Double?, walk: WalkIn?): String {
        if (metres == null || !metres.isFinite() || metres <= DueLeft.NEAR_METRES) return TO_COME
        val left = d - t
        if (metres * DockHold.STREETS / DockHold.BRISK > left) return TOO_LATE
        if (metres * DockHold.STREETS / pace(walk) > left) return CAN_RUN
        return TO_COME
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
}
