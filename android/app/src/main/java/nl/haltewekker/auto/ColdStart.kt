package nl.haltewekker.auto

/**
 * (0.23.3, power wave P4, PLAN 3.2: and-net-L9, and-ui-L12, and-gps-L11) A light start of the app's process when no
 * screen asks for it (a widget, a job, a broadcast). Plain values, tested (`ColdStartTest`); Android only, no shared
 * vectors.
 *
 * The home circles (`Regions`): a start used to take every proximity alert away and add it again. Now `App.onCreate`
 * keeps them as they are only when nothing could be missing: the circles wanted now (after the permission check, at most
 * `Regions.MAX`) are exactly the ones stored as set (the same ids, centres, radii and entry/exit, in the same order: each
 * alert is keyed by its place in the list), and every stored circle's alert is still there (its PendingIntent, looked up
 * with FLAG_NO_CREATE, exists: it is gone after a restart, a force-stop or clearing the app's data, and Android drops it
 * once no alert holds it). Anything else sets them again, exactly as before. A restart, an app update, a clock or time
 * zone change (`BootReceiver`), a change of your places or the switches, and the auto-start screen's own resume set them
 * again whatever this says (unchanged).
 *
 * The background work (`Works.update`, `FriendWork.update`): set up once per phone start (Android's boot count) and app
 * version, and again whenever what it depends on changes (the school alarm on, the calendar watched, someone in Friends)
 * or a new day starts (a lost job is set up again within a day at most, more often than "once per start" asks). A boot
 * count Android doesn't give: every start, as before. A restart, an update and every settings change set it up whatever
 * this says (unchanged).
 */
object ColdStart {
    /** What a start does with the home circles, and why (for the field log: no places, no ids). */
    enum class Why(val words: String) {
        SAME("kept"),                        // wanted = stored, every alert still there
        NONE("none wanted"),                 // nothing wanted, nothing stored: nothing to do
        CHANGED("set again (changed)"),      // the wanted circles differ from the stored ones
        GONE("set again (an alert was gone)"),   // a stored circle's alert is no longer there (restart, force-stop)
    }

    data class Circles(val keep: Boolean, val why: Why)

    /**
     * The home circles at a start: kept ([Circles.keep]) only when [wanted] equals [stored] (list equality: order counts)
     * and [alive] holds true for each stored circle (one per stored circle, in its order; any other size: not known, so
     * set again).
     */
    fun circles(stored: List<RegionSpec>, wanted: List<RegionSpec>, alive: List<Boolean>): Circles {
        if (wanted != stored) return Circles(false, Why.CHANGED)
        if (stored.isEmpty()) return Circles(true, Why.NONE)
        if (alive.size != stored.size || alive.any { !it }) return Circles(false, Why.GONE)
        return Circles(true, Why.SAME)
    }

    /** The field log's line for a start's circles: how many and whether kept (never where or which). */
    fun line(c: Circles, count: Int): String = "start · home circles ${c.why.words}" + if (count > 0) " ($count)" else ""

    /** s: the same line again in the field log at most this often (a start can come many times an hour; ride lines stay). */
    const val LOG_AGAIN = 24 * 3600.0

    /** Whether to write [line] now: a different line from the last one written, or the same one [LOG_AGAIN] later. */
    fun logNow(line: String, lastLine: String?, lastAt: Double?, now: Double): Boolean {
        if (line != lastLine) return true
        val t = lastAt?.takeIf { it.isFinite() } ?: return true
        return now - t >= LOG_AGAIN || now < t
    }

    /**
     * The key the background work was last set up for: the phone's start ([bootCount], Android's boot count; null or
     * negative: not known), the app's [versionCode], what the work depends on ([inputs]) and the local [day]. Null: set
     * it up at every start (as before).
     */
    fun workKey(bootCount: Int?, versionCode: Int, inputs: String, day: String): String? {
        val b = bootCount?.takeIf { it >= 0 } ?: return null
        return "$b|$versionCode|$inputs|$day"
    }

    /** Set the background work up at this start: no key ([workKey] null), or a different one from the one kept. */
    fun workDue(kept: String?, key: String?): Boolean = key == null || kept != key
}
