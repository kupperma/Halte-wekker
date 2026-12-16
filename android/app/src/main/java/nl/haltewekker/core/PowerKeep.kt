package nl.haltewekker.core

import kotlin.math.cos
import kotlin.math.floor

/**
 * (0.23.1, power P2 item 1.7) Answers kept a little longer instead of asked again, as plain rules. What they keep is only
 * shown (a widget, a stop's board, the stops around you, the forecast); no wake or alarm input is kept by them: the ride's
 * own trip and arrival answers, its change board and the look after leaving a place ask as before.
 */
object PowerKeep {
    /**
     * s a stop's board (`Transit.board`) is handed out again (and-net-L19): kept per stop, an ask for as many departures or
     * fewer shares it ([board]), so the home, Nearby, FromStop and the school checks do.
     */
    const val BOARD = 25.0
    /** s the stops around a spot (`Transit.nearStops`) are kept: stops don't move (and-net-L19). */
    const val NEAR_STOPS = 3600.0
    /** m: the stops around you are kept per square of about this size. */
    const val CELL = 150.0
    /** s a kept forecast is used before asking Open-Meteo again (hourly data; and-net-L6 / and-ui-L3). */
    const val FORECAST = 3600.0
    /** s the evening's plan for tomorrow morning (What to wear's widget) is kept before asking again (and-ui-L3). */
    const val TOMORROW_PLAN = 2.5 * 3600

    /** An answer `age` s old (null: none) is still good for `keep` s. */
    fun fresh(age: Double?, keep: Double): Boolean = age != null && age.isFinite() && age >= 0 && age < keep

    /** (review fix) A kept list answer: when (`at`), for how many asked (`n`), and what came (soonest first). */
    data class Kept<T>(val at: Double, val n: Int, val list: List<T>)

    /**
     * A stop's kept board for an ask of `n` departures: one that asked for at least `n`, still fresh for `keep` s, its
     * first `n` (the soonest, as the answer to `n` would be); else null (ask).
     */
    fun <T> board(kept: Kept<T>?, n: Int, now: Double, keep: Double): List<T>? =
        kept?.takeIf { it.n >= n && fresh(now - it.at, keep) }?.list?.take(n)

    /** The square (about [CELL] m) a spot is in, as a key; and its middle, where the stops are asked around. */
    fun cell(p: GeoPoint): Pair<String, GeoPoint> {
        val dLat = CELL / 111_195.0
        val dLon = CELL / (111_195.0 * maxOf(0.2, cos(Math.toRadians(p.lat))))
        val i = floor(p.lat / dLat).toLong()
        val j = floor(p.lon / dLon).toLong()
        return "$i:$j" to GeoPoint((i + 0.5) * dLat, (j + 0.5) * dLon)
    }

    /**
     * (and-ui-L11) The speech engine is started only for a ride with its stop announced: not for a watch, the look after
     * leaving a place or a school alarm (which says nothing). Not ready when the alarm rings: it rings at once, unsaid.
     */
    fun speech(ride: Boolean, announce: Boolean): Boolean = ride && announce
}
