package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.data.TransitParse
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
}
