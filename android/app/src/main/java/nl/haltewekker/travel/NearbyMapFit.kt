package nl.haltewekker.travel

import nl.haltewekker.core.GeoPoint
import kotlin.math.abs
import kotlin.math.roundToLong

/**
 * (0.10.16, iOS 0.42.20 `NearbyMapFit`) "Fastest trip, zoomed out": every stop in the list has its marker on the map,
 * and the map shows you and all of them. 0.10.15 framed only the ranked ones (a "later" row could be off the map), and
 * a frame set before the map had its size was lost for good; now it's fitted again whenever the listed stops change and
 * whenever the map settles without them, unless you moved the map by hand. Plain rules, tested in `NearbyMapFitTest`
 * against docs/nearby-mapfit-vectors.json (iOS checks the same).
 */
object NearbyMapFit {
    /** A row of the list: its stop's id, name and where it is (null or nonsense: not known). */
    data class Row(val id: String, val name: String, val lat: Double?, val lon: Double?)

    /** A row's marker on the map. */
    data class Marker(val id: String, val lat: Double, val lon: Double) {
        val point: GeoPoint get() = GeoPoint(lat, lon)
    }

    /** A usable spot: finite, on the globe, and not 0,0 (what a missing coordinate often turns into). */
    fun valid(lat: Double?, lon: Double?): GeoPoint? {
        if (lat == null || lon == null || !lat.isFinite() || !lon.isFinite()) return null
        if (abs(lat) > 90 || abs(lon) > 180) return null
        if (abs(lat) < 0.000_001 && abs(lon) < 0.000_001) return null
        return GeoPoint(lat, lon)
    }

    /** One marker per row, in the rows' order: where the row says, else what [lookup] finds by its id or name. */
    fun markers(rows: List<Row>, lookup: (id: String, name: String) -> GeoPoint?): List<Marker> {
        val out = ArrayList<Marker>()
        val seen = HashSet<String>()
        for (r in rows) {
            if (!seen.add(r.id)) continue
            val p = valid(r.lat, r.lon) ?: lookup(r.id, r.name)?.let { valid(it.lat, it.lon) } ?: continue
            out.add(Marker(r.id, p.lat, p.lon))
        }
        return out
    }

    /** What the frame was fitted to: the markers' ids and places (about 10 m), in any order. */
    fun key(ms: List<Marker>): String =
        ms.map { "${it.id}@${(it.lat * 10_000).roundToLong()},${(it.lon * 10_000).roundToLong()}" }.sorted().joinToString(";")

    /** Fit again: the markers changed since the last fit ([last]), and the map wasn't moved by hand. */
    fun shouldFit(last: String?, key: String, byHand: Boolean): Boolean = !byHand && key != last

    /** The frame for you and the markers (`Nearby.frame`; with no marker, [others], else [radius] × 2 across). */
    fun frame(you: GeoPoint?, markers: List<Marker>, others: List<GeoPoint> = emptyList(), radius: Double): Nearby.Frame? {
        val pts = if (markers.isEmpty()) others else markers.map { it.point }
        val centre = you ?: pts.firstOrNull() ?: return null
        val least = if (pts.isEmpty()) radius * 2 else 600.0
        return Nearby.frame(centre, pts, least)
    }

    /** The map's view (centre and spans) shows every one of [pts], [inset] (a share of each span) in from its edges. */
    fun covers(view: Nearby.Frame, pts: List<GeoPoint>, inset: Double = 0.02): Boolean {
        val halfLat = view.latDelta / 2 * (1 - 2 * inset)
        val halfLon = view.lonDelta / 2 * (1 - 2 * inset)
        for (p in pts) {
            val dLat = abs(p.lat - view.lat)
            var dLon = abs(p.lon - view.lon)
            if (dLon > 180) dLon = 360 - dLon
            if (dLat > halfLat || dLon > halfLon) return false
        }
        return true
    }

    /** The map settled: fit again when it doesn't show you and every marker, not moved by hand, at most [MAX_HEALS] times. */
    fun needsHeal(view: Nearby.Frame, points: List<GeoPoint>, byHand: Boolean, heals: Int): Boolean {
        if (byHand || points.isEmpty() || heals >= MAX_HEALS) return false
        return !covers(view, points)
    }

    const val MAX_HEALS = 3
}
