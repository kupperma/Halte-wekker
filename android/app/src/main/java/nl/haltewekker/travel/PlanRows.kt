package nl.haltewekker.travel

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.travelcore.Plan
import nl.haltewekker.travelcore.PlanFrame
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
     * (travel S8b) `page`: the rows came with a later page or the other ways, not the main answer: they replace the rows
     * judged but never the main ask's time or its failure (`TC.Plan`, tc-plan-vectors `page`).
     */
    fun event(t: Double, at: Double?, arriveBy: Boolean, rows: List<DoorTrip>, failed: Boolean, here: GeoPoint?, walk: WalkIn?, tz: Int?,
              page: Boolean = false): PlanIn {
        val once = rows.distinctBy { it.id }
        val m = mode(at, arriveBy)
        return if (failed && once.isEmpty()) PlanIn(t, m, at, ok = false, walk = walk, tz = tz, page = page)
        else PlanIn(t, m, at, rows = once.map { row(it, here) }, walk = walk, tz = tz, page = page)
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

    /**
     * (travel S8a review, plan-13) A successful answer with no trips also drops the later pages and the other ways (and
     * asks no other ways for this question), as iOS `PlanTrip.run`: Plan then has no rows and says No trips, never the
     * other ways of an earlier answer.
     */
    fun dropsExtras(got: Boolean, failed: Boolean): Boolean = !got && !failed

    /** The ways on Plan's screen: the answer, then each later page's and other way's departure once (`PlanPick.sameDeparture`). */
    fun onScreen(trips: List<DoorTrip>, more: List<DoorTrip>, alt: List<DoorTrip>): List<DoorTrip> =
        (more + alt).fold(trips) { acc, m -> if (acc.none { PlanPick.sameDeparture(PlanPick.way(it, ""), PlanPick.way(m, "")) }) acc + m else acc }

    /**
     * (travel S8a review) The ways of an answer (or a later page) that Plan keeps: the core judges them with the ways
     * already on screen (`judge`: `frame.plan`); a tight bus-to-train change goes when one without it that the core calls
     * open is there at most 35 min later (`ChangeFloor`, before the core's dominance, as main floored before its own, so
     * a tight later trip never pushes out the safe one); the core judges what is left again and keeps; `keep` at most,
     * by departure. Null: the core is out (SPEC 2.5: main's rule).
     */
    fun kept(cands: List<DoorTrip>, others: List<DoorTrip>, keep: Int, tight: (DoorTrip) -> Boolean,
             judge: (List<DoorTrip>) -> PlanFrame?): List<DoorTrip>? {
        val first = judge(cands + others) ?: return null
        val open = first.rows.filter { it.state == Plan.OPEN }.map { it.id }.toSet()
        val floored = ChangeFloor.keep(cands, tight) { it.id in open }
        val k = (if (floored.size == cands.size) first else judge(floored + others) ?: return null).keep.toSet()
        return floored.filter { it.id in k }.take(keep)
    }
}
