package nl.haltewekker.travel

import kotlinx.serialization.Serializable
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.pow

/**
 * (0.10.14, iOS 0.42.18 `BusyBus.swift`) "buses are often full". Trains have a crowd forecast (NS, iRail); buses have
 * none, so the app learns it from you: after a bus ride a quiet "Was it full? Full / Busy / Fine", kept on this phone
 * per line, stop, weekday and time of day (around the same time, as `NearbySlot`). "Often full" once at least two
 * recent answers around that time say so; then a ride that isn't full and still gets you there in time is offered:
 * "Less busy: 07:41". Pure, tested in `BusyBusTest` against docs/leave-busy-vectors.json.
 */
object BusyBus {
    enum class Level(val word: String) { FINE("Fine"), BUSY("Busy"), FULL("Full") }

    @Serializable
    data class Report(val line: String, val stop: String, val weekday: Int, val minute: Int, val level: Int, val at: Double)

    const val SLOT = 30
    const val NEEDED = 2
    const val HALF_LIFE = 28.0
    const val MAX_AGE = 120.0
    const val MIN_WEIGHT = 0.6
    const val KEEP = 400
    const val TAG = "Often full"

    fun stopKey(name: String): String = name.lowercase().filter { it.isLetterOrDigit() }

    fun weekend(weekday: Int): Boolean = weekday >= 6

    fun weight(r: Report, now: Double): Double {
        val age = max(0.0, (now - r.at) / 86400)
        if (age > MAX_AGE) return 0.0
        return 0.5.pow(age / HALF_LIFE)
    }

    fun level(r: Report): Level = Level.values().getOrElse(r.level) { Level.FINE }

    fun predict(reports: List<Report>, line: String, stop: String, weekday: Int, minute: Int, now: Double): Level? {
        val near = reports.filter { it.line == line && it.stop == stop && NearbySlot.apart(it.minute, minute) <= SLOT && weight(it, now) > 0 }
        val same = near.filter { it.weekday == weekday }
        val pairs = same.map { it to weight(it, now) }.toMutableList()
        if (same.size < NEEDED) {
            pairs += near.filter { it.weekday != weekday && weekend(it.weekday) == weekend(weekday) }.map { it to weight(it, now) * 0.5 }
        }
        if (pairs.size < NEEDED) return null
        var total = 0.0
        var sum = 0.0
        for ((r, w) in pairs) { total += w; sum += w * level(r).ordinal }
        if (total < MIN_WEIGHT) return null
        val score = sum / total
        return when {
            score >= 1.4 -> Level.FULL
            score >= 0.7 -> Level.BUSY
            else -> Level.FINE
        }
    }

    fun fromCrowd(c: Int): Level? = when (c) { 3 -> Level.FULL; 2 -> Level.BUSY; 1 -> Level.FINE; else -> null }

    fun add(list: List<Report>, r: Report, now: Double): List<Report> {
        val out = list.filter { (now - it.at) / 86400 <= MAX_AGE }
            .filterNot { it.line == r.line && it.stop == r.stop && abs(it.at - r.at) < 6 * 3600 }.toMutableList()
        out += r
        return if (out.size > KEEP) out.takeLast(KEEP) else out
    }

    data class Choice(val id: String, val departure: Double, val arrival: Double, val level: Level?)

    fun deadline(beThere: Double?, fullArrival: Double): Double = beThere ?: (fullArrival + 10 * 60)

    fun lessBusy(full: Choice, among: List<Choice>, deadline: Double, now: Double): Choice? =
        among.filter { it.id != full.id && it.level != Level.FULL && it.departure >= now && it.arrival <= deadline + 60 }
            .minWithOrNull(compareBy<Choice>({ if (it.level == null) 1 else 0 }, { abs(it.departure - full.departure) }, { it.departure }))

    fun lessBusyWords(time: String): String = "Less busy: $time"

    fun ask(line: String): Pair<String, String> =
        "Was the $line full?" to "One tap: it learns which buses are often full and warns you next time."
}

/** (0.10.26, iOS 0.43.5 `BusyAsk`) When "Was the 305 full?" is asked, and what a tap on it does. docs/busy-ask-vectors.json. */
object BusyAsk {
    enum class Timing(val key: String) { NOW("now"), LATER("later") }
    const val WAKE_WINDOW = 5 * 60.0
    val ENDED = setOf("by GPS", "by GPS, quietly", "by hand", "on the next leg's ride", "trip ended")

    fun timing(why: String, ringing: Boolean, secondsToWake: Double?): Timing {
        if (why !in ENDED || ringing) return Timing.LATER
        if (secondsToWake != null && secondsToWake >= 0 && secondsToWake < WAKE_WINDOW) return Timing.LATER
        return Timing.NOW
    }

    /** "answer:full", "answer:busy", "answer:fine", "sheet" (the body), "none". */
    fun route(action: String, isBusyAsk: Boolean, defaultAction: String, full: String, busy: String, fine: String): String = when {
        !isBusyAsk -> "none"
        action == full -> "answer:full"
        action == busy -> "answer:busy"
        action == fine -> "answer:fine"
        action == defaultAction -> "sheet"
        else -> "none"
    }
}
