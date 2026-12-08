package nl.haltewekker.travel

import kotlin.math.ceil

/**
 * (0.10.26, iOS 0.43.5 `TripDock`) The trip dock: the trip you picked in one bar at the bottom, over the home and
 * Friends, watched as Fastest trip watches (`WaitStore`); once you're on board the ride screen takes over by itself.
 * picked -> watching -> boarding -> riding -> ended, and a departure that has gone. docs/trip-dock-vectors.json.
 */
object TripDock {
    /** (0.12.0, iOS 0.45.0) LEAVE_SOON, AT_STOP and CHANGE: what you see, from signals the app already has. */
    enum class State(val key: String) {
        EMPTY("empty"), PICKED("picked"), WATCHING("watching"), BOARDING("boarding"), RIDING("riding"), ENDED("ended"), GONE("gone"),
        LEAVE_SOON("leaveSoon"), AT_STOP("atStop"), CHANGE("change");
        companion object { fun of(k: String): State = values().first { it.key == k } }
    }

    data class Input(val docked: Boolean, val leave: Double?, val departure: Double?, val now: Double,
                     val seen: Boolean = false, val riding: Boolean = false, val ended: Boolean = false,
                     val atStop: Boolean = false, val change: Boolean = false,
                     /** (0.21.26, iOS 0.54.24) past its time with no live time, at its stop: it may be late (`DueLeft`), not gone. */
                     val late: Boolean = false)

    const val WATCH_WINDOW = 15 * 60.0
    const val GONE_AFTER = 60.0
    const val LEAVE_SOON_WINDOW = 2 * 60.0
    const val AT_STOP_METRES = 120.0

    fun state(i: Input): State {
        if (i.change) return State.CHANGE
        if (i.riding) return State.RIDING
        if (!i.docked) return State.EMPTY
        if (i.ended) return State.ENDED
        if (i.seen) return State.BOARDING
        if (i.late) return State.AT_STOP
        if (i.departure != null && i.now > i.departure + GONE_AFTER) return State.GONE
        if (i.atStop) return State.AT_STOP
        val leave = i.leave ?: i.departure ?: return State.PICKED
        if (leave - i.now > WATCH_WINDOW) return State.PICKED
        val toCome = (i.departure ?: Double.POSITIVE_INFINITY) > i.now
        if (leave - i.now <= LEAVE_SOON_WINDOW && toCome) return State.LEAVE_SOON
        return State.WATCHING
    }

    /** At the first stop: no walk left to it and this close; null metres (no fix): not known. */
    fun atStop(walkBefore: Int, metres: Double?): Boolean = metres != null && walkBefore == 0 && metres < AT_STOP_METRES

    /** "now", "in 3 min", "at 08:15" (an hour or more). */
    fun dueWords(departure: Double, now: Double, time: String): String {
        val s = departure - now
        if (s <= 30) return "now"
        val m = ceil(s / 60).toInt()
        if (m >= 60) return "at $time"
        return "in $m min"
    }

    /** The dock at a change, its second line: "IC 08:19 · platform 3 · 4 min walk". */
    fun changeWords(line: String, time: String, platform: String?, walk: Int): String {
        val parts = mutableListOf("$line $time")
        if (!platform.isNullOrEmpty()) parts.add("platform $platform")
        if (walk > 0) parts.add("$walk min walk")
        return parts.joinToString(" · ")
    }

    fun filled(s: State): Boolean = s == State.LEAVE_SOON

    fun canDock(departure: Double, now: Double, maxHours: Double = 3.0): Boolean =
        departure > now - GONE_AFTER && departure - now <= maxHours * 3600

    fun opensRide(from: State, to: State): Boolean = to == State.RIDING && from != State.RIDING && from != State.EMPTY && from != State.CHANGE

    fun leaveWords(leave: Double, now: Double, time: String): String {
        val s = leave - now
        if (s <= 30) return "Leave now"
        val m = ceil(s / 60).toInt()
        if (m >= 60) return "Leave at $time"
        return "Leave in $m min"
    }

    fun status(s: State, leave: String, line: String, departed: String, next: String?,
               walk: String? = null, stop: String? = null, due: String? = null, there: String? = null): String = when (s) {
        State.EMPTY -> ""
        State.PICKED -> leave
        State.WATCHING -> "$leave · watching for the $line"
        State.LEAVE_SOON -> if (!walk.isNullOrEmpty()) "$leave · $walk" else "$leave · watching for the $line"
        State.AT_STOP -> "At ${stop ?: "the stop"} · the $line" + (due?.let { " $it" } ?: "")
        State.BOARDING -> "On the $line? Checking…"
        State.RIDING -> "On your way"
        State.CHANGE -> "Change at ${stop ?: "your stop"}"
        State.ENDED -> if (!there.isNullOrEmpty()) "You’re at $there" else "Stopped watching"
        State.GONE -> if (next != null) "Your $departed has left · next $next" else "Your $departed has left"
    }
}
