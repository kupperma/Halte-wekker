package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import kotlin.math.max
import kotlin.math.min

/**
 * (0.10.17, iOS 0.42.21 `VehicleSpeed.swift`) Moving at bus or train speed, by your fixes. From the field report of 30
 * November (iOS): on a train past Kleinder-Liempde, Fastest trip kept saying "Go to Platform 6 · Boxtel, 37 min walk":
 * a fix in a train is often worse than 150 m or says speed 0, so every look said "moving 0 m/s 0 s · held by
 * standing". Android had the same rule: a network fix (no speed, 300 m and worse) never counted, and a GPS fix's 0 was
 * believed over the distance. Now:
 * - a step's speed is the GPS's own, or the distance's lower bound when that says more (`stepSpeed`);
 * - a long stretch counts too: two fixes `MIN_BASELINE` or more apart, as poor as `ROUGH_ACCURACY`, whose distance less
 *   both accuracies over the time is `RAIL_SPEED` (40 km/h) or more is a ride for that long (`stretch`);
 * - `suspect`: a fix's own speed or such a lower bound at `SUSPECT_SPEED`: the GPS every second (`RideService`);
 * - over `RAIL_ONLY` (130 km/h) no bus goes: only a train fits (`kind`);
 * - none of the matcher's ones takes you on to your stops: one that heads your way still does (`heading`).
 * Plain values, tested against docs/vehicle-speed-vectors.json (`VehicleSpeedTest`, iOS checks the same).
 */
object VehicleSpeed {
    const val SUSPECT_SPEED = 8.0
    const val RAIL_SPEED = 11.0
    const val RAIL_ONLY = 36.0
    const val HOLD = 30.0
    const val ROUGH_ACCURACY = 2000.0
    const val GOOD_ACCURACY = 150.0
    const val MAX_SPEED = 70.0
    const val MIN_BASELINE = 30.0
    const val SUSPECT_WINDOW = 180.0
    const val SUSPECT_STEP = 5.0
    const val CLOSER_BY = 2000.0
    const val CLOSER_SHARE = 0.2

    enum class Kind(val raw: String) { ANY("any"), TRAIN("train") }

    private fun ok(f: Fix, worst: Double) = f.accuracy.isFinite() && f.accuracy >= 0 && f.accuracy < worst

    /** The least you can have gone between two fixes, per second; null: no time between them, or a jump. */
    fun lowerBound(a: Fix, b: Fix): Double? {
        val dt = b.t - a.t
        if (dt <= 0) return null
        val d = Geo.metres(a.p, b.p)
        if (d / dt > MAX_SPEED) return null
        return max(0.0, (d - max(0.0, a.accuracy) - max(0.0, b.accuracy)) / dt)
    }

    /** The GPS's own speed, or the distance's lower bound when that says more; none: the distance over the time beyond their accuracy. */
    fun stepSpeed(a: Fix, b: Fix): Double {
        val dt = b.t - a.t
        if (dt <= 0) return 0.0
        val d = Geo.metres(a.p, b.p)
        if (d / dt > MAX_SPEED) return 0.0
        if (b.speed.isFinite() && b.speed >= 0) return max(b.speed, lowerBound(a, b) ?: 0.0)
        val acc = max(a.accuracy, b.accuracy)
        return if (d > acc) d / dt else 0.0
    }

    private fun window(fixes: List<Fix>, now: Double, w: Double) =
        fixes.filter { ok(it, ROUGH_ACCURACY) && now - it.t <= w && it.t <= now + 5 }.sortedBy { it.t }

    /** The longest stretch in the last `w` s whose lower bound is `RAIL_SPEED` or more: its seconds (0: none) and that speed. */
    fun stretch(fixes: List<Fix>, now: Double, w: Double): Pair<Double, Double> {
        val list = window(fixes, now, w)
        var best = 0.0 to 0.0
        for (i in 0 until list.size - 1) for (j in i + 1 until list.size) {
            val dt = list[j].t - list[i].t
            if (dt < MIN_BASELINE || dt <= best.first) continue
            val v = lowerBound(list[i], list[j]) ?: continue
            if (v >= RAIL_SPEED) best = dt to v
        }
        return best
    }

    /** Maybe on board: the newest good fix's own speed (of the last half minute), or a lower bound, at `SUSPECT_SPEED` or more. */
    fun suspect(fixes: List<Fix>, now: Double): Boolean {
        val list = window(fixes, now, SUSPECT_WINDOW)
        val g = list.lastOrNull { ok(it, GOOD_ACCURACY) }
        if (g != null && now - g.t <= 30 && g.speed.isFinite() && g.speed >= SUSPECT_SPEED) return true
        for (i in 0 until list.size - 1) for (j in i + 1 until list.size) {
            if (list[j].t - list[i].t < SUSPECT_STEP) continue
            val v = lowerBound(list[i], list[j]) ?: continue
            if (v >= SUSPECT_SPEED) return true
        }
        return false
    }

    fun kind(speed: Double, stretchSpeed: Double): Kind = if (max(speed, stretchSpeed) >= RAIL_ONLY) Kind.TRAIN else Kind.ANY

    fun fits(k: Kind, isTrain: Boolean) = k == Kind.ANY || isTrain

    /** It heads your way: of its stops from the one nearest to you on, the nearest to `goal` is `CLOSER_BY` (or `CLOSER_SHARE` of the way) nearer to it than you are. */
    fun heading(stops: List<WaitStart.Stop>, here: GeoPoint, goal: GeoPoint, now: Double): Boolean {
        if (stops.isEmpty()) return false
        val mine = Geo.metres(here, goal)
        var from = stops.indices.minByOrNull { Geo.metres(stops[it].point, here) } ?: 0
        // past the nearest one already (nearer the next than it is): from the next
        if (from + 1 < stops.size && Geo.metres(here, stops[from + 1].point) < Geo.metres(stops[from].point, stops[from + 1].point)) from += 1
        var nearest = Double.POSITIVE_INFINITY
        for (i in from until stops.size) {
            val t = stops[i].time
            if (t != null && t < now - 120) continue
            nearest = min(nearest, Geo.metres(stops[i].point, goal))
        }
        if (!nearest.isFinite()) return false
        return mine - nearest >= max(min(CLOSER_BY, mine * CLOSER_SHARE), 1.0)
    }

    /** None about as good as the best takes you on: the best of them that heads your way. */
    fun anyHeading(near: List<WaitStart.Candidate>): WaitStart.Candidate? = near.firstOrNull { it.toward == true && it.reaches != true }

    /** "by speed · 52 km/h for 40 s": how the ride started, for the field log. */
    fun how(m: WaitStart.Moving, kind: Kind): String {
        val kmh = Math.round(max(0.0, m.speed) * 3.6)
        val secs = Math.round(m.seconds)
        return "by speed · $kmh km/h for $secs s" + if (kind == Kind.TRAIN) " · train only" else ""
    }
}
