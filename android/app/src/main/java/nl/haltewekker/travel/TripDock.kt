package nl.haltewekker.travel

import kotlin.math.ceil

/**
 * (0.10.26, iOS 0.43.5 `TripDock`) The trip dock: the trip you picked in one bar at the bottom, over the home and
 * Friends, watched as Fastest trip watches (`WaitStore`); once you're on board the ride screen takes over by itself.
 * picked -> watching -> boarding -> riding -> ended, and a departure that has gone. docs/trip-dock-vectors.json.
 */
object TripDock {
    enum class State { EMPTY, PICKED, WATCHING, BOARDING, RIDING, ENDED, GONE;
        val key: String get() = name.lowercase()
        companion object { fun of(k: String): State = valueOf(k.uppercase()) }
    }

    data class Input(val docked: Boolean, val leave: Double?, val departure: Double?, val now: Double,
                     val seen: Boolean = false, val riding: Boolean = false, val ended: Boolean = false)

    const val WATCH_WINDOW = 15 * 60.0
    const val GONE_AFTER = 60.0

    fun state(i: Input): State {
        if (i.riding) return State.RIDING
        if (!i.docked) return State.EMPTY
        if (i.ended) return State.ENDED
        if (i.seen) return State.BOARDING
        if (i.departure != null && i.now > i.departure + GONE_AFTER) return State.GONE
        val leave = i.leave ?: i.departure
        if (leave != null && leave - i.now <= WATCH_WINDOW) return State.WATCHING
        return State.PICKED
    }

    fun canDock(departure: Double, now: Double, maxHours: Double = 3.0): Boolean =
        departure > now - GONE_AFTER && departure - now <= maxHours * 3600

    fun opensRide(from: State, to: State): Boolean = to == State.RIDING && from != State.RIDING && from != State.EMPTY

    fun leaveWords(leave: Double, now: Double, time: String): String {
        val s = leave - now
        if (s <= 30) return "Leave now"
        val m = ceil(s / 60).toInt()
        if (m >= 60) return "Leave at $time"
        return "Leave in $m min"
    }

    fun status(s: State, leave: String, line: String, departed: String, next: String?): String = when (s) {
        State.EMPTY -> ""
        State.PICKED -> leave
        State.WATCHING -> "$leave · watching for the $line"
        State.BOARDING -> "On the $line? Checking…"
        State.RIDING -> "On your way"
        State.ENDED -> "Stopped watching"
        State.GONE -> if (next != null) "Your $departed has left · next $next" else "Your $departed has left"
    }
}
