package nl.haltewekker.auto

import nl.haltewekker.core.Geo
import nl.haltewekker.match.Fix

/**
 * (0.23.2, power P3 2.3: and-gps-L7; iOS ios-gps-L4 does it with Motion) The look after leaving home, school or a home
 * stop's circle (ten looks 35 s apart, `AutoRules.LOOKS`) runs the best GPS while it can't tell you're on foot. After
 * three looks in a row that say you're on foot (the step detector says walking, or your good fixes of the last minute go
 * no faster than 2 m/s) with nothing found and nothing like a bus or train, the rest of the look runs the GPS chip at a
 * slower pace ([GPS_MS]: a fix every 10 s, no distance filter, so each fix still has its own speed; the network as its
 * backup as on the best tier). (Review fix) It stays slow only while each look still says you're on foot: a look that
 * can't tell (no good fixes, no steps) or sees you faster than walking brings the best back, as iOS keys on Motion
 * ("unknown or unsure: the best"). The best again at once, on each fix, on a fix at [BUS_SPEED] or more ([fast]: its own
 * speed, or the least speed two good fixes allow), a bus or train's speed (`VehicleSpeed.suspect`), moving like a vehicle,
 * a vehicle found, or a new region exit while the look runs ([wake]); a look that woke up so gets [EXTRA_LOOKS] more
 * looks, so a bus boarded late in the look is not missed. The look count, its pace and the start gate are as they were.
 * Android only (no shared vectors: iOS keys on Motion). Never a ride's GPS: a trip that starts asks for its own; while a
 * watch before a trip runs, the watch owns the GPS (the host never goes slow then).
 */
object RegionSlim {
    const val AFOOT_LOOKS = 3
    const val SLOW = 2.0                // m/s
    const val WINDOW = 60.0             // s of fixes looked at
    const val ACCURACY = 100.0          // m: better than this is a good fix
    const val EXTRA_LOOKS = 2
    /** m/s: the matcher's own floor (iOS `RegionLookGPS.busSpeed`): a fix this fast means maybe on board. */
    const val BUS_SPEED = 2.5
    /** The slow tier's ask: the GPS chip every 10 s with no distance filter (a key of its own, as `GoGPS.ROUGH_MS`). */
    const val GPS_MS = 10_000L

    /** On foot now: walking by the step detector, or the good fixes of the last minute no faster than 2 m/s (their newest's
     *  own speed and the speed from the oldest to the newest); fewer than 2 good fixes and no steps: not known (null). */
    fun afoot(fixes: List<Fix>, now: Double, walking: Boolean): Boolean? {
        if (walking) return true
        val good = fixes.filter { it.accuracy.isFinite() && it.accuracy >= 0 && it.accuracy < ACCURACY && now - it.t <= WINDOW && now - it.t >= -1 }
            .sortedBy { it.t }
        if (good.size < 2) return null
        val a = good.first(); val b = good.last()
        if (b.t - a.t < 10) return null
        val own = if (b.speed.isFinite() && b.speed >= 0) b.speed else 0.0
        val track = Geo.metres(a.p, b.p) / (b.t - a.t)
        return maxOf(own, track) <= SLOW
    }

    /** A fix of the last minute at [BUS_SPEED] or more: its own speed (usable fixes, better than 200 m), or the least speed
     *  two good fixes at least 5 s apart allow (their distance less both accuracies). */
    fun fast(fixes: List<Fix>, now: Double): Boolean {
        val recent = fixes.filter { it.accuracy.isFinite() && it.accuracy >= 0 && now - it.t <= WINDOW && now - it.t >= -5 }.sortedBy { it.t }
        if (recent.any { it.accuracy < 200 && it.speed.isFinite() && it.speed >= BUS_SPEED }) return true
        val good = recent.filter { it.accuracy < ACCURACY }
        for (i in 0 until good.size - 1) for (j in i + 1 until good.size) {
            val dt = good[j].t - good[i].t
            if (dt < 5) continue
            val least = (Geo.metres(good[i].p, good[j].p) - good[i].accuracy - good[j].accuracy) / dt
            if (least >= BUS_SPEED) return true
        }
        return false
    }

    /** `run`: looks on foot in a row; `slim`: the rest of the look on the slow tier; `woke`: it went back to the best. */
    data class State(val run: Int = 0, val slim: Boolean = false, val woke: Boolean = false)

    /** One look: a bus or train's speed, a fast fix, moving like a vehicle or a vehicle found brings the best back at once;
     *  on foot three looks in a row goes slim; (review fix) slim stays slim only on a look that says on foot: not known or
     *  not on foot brings the best back (with the extra looks). */
    fun step(s: State, afoot: Boolean?, suspect: Boolean, vehicleLike: Boolean, found: Boolean, fast: Boolean = false): State {
        if (suspect || vehicleLike || found || fast) return State(0, false, s.woke || s.slim)
        if (s.slim) return if (afoot == true) s else State(0, false, true)
        return when (afoot) {
            true -> { val r = s.run + 1; State(r, r >= AFOOT_LOOKS, s.woke) }
            else -> State(0, false, s.woke)
        }
    }

    /** A fix at a bus or train's speed, or a new region exit, while slim: the best again at once (and the extra looks). */
    fun wake(s: State): State = if (s.slim) State(0, false, true) else s

    /** How many looks this look runs: ten, and two more once it woke from slim. */
    fun looks(s: State): Int = AutoRules.LOOKS + if (s.woke) EXTRA_LOOKS else 0

    fun line(slim: Boolean): String =
        if (slim) "gps · the look after leaving: on foot 3 looks, the GPS every 10 s for the rest" else "gps · the look after leaving: the best again"
}
