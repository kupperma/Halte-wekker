package nl.haltewekker.travel

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.friends.MapFrame
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min

/**
 * (0.10.26, iOS 0.43.5 `PlanPick`) A trip is picked by a tap (a way, or one of its Other times); the pick sits at the
 * bottom above Go, and Go starts that one. A new answer keeps the same departure, else the fastest with a note.
 * docs/plan-pick-vectors.json.
 */
object PlanPick {
    /** (travel S5) `key`: the trip's TripKey (`TripKeys.of`); empty: not known (the old match by first trip and minute). */
    data class Way(val id: String, val firstTrip: String, val lines: List<String>, val depart: Double, val time: String, val key: String = "")
    data class Kept(val id: String?, val note: String?)

    fun way(t: DoorTrip, time: String): Way = Way(t.id, t.first.tripId, t.rides.map { it.line }, t.first.departure, time, TripKeys.of(t))

    fun goId(pick: String?, ways: List<Way>, fastest: String?): String? {
        if (pick != null && ways.any { it.id == pick }) return pick
        if (fastest != null && ways.any { it.id == fastest }) return fastest
        return ways.firstOrNull()?.id
    }

    /**
     * The same departure: (travel S5, SPEC 4.11, plan-12, dock-21) by the whole TripKey when both have one, so a live
     * move is the same trip and another itinerary with the same first ride is not; else (no key) the same first trip, or
     * the same lines within a minute.
     */
    fun sameDeparture(a: Way, b: Way): Boolean {
        if (a.key.isNotEmpty() && b.key.isNotEmpty()) return a.key == b.key
        if (a.firstTrip.isNotEmpty() && a.firstTrip == b.firstTrip) return true
        return a.lines == b.lines && abs(a.depart - b.depart) <= 60
    }

    fun sameWay(a: Way, b: Way): Boolean = a.lines.isNotEmpty() && a.lines == b.lines

    /** (travel S5, plan-12) Plan's list after a new answer, and the copy of the taken trip to keep from now on. */
    data class Replan(val trips: List<DoorTrip>, val go: DoorTrip?)

    /**
     * (travel S5, SPEC 4.11, plan-12) A new answer in Plan or on the chosen trip page. The trip taken from Go or the dock
     * (`go`) stays first while it has not left (`now`, as at 0.10.0) and the answer lacks it, matched by its TripKey: a
     * live move is the same ride, though its id (the live departures) is not. When the answer has it, the answer's copy
     * is the one shown and the one kept from then on, so a later answer without it keeps the newest time, not the
     * Take-time copy. Every trip is in the list once by TripKey (the first copy).
     */
    fun replan(go: DoorTrip?, got: List<DoorTrip>, now: Double): Replan {
        val fresh = go?.let { g -> got.firstOrNull { TripKeys.same(it, g) } }
        val kept = go?.takeIf { fresh == null && it.first.departure > now - 60 }
        return Replan((listOfNotNull(kept) + got).distinctBy(TripKeys::of), fresh ?: go)
    }

    /** (travel S5, plan-12) `t` put first, every other copy of the same trip (by TripKey) taken out. */
    fun first(t: DoorTrip, trips: List<DoorTrip>): List<DoorTrip> = listOf(t) + trips.filter { !TripKeys.same(it, t) }

    fun afterReplan(previous: Way?, ways: List<Way>, fastest: String?): Kept {
        val fallback = goId(null, ways, fastest)
        if (previous == null) return Kept(fallback, null)
        ways.firstOrNull { sameDeparture(it, previous) }?.let { return Kept(it.id, null) }
        if (fallback == null) return Kept(null, "Your ${previous.time} isn’t in the new answer.")
        return Kept(fallback, "Your ${previous.time} isn’t in the new answer: Go takes the fastest now.")
    }

    fun otherTimes(picked: Way, candidates: List<Way>, shown: List<Way> = emptyList(), max: Int = 3): List<Way> {
        val out = mutableListOf<Way>()
        for (c in candidates.sortedBy { it.depart }) {
            if (!sameWay(c, picked) || c.depart <= picked.depart + 30) continue
            if (out.any { abs(it.depart - c.depart) < 60 }) continue
            if (shown.any { sameDeparture(it, c) }) continue
            out.add(c)
            if (out.size >= max) break
        }
        return out
    }

    /** (0.12.0, iOS 0.45.0) It picks the trip (docks it), it doesn't start the alarm: "Take the 07:34", "Take this trip". */
    fun goTitle(time: String?, stop: String): String =
        if (time.isNullOrEmpty()) "Take this trip" else "Take the $time"

    /** What taking it does (for TalkBack). */
    fun goHint(stop: String): String = "Docks it at the bottom. Once you’re on, it wakes you before $stop."
}

/** (iOS 0.43.5 `PlanMapFit`) The picked way's stops in the window the panels leave free (for a map under Plan). */
object PlanMapFit {
    const val MIN_WINDOW = 0.25
    fun fit(points: List<GeoPoint>, width: Double, height: Double, top: Double, bottom: Double, side: Double = 24.0,
            pad: Double = 1.25, minMetres: Double = 900.0): MapFrame.Region? {
        val pts = points.filter { MapFrame.valid(it) }
        if (pts.isEmpty() || width <= 1 || height <= 1) return null
        val minLat = pts.minOf { it.lat }; val maxLat = pts.maxOf { it.lat }
        val minLon = pts.minOf { it.lon }; val maxLon = pts.maxOf { it.lon }
        val midLat = (minLat + maxLat) / 2
        val midLon = (minLon + maxLon) / 2
        val k = max(0.05, cos(midLat * Math.PI / 180))
        val minDeg = minMetres / 111_320
        val spanLat = max(minDeg, (maxLat - minLat) * pad)
        val spanLon = max(minDeg / k, (maxLon - minLon) * pad)
        // (0.19.3, iOS 0.52.3) never less than a quarter of the map, from the top panel down (a sixth showed the country)
        val t = max(0.0, top); val b = min(max(0.0, bottom), max(0.0, height - t - height * MIN_WINDOW))
        val freeH = max(MIN_WINDOW, (height - t - b) / height)
        val freeW = max(0.5, (width - 2 * max(0.0, side)) / width)
        val aspect = height / width
        val latDelta = min(170.0, max(spanLat / freeH, spanLon * k * aspect / freeW))
        val lonDelta = min(350.0, latDelta / (k * aspect))
        val windowMid = min(0.9, max(0.1, (t + (height - t - b) / 2) / height))
        return MapFrame.Region(midLat + latDelta * (windowMid - 0.5), midLon, latDelta, lonDelta)
    }
}
