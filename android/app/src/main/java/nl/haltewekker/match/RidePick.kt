package nl.haltewekker.match

/**
 * (0.12.1, iOS 0.45.1 `RidePick`) The list of the buses and trains you could be on during a ride, as iOS's "I'm actually
 * on…" sheet builds it: every line leaving the stops around you lately (`addStops`), a line found by its number
 * (`matching`), and "Moves with you" said only of one whose own fresh GPS has it right with you (`fit`). From the field
 * report of 1 December (Breda): on bus 5, the iOS sheet listed eight others and not the 5, four of them "Moves with
 * you". Android has no such sheet yet; this is here so both decide alike once it does. Plain values, tested against
 * docs/ride-pick-vectors.json (iOS checks the same). Times in seconds.
 */
object RidePick {
    const val WITH_YOU_METRES = 150.0
    const val WITH_YOU_AGE = 45.0
    const val STOPS_NEAR = 500.0
    const val STOPS_BACK = 20 * 60.0
    const val STOPS_AHEAD = 3 * 60.0
    const val PER_LINE = 2
    const val SEARCH_FROM = 6
    const val LIMIT = 40

    enum class Fit(val key: String) { WITH_YOU("withYou"), YOUR_WAY("yourWay"), NONE("none") }

    data class Row(
        val tripId: String,
        val line: String,
        val isTrain: Boolean,
        val headsign: String = "",
        val metres: Double? = null,
        val byGPS: Boolean = false,
        val moves: Boolean = false,
        val current: Boolean = false,
        val candidate: Boolean = false,
        val fit: Fit = Fit.NONE,
        val stop: String = "",
        val stopTime: Double? = null,
    )

    data class StopRide(val tripId: String, val line: String, val isTrain: Boolean, val headsign: String, val stop: String,
                        val time: Double, val metres: Double, val cancelled: Boolean = false)

    fun fit(passed: Boolean, byGPS: Boolean, gpsAge: Double?, metres: Double?): Fit {
        if (!passed) return Fit.NONE
        if (!byGPS || gpsAge == null || !gpsAge.isFinite() || gpsAge > WITH_YOU_AGE || metres == null || !metres.isFinite() || metres > WITH_YOU_METRES) return Fit.YOUR_WAY
        return Fit.WITH_YOU
    }

    fun fitWords(f: Fit): String? = when (f) { Fit.WITH_YOU -> "Moves with you"; Fit.YOUR_WAY -> "Goes your way"; Fit.NONE -> null }

    private fun order(r: Row) = if (r.fit == Fit.WITH_YOU) 0 else if (r.moves) 1 else 2

    /** Best first: with you by fresh GPS, then the others that passed, then the nearest (unknown last), the shown one, by id. */
    fun rank(rows: List<Row>): List<Row> = rows.sortedWith(Comparator { a, b ->
        val ka = order(a); val kb = order(b)
        if (ka != kb) return@Comparator ka.compareTo(kb)
        val ma = a.metres ?: Double.POSITIVE_INFINITY; val mb = b.metres ?: Double.POSITIVE_INFINITY
        if (ma != mb) return@Comparator ma.compareTo(mb)
        if (a.current != b.current) return@Comparator if (a.current) -1 else 1
        a.tripId.compareTo(b.tripId)
    })

    fun lineOrder(a: String, b: String): Boolean {
        val x = a.toIntOrNull(); val y = b.toIntOrNull()
        if (x != null && y != null && x != y) return x < y
        return a.lowercase() < b.lowercase()
    }

    fun addStops(rows: List<Row>, deps: List<StopRide>, now: Double, near: Double = STOPS_NEAR): List<Row> {
        val seen = rows.map { it.tripId }.toMutableSet()
        val window = deps.filter { d ->
            !d.cancelled && d.tripId.isNotEmpty() && d.metres.isFinite() && d.metres <= near && d.time >= now - STOPS_BACK && d.time <= now + STOPS_AHEAD
        }
        val best = HashMap<String, StopRide>()
        for (d in window) { val b = best[d.tripId]; if (b != null && b.metres <= d.metres) continue; best[d.tripId] = d }
        val groups = LinkedHashMap<String, MutableList<StopRide>>()
        for (d in best.values) if (d.tripId !in seen) groups.getOrPut("${d.isTrain}|${d.line.lowercase()}|${d.headsign.lowercase()}") { ArrayList() }.add(d)
        val order = groups.keys.sortedWith(Comparator { a, b ->
            val x = groups[a]!![0]; val y = groups[b]!![0]
            if (x.line != y.line) return@Comparator if (lineOrder(x.line, y.line)) -1 else 1
            if (x.headsign != y.headsign) return@Comparator x.headsign.compareTo(y.headsign)
            a.compareTo(b)
        })
        val added = ArrayList<StopRide>()
        for (k in order) {
            val g = groups[k] ?: continue
            val left = g.filter { it.time <= now }.sortedWith(compareByDescending<StopRide> { it.time }.thenBy { it.tripId })
            val coming = g.filter { it.time > now }.sortedWith(compareBy<StopRide> { it.time }.thenBy { it.tripId })
            added += (left + coming).take(PER_LINE)
        }
        val out = rows.toMutableList()
        for (d in added) if (seen.add(d.tripId)) out += Row(d.tripId, d.line, d.isTrain, d.headsign, stop = d.stop, stopTime = d.time)
        return out
    }

    fun matching(rows: List<Row>, query: String): List<Row> {
        var q = query.trim().lowercase()
        for (p in listOf("bus ", "lijn ", "line ", "train ")) if (q.startsWith(p)) q = q.removePrefix(p).trim()
        if (q.isEmpty()) return rows
        return rows.filter { r ->
            val line = r.line.lowercase()
            when {
                line == q -> true
                q.length >= 3 -> r.headsign.lowercase().contains(q) || r.stop.lowercase().contains(q) || line.startsWith(q)
                else -> false
            }
        }
    }

    fun stopDetail(stop: String, time: String, left: Boolean) = "${if (left) "Left" else "Leaves"} $stop at $time · by its times"
}
