package nl.haltewekker.widget

/**
 * (0.23.2, power P3 2.4: and-net-L5, and-ui-L1, and-ui-L2, and-net-L8, and-ui-L4; iOS ios-net-L13, ios-ui-L3,
 * ios-gps-L10) How long until a widget asks the network again: rare reloads while the next leave is far, and at night
 * (a widget then may be up to 2 hours old; the " · not refreshed" note shows as before when a reload was due and
 * failed). The per-minute redraws that ask nothing stay as they are. Only what the widget shows: no alarm, no trip.
 * docs/power-wave2-vectors.json `widgetPace`.
 */
object WidgetPace {
    const val NEAR = 12 * 60.0
    const val FAILED = 10 * 60.0
    const val FAR_FROM = 90 * 60.0
    const val LEAD = 60 * 60.0
    const val DAY_MOST = 60 * 60.0
    const val NIGHT_MOST = 2 * 3600.0
    const val NIGHT_FROM = 23 * 60
    const val NIGHT_TO = 6 * 60
    const val STOP_NEAR = 12 * 60.0
    const val STOP_WITHIN = 60 * 60.0

    /** Night: from 23:00 to before 06:00 (minutes after local midnight). */
    fun night(minute: Int): Boolean = minute >= NIGHT_FROM || minute < NIGHT_TO

    /**
     * Next leave's planner reload (s from now): 10 minutes after a failed ask; 12 minutes while the picked leave is at most
     * 90 minutes off (or nothing is picked, by day); else an hour before it, at most an hour by day and 2 hours at night.
     */
    fun leave(leaveIn: Double?, minute: Int, failed: Boolean): Double {
        if (failed) return FAILED
        val most = if (night(minute)) NIGHT_MOST else DAY_MOST
        val l = leaveIn?.takeIf { it.isFinite() } ?: return if (night(minute)) NIGHT_MOST else NEAR
        if (l <= FAR_FROM) return NEAR
        return maxOf(NEAR, minOf(l - LEAD, most))
    }

    /** The stop board's own refresh (`StopBoardCore.timeline`'s `refresh`): 12 minutes with a departure within the hour,
     *  else an hour by day and 2 hours at night (its earlier reloads when the board runs short stay). */
    fun stop(firstIn: Double?, minute: Int): Double {
        val f = firstIn?.takeIf { it.isFinite() }
        if (f != null && f <= STOP_WITHIN) return STOP_NEAR
        return if (night(minute)) NIGHT_MOST else DAY_MOST
    }

    /**
     * (Android only, and-ui-L1) Next leave's next redraw while its words can't change: the planned leave is an hour or more
     * off ("Leave 08:12", not "Leave in 59 min"), so the next one is when it turns 60 minutes off (or the next leave-time
     * moment, or the reload, whichever comes first: the host's `min`), not the next minute. `leaveAt` null: the next minute.
     */
    fun nextDraw(now: Double, leaveAt: Double?): Double {
        val minute = (Math.floor(now / 60) + 1) * 60
        val l = leaveAt?.takeIf { it.isFinite() } ?: return minute + 1
        val turn = l - 60 * 60.0
        return if (turn > minute) turn else minute + 1
    }

    /** (Android only, and-ui-L4) A Near me widget's forced reload when the app comes back: only when its last ask is 3
     *  minutes old or more, or you moved 250 m or more since (null: not known, so it asks). */
    const val NEAR_ME_AGE = 3 * 60.0
    const val NEAR_ME_MOVED = 250.0
    fun nearMeDue(sinceAsk: Double?, movedMetres: Double?): Boolean {
        val a = sinceAsk?.takeIf { it.isFinite() } ?: return true
        if (a < 0 || a >= NEAR_ME_AGE) return true
        val m = movedMetres?.takeIf { it.isFinite() } ?: return true
        return m >= NEAR_ME_MOVED
    }
}
