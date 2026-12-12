package nl.haltewekker

import nl.haltewekker.ride.RideNet
import nl.haltewekker.ride.RideTick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S3a, change-18, SPEC 6 S3a task 2) One pass of the ride loop (`RideService.tickLoop`, `ride/RideTick.kt`): the
 * trip fetch keeps its own 45 to 120 s gate, while the change guide and the core's `change` event run on every pass while a
 * next ride exists, so the change countdown never waits for the trip fetch; the guide's board asks stay bounded.
 */
class RideTickTest {
    /** The loop's passes over `seconds`, every `every` seconds from 0 (15 s without a vehicle, 30 s with one). */
    private fun passes(seconds: Int, every: Int) = (0 until seconds step every).map { it.toDouble() }

    @Test fun changeGuideEveryTick() {
        val tripEvery = RideNet.TRIP_FAR                                     // 120 s, far from the stop
        // a 3-ride trip, on the first ride for 10 minutes, no vehicle yet: passes every 15 s
        var lastAsk = Double.NEGATIVE_INFINITY
        var trips = 0
        var changes = 0
        val ticks = passes(600, 15)
        for (now in ticks) {
            if (RideTick.tripDue(now, lastAsk, tripEvery, hasStop = true)) { lastAsk = now; trips++ }
            val at = RideTick.atChange(index = 0, vehicle = null, changeArrived = null, asleep = false)
            if (RideTick.changeDue(index = 0, rideCount = 3, atChange = at)) changes++
        }
        assertEquals("the trip fetch keeps its gate: at 0, 120, 240, 360, 480 s", 5, trips)
        assertEquals("the change guide runs on every pass", ticks.size, changes)
        assertTrue("so the countdown is fresher than the trip fetch", changes > trips * 2)
        // near the stop the fetch gate tightens to 45 s, the guide still runs on every pass
        lastAsk = Double.NEGATIVE_INFINITY; trips = 0
        for (now in ticks) if (RideTick.tripDue(now, lastAsk, RideNet.TRIP_NEAR, hasStop = true)) { lastAsk = now; trips++ }
        assertEquals("near: at 0, 45, 90, ... s", 14, trips)
        assertTrue(changes > trips)
        // a leg without a stop asks no trip, the change still runs
        assertFalse(RideTick.tripDue(0.0, Double.NEGATIVE_INFINITY, tripEvery, hasStop = false))
        assertTrue(RideTick.changeDue(index = 0, rideCount = 3, atChange = false))
    }

    @Test fun changeDueAlongTheTrip() {
        // riding leg 1 of 3, at the change (Android: the index already is the next ride's), riding leg 2, at the next
        // change, riding the last leg (where the guide asks nothing and the core drops the change: `isLastLeg`)
        assertTrue(RideTick.changeDue(index = 0, rideCount = 3, atChange = false))
        assertTrue(RideTick.changeDue(index = 1, rideCount = 3, atChange = true))
        assertTrue(RideTick.changeDue(index = 1, rideCount = 3, atChange = false))
        assertTrue(RideTick.changeDue(index = 2, rideCount = 3, atChange = true))
        assertTrue(RideTick.changeDue(index = 2, rideCount = 3, atChange = false))
        // a one-ride trip has no change; an index past the trip none either
        assertFalse(RideTick.changeDue(index = 0, rideCount = 1, atChange = false))
        assertFalse(RideTick.changeDue(index = 3, rideCount = 3, atChange = false))
    }

    @Test fun atChange() {
        assertTrue(RideTick.atChange(index = 1, vehicle = null, changeArrived = 100.0, asleep = true))
        assertFalse("the first ride has no change before it", RideTick.atChange(0, null, 100.0, true))
        assertFalse("on board the next ride", RideTick.atChange(1, "trip-2", 100.0, true))
        assertFalse("not got off yet", RideTick.atChange(1, null, null, true))
        assertFalse("awake: close to a stop", RideTick.atChange(1, null, 100.0, false))
    }

    @Test fun boardAsksStayBounded() {
        val ticks = passes(600, 15)
        // every ask answers: one per 120 s kept board
        var kept: Double? = null
        var asked: Double? = null
        var asks = 0
        for (now in ticks) if (RideTick.boardDue(now, kept, asked)) { asked = now; kept = now; asks++ }
        assertEquals("at 0, 120, 240, 360, 480 s", 5, asks)
        // every ask fails (nothing kept): not on every 15 s pass, at most every 45 s (the old gate's fastest)
        kept = null; asked = null; asks = 0
        for (now in ticks) if (RideTick.boardDue(now, kept, asked)) { asked = now; asks++ }
        assertEquals("at 0, 45, 90, ... s on the 15 s passes", 14, asks)
        assertEquals(RideNet.TRIP_NEAR, RideTick.BOARD_RETRY, 0.0)
        // a kept board younger than 120 s is used, never asked again
        assertFalse(RideTick.boardDue(119.0, 0.0, 0.0))
        assertTrue(RideTick.boardDue(120.0, 0.0, 0.0))
    }
}
