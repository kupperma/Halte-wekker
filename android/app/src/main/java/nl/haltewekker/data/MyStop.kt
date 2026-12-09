package nl.haltewekker.data

import kotlinx.serialization.Serializable
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint

/**
 * (0.21.29, iOS 0.54.27 `MyStop`) School's own stop to get off at, picked in Settings › School & mornings › My stop
 * (a field report of 2026-12-09: "Ignatiusstraat is my stop", while the trip got off at Breda, Nassausingel). The stops
 * near School are offered; a trip whose last bus calls at yours after you got on gets off there when that gets you to
 * School at most 2 min later than the planner's way (arriving by a time: not after it). Only where you get off changes.
 * Plain rules, tested with the iOS vectors (docs/my-stop-vectors.json, `MyStopTest`). Times in seconds since 1970.
 */
object MyStop {
    const val NEAR = 600.0
    const val SLACK = 120.0
    const val KEEP_WITHIN = 1000.0
    const val SAME_STOP = 60.0
    const val MOST = 7

    /** Your stop: its name, every platform's id with that name near the place, and the nearest platform. */
    @Serializable
    data class Stop(val name: String, val ids: List<String> = emptyList(), val lat: Double, val lon: Double) {
        val point: GeoPoint get() = GeoPoint(lat, lon)
    }

    /** A stop near the place, as the map's stops give it. */
    data class Near(val id: String, val name: String, val lat: Double, val lon: Double)

    /** One choice: the stop, about how far to walk (metres along the streets, rounded to 10) and the minutes. */
    data class Offer(val stop: Stop, val metres: Int, val walk: Int)

    data class Card(val title: String, val sub: String, val line: String)

    private fun key(s: String) = s.trim().lowercase()
    private fun round10(m: Double) = Math.round(m / 10).toInt() * 10

    fun walkMinutes(a: GeoPoint, b: GeoPoint, speed: Double): Int = HomeAlight.walkMinutes(a, b, speed)

    /** One per name (its nearest platform, with every platform's id), within NEAR of the place, nearest first, MOST at most. */
    fun offers(stops: List<Near>, place: GeoPoint, speed: Double): List<Offer> {
        val order = mutableListOf<String>()
        val groups = HashMap<String, MutableList<Pair<Double, Near>>>()
        for (s in stops) {
            val k = key(s.name)
            if (k.isEmpty()) continue
            if (k !in groups) { order.add(k); groups[k] = mutableListOf() }
            groups[k]!!.add(Geo.metres(place, GeoPoint(s.lat, s.lon)) to s)
        }
        val out = mutableListOf<Triple<Double, String, Offer>>()
        for (k in order) {
            val g = groups[k]!!.sortedBy { it.first }
            val best = g.first()
            if (best.first > NEAR) continue
            val ids = g.map { it.second.id }.filter { it.isNotEmpty() }.distinct()
            val name = best.second.name.trim()
            val stop = Stop(name, ids, best.second.lat, best.second.lon)
            out.add(Triple(best.first, name, Offer(stop, round10(best.first * HomeAlight.STREETS), walkMinutes(stop.point, place, speed))))
        }
        return out.sortedWith(compareBy<Triple<Double, String, Offer>>({ it.first }, { it.second })).take(MOST).map { it.third }
    }

    /** Your saved stop while it's still near the place (null: none, or the place moved away from it). */
    fun usable(s: Stop?, place: GeoPoint): Stop? = s?.takeIf { Geo.metres(it.point, place) <= KEEP_WITHIN }

    /** A call is your stop: one of its ids, its name, or within SAME_STOP of it. */
    fun isMine(id: String, name: String, point: GeoPoint, s: Stop): Boolean {
        if (id.isNotEmpty() && id in s.ids) return true
        val n = key(name)
        if (n.isNotEmpty() && n == key(s.name)) return true
        return Geo.metres(point, s.point) <= SAME_STOP
    }

    /** Where to get off instead of the planner's `plannerTo`, and when you're there then; null: keep the planner's. */
    fun pick(calls: List<HomeAlight.Call>, from: Int, plannerTo: Int, stop: Stop, place: GeoPoint, speed: Double,
             plannerEnd: Double, latest: Double?): Pair<Int, Double>? {
        if (from < 0 || from >= calls.size) return null
        fun mine(c: HomeAlight.Call) = isMine(c.id, c.name, c.point, stop)
        val i = (from + 1 until calls.size).firstOrNull { calls[it].arrival != null && mine(calls[it]) } ?: return null
        if (i == plannerTo) return null
        if (plannerTo in calls.indices && mine(calls[plannerTo])) return null
        val at = calls[i].arrival ?: return null
        val end = at + walkMinutes(calls[i].point, place, speed) * 60.0
        if (end > plannerEnd + SLACK) return null
        if (latest != null && end > latest) return null
        return i to end
    }

    /** A stop's own name, without its town ("Breda, St.Ignatiusstraat" → "St.Ignatiusstraat"); a station's stays whole. */
    fun short(n: String): String {
        val t = n.trim()
        val i = t.indexOf(", ")
        if (i < 0) return t
        val rest = t.substring(i + 2)
        return if (rest.lowercase().contains("station")) t else rest
    }

    /** The trip's end on its card: "BUas" over "get off at St.Ignatiusstraat · 3 min walk"; without a place, the stop over "get off here". */
    fun card(place: String?, stop: String, walk: Int): Card {
        val s = short(stop)
        val p = (place ?: "").trim()
        val walked = if (walk > 0) " · $walk min walk" else ""
        val (title, sub) = if (p.isNotEmpty() && key(p) != key(stop) && key(p) != key(s)) p to "get off at $s$walked"
            else stop.trim() to "get off here$walked"
        return Card(title, sub, "$title · $sub")
    }

    /** Which of your places a stop is near (the nearest within NEAR), with how far. */
    fun placeAt(p: GeoPoint, places: List<Pair<String, GeoPoint>>): Pair<String, Double>? {
        var best: Pair<String, Double>? = null
        for ((name, pt) in places) {
            val m = Geo.metres(p, pt)
            if (m <= NEAR && (best == null || m < best.second)) best = name to m
        }
        return best
    }

    /** The field log's line at a ride's start: the stop and how far it is from School or Home (never a coordinate). */
    fun logLine(stop: String, at: GeoPoint, places: List<Pair<String, GeoPoint>>): String {
        val base = "dest · off at ${stop.trim()}"
        val b = placeAt(at, places) ?: return base
        return "$base · ${round10(b.second)} m from ${b.first}"
    }

    fun switchLine(stop: String, walk: Int, was: String) = "plan · off at ${stop.trim()} (your stop, $walk min walk) instead of ${was.trim()}"

    /** A way got off at your stop instead, by its last ride's calls (null: as it was). */
    fun apply(t: DoorTrip, stops: List<TripStop>, stop: Stop, place: GeoPoint, speed: Double, latest: Double?): DoorTrip? {
        val r = t.last
        val calls = stops.map { HomeAlight.Call("", it.name, it.point, it.arrival ?: it.departure) }
        val fi = HomeAlight.index("", r.fromLat?.let { a -> r.fromLon?.let { GeoPoint(a, it) } }, calls) ?: return null
        val ti = HomeAlight.index("", r.to, calls, fi) ?: -1
        val (pi, end) = pick(calls, fi, ti, stop, place, speed, t.end, latest) ?: return null
        val c = calls[pi]
        val at = c.arrival ?: return null
        val late = r.arrival - r.scheduledArrival
        val ride = r.copy(toStop = c.name, arrival = at, scheduledArrival = at - late, toLat = c.point.lat, toLon = c.point.lon)
        return DoorTrip(t.rides.dropLast(1) + ride, t.start, end)
    }
}

/**
 * (0.21.29) School's stop as the planner's answers see it, from any thread: School's plan id and place, and your stop
 * while it's still near School. Set by the store whenever the profile is saved or read (`Store.setProfile`).
 */
object MyStopNow {
    data class Target(val planId: String, val place: GeoPoint, val stop: MyStop.Stop)

    @Volatile var target: Target? = null
        private set

    fun update(school: nl.haltewekker.profile.SavedPlace?) {
        target = school?.let { s -> MyStop.usable(s.myStop, s.point)?.let { Target(s.planId, s.point, it) } }
    }
}
