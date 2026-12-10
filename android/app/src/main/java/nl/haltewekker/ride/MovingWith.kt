package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min

/**
 * (0.10.20, iOS 0.42.25 `MovingWith`) What moves with you by its own GPS, when your own fixes are too rough for the
 * matcher. From the field report of 30 November: 13 minutes on a train at 45 to 75 km/h while Fastest trip watched,
 * every look "no candidates": the matcher only judges fixes under 150 m, and in a train they are often 165 m or worse.
 * Now each vehicle near you with a fresh fix of its own (NS's trains by their number, OVapi's buses by their trip) is
 * judged against your newest fix: the gap less your accuracy and the way you went since, within `TRAIN_REACH` or
 * `BUS_REACH`, going your way (`MIN_COS`), not standing while you go on. Its cost is the gap in seconds at your speed.
 * Plain values, tested against docs/moving-with-vectors.json (iOS checks the same).
 */
object MovingWith {
    const val TRAIN_REACH = 1000.0
    const val BUS_REACH = 500.0
    const val FRESH = 90.0
    const val MIN_COS = 0.5
    const val ROUGH_ACCURACY = 2000.0
    const val WINDOW = 120.0
    const val WAY_BASELINE = 200.0
    const val THEIR_BASELINE = 50.0
    const val UNKNOWN_WAY = 30.0
    const val GO_ON_SPEED = 8.0
    const val STANDING = 2.0
    /**
     * m: (0.21.31, iOS 0.54.29) your newest fix worse than this judges no bus: a rough fix never starts a bus. Night fix
     * of 9 December: on IC 0517 (no GPS of its own) with fixes of ±1103 m, every bus within 2 km came out at 0 m, and the
     * ride started on bus 3 by a tie-break. On a bus your fixes are good; a rough one is a train's.
     */
    const val BUS_ACCURACY = 150.0
    /** m: at most this much of your accuracy is taken off the distance… */
    const val ACCURACY_CAP = 300.0
    /** m: …and at most this much of the way you went since its fix. */
    const val SHIFT_CAP = 600.0
    /** s: the best two this close: it can't tell them apart, so none (`settle`). */
    const val TIE = 10.0

    data class Vehicle(val id: String, val isTrain: Boolean, val point: GeoPoint, val at: Double,
                       val bearing: Double? = null, val speed: Double? = null, val previous: GeoPoint? = null)

    data class You(val point: GeoPoint, val at: Double, val accuracy: Double, val speed: Double, val bearing: Double?)

    enum class Miss(val words: String) { OLD("old fix"), FAR("far"), OTHER_WAY("other way"), STANDING("standing"), ROUGH("rough fix"), TIE("can't tell") }

    data class Fit(val id: String, val gap: Double, val cost: Double, val sameWay: Boolean?, val gpsAge: Double)

    /** A fit, or why not. */
    data class Judged(val fit: Fit?, val miss: Miss?)

    private fun usable(fixes: List<Fix>, now: Double): List<Fix> = fixes.filter {
        it.accuracy.isFinite() && it.accuracy >= 0 && it.accuracy < ROUGH_ACCURACY && now - it.t <= WINDOW && it.t <= now + 5
    }.sortedBy { it.t }

    fun you(fixes: List<Fix>, now: Double): You? {
        val list = usable(fixes, now)
        val last = list.lastOrNull() ?: return null
        val moving = WaitStart.moving(fixes, now).speed
        val own = if (last.speed.isFinite() && last.speed >= 0) last.speed else 0.0
        var way: Double? = null
        for (f in list.dropLast(1)) {
            val d = Geo.metres(f.p, last.p)
            if (d >= max(WAY_BASELINE, f.accuracy + last.accuracy)) { way = Geo.bearing(f.p, last.p); break }
        }
        return You(last.p, last.t, last.accuracy, max(0.0, max(moving, own)), way)
    }

    fun way(v: Vehicle): Double? {
        v.bearing?.let { if (it.isFinite()) return it }
        val p = v.previous ?: return null
        return if (Geo.metres(p, v.point) >= THEIR_BASELINE) Geo.bearing(p, v.point) else null
    }

    fun cosine(a: Double, b: Double): Double = cos((a - b) * Math.PI / 180)

    fun judge(v: Vehicle, y: You, now: Double): Judged {
        val age = now - v.at
        if (age > FRESH || age < -30) return Judged(null, Miss.OLD)
        if (!v.isTrain && !(y.accuracy >= 0 && y.accuracy <= BUS_ACCURACY)) return Judged(null, Miss.ROUGH)
        val shift = min(SHIFT_CAP, y.speed * abs(v.at - y.at))
        val slack = min(ACCURACY_CAP, max(0.0, y.accuracy))
        val gap = max(0.0, Geo.metres(y.point, v.point) - slack - shift)
        if (gap > (if (v.isTrain) TRAIN_REACH else BUS_REACH)) return Judged(null, Miss.FAR)
        val theirs = way(v)
        var same: Boolean? = null
        if (theirs != null && y.bearing != null) {
            if (cosine(theirs, y.bearing) < MIN_COS) return Judged(null, Miss.OTHER_WAY)
            same = true
        }
        val s = v.speed
        if (s != null && s.isFinite() && s >= 0 && s < STANDING && y.speed >= GO_ON_SPEED) return Judged(null, Miss.STANDING)
        val cost = gap / max(y.speed, 5.0) + (if (same == null) UNKNOWN_WAY else 0.0)
        return Judged(Fit(v.id, gap, cost, same, max(0.0, age)), null)
    }

    fun pick(vs: List<Vehicle>, fixes: List<Fix>, now: Double): Pair<List<Fit>, Map<Miss, Int>> {
        val y = you(fixes, now) ?: return emptyList<Fit>() to emptyMap()
        val fits = ArrayList<Fit>()
        val misses = HashMap<Miss, Int>()
        for (v in vs) {
            val j = judge(v, y, now)
            if (j.fit != null) fits.add(j.fit) else j.miss?.let { misses[it] = (misses[it] ?: 0) + 1 }
        }
        return fits.sortedWith(compareBy<Fit>({ it.cost }, { it.id })) to misses
    }

    /**
     * (0.21.31, iOS 0.54.29) The fits (the best first) as the look may take them: none when the best two are within
     * `TIE` of each other (your fixes can't tell which one you're on), with how many it couldn't tell apart.
     */
    fun settle(fits: List<Fit>): Pair<List<Fit>, Int> {
        val sorted = fits.sortedWith(compareBy<Fit>({ it.cost }, { it.id }))
        if (sorted.size < 2) return sorted to 0
        val best = sorted[0].cost
        val tied = sorted.count { it.cost - best < TIE }
        return if (tied >= 2) emptyList<Fit>() to tied else sorted to 0
    }

    fun part(name: String, count: Int, misses: Map<Miss, Int> = emptyMap(), why: String? = null): String {
        val reasons = ArrayList<String>()
        if (!why.isNullOrEmpty()) reasons.add(why)
        for (m in Miss.values()) { val n = misses[m] ?: 0; if (n > 0) reasons.add("$n ${m.words}") }
        return if (reasons.isEmpty()) "$name $count" else "$name $count (${reasons.joinToString(", ")})"
    }

    fun emptyLine(ns: String, ovapi: String, transitous: String): String = "no candidates · $ns · $ovapi · $transitous"
}
