package nl.haltewekker.work

/**
 * (0.23.2, power P3 2.5: and-net-L2; iOS ios-net-L7, ios-ui-L11, measure-L13) Background wakes only as often as something
 * is due. Both apps test both rules; Android runs [planEvery], iOS [wakeIn]. The school alarm itself (an exact alarm),
 * Works.early (75 minutes before it), the morning check, Leave now and a phone calendar change are as before.
 * docs/power-wave2-vectors.json `backgroundPace`.
 */
object BackgroundPace {
    const val PLAN_EVERY = 3600.0
    const val PLAN_QUIET = 6 * 3600.0
    /** `SchoolPlan.SOON` (36 h) and `SchoolPlan.FAR_AGAIN` (6 h): a day entering the near window is planned on time. */
    const val PLAN_SOON = 42 * 3600.0
    const val WAKE_EVERY = 50 * 60.0
    const val ALARM_NEAR = 3 * 3600.0
    const val NIGHT_MOST = 2 * 3600.0
    const val WAKE_LEAST = 60.0

    /** Android's school-plan job: hourly while the next class day's first class is at most 42 hours off, else every 6 hours.
     *  (Review fix) Hourly while a calendar link is set (`linked`): the job is the only background read of a link, so a
     *  class added to it is seen within the hour, as before (far days still make no planner call: `SchoolPlan.due`). */
    fun planEvery(classIn: Double?, linked: Boolean): Double {
        if (linked) return PLAN_EVERY
        val c = classIn?.takeIf { it.isFinite() } ?: return PLAN_QUIET
        return if (c <= PLAN_SOON) PLAN_EVERY else PLAN_QUIET
    }

    /** iOS's next background refresh: today's 50 minutes from 3 hours before the alarm and by day; at night 2 hours at
     *  most, and never past 3 hours before the alarm. */
    fun wakeIn(alarmIn: Double?, minute: Int): Double {
        val a = alarmIn?.takeIf { it.isFinite() }
        if (a != null && a > 0 && a <= ALARM_NEAR) return WAKE_EVERY
        if (!nl.haltewekker.widget.WidgetPace.night(minute)) return WAKE_EVERY
        var w = NIGHT_MOST
        if (a != null && a > ALARM_NEAR) w = minOf(w, a - ALARM_NEAR)
        return maxOf(WAKE_LEAST, w)
    }
}
