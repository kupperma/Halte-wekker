package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * (0.19.9, iOS 0.52.5 `RideStops`) Field, 2 December, the 158 to Veghel that started by itself: "Bolkenplein is closer
 * to my home", and "why is the middle bar so long?". Where to get off a bus or train you didn't plan (`nearest`, with
 * `notOn` when your own stop isn't on it), and every stop still to come as a dot on the ride's bar by its time (`bar`,
 * long runs with no stop labelled), the list folded after 3 (`list`). Plain values, tested against
 * docs/ride-stops-vectors.json (iOS checks the same). Times in seconds. The wake rules stay as they are.
 */
object RideStops {
    data class Call(val name: String, val point: GeoPoint, val arrival: Double?)
    data class Own(val name: String, val point: GeoPoint)
    data class Gap(val from: Double, val to: Double, val minutes: Int)
    data class Bar(val dots: List<Double>, val gaps: List<Gap>)

    const val STREETS = 1.3
    const val MIN_GAIN = 2
    const val SAME_STOP = 60.0
    const val GAP_LABEL = 10 * 60.0
    const val SHOWN = 3

    fun walkMinutes(a: GeoPoint, b: GeoPoint, speed: Double): Int = max(1, ceil(Geo.metres(a, b) * STREETS / max(0.3, speed) / 60).toInt())

    fun nearest(calls: List<Call>, from: Int, current: Int, place: GeoPoint, speed: Double): Int? {
        if (from < -1 || from + 1 >= calls.size) return null
        var best: Pair<Int, Int>? = null
        for (i in from + 1 until calls.size) {
            if (calls[i].arrival == null) continue
            val w = walkMinutes(calls[i].point, place, speed)
            if (best == null || w < best.second) best = i to w
        }
        val b = best ?: return null
        if (b.first == current) return null
        if (current > from && current < calls.size) {
            val had = walkMinutes(calls[current].point, place, speed)
            if (had - b.second < MIN_GAIN) return null
        }
        return b.first
    }

    fun notOn(own: List<Own>, calls: List<Call>, from: Int, line: String, isTrain: Boolean, nearest: String?): String? {
        val first = own.firstOrNull() ?: return null
        if (first.name.isEmpty() || from + 1 >= calls.size) return null
        val rest = calls.drop(max(0, from + 1))
        val served = own.any { o -> rest.any { Geo.metres(it.point, o.point) <= SAME_STOP || it.name == o.name } }
        if (served) return null
        val what = if (isTrain) "this train" else "the ${line.ifEmpty { "bus" }}"
        return "${first.name} isn’t on $what" + (nearest?.let { " · nearest: $it" } ?: "")
    }

    /** By the stops' times (the shared ride-stops vectors). (travel S4) No screen uses it: the ride bar's dots and its long
     *  run go by the frame's rows, by where the vehicle is (`TravelScreens.dots`, `longRun`). */
    fun bar(stops: List<Double?>, start: Double, end: Double, now: Double): Bar {
        if (end <= start) return Bar(emptyList(), emptyList())
        val span = end - start
        fun f(t: Double) = min(1.0, max(0.0, (t - start) / span))
        val times = stops.filterNotNull().filter { it > now && it < end }.sorted()
        val gaps = ArrayList<Gap>()
        var prev = max(start, min(now, end))
        for (t in times + end) {
            if (t - prev >= GAP_LABEL) gaps.add(Gap(f(prev), f(t), ((t - prev) / 60).roundToInt()))
            prev = t
        }
        return Bar(times.map(::f), gaps)
    }

    fun gapWords(minutes: Int) = "no stops · $minutes min"

    /** (0.21.28, iOS 0.54.26) The long run the bar says, with its ends: `from` the stop it starts at (null: from where you
     *  are now), `to` the one it ends at. 9 December, on the IC to Breda at 09:46: "no stops · 14 min" (Tilburg → Breda)
     *  read as "no stops left" while Tilburg was 10 minutes ahead. */
    data class Run(val from: String?, val to: String, val minutes: Int)

    /** Of the stops still to come (before yours: name and time), then yours (`endName` at `end`), the first run of
     *  [GAP_LABEL] or more with no stop, from now (or the leg's `start`, before it left). Null: none. */
    fun run(stops: List<Pair<String, Double?>>, endName: String, start: Double, end: Double, now: Double): Run? {
        if (end <= start) return null
        val ahead = stops.mapNotNull { (n, t) -> t?.takeIf { it > now && it < end }?.let { n to it } }.sortedBy { it.second } + (endName to end)
        var prevName: String? = null
        var prevAt = maxOf(start, minOf(now, end))
        for ((n, t) in ahead) {
            if (t - prevAt >= GAP_LABEL) return Run(prevName, n, Math.floor((t - prevAt) / 60 + 0.5).toInt())
            prevName = n; prevAt = t
        }
        return null
    }

    /** "Tilburg → Breda · no stops · 14 min"; from where you are: "no stops to Breda · 13 min". */
    fun runWords(r: Run): String = r.from?.let { "$it → ${r.to} · no stops · ${r.minutes} min" } ?: "no stops to ${r.to} · ${r.minutes} min"

    fun list(count: Int, open: Boolean): Pair<Int, Int> {
        val n = max(0, count)
        if (open || n <= SHOWN + 1) return n to 0
        return SHOWN to n - SHOWN
    }

    fun moreWords(n: Int) = "$n more stop${if (n == 1) "" else "s"} ›"

    fun setWords(name: String) = "Your stop: $name"
}
