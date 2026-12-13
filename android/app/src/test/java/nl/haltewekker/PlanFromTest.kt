package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.travel.PlanFrom
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S6a review, plan-16) Where Plan plans from: the best fix; else where this Plan screen last found you (a
 * refresh with no new fix does not flip the trips to home); else home, said as such.
 */
class PlanFromTest {
    private val school = GeoPoint(51.58, 4.78)
    private val street = GeoPoint(51.59, 4.77)
    private val home = GeoPoint(51.61, 5.54)

    @Test fun bestFixFirst() {
        val f = PlanFrom.of(best = street, kept = school, home = home, granted = true)
        assertEquals(street, f.point)
        assertTrue(f.here)
        assertEquals(PlanFrom.HERE, f.label)
    }

    @Test fun noNewFixKeepsWhereThisScreenFoundYou() {
        // Plan open more than 2 min with a held dock (no Plan watch, no GPS): the trips stay planned from school
        val f = PlanFrom.of(best = null, kept = school, home = home, granted = true)
        assertEquals(school, f.point)
        assertTrue(f.here)
        assertEquals(PlanFrom.HERE, f.label)
    }

    @Test fun neverFoundIsHomeSaidAsSuch() {
        // opened from a shortcut with only a fix minutes old: home, and the page says why
        val f = PlanFrom.of(best = null, kept = null, home = home, granted = true)
        assertEquals(home, f.point)
        assertFalse(f.here)
        assertEquals("From home · no location yet", f.label)
        assertEquals("location not allowed: plainly from home", PlanFrom.HOME, PlanFrom.of(null, null, home, granted = false).label)
        assertNull("no fix and no home: nowhere to plan from", PlanFrom.of(null, null, null, granted = true).point)
    }
}
