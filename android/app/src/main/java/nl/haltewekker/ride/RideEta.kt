package nl.haltewekker.ride

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * (0.21.23, iOS 0.54.21 `RideEta`) The time you're at your stop on the ride, reconciled with how far there still is to
 * go, against docs/ride-eta-vectors.json (iOS checks the same vectors).
 *
 * Why (8 December, bus 305 Veghel → Eindhoven): the time at your stop was the operator's predicted stop time, taken as
 * it came; stale, or "catching up". At 10:10 it still said 10:09 with the bus 4.2 km out at 23 km/h: 0 min, a full bar.
 * Now it can't be sooner than now plus the distance left over a realistic speed (its recent moving speed along the
 * road, never under a floor, capped on the last city stretch) plus the stops still to come; once the prediction is
 * clearly sooner than that, the later one shows, steadily.
 */
object RideEta {
    const val BUS_FLOOR = 30 / 3.6
    const val TRAIN_FLOOR = 60 / 3.6
    const val BUS_CAP = 80 / 3.6
    const val TRAIN_CAP = 160 / 3.6
    const val CITY_METRES = 3000.0
    const val BUS_CITY = 35 / 3.6
    const val TRAIN_CITY = 80 / 3.6
    const val BUS_DWELL = 15.0
    const val TRAIN_DWELL = 30.0
    const val AT_STOP = 50.0
    const val ARRIVING_METRES = 300.0
    const val SHOW_FROM = 90.0
    const val SHOW_UNTIL = 30.0
    const val DEAD_BAND = 45.0
    const val SPEED_WINDOW = 300.0
    const val MOVING_FROM = 2.0
    const val SPEED_MIN_MOVING = 60.0

    /** At `t`, `remaining` metres along its road to your stop. */
    data class Sample(val t: Double, val remaining: Double)

    /** The recent average moving speed along its road (m/s); null: it hasn't moved long enough to say. */
    fun speed(samples: List<Sample>, now: Double): Double? {
        val r = samples.filter { it.t >= now - SPEED_WINDOW && it.t <= now + 1 }.sortedBy { it.t }
        if (r.size < 2) return null
        var metres = 0.0
        var secs = 0.0
        for (k in 1 until r.size) {
            val dt = r[k].t - r[k - 1].t
            val dm = r[k - 1].remaining - r[k].remaining
            if (dt <= 0 || dm <= 0 || dm / dt < MOVING_FROM) continue
            metres += dm; secs += dt
        }
        if (secs < SPEED_MIN_MOVING) return null
        return metres / secs
    }

    /** The least time (s) to go `remaining` metres at `speed` (null: the floor), with `stopsLeft` stops on the way. */
    fun soonest(remaining: Double, speed: Double?, stopsLeft: Int, isTrain: Boolean): Double {
        if (!remaining.isFinite() || remaining <= AT_STOP) return 0.0
        val floor = if (isTrain) TRAIN_FLOOR else BUS_FLOOR
        val cap = if (isTrain) TRAIN_CAP else BUS_CAP
        val city = if (isTrain) TRAIN_CITY else BUS_CITY
        val v = min(cap, max(floor, speed ?: floor))
        val near = min(remaining, CITY_METRES)
        val far = remaining - near
        val dwell = max(0, stopsLeft) * (if (isTrain) TRAIN_DWELL else BUS_DWELL)
        return far / v + near / min(v, city) + dwell
    }

    /** The time to show: the prediction, unless the soonest is clearly later (shows from `SHOW_FROM` later, stays until
     *  under `SHOW_UNTIL` later, moves by `DEAD_BAND` or more). */
    class Steady(var shown: Double? = null) {
        val overrides: Boolean get() = shown != null

        fun update(predicted: Double?, soonest: Double?): Double? {
            val p = predicted ?: run { shown = null; return null }
            val s = soonest ?: run { shown = null; return p }
            val lead = s - p
            val was = shown
            if (was != null) {
                if (lead < SHOW_UNTIL) { shown = null; return p }
                if (abs(s - was) >= DEAD_BAND) shown = s
            } else {
                if (lead < SHOW_FROM) return p
                shown = s
            }
            return max(shown ?: p, p)
        }
    }

    /** How far along the leg (0…1) by the distance along its road; null: not known. */
    fun progress(remaining: Double?, total: Double?): Double? {
        val r = remaining ?: return null
        val t = total ?: return null
        if (!r.isFinite() || !t.isFinite() || t <= 0) return null
        return (1 - r / t).coerceIn(0.0, 1.0)
    }

    /** "eta · 10:19 over predicted 10:09 · 4200 m left · 30 km/h · 3 stops". */
    fun log(shown: String, predicted: String, remaining: Double, speed: Double?, stopsLeft: Int): String {
        val kmh = speed?.let { "${Math.round(it * 3.6)} km/h" } ?: "no speed"
        return "eta · $shown over predicted $predicted · ${Math.round(remaining)} m left · $kmh · $stopsLeft stop${if (stopsLeft == 1) "" else "s"}"
    }
}
