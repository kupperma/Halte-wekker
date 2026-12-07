package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.travel.DockLine
import nl.haltewekker.travel.DockWalkModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** (0.21.11) iOS `DockWalkModelTests` (0.54.9): a new position redraws the dock (its state changes) and the walker moves by
 *  the distance covered; at the stop you board at it waits at the end of the walk. */
class DockWalkModelTest {
    private val stop = GeoPoint(51.6167, 5.5440)
    private fun fix(metres: Double, t: Double) = DockWalkModel.Fix(GeoPoint(stop.lat - metres / 110_540.0, stop.lon), t)
    private val leave = 1_796_317_560.0
    private val dep = leave + 600

    @Test fun aNewPositionRedrawsTheDock() {
        val m = DockWalkModel()
        val states = mutableListOf<DockWalkModel.Fix?>()
        m.seen(fix(800.0, leave)); states.add(m.fix.value)
        val first = m.walk("t", stop, leave, leave, dep)
        m.seen(fix(400.0, leave + 200)); states.add(m.fix.value)
        assertNotEquals("a new position is a new state: the dock redraws", states[0], states[1])
        val second = m.walk("t", stop, leave + 202, leave, dep)
        assertNotEquals("and the walker has moved", first, second)
        assertEquals(0.5, second.walked, 0.01)
        assertTrue(second.byPlace)
        assertFalse(second.waiting)
    }

    @Test fun theSamePlaceAgainDoesNotRedraw() {
        val m = DockWalkModel()
        m.seen(fix(400.0, leave))
        val a = m.fix.value
        m.seen(fix(400.5, leave + 2)); assertEquals(a, m.fix.value)
        m.seen(fix(400.0, leave - 30)); assertEquals(a, m.fix.value)
        m.seen(fix(400.0, leave + DockWalkModel.NEWER)); assertNotEquals(a, m.fix.value)
    }

    /** Field, Veghel, 7 Dec: at the stop a minute before the leave time. The walker waits at the end, not the start. */
    @Test fun atTheStopBeforeTheLeaveTime() {
        val m = DockWalkModel()
        m.seen(fix(12.0, leave - 60))
        val w = m.walk("t", stop, leave - 58, leave, dep)
        assertTrue(w.waiting); assertEquals(1.0, w.walked, 0.0); assertFalse(w.ready)
        assertTrue(m.near(stop, leave - 58))
        assertFalse(m.near(stop, leave - 60 + DockLine.FRESH_FIX + 1))
    }

    @Test fun noPositionTheClock() {
        val m = DockWalkModel()
        val w = m.walk("t", stop, leave + 300, leave, dep)
        assertEquals(0.5, w.walked, 0.001); assertFalse(w.byPlace)
        assertTrue(m.walk("u", stop, leave - 60, leave, leave).waiting)
    }
}
