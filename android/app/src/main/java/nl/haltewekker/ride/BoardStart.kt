package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * (0.10.23, iOS 0.43.2 `BoardStart.swift`) Starting the ride by itself sooner, on the one you're on. From the field logs
 * of 30 November, replayed with `tools/replay --boarding`:
 * - a stop near, more legs after it (`refuses`): moving now (100 m in the last 30 s) on a leg with more after it, a
 *   start isn't refused because its stop is near: the leg is at its stop at once and the change takes over. The last
 *   leg near its stop, or not moving now: refused as before (`WaitWatch.atItsStop`);
 * - the way it watched (`way`): the way that rides it on screen, else the one it watched (Android's request keeps its
 *   ways, so this is the same rule as before, kept for parity);
 * - on its route (`onRoute`): with nothing else fitting while you move like a bus, the planned bus by its route alone:
 *   from where it leaves (where you started moving: within `FROM_WITHIN`), along its stops (each of your last 3 fixes
 *   within `ROUTE_OFF` of the line through them, or 1.5 times the fix's accuracy), `ALONG_MIN` or more its way, from
 *   `EARLY` before its planned time to `LATE` after it; after `ROUTE_LOOKS` looks in a row. Buses only.
 * Plain values, tested against docs/board-start-vectors.json (`BoardStartTest`, iOS checks the same).
 */
object BoardStart {
    const val MOVING_METRES = 100.0
    const val MOVING_WINDOW = 30.0
    const val MOVING_SPAN = 20.0

    /** Moving now: 100 m or more between the first and the newest of your fixes of the last 30 s (under 150 m), once they span 20 s. */
    fun movingNow(fixes: List<Fix>, now: Double): Boolean {
        val w = fixes.filter { now - it.t <= MOVING_WINDOW && it.t <= now + 1 && it.accuracy.isFinite() && it.accuracy >= 0 && it.accuracy < 150 }
            .sortedBy { it.t }
        val a = w.firstOrNull() ?: return false
        val b = w.last()
        if (b.t - a.t < MOVING_SPAN) return false
        return Geo.metres(a.p, b.p) >= MOVING_METRES
    }

    /** A start by itself refused because the leg's stop is where you are: not while you move now on a leg with more after it. */
    fun refuses(stopMetres: Double?, accuracy: Double, legsLeft: Int, movingNow: Boolean): Boolean {
        if (!WaitWatch.atItsStop(stopMetres, accuracy)) return false
        return !(legsLeft > 1 && movingNow)
    }

    /** The way that rides `tripId`: one on screen, else the way it watched when that one rides it. Null: none. */
    fun <T> way(tripId: String, onScreen: List<T>, watched: T?, firstTrip: (T) -> String): T? =
        onScreen.firstOrNull { firstTrip(it) == tripId } ?: watched?.takeIf { firstTrip(it) == tripId }

    const val ROUTE_OFF = 200.0
    const val ACCURACY_FACTOR = 1.5
    const val FROM_WITHIN = 300.0
    const val ALONG_MIN = 300.0
    const val EARLY = 15 * 60.0
    const val LATE = 30 * 60.0
    const val ROUTE_LOOKS = 3
    const val FIX_WINDOW = 60.0
    const val ROUTE_FIXES = 3

    data class Route(val fits: Boolean, val why: String, val along: Double)

    /** Whether you move along the planned ride's stops from its stop at about its time (iOS `BoardStart.onRoute`). */
    fun onRoute(stops: List<GeoPoint>, from: GeoPoint, departure: Double, started: GeoPoint?, fixes: List<Fix>, now: Double): Route {
        fun no(why: String, along: Double = 0.0) = Route(false, why, along)
        val dt = now - departure
        if (dt < -EARLY || dt > LATE) return no("not its time")
        if (started == null || Geo.metres(started, from) > FROM_WITHIN) return no("not from its stop")
        val b = stops.indices.minByOrNull { Geo.metres(stops[it], from) } ?: return no("no stops")
        val path = stops.subList(b, stops.size)
        if (path.size < 2 || Geo.length(path) <= 0) return no("no stops")
        val good = fixes.filter { it.accuracy >= 0 && it.accuracy < 150 && now - it.t <= FIX_WINDOW && it.t <= now + 5 }.sortedBy { it.t }
        if (good.size < ROUTE_FIXES) return no("too few fixes")
        val alongs = ArrayList<Double>()
        for (f in good.takeLast(ROUTE_FIXES)) {
            val p = Geo.project(f.p, path) ?: return no("no stops")
            val limit = max(ROUTE_OFF, ACCURACY_FACTOR * f.accuracy)
            if (p.crossTrack > limit) return no("off its route ${(p.crossTrack / 10).roundToInt() * 10} m")
            alongs.add(p.along)
        }
        val first = alongs.first(); val newest = alongs.last()
        if (newest < first - 50) return no("the other way")
        val from0 = Geo.project(started, path)?.along ?: 0.0
        val along = newest - from0
        if (along < ALONG_MIN) return no("${max(0.0, along).roundToInt()} m along it", along)
        return Route(true, "fits", along)
    }

    /** "by its route · 40 km/h for 34 s · 420 m along it": how the ride started, for the field log. */
    fun how(m: WaitStart.Moving, along: Double): String {
        val kmh = (max(0.0, m.speed) * 3.6).roundToInt()
        val secs = m.seconds.roundToInt()
        val metres = (max(0.0, along) / 10).roundToInt() * 10
        return "by its route · $kmh km/h for $secs s · $metres m along it"
    }
}
