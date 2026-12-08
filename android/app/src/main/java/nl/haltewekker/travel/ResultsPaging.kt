package nl.haltewekker.travel

import kotlin.math.floor

/**
 * (0.21.22, iOS 0.54.20 `ResultsPaging`) Later on Plan's results chart: the next page of trips after the last one shown.
 * Field, 8 Dec 2026 08:37, Veghel to Eindhoven: "No later trips loaded" and a grey Later that did nothing. Later trips
 * were asked once per last trip loaded, and Later could only move as far as the trips already loaded: one answer that
 * failed (or brought nothing new) and the window was stuck for good. Now each page is asked from the last departure the
 * planner gave (a minute after it; the same question to the minute is shared, the rate limiter decides when), Later
 * stays live and loads the next page at the end (a small spinner while it comes), and only an answer with nothing left
 * in the service day (to 04:00) says "No more trips today" and greys it. Plain values (tested; the same rules on iOS,
 * docs/results-paging-vectors.json).
 */
object ResultsPaging {
    const val DAY_START_HOUR = 4.0
    /** How far past the end a drag must pull before it asks for the next page (dp). */
    const val PULL_SLACK = 24.0

    /** The next page's question: a minute after the last departure seen. */
    fun nextAt(cursor: Double): Double = cursor + 60

    /** Where the next page starts: the later of the last trip loaded and the last departure a page brought. */
    fun askFrom(loadedUntil: Double?, cursor: Double?): Double? = when {
        loadedUntil == null -> cursor
        cursor == null -> loadedUntil
        else -> maxOf(loadedUntil, cursor)
    }

    /** The end of the service day `t` is in: the next 04:00 local after it. */
    fun dayEnd(t: Double, off: Int): Double {
        val local = t + off
        var e = floor(local / 86400) * 86400 + DAY_START_HOUR * 3600
        if (e <= local) e += 86400
        return e - off
    }

    /** `cursor`: the last departure this page brought; `keepBefore`: only today's trips are kept; `end`: nothing more
     *  today; `failed`: no answer (Later stays live to try again, never by itself). */
    data class Outcome(val cursor: Double, val keepBefore: Double, val end: Boolean, val failed: Boolean)

    fun outcome(after: Double, departs: List<Double>, failed: Boolean, off: Int): Outcome {
        val end = dayEnd(after, off)
        if (failed) return Outcome(after, end, end = false, failed = true)
        val last = departs.filter { it > after && it < end }.maxOrNull() ?: return Outcome(after, end, end = true, failed = false)
        return Outcome(last, end, end = false, failed = false)
    }

    enum class Later(val raw: String) { MOVE("move"), LOAD("load"), LOADING("loading"), RETRY("retry"), END("end") }

    fun later(start: Double, hi: Double, loading: Boolean, end: Boolean, failed: Boolean): Later = when {
        start < hi -> Later.MOVE
        loading -> Later.LOADING
        end -> Later.END
        failed -> Later.RETRY
        else -> Later.LOAD
    }

    /** Never a dead button, apart from when there's nothing more today. */
    fun laterOn(l: Later): Boolean = l != Later.END

    fun hint(l: Later): String = when (l) {
        Later.MOVE -> "← drag left for later"
        Later.LOAD -> "Tap Later for the next trips"
        Later.LOADING -> "Loading later trips…"
        Later.RETRY -> "Couldn’t load later trips · tap Later"
        Later.END -> "No more trips today"
    }

    enum class Action(val raw: String) { STEP("step"), ASK("ask"), WAIT("wait"), NONE("none") }

    fun tap(l: Later): Action = when (l) {
        Later.MOVE -> Action.STEP
        Later.LOAD, Later.RETRY -> Action.ASK
        Later.LOADING -> Action.WAIT
        Later.END -> Action.NONE
    }

    /** A drag pulled the chart past its end (later) by more than `PULL_SLACK`. */
    fun pulledPast(offset: Double, maxOffset: Double): Boolean = offset > maxOffset + PULL_SLACK

    /** A tap that waited for the page: once it's in and the window can move, it moves half an hour. */
    fun stepAfterLoad(start: Double, hi: Double, pending: Boolean): Boolean = pending && start < hi
}
