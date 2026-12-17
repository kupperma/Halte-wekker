package nl.haltewekker.auto

import nl.haltewekker.core.Geo
import nl.haltewekker.match.Fix

/**
 * (0.23.2, power P3 2.3: and-gps-L7; iOS ios-gps-L4 does it with Motion) The look after leaving home, school or a home
 * stop's circle (ten looks 35 s apart, `AutoRules.LOOKS`) runs the best GPS while it can't tell you're on foot. After
 * three looks in a row that say you're on foot (the step detector says walking, or your good fixes of the last minute go
 * no faster than 2 m/s) with nothing found and nothing like a bus or train, the rest of the look runs on network location
 * (the ride's rough tier, `RideAccuracy.REDUCED_MS`). The best again at once on a bus or train's speed (`VehicleSpeed.suspect`,
 * on each fix), moving like a vehicle, or a vehicle found; a look that woke up so gets [EXTRA_LOOKS] more looks, so a bus
 * boarded late in the look is not missed for the minute of rough fixes. Not known (no good fixes, no steps): the best,
 * as before. The look count, its pace and the start gate are as they were. Android only (no shared vectors: iOS keys on
 * Motion). Never a ride's GPS: a trip that starts asks for its own.
 */
object RegionSlim {
    const val AFOOT_LOOKS = 3
    const val SLOW = 2.0                // m/s
    const val WINDOW = 60.0             // s of fixes looked at
    const val ACCURACY = 100.0          // m: better than this is a good fix
    const val EXTRA_LOOKS = 2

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

    /** `run`: looks on foot in a row; `slim`: the rest of the look on network location; `woke`: it went back to the best. */
    data class State(val run: Int = 0, val slim: Boolean = false, val woke: Boolean = false)

    /** One look: a bus or train's speed, moving like a vehicle or a vehicle found brings the best back at once; on foot
     *  three looks in a row goes slim; not known keeps a slim look slim (its rough fixes), else the best. */
    fun step(s: State, afoot: Boolean?, suspect: Boolean, vehicleLike: Boolean, found: Boolean): State {
        if (suspect || vehicleLike || found) return State(0, false, s.woke || s.slim)
        if (s.slim) return s
        return when (afoot) {
            true -> { val r = s.run + 1; State(r, r >= AFOOT_LOOKS, s.woke) }
            else -> State(0, false, s.woke)
        }
    }

    /** A bus or train's speed on a fix while slim: the best again at once (and the look's extra looks). */
    fun wake(s: State): State = if (s.slim) State(0, false, true) else s

    /** How many looks this look runs: ten, and two more once it woke from slim. */
    fun looks(s: State): Int = AutoRules.LOOKS + if (s.woke) EXTRA_LOOKS else 0

    fun line(slim: Boolean): String =
        if (slim) "gps · the look after leaving: on foot 3 looks, network location for the rest" else "gps · the look after leaving: the best again"
}
