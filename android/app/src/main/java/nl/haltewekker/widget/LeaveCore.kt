package nl.haltewekker.widget

import kotlinx.serialization.Serializable
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * (0.10.14, iOS 0.42.18 `LeaveCore.swift`) when to walk out the door. The "Next leave" widget and the "Leave now"
 * notification both go by these rules: the next ride of your commute leg (to school in the morning, home later), the
 * time to leave (its live departure, less your walk, less a small buffer), and the words. Pure (times in seconds since
 * 1970), tested in `LeaveCoreTest` against docs/leave-busy-vectors.json (the vectors iOS checks too).
 */
object LeaveCore {
    /** One way to go: its first bus or train, and the walk to it from your door (minutes). */
    @Serializable
    data class Option(
        val line: String,
        val train: Boolean,
        val from: String,
        val departure: Double,
        val scheduled: Double,
        val arrival: Double,
        val live: Boolean,
        val cancelled: Boolean,
        val walk: Int,
        val tripId: String = "",
        val fromId: String = "",
    ) {
        /** Minutes late (negative: early); 0 without live times. */
        val delay: Int get() = if (live) ((departure - scheduled) / 60).roundToInt() else 0
    }

    const val DEFAULT_BUFFER = 1
    const val MAX_BUFFER = 10
    /** A leave time this far gone (seconds) still counts. */
    const val GRACE = 60.0
    const val SWITCH_HOUR = 12

    fun buffer(b: Int): Int = min(MAX_BUFFER, max(0, b))

    fun toSchool(minute: Int, switchAt: Int): Boolean = minute < switchAt

    fun leaveAt(o: Option, buffer: Int): Double = o.departure - (max(0, o.walk) + buffer(buffer)) * 60.0

    /** The ride to take: of those not cancelled whose leave time hasn't gone, the latest in time for `beThere` (a
     *  minute's slack); with no be-there time, or none in time, the first you can still make. */
    fun pick(options: List<Option>, now: Double, buffer: Int, beThere: Double?): Option? {
        val open = options.filter { !it.cancelled && leaveAt(it, buffer) + GRACE >= now }.sortedBy { it.departure }
        if (beThere != null) open.lastOrNull { it.arrival <= beThere + 60 }?.let { return it }
        return open.firstOrNull()
    }

    /** The one after `o` (the widget's "Then 07:52"). */
    fun after(o: Option, options: List<Option>): Option? =
        options.filter { !it.cancelled && it.departure > o.departure }.minByOrNull { it.departure }

    /** The moments the widget changes: now, and just after each leave time passes. */
    fun changes(options: List<Option>, now: Double, buffer: Int, until: Double, most: Int = 12): List<Double> {
        val out = mutableListOf(now)
        for (t in options.filter { !it.cancelled }.map { leaveAt(it, buffer) + GRACE }.sorted()) {
            if (t <= now || t >= until || out.size >= most) continue
            if (t - out.last() < 20) continue
            out += t
        }
        return out
    }

    fun what(o: Option): String = if (o.train) o.line else "bus ${o.line}"

    fun minutesLeft(o: Option, now: Double, buffer: Int): Int = max(0, ceil((leaveAt(o, buffer) - now) / 60).toInt())

    /** "Leave now", "Leave in 6 min", "Leave 07:33". */
    fun leaveText(o: Option, now: Double, buffer: Int, hhmm: (Double) -> String): String {
        val m = minutesLeft(o, now, buffer)
        if (m <= 0) return "Leave now"
        if (m < 60) return "Leave in $m min"
        return "Leave " + hhmm(leaveAt(o, buffer))
    }

    /** "+3 min", "1 min early", "On time", "Cancelled"; "" without live times. */
    fun delayText(o: Option): String {
        if (o.cancelled) return "Cancelled"
        if (!o.live) return ""
        val d = o.delay
        return when {
            d > 0 -> "+$d min"
            d < 0 -> "${-d} min early"
            else -> "On time"
        }
    }

    fun pushAt(departure: Double, walk: Int, buffer: Int): Double = departure - (max(0, walk) + buffer(buffer)) * 60.0

    fun moved(old: Double?, new: Double): Boolean = old == null || abs(new - old) >= 60

    fun pushWords(o: Option, hhmm: (Double) -> String): Pair<String, String> {
        var body = "${max(0, o.walk)} min walk to ${o.from}"
        if (o.delay > 0) body += " · ${o.delay} min late"
        return "Leave now: ${what(o)} at ${hhmm(o.departure)}" to body
    }

    fun cancelledWords(o: Option, next: Option?, buffer: Int, hhmm: (Double) -> String): Pair<String, String> {
        val title = "The ${what(o)} at ${hhmm(o.scheduled)} is cancelled"
        if (next == null) return title to "No other way found just now. Open Haltewekker to look again."
        return title to "Next: ${what(next)} at ${hhmm(next.departure)} · leave ${hhmm(leaveAt(next, buffer))}"
    }
}
