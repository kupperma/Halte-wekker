package nl.haltewekker.weather

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * (0.10.21, iOS 0.42.26 `WearDay.swift`) The What to wear sheet's day, leave time, hours and layer changes. iOS's
 * sheet said "Tomorrow · leaving Veghel at 20:11" on 30 Nov at 19:50: tomorrow's weather with tonight's ride, and a
 * drop and an add of a layer at the same feels 2°. Here a choice is one ride on one day, its words and hours together,
 * and a layer change needs the grade to change and the feels to move 3° or more. Android has no outfit sheet yet: the
 * rules are here, pure and tested against docs/wear-vectors.json, for when it does. Times are minutes after the
 * phone's midnight, a day is 0 (today) or 1 (tomorrow).
 */
object WearDay {
    data class Ride(val day: Int, val leave: Int, val arrive: Int, val back: Int? = null, val known: Boolean = true)

    data class Choice(
        val day: Int, val leave: Int, val arrive: Int, val known: Boolean,
        val tab: String, val title: String, val firstHour: Int, val lastHour: Int,
    )

    data class Change(val index: Int, val from: Int, val to: Int, val feels: Double, val was: Double, val wasIndex: Int)

    const val HYSTERESIS = 3.0
    const val DEFAULT_LEAVE = 8 * 60
    const val EVENING = 19 * 60

    /** 1 very cold winter (under 2°) … 5 peak summer (24° and up). */
    fun grade(feels: Double): Int = when {
        feels < 2 -> 1
        feels < 10 -> 2
        feels < 17 -> 3
        feels < 24 -> 4
        else -> 5
    }

    fun tab(day: Int, leave: Int): String = if (day >= 1) "Tomorrow" else if (leave >= 18 * 60) "Tonight" else "Today"

    fun title(day: Int, leave: Int): String {
        val part = if (leave < 12 * 60) "morning" else if (leave < 18 * 60) "afternoon" else "evening"
        if (day >= 1) return "Tomorrow $part"
        return if (leave >= 18 * 60) "Tonight" else "This $part"
    }

    /** From the hour you leave to the hour you're back (a morning ride: until 19:00), three hours at least, never past 23. */
    fun hours(leave: Int, arrive: Int, back: Int?): Pair<Int, Int> {
        val first = min(23, max(0, leave / 60))
        val morningEnd = if (leave < 12 * 60) 19 * 60 else arrive
        val end = maxOf(back ?: morningEnd, arrive, leave + 1)
        val last = min(23, max(first + 2, (end - 1) / 60))
        return first to last
    }

    /** The tabs, the next ride first (as iOS's `WearDay.choices`). */
    fun choices(now: Int, today: Ride?, tomorrow: Ride?): List<Choice> {
        val rides = mutableListOf<Ride>()
        if (today != null && today.day == 0 && today.leave >= now - 5) rides += today
        else if (now < EVENING) rides += Ride(0, now, now, 22 * 60 + 1, known = false)
        if (tomorrow != null && tomorrow.day == 1) rides += tomorrow
        else if (now >= EVENING || rides.isEmpty()) rides += Ride(1, DEFAULT_LEAVE, DEFAULT_LEAVE + 60, null, known = false)
        return rides.map { r ->
            val (first, last) = hours(r.leave, r.arrive, r.back)
            val words = if (r.known) title(r.day, r.leave) else if (r.day >= 1) "Tomorrow" else "Today"
            Choice(r.day, r.leave, r.arrive, r.known, tab(r.day, r.leave), words, first, last)
        }
    }

    /** "Leaving Veghel at 07:12"; no ride known: "No trip planned · from 08:00". */
    fun lead(c: Choice, place: String): String =
        if (!c.known) "No trip planned · from ${clock(c.leave)}"
        else "Leaving ${if (place.isEmpty()) "" else "$place "}at ${clock(c.leave)}"

    /** When to drop or add a layer, from the hour you set off: grade changes, feels moved 3°+, and it holds an hour. */
    fun changes(feels: List<Double>, start: Int): List<Change> {
        if (start < 0 || start >= feels.size) return emptyList()
        val out = mutableListOf<Change>()
        var cur = grade(feels[start])
        var ref = feels[start]
        var refIndex = start
        for (i in start + 1 until feels.size) {
            val g = grade(feels[i])
            val holds = i + 1 >= feels.size || grade(feels[i + 1]) == g
            if (g != cur && abs(feels[i] - ref) >= HYSTERESIS && holds) {
                out += Change(i, cur, g, feels[i], ref, refIndex)
                cur = g; ref = feels[i]; refIndex = i
            }
        }
        return out
    }

    fun clock(minutes: Int): String {
        val m = ((minutes % 1440) + 1440) % 1440
        return String.format(java.util.Locale.ROOT, "%02d:%02d", m / 60, m % 60)
    }
}
