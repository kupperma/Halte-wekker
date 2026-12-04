package nl.haltewekker.travel

/**
 * (0.21.2, iOS 0.54.2 `TripLoad`) What Plan's results do when the planner doesn't answer. Field, 4 Dec 2026 20:09 at
 * Eindhoven Centraal, To Home: a bare axis and "Transitous didn't answer in time", while the planner answered by hand
 * in 1 s. The extra "via" questions (`TripVariety`, 7 s to the first byte there) shared the main question's lane, its
 * places and its trouble note; one failed try was the end of it. Now: the main question is tried once more after a
 * short pause; still nothing, the last good answer for the same from and to stands in ("from 2 min ago"); nothing to
 * stand in, the card says so with Try again and the stop's departures board. Plain values (tested; the same rules on
 * iOS, docs/trip-load-vectors.json).
 */
object TripLoad {
    const val RETRY_BASE = 1.5
    const val RETRY_LONGEST = 6.0
    const val STALE_MAX_AGE = 30 * 60.0
    const val STALE_MAX_MOVED = 1000.0
    /** What the note under the card says when the planner can't be reached (no vendor's name). */
    const val TOAST = "Couldn’t reach the trip planner"

    /** No question of it brought a trip and at least one of them failed (not an answer with no trips, not a 4xx). */
    fun failed(trips: Int, errors: Int): Boolean = trips <= 0 && errors > 0

    /** Seconds before the one automatic retry (`attempt` 0: the first try just failed), null for none. */
    fun retryDelay(attempt: Int, failed: Boolean, coolingLeft: Double?): Double? {
        if (!failed || attempt != 0) return null
        var wait = RETRY_BASE
        if (coolingLeft != null && coolingLeft.isFinite() && coolingLeft > wait) wait = coolingLeft
        return minOf(RETRY_LONGEST, wait)
    }

    /** A last good answer: when it came, where you were (null: a place, not where you are), when its trips leave. */
    data class Stale(val savedAt: Double, val fromLat: Double?, val fromLon: Double?, val departures: List<Double>)

    fun staleUsable(s: Stale?, now: Double, fromLat: Double?, fromLon: Double?): Boolean {
        if (s == null) return false
        val age = now - s.savedAt
        if (age < 0 || age > STALE_MAX_AGE) return false
        if (s.fromLat != null && s.fromLon != null) {
            if (fromLat == null || fromLon == null) return false
            if (TripVariety.distance(s.fromLat, s.fromLon, fromLat, fromLon) > STALE_MAX_MOVED) return false
        }
        return s.departures.any { it > now - 60 }
    }

    enum class Show(val word: String) { FRESH("fresh"), STALE("stale"), FAILED("failed"), NONE("none") }

    fun decide(freshCount: Int, failed: Boolean, staleOK: Boolean): Show = when {
        freshCount > 0 -> Show.FRESH
        !failed -> Show.NONE
        staleOK -> Show.STALE
        else -> Show.FAILED
    }

    /** "Couldn't refresh · from 2 min ago". */
    fun staleText(age: Double): String {
        val m = Math.floor(maxOf(0.0, age) / 60).toInt()
        return "Couldn’t refresh · " + (if (m < 1) "from just now" else "from $m min ago")
    }

    data class Empty(val title: String, val detail: String, val primary: String, val secondary: String?)

    /** The card with no trips in it (never a bare axis); `board`: a start is known to find the nearest stop from. */
    fun empty(show: Show, board: Boolean): Empty? {
        val second = if (board) "Use departures board" else null
        return when (show) {
            Show.FAILED -> Empty("Couldn’t load trips", "$TOAST.", "Try again", second)
            Show.NONE -> Empty("No trips found", "Try another time, or check the places.", "Try again", second)
            else -> null
        }
    }

    fun note(show: Show): String? = if (show == Show.FAILED) TOAST else null
}
