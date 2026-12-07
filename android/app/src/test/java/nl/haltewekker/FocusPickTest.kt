package nl.haltewekker

import nl.haltewekker.live.FocusPick
import nl.haltewekker.live.GPSFix
import nl.haltewekker.live.RealPositions
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** (0.21.17, iOS 0.54.15) the bus you wait for: the dock's first, its feed whatever the zoom. */
class FocusPickTest {
    private data class R(val id: String, val dep: Double, val cancelled: Boolean = false)
    private fun pick(d: R?, n: R?, now: Double) = FocusPick.waitingFor(d, n, { it.dep }, { it.cancelled }, now)

    /** Field case 7 Dec 2026 22:37: Veghel Busstation, the 305 of 22:49 to Eindhoven in the dock; OVapi had trip
     *  404337374 near Uden, 42 s old, at 21:41 UTC. */
    @Test fun veghel305() {
        val now = 1_796_679_660.0                    // 2026-12-07 21:41 UTC
        val tripId = "20261207_22:12_nl-OpenOV_404337374"
        val dock = R(tripId, now + 8 * 60)
        val other = R("20261207_22:40_nl-OpenOV_404337419", now + 3 * 60)
        assertEquals(tripId, pick(dock, other, now)?.id)
        assertEquals("404337374", RealPositions.key(tripId))
        val fix = GPSFix(51.6531, 5.6205, null, now - 42, startDate = "20261207")
        assertNotNull(RealPositions.usable(mapOf("404337374" to fix), tripId, now))
        // fetched for it at any zoom; not with the switch off or in battery saver
        assertTrue(FocusPick.fetchFeed(realPositions = true, hasFocus = true, lowPower = false))
        assertFalse(FocusPick.fetchFeed(realPositions = false, hasFocus = true, lowPower = false))
        assertFalse(FocusPick.fetchFeed(realPositions = true, hasFocus = true, lowPower = true))
        assertFalse(FocusPick.fetchFeed(realPositions = true, hasFocus = false, lowPower = false))
    }

    @Test fun nextTripRulesUnchanged() {
        val now = 1_000_000.0
        assertEquals("n", pick(null, R("n", now + 600), now)?.id)
        assertNull(pick(null, R("n", now + 3700), now))
        assertNull(pick(null, R("n", now - 61), now))
        assertNull(pick(null, R("n", now + 60, cancelled = true), now))
        // the dock's, even later than the hour; gone or cancelled: the next trip's
        assertEquals("d", pick(R("d", now + 5000), R("n", now + 60), now)?.id)
        assertEquals("n", pick(R("d", now - 120), R("n", now + 60), now)?.id)
        assertEquals("n", pick(R("d", now + 60, cancelled = true), R("n", now + 60), now)?.id)
    }
}
