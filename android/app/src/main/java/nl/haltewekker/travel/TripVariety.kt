package nl.haltewekker.travel

import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * (0.20.2, iOS 0.53.2 `TripVariety`) Plan's results show the other ways too, not five of the same bus. The planner
 * (Transitous) answers its Pareto set: from Veghel to BUas that's the 305 via Eindhoven every time, because a 306 via
 * Den Bosch that leaves a minute sooner and is there 11 min later never makes it in. So the results ask it once more by
 * way of the last stop of each other line at your first stop that heads your way (`vias`), and the chart's rows take
 * the best trip, then the best one of each first line, then the rest by when they're there (`pick`). Plain values
 * (tested; docs/trip-variety-vectors.json, the same vectors iOS checks).
 */
object TripVariety {
    /** A trip's first line as said ("bus 305", "IC"); none without a ride. */
    fun key(t: ResultsChart.Trip): String = t.legs.firstOrNull()?.let { ResultsChart.word(it) } ?: ""

    private fun order(open: (ResultsChart.Trip) -> Boolean) = compareBy<ResultsChart.Trip>({ if (open(it)) 0 else 1 }, { it.arrive }, { -it.depart }, { it.id })

    /**
     * At most `max`: the best one (while you can catch it), the soonest there of each first line, then the rest by arrival.
     * (travel S8a review) `open`: whether a trip can still be taken (Plan: the core's states), always given.
     */
    fun pick(trips: List<ResultsChart.Trip>, open: (ResultsChart.Trip) -> Boolean, best: String?, max: Int): List<ResultsChart.Trip> {
        val order = trips.sortedWith(order(open))
        val chosen = mutableListOf<ResultsChart.Trip>()
        val keys = mutableSetOf<String>()
        if (max > 0) order.firstOrNull { it.id == best && open(it) }?.let { chosen.add(it); keys.add(key(it)) }
        for (t in order) { if (chosen.size >= max) break; if (keys.add(key(t))) chosen.add(t) }
        for (t in order) { if (chosen.size >= max) break; if (chosen.none { it.id == t.id }) chosen.add(t) }
        return chosen.sortedWith(compareBy<ResultsChart.Trip>({ it.depart }, { it.arrive }, { it.id }))
    }

    /** A departure at your first stop: its line and where it ends. */
    data class Departure(val line: String, val toId: String, val toLat: Double, val toLon: Double)

    /** Metres between two points (haversine). */
    fun distance(aLat: Double, aLon: Double, bLat: Double, bLon: Double): Double {
        val p1 = Math.toRadians(aLat); val p2 = Math.toRadians(bLat)
        val s1 = sin((p2 - p1) / 2); val s2 = sin(Math.toRadians(bLon - aLon) / 2)
        val h = s1 * s1 + cos(p1) * cos(p2) * s2 * s2
        return 2 * 6371000.0 * asin(min(1.0, sqrt(h)))
    }

    /**
     * The stops to ask the planner to go via (at most `max`, soonest line first): the last stops of the lines at your
     * first stop that end a kilometre or more nearer where you're going (none that turn back or end within 2 km of you),
     * not within 500 m of where a ride in the answer already takes you (`covered`), nor of one already picked.
     */
    fun vias(deps: List<Departure>, fromLat: Double, fromLon: Double, toLat: Double, toLon: Double,
             covered: List<Pair<Double, Double>>, max: Int = 2): List<String> {
        val d0 = distance(fromLat, fromLon, toLat, toLon)
        val out = mutableListOf<String>()
        val pts = covered.toMutableList()
        for (d in deps) {
            if (out.size >= max) break
            if (d.toId.isEmpty()) continue
            if (distance(d.toLat, d.toLon, fromLat, fromLon) < 2000) continue
            if (distance(d.toLat, d.toLon, toLat, toLon) >= d0 - 1000) continue
            if (pts.any { distance(d.toLat, d.toLon, it.first, it.second) < 500 }) continue
            out.add(d.toId); pts.add(d.toLat to d.toLon)
        }
        return out
    }
}
