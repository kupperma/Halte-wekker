package nl.haltewekker.core

import kotlin.math.max

/*
 * (0.19.2, iOS 0.52.2 `HomeAround.swift`) The home: when its map follows you, which stops' departures come first, and
 * the song in the ride dock. Plain values, tested in `HomeAroundTest` against docs/home-around-vectors.json (its
 * `sheet` part is iOS's own: Android's home has no card over the map).
 */

/** Does the home map follow you when it starts? */
object HomeFollow {
    /** Away this long (s, the app in the background), the map follows you again when you're back. */
    const val LONG_GAP = 600.0
    const val SETTLE = 1.5
    const val REACH_CAP = 10.0

    /** `cold`: the app launched; `awayFor`: back after this long (null: not a return); `riding`: a ride or docked trip. */
    fun atStart(allowed: Boolean, cold: Boolean, awayFor: Double?, wasFollowing: Boolean, riding: Boolean): Boolean {
        if (!allowed) return wasFollowing
        if (cold || riding) return true
        if (awayFor != null && awayFor >= LONG_GAP) return true
        return wasFollowing
    }

    fun settling(since: Double, reached: Boolean): Boolean = since < SETTLE || (!reached && since < REACH_CAP)
}

/** Which stops around you come first. */
object NearCardPick {
    /** A stop with a departure within this time (s) comes first. */
    const val SOON_WINDOW = 5400.0
    /** The nearest stop further than this was asked for somewhere else. */
    const val STALE_METRES = 2000.0

    /** A stop: its id, and its first departure in seconds from now (null: none). */
    data class Stop(val id: String, val first: Double?)

    /** The stops nearest first, the ones with a departure soon first; at most `max`. */
    fun order(stops: List<Stop>, limit: Int): List<String> {
        val (soon, later) = stops.partition { isSoon(it.first) }
        return (soon + later).take(max(0, limit)).map { it.id }
    }

    fun isSoon(first: Double?): Boolean = first != null && first <= SOON_WINDOW

    fun stale(nearestMetres: Double?): Boolean = nearestMetres != null && nearestMetres.isFinite() && nearestMetres > STALE_METRES
}

/** The song in the ride dock: the player's while it plays, else Listening now's while it plays and is fresh. */
object DockSong {
    const val MAX_AGE = 600.0

    data class Seen(val title: String, val artist: String, val playing: Boolean, val age: Double?)
    data class Shown(val title: String, val artist: String, val from: String) {
        val line: String get() = if (artist.isEmpty()) title else "$title · $artist"
    }

    fun pick(player: Seen?, shared: Seen?): Shown? {
        player?.let { p -> shown(p, "player")?.let { return it } }
        val s = shared ?: return null
        val a = s.age ?: return null
        if (a < 0 || a >= MAX_AGE) return null
        return shown(s, "shared")
    }

    private fun shown(s: Seen, from: String): Shown? {
        val t = s.title.trim()
        if (!s.playing || t.isEmpty()) return null
        return Shown(t, s.artist.trim(), from)
    }
}
