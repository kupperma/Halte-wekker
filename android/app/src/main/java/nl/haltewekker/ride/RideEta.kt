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

    // (0.21.27, iOS 0.54.25) the order of trust. 9 December, bus 158 Veghel → 's-Hertogenbosch CS, no live time from
    // Transitous: "+11 min · There at 09:44 (was 09:33)" by `soonest` over the timetable (23.2 km at the 30 km/h floor
    // plus 31 stops at 15 s: 54 min; the timetable's 43 min already hold every stop) while OVapi had it 92 s late and
    // the bus's own screen said 09:35. Now: a live time for this trip at your stop (Transitous's, else OVapi's trip
    // updates), else the timetable later by how late it passed its last stops ([Late]); the distance left only moves a
    // time that can't be ([impossible]); a delay shown only from live data or the stops it passed late ([Pick.delay]).
    const val BUS_IMPOSSIBLE = 100 / 3.6
    const val TRAIN_IMPOSSIBLE = 200 / 3.6
    const val LATE_FROM = 60.0
    const val BACK_SLACK = 100.0
    const val CROSS_GAP = 180.0
    const val LOOK_FRESH = 120.0
    const val OV_EVERY = 120.0
    const val OV_FRESH = 300.0

    enum class Source(val raw: String) { LIVE("live"), LATE("late"), TIMETABLE("timetable"), PHYSICS("physics") }

    /** A stop of the leg: `remaining` metres along its road to your stop, `scheduled` its timetable time. */
    data class Stop(val remaining: Double, val scheduled: Double)

    /** How late it is against the timetable by the stops it was seen to pass (iOS `RideEta.Late`). */
    class Late {
        var last: Sample? = null
            private set
        var passed: Double? = null
            private set

        /** Notes a reading; true when it saw a stop passed (travel S4: two passes with the same lateness are two). */
        fun note(s: Sample, stops: List<Stop>): Boolean {
            if (!s.t.isFinite() || !s.remaining.isFinite()) return false
            val p = last ?: run { last = s; return false }
            if (s.t <= p.t) return false
            if (s.remaining > p.remaining + BACK_SLACK) { last = null; return false }
            val r = min(p.remaining, s.remaining)
            var hit = false
            if (s.t - p.t <= CROSS_GAP && p.remaining > r) {
                var best: Stop? = null
                var at = 0.0
                for (st in stops) {
                    val mark = st.remaining + AT_STOP
                    if (!(p.remaining > mark && r <= mark)) continue
                    val b = best
                    if (b != null && b.remaining <= st.remaining) continue
                    val f = (p.remaining - mark) / (p.remaining - r)
                    best = st
                    at = p.t + f * (s.t - p.t)
                }
                best?.let { passed = at - it.scheduled; hit = true }
            }
            last = Sample(s.t, r)
            return hit
        }

        /** s late now: as it passed its last stop, and at least as late as the next stop's time gone by. */
        fun lateness(stops: List<Stop>, now: Double): Double? {
            var l = passed
            val a = last
            if (a != null && now - a.t <= LOOK_FRESH) {
                val n = stops.filter { it.remaining < a.remaining - AT_STOP }.maxByOrNull { it.remaining }
                if (n != null && now > n.scheduled) l = max(l ?: 0.0, now - n.scheduled)
            }
            return l
        }
    }

    /** It can't be at your stop by `eta`: due while further than [ARRIVING_METRES], or only faster than the cap. */
    fun impossible(eta: Double, now: Double, remaining: Double?, isTrain: Boolean): Boolean {
        val r = remaining ?: return false
        if (!r.isFinite() || r <= ARRIVING_METRES) return false
        val left = eta - now
        if (left <= 0) return true
        return r / left > (if (isTrain) TRAIN_IMPOSSIBLE else BUS_IMPOSSIBLE)
    }

    /** The time by the order of trust, before the distance left; null: neither a live time nor a timetable. */
    fun base(live: Double?, scheduled: Double?, late: Double?): Pair<Double, Source>? {
        if (live != null) return live to Source.LIVE
        val s = scheduled ?: return null
        if (late != null && late >= LATE_FROM) return (s + late) to Source.LATE
        return s to Source.TIMETABLE
    }

    /** The time to show, where it comes from, the minutes late to say (only from live data or the stops passed late). */
    data class Pick(val eta: Double, val source: Source, val delay: Int?)

    /** Swift's `.rounded()`: half away from zero. */
    private fun roundHalf(x: Double): Int = if (x >= 0) Math.floor(x + 0.5).toInt() else -Math.floor(-x + 0.5).toInt()

    /** The time shown, steadily: the order of trust; the distance left (`soonest`, held by [Steady]) only while the
     *  trusted time is [impossible]. */
    class Trust {
        var steady = Steady()
            private set

        fun update(now: Double, live: Double?, scheduled: Double?, late: Double?, remaining: Double?, speed: Double?,
                   stopsLeft: Int, isTrain: Boolean): Pick? {
            val b = base(live, scheduled, late) ?: run { steady = Steady(); return null }
            val delay = when (b.second) {
                Source.LIVE -> scheduled?.let { roundHalf((b.first - it) / 60) }
                Source.LATE -> late?.let { roundHalf(it / 60) }
                else -> null
            }
            if (remaining == null || !impossible(b.first, now, remaining, isTrain)) {
                steady = Steady()
                return Pick(b.first, b.second, delay)
            }
            val soon = now + soonest(remaining, speed, stopsLeft, isTrain)
            val shown = steady.update(b.first, soon) ?: b.first
            if (!steady.overrides) return Pick(b.first, b.second, delay)
            return Pick(shown, Source.PHYSICS, null)
        }
    }

    /** "eta · 09:35 live · +2 min (was timetable 09:33)". */
    fun sourceLog(p: Pick, shown: String, was: Source?, wasShown: String?): String {
        val d = p.delay?.let { if (it == 0) " · on time" else if (it > 0) " · +$it min" else " · $it min" } ?: ""
        val before = was?.let { " (was ${it.raw}${wasShown?.let { w -> " $w" } ?: ""})" } ?: ""
        return "eta · $shown ${p.source.raw}$d$before"
    }

    /** "eta · 10:19 over predicted 10:09 · 4200 m left · 30 km/h · 3 stops". */
    fun log(shown: String, predicted: String, remaining: Double, speed: Double?, stopsLeft: Int): String {
        val kmh = speed?.let { "${Math.round(it * 3.6)} km/h" } ?: "no speed"
        return "eta · $shown over predicted $predicted · ${Math.round(remaining)} m left · $kmh · $stopsLeft stop${if (stopsLeft == 1) "" else "s"}"
    }

    // (0.21.28, iOS 0.54.26) one time for the leg on the whole ride screen. 9 December, the IC 09:41 Den Bosch → Breda
    // (iOS 0.54.23): at 09:46 the big number and your stop's row said "31 min · there at 10:17" (the distance left over the
    // train's recent 68 km/h, 0.54.21's `Steady` over its own 10:10) while the bar and the change row went by 10:10; the
    // trip's own end is 10:17 too. Now every part about the leg goes by [Screen.leg]; the trip's end only on its card.
    data class Screen(val leg: Double?, val destination: Double?)

    /** `trusted`: [Trust]'s time (null: none yet); `legArrival`/`legTo`: the vehicle's own time at your stop, the plan's
     *  for the leg; `tripArrival`: when the whole trip gets there. */
    fun screen(trusted: Double?, legArrival: Double?, legTo: Double?, tripArrival: Double?): Screen =
        Screen(trusted ?: legArrival ?: legTo, tripArrival)
}
