package nl.haltewekker.travelcore

import kotlin.math.floor

/**
 * TCNum (SPEC 4.1, iOS `TC.Num`): the one rounding, the one clock text and the one key order of the travel core.
 * Pure: no clock, no locale, no platform calls (SPEC 2.3). Vectors: docs/travel/tc-time-vectors.json (`delay`, `hhmm`).
 */
object Num {
    /** `floor(x + 0.5)`: -0.5 rounds to 0, 0.5 to 1. Never `Math.round`/`roundToLong` (SPEC 2.3). */
    fun round(x: Double): Long = floor(x + 0.5).toLong()

    /** `"HH:MM"` of the local time `t + tz` (tz in seconds east of UTC, sent by the host): minutes cut, not rounded. */
    fun hhmm(t: Double, tz: Int): String {
        val ofDay = floor(t + tz).toLong().mod(86_400L)
        return two(ofDay / 3600) + ":" + two(ofDay % 3600 / 60)
    }

    /**
     * Whole minutes from `now` to `at`, rounded by [round], never below 0 (SPEC 4.1): the minute value of
     * `RideBar.countdown` / iOS `RideAhead.countdown`. The ride countdown calls those itself; this exists to check them.
     */
    fun minutesRound(at: Double, now: Double): Long = maxOf(0L, round((at - now) / 60.0))

    /** `x` held within `lo..hi` (SPEC 3.2). */
    fun clamp(x: Double, lo: Double, hi: Double): Double = minOf(maxOf(x, lo), hi)

    fun clamp(x: Long, lo: Long, hi: Long): Long = minOf(maxOf(x, lo), hi)

    /** The last tie-break of every sort (SPEC 2.3): the key strings compared by their UTF-8 bytes, unsigned. */
    fun compareKeys(a: String?, b: String?): Int {
        val x = (a ?: "").encodeToByteArray()
        val y = (b ?: "").encodeToByteArray()
        for (i in 0 until minOf(x.size, y.size)) {
            val d = (x[i].toInt() and 0xFF) - (y[i].toInt() and 0xFF)
            if (d != 0) return d
        }
        return x.size - y.size
    }

    private fun two(n: Long): String = if (n < 10) "0$n" else "$n"
}
