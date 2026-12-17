package nl.haltewekker.school

/**
 * (0.23.2, power P3 2.6: miss-L2, and-net-L1, and-net-L17) A change re-plans only the days that changed. A full re-plan
 * of every class day ([forces]) only after a restart, an update, a time zone change, a clock change of more than 10
 * minutes, and 75 minutes before the alarm (the morning's live times); a calendar change, a calendar link's new text or
 * an hourly plan go through `SchoolPlan.due` per day: a moved first class or be-there time (a cancelled first class moves
 * it, or drops the day, cancelled at once) is planned again at once, so the alarm is never set later for a moved class.
 * docs/power-wave2-vectors.json `replan`.
 */
object Replan {
    const val CLOCK_JUMP = 600.0

    enum class Cause(val key: String) { BOOT("boot"), UPDATE("update"), TIMEZONE("timezone"), EARLY("early"), CLOCK("clock"),
        CALENDAR("calendar"), LINK("link"), HOURLY("hourly");
        companion object { fun of(key: String): Cause? = entries.firstOrNull { it.key == key } }
    }

    /** Plan every class day again for this cause (`jump`: how far the clock moved, s; null: not known, so it forces). */
    fun forces(cause: Cause, jump: Double?): Boolean = when (cause) {
        Cause.BOOT, Cause.UPDATE, Cause.TIMEZONE, Cause.EARLY -> true
        Cause.CLOCK -> jump?.takeIf { it.isFinite() }?.let { Math.abs(it) > CLOCK_JUMP } ?: true
        Cause.CALENDAR, Cause.LINK, Cause.HOURLY -> false
    }

    /**
     * How far the wall clock moved against the phone's own running clock since the offset was kept (s), from the kept
     * offset (wall − elapsed, s; null: none kept) and now's: null when none was kept (so a clock change forces).
     */
    fun jump(keptOffset: Double?, offset: Double): Double? = keptOffset?.takeIf { it.isFinite() }?.let { offset - it }
}
