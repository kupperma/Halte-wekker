package nl.haltewekker.ride

/**
 * (0.21.3, iOS 0.54.3 `WatchKeep`) Field logs of every install: "wait · watching on" and then "watching off · closed" as
 * the sheet went. While a trip is docked its watching goes on with the sheet closed (or Plan, or the stops around you,
 * left): it stops only on × in the dock, the trip cleared, the trip starting or ending, or a time-out. Closing a sheet
 * that only looked (nothing docked) still stops it. Plain values, tested in `WatchKeepTest` (iOS `WatchKeepTests`).
 */
object WatchKeep {
    data class State(val watching: Boolean = false, val docked: Boolean = false)

    enum class Event(val why: String) {
        LOOK("looking"),                  // a sheet or Plan opened on ways: watched, nothing docked yet
        DOCK("docked"),                   // a trip docked (Go, Take, a planned one due): watched
        CLOSE("closed"),                  // the sheet, Plan or the stops around you closed
        CROSS("dock cleared"),            // × in the dock
        CLEAR("trip cleared"),            // the docked trip let go otherwise (replaced by one for later, gone)
        START("the trip started"),
        END("the trip ended"),
        TIME_OUT("timed out"),
    }

    /** The state after `e`, and why the watching stopped (null: it goes on, or wasn't on). */
    fun step(s: State, e: Event): Pair<State, String?> = when (e) {
        Event.LOOK -> State(watching = true, docked = s.docked) to null
        Event.DOCK -> State(watching = true, docked = true) to null
        Event.CLOSE -> if (s.docked) s to null else State() to (if (s.watching) e.why else null)
        Event.CROSS, Event.CLEAR, Event.START, Event.END, Event.TIME_OUT -> State() to (if (s.watching) e.why else null)
    }

    /** Closing it stops the watching: only when nothing is docked. */
    fun closeStops(docked: Boolean): Boolean = step(State(watching = true, docked = docked), Event.CLOSE).second != null
}

/**
 * (0.21.3, iOS 0.54.3 `WatchTrace`) Field, 3 December, 39986e75: watching for the 158 from 18:58, "held by standing"
 * every minute, bus speed suspected at 19:11, and at 19:20 the log just ends: no "watching off", no ride. The logs
 * couldn't say why. Next time they do: the standing look's line says what GPS it had (`gpsWords`, on the line that is
 * logged once a minute anyway), and when the app runs again after it was stopped while it watched, one line says so
 * and when the last look was (`endedUnseen`).
 */
object WatchTrace {
    /** "gps 9 in 30 s, newest 2 s ±8 m, 4 m/s" (or "gps none in 30 s"): the fixes of the last `window` seconds. */
    fun gpsWords(fixes: List<nl.haltewekker.match.Fix>, now: Double, window: Double = 30.0): String {
        val list = fixes.filter { now - it.t in 0.0..window }
        val n = list.maxByOrNull { it.t } ?: return "gps none in ${window.toInt()} s"
        val sp = if (n.speed.isFinite() && n.speed >= 0) ", ${n.speed.toInt()} m/s" else ""
        val acc = if (n.accuracy.isFinite() && n.accuracy >= 0) " ±${n.accuracy.toInt()} m" else ""
        return "gps ${list.size} in ${window.toInt()} s, newest ${(now - n.t).toInt()} s$acc$sp"
    }

    /**
     * The log (newest first, (time, text)): it was watching when the log stopped (a "watching on" or "again" with no
     * "watching off", ride start or ride end after it). The time of its last line then; else null.
     */
    fun endedUnseen(entries: List<Pair<Double, String>>): Double? {
        val newest = entries.firstOrNull()?.first ?: return null
        for ((_, text) in entries) {
            if (text.contains("wait · watching off") || text.startsWith("start ·") || text.startsWith("end ·") ||
                text.contains("wait · ended unseen")) return null
            if (text.contains("wait · watching on") || text.contains("wait · watching again")) return newest
        }
        return null
    }

    fun unseenLine(lastAt: String) = "wait · ended unseen · its last line $lastAt, no watching off: the app was stopped while it watched"
}
