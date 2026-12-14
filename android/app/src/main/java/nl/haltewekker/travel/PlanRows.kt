package nl.haltewekker.travel

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.travelcore.PlanIn
import nl.haltewekker.travelcore.PlanRowIn
import nl.haltewekker.travelcore.WalkIn

/**
 * (travel S8a, SPEC 4.14) Plan's ways as the travel core's `plan` event: each row by its door start, its first ride's
 * departure (live or timetable), its arrival and the straight metres from your best fix to its first stop. The core
 * judges them (`Plan.rowState`, `Plan.keep`, `Plan.window`); Plan draws what `frame.plan` says. Pure (tested,
 * `PlanAnswerTest`).
 */
object PlanRows {
    /** The question's mode: now, leave at `at`, or arrive by `at`. */
    fun mode(at: Double?, arriveBy: Boolean): String = when { at == null -> "now"; arriveBy -> "arrive"; else -> "leave" }

    /** One way as a plan row; no metres without a fix or for a ride you are already on. */
    fun row(t: DoorTrip, here: GeoPoint?): PlanRowIn {
        val f = t.first
        val la = f.fromLat
        val lo = f.fromLon
        val m = if (here != null && la != null && lo != null && f.fromId != "onboard") TripVariety.distance(here.lat, here.lon, la, lo) else null
        return PlanRowIn(t.id, t.start, t.end, f.departure, f.live, f.cancelled, m)
    }

    /**
     * The rows on Plan's screen (once each) as one `plan` event; a failed ask with none on screen says so (`ok` false: the
     * core then keeps no rows and says no "No trips"), a successful one with none is the empty answer (No trips, plan-13).
     */
    fun event(t: Double, at: Double?, arriveBy: Boolean, rows: List<DoorTrip>, failed: Boolean, here: GeoPoint?, walk: WalkIn?, tz: Int?): PlanIn {
        val once = rows.distinctBy { it.id }
        val m = mode(at, arriveBy)
        return if (failed && once.isEmpty()) PlanIn(t, m, at, ok = false, walk = walk, tz = tz)
        else PlanIn(t, m, at, rows = once.map { row(it, here) }, walk = walk, tz = tz)
    }
}

/** (travel S8a, plan-13) What an answer does to the trips on Plan's screen. */
object PlanAnswer {
    /**
     * Whether an answer replaces the trips shown: one with trips does; a successful one with none does too (the old
     * rows go and Plan says it found none, never the trips of an earlier answer as if they were this one's); a failed
     * one keeps the last good ones (marked stale) unless none are shown.
     */
    fun replaces(got: Boolean, failed: Boolean, shown: Boolean): Boolean = got || !failed || !shown
}
