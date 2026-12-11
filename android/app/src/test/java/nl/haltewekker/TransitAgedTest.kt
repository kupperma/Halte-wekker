package nl.haltewekker

import nl.haltewekker.data.Transit
import nl.haltewekker.data.TransitParse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S1c, SPEC 3.4, live-7) `Transit.tripAged`'s choice (`Transit.Aged.of`, the pure part): an answer kept from an
 * earlier ask keeps the time it was fetched, also when it is given because the new ask failed, so the travel core ages
 * it (lastLive, never live) instead of taking it as fetched now. Synthetic trips only.
 */
class TransitAgedTest {
    private val t0 = 1_800_000_000.0
    private fun trip(sign: String) = TransitParse.LiveTrip("IC", sign, "RAIL", "", true, emptyList(), emptyList())
    private val old = trip("kept")
    private val new = trip("new")

    @Test fun cachedKeepsItsAge() {
        val kept = Transit.Aged(old, t0 - 600, false)
        // the ask failed: the kept answer, however old, with its own fetch time, marked cached
        val failed = Transit.Aged.of(kept, t0, 60.0) { null }!!
        assertSame(old, failed.trip)
        assertEquals(t0 - 600, failed.asOf, 0.0)
        assertTrue(failed.cached)
        // younger than maxAge: kept, no ask, its own age
        var asked = false
        val young = Transit.Aged.of(Transit.Aged(old, t0 - 10, false), t0, 60.0) { asked = true; new }!!
        assertFalse(asked)
        assertSame(old, young.trip)
        assertEquals(t0 - 10, young.asOf, 0.0)
        assertTrue(young.cached)
        // too old and the ask works: the new answer, fetched now
        val fresh = Transit.Aged.of(kept, t0, 60.0) { new }!!
        assertSame(new, fresh.trip)
        assertEquals(t0, fresh.asOf, 0.0)
        assertFalse(fresh.cached)
        // nothing kept: the answer, or nothing
        assertEquals(Transit.Aged(new, t0, false), Transit.Aged.of(null, t0, 60.0) { new })
        assertNull(Transit.Aged.of(null, t0, 60.0) { null })
        // the limit is exclusive: an answer exactly maxAge old is asked again
        assertFalse(Transit.Aged.of(Transit.Aged(old, t0 - 60, false), t0, 60.0) { new }!!.cached)
    }

    /**
     * (S1c review, rule 11) A train once laid over by iRail, whose newest fetched answer is Transitous's own (iRail had
     * nothing this time), is no longer irail: the mark follows the answer kept.
     */
    @Test fun overlaidFollowsTheNewestAnswer() {
        val id = "test:overlaid:1"
        assertFalse(Transit.overlaid(id))
        Transit.markOverlaid(id, true)
        assertTrue(Transit.overlaid(id))
        Transit.markOverlaid(id, false)
        assertFalse(Transit.overlaid(id))
    }
}
