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
        // (S3a review) and the loop really runs the guide outside the trip gate
        loopCallsTheGuideOutsideTheTripGate()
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
        for (retry in listOf(RideNet.TRIP_FAR, RideNet.TRIP_NEAR)) {
            // every ask answers: one per 120 s kept board, far or near
            var kept: Double? = null
            var asked: Double? = null
            var asks = 0
            for (now in ticks) if (RideTick.boardDue(now, kept, asked, retry)) { asked = now; kept = now; asks++ }
            assertEquals("at 0, 120, 240, 360, 480 s", 5, asks)
        }
        // every ask fails (nothing kept): never on every 15 s pass, and never more often than the old gate (the trip fetch
        // at tripEvery, where the guide ran before S3a): far 120 s, near 45 s
        fun failing(retry: Double): Int {
            var asked: Double? = null
            var asks = 0
            for (now in ticks) if (RideTick.boardDue(now, null, asked, retry)) { asked = now; asks++ }
            return asks
        }
        var oldFar = 0
        var lastAsk = Double.NEGATIVE_INFINITY
        for (now in ticks) if (RideTick.tripDue(now, lastAsk, RideNet.tripEvery(near = false), hasStop = true)) { lastAsk = now; oldFar++ }
        assertEquals("far: at 0, 120, 240, 360, 480 s, as the old 120 s gate", oldFar, failing(RideNet.tripEvery(near = false)))
        assertEquals(5, failing(RideNet.tripEvery(near = false)))
        assertEquals("near: at 0, 45, 90, ... s on the 15 s passes", 14, failing(RideNet.tripEvery(near = true)))
        // a kept board younger than 120 s is used, never asked again
        assertFalse(RideTick.boardDue(119.0, 0.0, 0.0, RideNet.TRIP_NEAR))
        assertTrue(RideTick.boardDue(120.0, 0.0, 0.0, RideNet.TRIP_NEAR))
        assertFalse("far: a failed ask waits the far gate", RideTick.boardDue(100.0, null, 0.0, RideNet.TRIP_FAR))
    }

    /**
     * (S3a review, change-18) The loop itself: `RideService`'s pass calls `updateChangeGuide` on `RideTick.changeDue`,
     * outside the trip fetch's `if (RideTick.tripDue(` block, and passes that pass's `tripEvery` for the board's pacing.
     * A move back under the gate fails here.
     */
    @Test fun loopCallsTheGuideOutsideTheTripGate() {
        val src = SourceScan.code(nl.haltewekker.travelcore.TravelFiles.repo("android/app/src/main/java/nl/haltewekker/ride/RideService.kt").readText())
        val gate = src.indexOf("if (RideTick.tripDue(")
        assertTrue("the pass has the trip gate", gate > 0)
        // the gate's block: from its brace to the matching one
        val open = src.indexOf('{', gate)
        var depth = 0
        var end = open
        while (end < src.length) {
            when (src[end]) { '{' -> depth++; '}' -> { depth--; if (depth == 0) break } }
            end++
        }
        val block = src.substring(open, end)
        assertFalse("updateChangeGuide is not under the trip gate", block.contains("updateChangeGuide("))
        val after = src.substring(end, minOf(src.length, end + 2000))
        assertTrue("the pass calls it on changeDue, after the gate",
            Regex("""RideTick\.changeDue\([^)]*\)\)\s*updateChangeGuide\(now, tripEvery\)""").containsMatchIn(after))
        assertEquals("one call site", 1, Regex("""(?<!fun )updateChangeGuide\(now""").findAll(src).count())
    }

    /**
     * (travel S3b review, change-8, logs-7) The detect look's find is the ride you move with: by its own GPS anywhere; at
     * a change also by its live times or its timetable, but only while you move like a vehicle (as iOS `nextMovingWith`).
     */
    @Test fun movesWithByItsTimesOnlyAtAChangeWhileMoving() {
        assertTrue("its own GPS, anywhere", RideTick.movesWith(byGPS = true, atChange = false, moving = false))
        assertTrue("at the change, riding it", RideTick.movesWith(byGPS = false, atChange = true, moving = true))
        assertFalse("at the change, standing at its stop", RideTick.movesWith(byGPS = false, atChange = true, moving = false))
        assertFalse("not at a change: only by its own GPS", RideTick.movesWith(byGPS = false, atChange = false, moving = true))
    }

    /**
     * (travel S4, carried over from S3b; iOS `leftAtSpeed` + `nextMovingWith`) At a change with nothing found, clearly away
     * at speed from the stop while the planned ride may start by its timetable: moving with the planned ride.
     */
    @Test fun leftAtSpeedOnThePlannedRide() {
        val stop = nl.haltewekker.core.GeoPoint(51.6, 5.5)
        fun at(m: Double, t: Double, speed: Double = 8.0, acc: Double = 10.0) =
            nl.haltewekker.match.Fix(t, nl.haltewekker.core.GeoPoint(51.6 + m / 111_320.0, 5.5), acc, speed, 0.0)
        val away = listOf(at(300.0, 980.0), at(380.0, 990.0), at(460.0, 1000.0))
        assertTrue(RideTick.leftAtSpeed(away, stop, 1010.0))
        assertFalse("still near the stop", RideTick.leftAtSpeed(listOf(at(100.0, 980.0), at(200.0, 990.0), at(300.0, 1000.0)), stop, 1010.0))
        assertFalse("one slow fix", RideTick.leftAtSpeed(away.take(2) + at(460.0, 1000.0, speed = 2.0), stop, 1010.0))
        assertFalse("old fixes", RideTick.leftAtSpeed(away, stop, 1040.0))
        assertFalse("a rough fix", RideTick.leftAtSpeed(away.take(2) + at(460.0, 1000.0, acc = 200.0), stop, 1010.0))
        assertFalse("two fixes", RideTick.leftAtSpeed(away.take(2), stop, 1010.0))
        assertFalse("no stop", RideTick.leftAtSpeed(away, null, 1010.0))
        assertTrue(RideTick.movesWithPlanned(found = false, atChange = true, left = true, allowed = true))
        assertFalse("a find decides it", RideTick.movesWithPlanned(found = true, atChange = true, left = true, allowed = true))
        assertFalse("long before it leaves", RideTick.movesWithPlanned(found = false, atChange = true, left = true, allowed = false))
        assertFalse("not at a change", RideTick.movesWithPlanned(found = false, atChange = false, left = true, allowed = true))
        assertFalse("not away", RideTick.movesWithPlanned(found = false, atChange = true, left = false, allowed = true))
    }

    /**
     * (travel S4 review fix, as iOS) The timetable gate of "moving with the planned ride" goes by the ride's live
     * departure as the core has it: a bus 6 min late (planned 1_000, live 1_360) is not allowed at 900 (2 min before its
     * planned time, 7.7 min before it leaves); another ride's departure never counts; no frame: the planned time.
     */
    @Test fun movingWithPlannedByItsLiveDeparture() {
        val key = "t1|1000|s1"
        val late = nl.haltewekker.travelcore.NextRideFrame(key, "305", "bus", "Bus 305", "Stop A",
            nl.haltewekker.travelcore.TimeView(1_360, 1_000, nl.haltewekker.travelcore.Source.LIVE, null, 900, 60, true, false, 6, "live"), null, false)
        assertEquals(1_360.0, RideTick.liveDeparture(late, key, 1_000.0), 0.0)
        assertFalse(nl.haltewekker.ride.TimetableStart.allowed(900.0, RideTick.liveDeparture(late, key, 1_000.0)))
        assertTrue("by the planned time it would have been", nl.haltewekker.ride.TimetableStart.allowed(900.0, 1_000.0))
        assertEquals("another ride's departure", 1_000.0, RideTick.liveDeparture(late.copy(key = "t2|1000|s1"), key, 1_000.0), 0.0)
        assertEquals("no change frame", 1_000.0, RideTick.liveDeparture(null, key, 1_000.0), 0.0)
        assertEquals("no departure known", 1_000.0, RideTick.liveDeparture(late.copy(dep = null), key, 1_000.0), 0.0)
    }

    /** (travel S4, carried over from S3b) The choices pool is asked before the change event on the first pass at a change onto a bus. */
    @Test fun choicesAskedBeforeTheChangeReadsThem() {
        assertTrue(RideTick.choicesFirst(atChange = true, nextIsTrain = false, madeBefore = false))
        assertFalse("not at the change yet", RideTick.choicesFirst(atChange = false, nextIsTrain = false, madeBefore = false))
        assertFalse("a train has no choices", RideTick.choicesFirst(atChange = true, nextIsTrain = true, madeBefore = false))
        assertFalse("made: you are on it", RideTick.choicesFirst(atChange = true, nextIsTrain = false, madeBefore = true))
        // (S4 review fix) made last pass, but you no longer move with the next ride: this pass can't be made, asked first
        assertFalse("still moving with it", RideTick.choicesFirst(atChange = true, nextIsTrain = false, madeBefore = true, movingWithNext = true))
        assertTrue("made → not made: asked on this pass", RideTick.choicesFirst(atChange = true, nextIsTrain = false, madeBefore = true, movingWithNext = false))
        assertFalse("a train still has none", RideTick.choicesFirst(atChange = true, nextIsTrain = true, madeBefore = true, movingWithNext = false))
    }

    /** (travel S4, carried over from S3b change-22) A leg a Switch or Faster rewrote, by its key, kept with the ride state. */
    @Test fun switchedLegsKeptWithTheRide() {
        val legs = listOf(RideTick.switchedKey(1, "t9"))
        assertTrue(RideTick.switched(legs, 1, "t9"))
        assertFalse("another leg", RideTick.switched(legs, 2, "t9"))
        assertFalse("another ride on that leg", RideTick.switched(legs, 1, "t8"))
        assertFalse(RideTick.switched(emptyList(), 1, "t9"))
    }
}
