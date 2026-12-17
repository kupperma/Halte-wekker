package nl.haltewekker.ride

/**
 * (0.23.2, power P3 2.2: and-gps-L2, iOS ios-gps-L3) A watch before a trip you went away from ends by itself, also when
 * you moved 300 m or more (the travel core's own rule, `travelcore.Watch.mayStop`, ends one only when you stayed): the
 * watched way (the current docked one; with all left, the one that left last) has left 20 minutes ago and nothing holds
 * it, no deadline is ahead (iOS; Android has none), your newest fix is usable, you are more than 400 m (beyond its
 * accuracy) from every stop of the watch's ways, and you were not at a bus or train's speed, and nothing moved with you,
 * for 10 minutes. Never at a stop of the trip, never at bus speed; the host ends it with the quiet "Stopped watching"
 * notice. The watch only looks for the bus you get on: no ride runs, so no alarm is touched.
 * docs/power-wave2-vectors.json `watchEnd`.
 */
object WatchEnd {
    const val AFTER = 20 * 60.0
    const val AWAY_METRES = 400.0
    const val CALM = 10 * 60.0
    const val MAX_ACCURACY = 200.0

    /** The reason the host logs and the notice's words. */
    const val WHY = "you went elsewhere"
    const val NOTICE = "The trip you were waiting for has gone and you went elsewhere"

    fun away(left: Boolean, sinceAnchor: Double?, nearestStop: Double?, accuracy: Double, calmFor: Double?, deadlineIn: Double?): Boolean {
        if (!left) return false
        val since = sinceAnchor?.takeIf { it.isFinite() } ?: return false
        if (since < AFTER) return false
        if (deadlineIn != null && (!deadlineIn.isFinite() || deadlineIn > 0)) return false
        if (!(accuracy.isFinite() && accuracy >= 0 && accuracy < MAX_ACCURACY)) return false
        val m = nearestStop?.takeIf { it.isFinite() } ?: return false
        if (m - accuracy <= AWAY_METRES) return false
        val calm = calmFor?.takeIf { it.isFinite() } ?: return false
        return calm >= CALM
    }
}
