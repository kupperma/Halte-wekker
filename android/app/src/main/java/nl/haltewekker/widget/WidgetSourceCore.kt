package nl.haltewekker.widget

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import java.util.Locale
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * (0.10.15, iOS 0.42.19 `WidgetSourceCore.swift`) where the "Next departures" widget looks (one stop, two stops, or the
 * stops near you), the nearest stops from Transitous's `/v1/map/stops`, which of them to show (the nearest with
 * something leaving), the merge of two boards, and the search that finds places and addresses as well as stops. Pure,
 * tested in `WidgetSourceCoreTest` against docs/widget-source-vectors.json (the vectors iOS checks too).
 */
object WidgetSourceCore {
    enum class Source { ONE, TWO, NEAR_ME;
        companion object { fun of(s: String?): Source = when (s) { "two" -> TWO; "nearMe" -> NEAR_ME; else -> ONE } }
        val key: String get() = when (this) { ONE -> "one"; TWO -> "two"; NEAR_ME -> "nearMe" }
    }

    // MARK: places as stops

    fun geoId(address: Boolean, lat: Double, lon: Double): String =
        (if (address) "geo:a:" else "geo:p:") + String.format(Locale.ROOT, "%.6f,%.6f", lat, lon)

    fun isPlace(id: String) = id.startsWith("geo:")
    fun isAddress(id: String) = id.startsWith("geo:a:")

    /** What the planner is asked: a stop's id, or a place's "lat,lon". */
    fun planPlace(id: String): String = if (isPlace(id)) id.drop(6) else id

    // MARK: which stops

    sealed class Slot {
        data class Stop(val stop: StopBoardCore.Stop) : Slot()
        data class Around(val stop: StopBoardCore.Stop) : Slot()
        object Here : Slot()
        val key: String get() = when (this) { is Stop -> "stop:" + stop.id; is Around -> "around:" + stop.id; Here -> "here" }
    }

    fun slots(source: Source, first: StopBoardCore.Stop?, second: StopBoardCore.Stop?): List<Slot> {
        fun slot(s: StopBoardCore.Stop): Slot = if (isPlace(s.id)) Slot.Around(s) else Slot.Stop(s)
        return when (source) {
            Source.NEAR_ME -> listOf(Slot.Here)
            Source.ONE -> listOfNotNull(first ?: second).map(::slot)
            Source.TWO -> listOfNotNull(first, second).distinctBy { it.id }.map(::slot)
        }
    }

    // MARK: the stops around a spot

    data class Near(val stop: StopBoardCore.Stop, val metres: Double)

    fun metres(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val r = 6_371_000.0
        val p1 = Math.toRadians(lat1)
        val p2 = Math.toRadians(lat2)
        val s1 = sin(Math.toRadians(lat2 - lat1) / 2)
        val s2 = sin(Math.toRadians(lon2 - lon1) / 2)
        val a = s1 * s1 + cos(p1) * cos(p2) * s2 * s2
        return 2 * r * atan2(sqrt(a), sqrt(max(0.0, 1 - a)))
    }

    fun mapStopsUrl(lat: Double, lon: Double): String {
        val f = { x: Double -> String.format(Locale.ROOT, "%.6f", x) }
        return "${StopBoardCore.BASE}/v1/map/stops?min=${f(lat - 0.012)},${f(lon - 0.019)}&max=${f(lat + 0.012)},${f(lon + 0.019)}"
    }

    private fun str(e: Any?) = (e as? JsonPrimitive)?.takeIf { it.isString }?.content
    private fun num(e: Any?) = (e as? JsonPrimitive)?.doubleOrNull

    /** One stop per stop area (its parent's id) or per name, nearest first, within `maxMetres`, at most `count`. */
    fun nearest(text: String, lat: Double, lon: Double, maxMetres: Double = 1500.0, count: Int = 6): List<Near> {
        val list = try { Json.parseToJsonElement(text) as? JsonArray } catch (_: Exception) { null } ?: return emptyList()
        data class Raw(val key: String, val stop: StopBoardCore.Stop, val m: Double)
        val raw = list.mapNotNull { e ->
            val m = e as? JsonObject ?: return@mapNotNull null
            val id = str(m["stopId"]) ?: return@mapNotNull null
            val name = str(m["name"]) ?: return@mapNotNull null
            val la = num(m["lat"]) ?: return@mapNotNull null
            val lo = num(m["lon"]) ?: return@mapNotNull null
            val modes = (m["modes"] as? JsonArray)?.mapNotNull { str(it) } ?: emptyList()
            // (Berlin, 0.24.0, iOS `StopRail.isRail`) a German station's S-Bahn and U-Bahn platforms are rail too
            val rail = nl.haltewekker.core.StopRail.isRail(modes, id)
            val parent = str(m["parentId"])?.takeIf { it.isNotEmpty() }
            val key = parent?.let { "p:$it" } ?: ("n:" + name.lowercase())
            Raw(key, StopBoardCore.Stop(parent ?: id, name, lat = la, lon = lo, rail = rail), metres(lat, lon, la, lo))
        }.sortedBy { it.m }
        val seen = HashSet<String>()
        val out = ArrayList<Near>()
        for (r in raw) {
            if (r.m > maxMetres || out.size >= count) continue
            if (!seen.add(r.key)) continue
            out.add(Near(r.stop, r.m))
        }
        return out
    }

    /** The first `want` with something still to leave (not cancelled); none: the nearest that answered, alone. */
    fun pick(candidates: List<StopBoardCore.Stop>, boards: Map<String, List<StopBoardCore.Departure>>, want: Int, now: Double): List<StopBoardCore.Stop> {
        val out = ArrayList<StopBoardCore.Stop>()
        for (s in candidates) {
            if (out.size >= want) break
            val deps = boards[s.id] ?: continue
            if (StopBoardCore.upcoming(deps.filter { !it.cancelled }, now, 1).isNotEmpty()) out.add(s)
        }
        if (out.isEmpty()) candidates.firstOrNull { boards.containsKey(it.id) }?.let { return listOf(it) }
        return out
    }

    // MARK: two boards

    data class Row(val board: Int, val departure: StopBoardCore.Departure)

    private val rowOrder = compareBy<Row>({ it.departure.time }, { it.board })

    fun merge(a: List<StopBoardCore.Departure>, b: List<StopBoardCore.Departure>, count: Int, now: Double): List<Row> {
        val ua = StopBoardCore.upcoming(a, now, count).map { Row(0, it) }
        val ub = StopBoardCore.upcoming(b, now, count).map { Row(1, it) }
        val rows = (ua + ub).sortedWith(rowOrder).take(count).toMutableList()
        if (count < 2) return rows
        for ((k, list) in listOf(0 to ua, 1 to ub)) {
            if (list.isEmpty() || rows.any { it.board == k }) continue
            val i = rows.indexOfLast { it.board != k }
            if (i >= 0) rows.removeAt(i)
            rows.add(list[0])
        }
        return rows.sortedWith(rowOrder)
    }

    fun split(total: Int, a: Int, b: Int): Pair<Int, Int> {
        val half = (total + 1) / 2
        val na0 = min(max(0, a), half)
        val nb = min(max(0, b), total - na0)
        val na = min(max(0, a), total - nb)
        return na to nb
    }

    // MARK: search: stops, places and addresses

    enum class Kind { STOP, ADDRESS, PLACE;
        companion object { fun of(s: String?): Kind = when (s) { "stop" -> STOP; "address" -> ADDRESS; else -> PLACE } }
    }

    data class Hit(val id: String, val name: String, val town: String = "", val lat: Double, val lon: Double, val kind: Kind)

    /** Stops first (at most `maxStops`), then places and addresses (at most `maxPlaces`), each once. */
    fun mergeHits(stops: List<Hit>, places: List<Hit>, maxStops: Int = 8, maxPlaces: Int = 5): List<Hit> {
        val out = ArrayList<Hit>()
        for (s in stops) if (out.size < maxStops && out.none { it.id == s.id }) out.add(s)
        var placed = 0
        for (p in places) {
            if (placed >= maxPlaces || p.kind == Kind.STOP) continue
            val name = p.name.lowercase()
            val double = out.any { o ->
                val d = metres(o.lat, o.lon, p.lat, p.lon)
                d < 25 || (d < 75 && o.name.lowercase() == name)
            }
            if (double) continue
            val id = if (isPlace(p.id)) p.id else geoId(p.kind == Kind.ADDRESS, p.lat, p.lon)
            out.add(p.copy(id = id))
            placed++
        }
        return out
    }

    /** The widget's tap when Near me has no location yet: the app opens and asks for it. */
    const val ASK_LOCATION_LINK = "haltewekker://nearme"

    fun isAskLocation(url: String): Boolean = url.lowercase().let { it.startsWith("haltewekker://nearme") }

}
