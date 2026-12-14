package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.data.TransitParse
import nl.haltewekker.travel.ChangeFloor
import nl.haltewekker.travel.PlanAnswer
import nl.haltewekker.travel.PlanRows
import nl.haltewekker.travel.ResultsChart
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S8a, SPEC 4.14) Plan's host side of the core's Plan rows: what an answer does to the trips on screen
 * (plan-13), the rows it sends (`PlanRows`) and how the chart draws the core's states (`ResultsChart.drawn`).
 */
class PlanAnswerTest {
    private val t0 = 1_797_000_000.0

    private fun way(trip: String, start: Double, dep: Double, end: Double, live: Boolean = true, lat: Double? = 51.69, lon: Double? = 5.30) =
        DoorTrip(listOf(Ride(trip, "5", "5", false, dep, dep, end - 120, end - 120, "Stop", "stop:1", "Place", live = live,
            fromLat = lat, fromLon = lon)), start, end)

    /** plan-13: a successful answer with no trips clears the old rows; a failed one keeps them (stale) unless none are shown. */
    @Test fun emptyAnswerClearsRows() {
        assertTrue("empty success clears the shown rows", PlanAnswer.replaces(got = false, failed = false, shown = true))
        assertFalse("a failed ask keeps the last good rows", PlanAnswer.replaces(got = false, failed = true, shown = true))
        assertTrue("a failed ask with none shown: nothing to keep", PlanAnswer.replaces(got = false, failed = true, shown = false))
        assertTrue("an answer with trips replaces", PlanAnswer.replaces(got = true, failed = false, shown = true))
        // through the core: the empty answer after two rows says No trips and keeps none (tc-plan-vectors emptyAnswer)
        val s = State()
        val two = listOf(way("T1", t0 + 120, t0 + 300, t0 + 3000), way("T2", t0 + 600, t0 + 900, t0 + 3300))
        val here = GeoPoint(51.6905, 5.3005)
        TC.step(s, Event.Plan(PlanRows.event(t0, null, false, two, false, here, null, 3600)))
        val f = TC.step(s, Event.Plan(PlanRows.event(t0 + 60, null, false, emptyList(), false, here, null, 3600))).frame.plan!!
        assertEquals(emptyList<String>(), f.keep)
        assertEquals(emptyList<Any>(), f.rows)
        assertEquals("No trips", f.words)
        // a failed ask with nothing on screen: no rows and no "No trips"
        val g = TC.step(State(), Event.Plan(PlanRows.event(t0, null, false, emptyList(), true, here, null, 3600))).frame.plan!!
        assertTrue(g.failed)
        assertNull(g.words)
    }

    /** A row: door start, the first ride's departure (live or not), the arrival, metres from the fix to its first stop. */
    @Test fun rowsFromWays() {
        val w = way("T1", t0 + 120, t0 + 300, t0 + 3000, live = false)
        val r = PlanRows.row(w, GeoPoint(51.69, 5.301))
        assertEquals(w.id, r.id)
        assertEquals(t0 + 120, r.start, 0.0)
        assertEquals(t0 + 300, r.dep!!, 0.0)
        assertEquals(t0 + 3000, r.arrive, 0.0)
        assertFalse(r.live)
        assertTrue(r.metres!! in 60.0..80.0)
        assertNull("no fix: no metres", PlanRows.row(w, null).metres)
        assertNull("no stop point: no metres", PlanRows.row(way("T2", t0, t0 + 60, t0 + 600, lat = null), GeoPoint(51.69, 5.3)).metres)
        assertEquals("now", PlanRows.mode(null, true))
        assertEquals("arrive", PlanRows.mode(t0, true))
        assertEquals("leave", PlanRows.mode(t0, false))
        val e = PlanRows.event(t0, t0 + 3600, true, listOf(w, w), false, null, null, 3600)
        assertEquals("arrive", e.mode)
        assertEquals(1, e.rows!!.size)
    }

    /** plan-4, plan-6: the core keeps a late bus with no live time you can reach, and the way you can catch by door start. */
    @Test fun coreKeepsWhatYouCanTake() {
        val s = State()
        val here = GeoPoint(51.69, 5.30)
        // a bus due 2 min ago with no live time, 80 m from you; one that left 10 min ago
        val late = way("L", t0 - 420, t0 - 120, t0 + 3000, live = false, lat = 51.69072, lon = 5.30)
        val gone = way("G", t0 - 900, t0 - 600, t0 + 2400, live = false, lat = 51.69072, lon = 5.30)
        val f = TC.step(s, Event.Plan(PlanRows.event(t0, null, false, listOf(gone, late), false, here, null, 3600))).frame.plan!!
        assertEquals(listOf(late.id), f.keep)
        assertEquals("mayBeLate", f.rows.first { it.id == late.id }.state)
        assertEquals("departed", f.rows.first { it.id == gone.id }.state)
        // the chart draws mayBeLate as one to take, afterDeadline as too late
        assertEquals(ResultsChart.State.OPEN, ResultsChart.drawn("mayBeLate"))
        assertEquals(ResultsChart.State.TOO_LATE, ResultsChart.drawn("afterDeadline"))
        assertEquals(ResultsChart.State.DEPARTED, ResultsChart.drawn("departed"))
        // candidates: each way once, by departure, nothing dropped (the core keeps)
        assertEquals(listOf(gone.id, late.id), TransitParse.candidates(listOf(late, gone, late)).map { it.id })
    }

    private fun ride(trip: String, line: String, train: Boolean, dep: Double, arr: Double, live: Boolean = true) =
        Ride(trip, line, line, train, dep, dep, arr, arr, if (train) "Station" else "Stop", if (train) "stop:2" else "stop:1", "Place",
            live = live, fromLat = if (train) 51.44 else 51.6905, fromLon = if (train) 5.48 else 5.30)

    private fun judge(s: State, here: GeoPoint?): (List<DoorTrip>) -> nl.haltewekker.travelcore.PlanFrame? =
        { rows -> TC.step(s, Event.Plan(PlanRows.event(t0, null, false, rows, false, here, null, 3600))).frame.plan }

    private val floorTight: (DoorTrip) -> Boolean = { ChangeFloor.tightAt(it) != null }

    /**
     * (S8a review, high) The tight change is floored before the core's dominance, as main floored before its own: a 305
     * at +5 min with 10 min to the IC and a later 305 with 2 min to the same IC. By door start the later one dominates
     * (sets off later, there as soon), so floored after the keep the safe trip was gone and only the tight one was left;
     * floored first (against the ways the core calls open) the safe one stays and the tight one goes.
     */
    @Test fun tightChangeFlooredBeforeTheKeep() {
        val here = GeoPoint(51.69, 5.30)
        val safe = DoorTrip(listOf(ride("B1", "305", false, t0 + 300, t0 + 1500), ride("IC1", "IC", true, t0 + 2100, t0 + 4000)), t0 + 120, t0 + 4200)
        val tight = DoorTrip(listOf(ride("B2", "305", false, t0 + 900, t0 + 1980), ride("IC1", "IC", true, t0 + 2100, t0 + 4000)), t0 + 720, t0 + 4200)
        assertTrue(floorTight(tight)); assertFalse(floorTight(safe))
        val cands = TransitParse.candidates(listOf(tight, safe))
        // the core alone keeps only the tight one (it dominates by door start); flooring what it kept could not bring the safe one back
        val f = judge(State(), here)(cands)!!
        assertEquals(listOf(tight.id), f.keep)
        assertEquals(listOf(tight.id), ChangeFloor.keep(cands.filter { it.id in f.keep }, floorTight).map { it.id })
        // floored first: the safe one stays, as main's keepUseful
        val got = PlanAnswer.kept(cands, emptyList(), 6, floorTight, judge(State(), here))!!
        assertEquals(listOf(safe.id), got.map { it.id })
        assertEquals(TransitParse.keepUseful(listOf(tight, safe), t0, 6, tight = floorTight).map { it.id }, got.map { it.id })
        // a safe trip you can no longer take is no reason to drop the tight one: its bus left 10 min ago
        val left = DoorTrip(listOf(ride("B0", "305", false, t0 - 600, t0 + 600), ride("IC1", "IC", true, t0 + 2100, t0 + 4000)), t0 - 780, t0 + 4200)
        assertEquals(listOf(tight.id), PlanAnswer.kept(TransitParse.candidates(listOf(tight, left)), emptyList(), 6, floorTight, judge(State(), here))!!.map { it.id })
        // the core out: null (Plan then keeps by main's rule)
        assertNull(PlanAnswer.kept(cands, emptyList(), 6, floorTight) { null })
    }

    /**
     * (S8a review, plan-13) A successful empty answer also drops the later pages and the other ways (as iOS): with the
     * other way of the answer before still on screen the core would judge it and Plan would draw a trip, not No trips.
     */
    @Test fun emptyAnswerDropsTheOtherWays() {
        assertTrue(PlanAnswer.dropsExtras(got = false, failed = false))
        assertFalse("a failed ask keeps what is shown", PlanAnswer.dropsExtras(got = false, failed = true))
        assertFalse(PlanAnswer.dropsExtras(got = true, failed = false))
        val here = GeoPoint(51.69, 5.30)
        val answer = listOf(way("T1", t0 + 120, t0 + 300, t0 + 3000))
        val alt = listOf(way("V1", t0 + 240, t0 + 420, t0 + 3300))
        // the ways on screen: the answer, then each other way's departure once
        assertEquals(listOf("T1", "V1").map { "$it|${(t0 + if (it == "T1") 300 else 420).toLong()}" }, PlanAnswer.onScreen(answer, emptyList(), alt + answer).map { it.id })
        fun after(dropped: Boolean): nl.haltewekker.travelcore.PlanFrame {
            val s = State()
            judge(s, here)(PlanAnswer.onScreen(answer, emptyList(), alt))
            val keep = if (dropped) emptyList() else alt
            return TC.step(s, Event.Plan(PlanRows.event(t0 + 60, null, false, PlanAnswer.onScreen(emptyList(), emptyList(), keep), false, here, null, 3600))).frame.plan!!
        }
        val kept = after(dropped = false)
        assertTrue("the old other way drawn as a trip to take", kept.rows.any { it.takeable })
        assertNull(kept.words)
        val gone = after(dropped = true)
        assertEquals(emptyList<Any>(), gone.rows)
        assertEquals("No trips", gone.words)
    }

    /**
     * (S8a review) The chart draws what the core says: Take, the best, the words. A trip the core has not judged is not
     * offered; main's clock rule only with no plan frame at all (the core out). The best is an open trip; a late bus with
     * no live time only when none is open.
     */
    @Test fun chartFollowsTheCore() {
        fun trip(id: String, start: Double, arrive: Double) =
            ResultsChart.Trip(id, start, start + 120, arrive, listOf(ResultsChart.Leg("bus", "5", start + 120, arrive - 60)))
        val now = t0
        val open = trip("A", t0 + 60, t0 + 3000)
        val late = trip("M", t0 - 300, t0 + 2400)           // there sooner, but only if it runs late
        val after = trip("D", t0 + 120, t0 + 3600)
        val unjudged = trip("X", t0 + 180, t0 + 2000)
        val all = listOf(open, late, after, unjudged)
        val core = mapOf("A" to "open", "M" to "mayBeLate", "D" to "afterDeadline")
        val j = ResultsChart.judge(all, core, now)
        assertEquals(listOf("open", "mayBeLate", "afterDeadline", "tooLate"), j.map(ResultsChart::row))
        assertEquals(listOf(true, true, false, false), j.map(ResultsChart::takeable))
        // the core out: main's clock rule (M's bus left 3 min ago by the timetable: departed; the rest to catch)
        assertEquals(listOf("open", "departed", "open", "open"), ResultsChart.judge(all, null, now).map(ResultsChart::row))
        // the best: the open one, though the late bus is there sooner; the late bus only when none is open
        assertEquals("A", ResultsChart.best(j, null))
        assertEquals("M", ResultsChart.best(j.filter { it.id != "A" }, null))
        assertNull(ResultsChart.best(j.filter { it.id == "D" || it.id == "X" }, null))
        // the rows: the ones you can take first
        assertEquals(setOf("A", "M"), ResultsChart.rows(j, t0 - 1800, ResultsChart::takeable, "A", max = 2).map { it.id }.toSet())
        // the words, as iOS: may be late (warning), too late after the deadline (warning)
        val bw = "Best way home"
        val jm = j.first { it.id == "M" }; val jd = j.first { it.id == "D" }; val ja = j.first { it.id == "A" }
        assertEquals(ResultsChart.Tag("May be late · Direct · bus 5", "warning"), ResultsChart.tag(jm, ResultsChart.row(jm), false, bw))
        assertEquals(ResultsChart.Tag("Too late · Direct · bus 5", "warning"), ResultsChart.tag(jd, ResultsChart.row(jd), false, bw))
        assertEquals("best", ResultsChart.tag(ja, ResultsChart.row(ja), true, bw).tone)
        assertTrue(ResultsChart.label(jm, ResultsChart.row(jm), false, bw, 3600).startsWith("May be late, leave "))
        assertTrue(ResultsChart.label(jd, ResultsChart.row(jd), false, bw, 3600).startsWith("Too late for "))
        assertTrue(ResultsChart.label(ja, ResultsChart.row(ja), true, bw, 3600).let { it.startsWith("Leave ") && it.endsWith(" $bw.") })
    }
}
