package nl.haltewekker

import nl.haltewekker.ride.ChangeGuide
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS `ChangeGuideTests` (0.39): the change ahead, guided. */
class ChangeGuideTest {
    private val t0 = 1_800_000_000.0
    private fun at(m: Double) = t0 + m * 60
    private val hhmm: (Double) -> String = { "+${((it - t0) / 60).toInt()}" }
    private fun train(id: String, m: Double, p: String?, walk: Int = 0) = ChangeGuide.Ride(id, "IC", true, at(m), p, walk)

    @Test fun platformWords() {
        assertEquals("Platform 5 → 7", ChangeGuide.platforms("5", train("a", 0.0, "7")))
        assertEquals("Same platform (5)", ChangeGuide.platforms("5", train("a", 0.0, "5")))
        assertEquals("To platform 7", ChangeGuide.platforms(null, train("a", 0.0, "7")))
        assertEquals("Arrive at platform 5", ChangeGuide.platforms("5", train("a", 0.0, null)))
        assertNull(ChangeGuide.platforms(" ", train("a", 0.0, "")))
        val bus = ChangeGuide.Ride("b", "306", false, at(0.0), "B")
        assertEquals("Platform 3b → bus 306", ChangeGuide.platforms("3b", bus))
        assertNull(ChangeGuide.platforms(null, bus))
    }

    @Test fun needIsTheWalkOrYourOwnChangeTime() {
        assertEquals(3.0, ChangeGuide.need(3, null), 0.0)
        assertEquals(4.0, ChangeGuide.need(3, 4.0), 0.0)
        assertEquals(5.0, ChangeGuide.need(3, 9.0), 0.0)
        assertEquals(ChangeGuide.LEAST, ChangeGuide.need(0, null), 0.0)
        assertEquals(4.0, ChangeGuide.need(4, 2.0), 0.0)
    }

    @Test fun plentyOfRoom() {
        val g = ChangeGuide.guide(at(0.0), "5", true, null, train("p", 7.0, "7", 3), emptyList(), null, at(-10.0), hhmm)
        assertFalse(g.missed); assertFalse(g.tight)
        assertEquals(7, g.minutes)
        assertEquals("7 min to change", g.countdown)
        assertEquals("Platform 5 → 7 · 3 min walk", g.lockLine)
        assertNull(g.missText); assertNull(g.planned)
        assertEquals("p", g.target.tripId)
    }

    @Test fun aLateRideMissesItAndSaysWhatInstead() {
        val later = listOf(train("q", 12.0, "6", 3), train("r", 25.0, "4", 3), train("p", 9.0, "7", 3))
        val g = ChangeGuide.guide(at(10.0), "5", true, null, train("p", 9.0, "7", 3), later, 4.0, at(-5.0), hhmm)
        assertTrue(g.missed); assertTrue(g.tight)
        assertEquals("r", g.target.tripId)
        assertEquals("p", g.planned?.tripId)
        assertEquals(15, g.minutes)
        assertEquals("You’ll miss the +9 IC · next +25", g.missText)
        assertEquals("Platform 5 → 4 · 3 min walk", g.lockLine)
    }

    @Test fun yourOwnChangeTimeDecidesAMiss() {
        // (iOS 0.42.3 vectors)
        val next = train("p", 3.0, "7", 3)
        val later = listOf(train("q", 20.0, "6", 3))
        assertFalse(ChangeGuide.guide(at(0.0), null, true, null, next, later, null, at(-3.0), hhmm).missed)
        assertTrue(ChangeGuide.guide(at(0.0), null, true, null, next, later, 5.0, at(-3.0), hhmm).missed)
        val close = ChangeGuide.guide(at(0.0), null, true, null, train("p", 3.0, "7", 2), later, 4.0, at(-3.0), hhmm)
        assertFalse(close.missed); assertEquals(nl.haltewekker.ride.MissCall.Call.TIGHT, close.call); assertTrue(close.tight); assertNull(close.missText)
    }

    @Test fun noLaterOneFound() {
        val g = ChangeGuide.guide(at(10.0), null, true, null, train("p", 8.0, "7"), emptyList(), null, at(0.0), hhmm)
        // (iOS 0.42.3) on the way with no ride instead from the change: tight, run; at the change, gone: "likely miss".
        // (night fix, change-4) one that leaves before you're there is missed, not "Tight change · Run"
        assertTrue(g.missed); assertEquals(nl.haltewekker.ride.MissCall.Call.MISSED, g.call)
        assertEquals("p", g.target.tripId)
        assertEquals(-2, g.minutes)
        assertEquals("It leaves before you’re there", g.countdown); assertNull(g.note); assertTrue(g.tight)
        assertEquals("You’ll likely miss the +8 IC", g.missText)
        val run = ChangeGuide.guide(at(10.0), null, true, null, train("p", 11.0, "7", 3), emptyList(), null, at(0.0), hhmm)
        assertFalse(run.missed); assertEquals(nl.haltewekker.ride.MissCall.Call.TIGHT, run.call)
        assertEquals("1 min to change — run", run.note); assertNull(run.missText)
        val gone = ChangeGuide.guide(at(0.0), null, true, null, train("p", 8.0, "7"), emptyList(), null, at(12.0), hhmm, atChange = true)
        assertTrue(gone.missed); assertEquals("You’ll likely miss the +8 IC", gone.missText)
    }

    @Test fun atTheChangeItCountsFromNow() {
        val g = ChangeGuide.guide(at(0.0), "5", true, null, train("p", 7.0, "7", 2), emptyList(), null, at(3.0), hhmm)
        assertEquals("4 min to change", g.countdown)
        assertFalse(g.missed)
    }

    @Test fun aBusInsteadIsNamed() {
        val bus = ChangeGuide.Ride("b2", "306", false, at(20.0), "B", 4)
        val next = ChangeGuide.Ride("b1", "306", false, at(5.0), "B", 4)
        val g = ChangeGuide.guide(at(3.0), "3", true, null, next, listOf(bus), null, at(0.0), hhmm)
        assertEquals("You’ll miss the +5 bus 306 · next +20", g.missText)
        assertEquals("Platform 3 → bus 306", g.platforms)
    }

    @Test fun aSlowBusWantsMoreRoomButStillMakesIt() {
        val g = ChangeGuide.guide(at(0.0), null, false, "C", train("p", 5.0, "3", 1), emptyList(), null, at(-8.0), hhmm)
        assertTrue(g.tight); assertFalse(g.missed)
    }

    @Test fun pickPlanByTripElseByTime() {
        val i = train("r", 25.0, "4")
        assertEquals(1, ChangeGuide.pickPlan(listOf("x" to at(20.0), "r" to at(25.0)), i))
        assertEquals(1, ChangeGuide.pickPlan(listOf("x" to at(20.0), "y" to at(25.5)), i))
        assertNull(ChangeGuide.pickPlan(listOf("x" to at(20.0), "y" to at(30.0)), i))
    }

    /**
     * (travel S3b, change-15, SPEC 4.8) Switch picks the plan by the ride's RideKey, else its trip; a departure within a
     * minute only as the fallback, and only on its line from its stop (never another line's ride leaving then).
     */
    @Test fun pickPlanByKeyThenTripThenSameLineMinute() {
        val i = ChangeGuide.Ride("r", "4", false, at(25.0), key = "r|1|s", stopId = "s")
        fun f(trip: String, m: Double, key: String = "$trip|0|s", line: String = "4", stop: String = "s") = ChangeGuide.First(trip, at(m), key, line, stop)
        assertEquals(1, ChangeGuide.pickPlanByKey(listOf(f("x", 25.0), f("r2", 26.0, key = "r|1|s")), i))
        assertEquals(1, ChangeGuide.pickPlanByKey(listOf(f("x", 20.0, line = "5"), f("r", 25.0)), i))
        assertEquals(1, ChangeGuide.pickPlanByKey(listOf(f("x", 25.5, line = "5"), f("y", 25.5)), i))
        assertNull("another line at that minute", ChangeGuide.pickPlanByKey(listOf(f("x", 25.5, line = "5")), i))
        assertNull("its line from another stop", ChangeGuide.pickPlanByKey(listOf(f("y", 25.5, stop = "t")), i))
        assertNull(ChangeGuide.pickPlanByKey(listOf(f("y", 30.0)), i))
        assertEquals("no stop known: by line", 0, ChangeGuide.pickPlanByKey(listOf(f("y", 25.5, stop = "t")), i.copy(stopId = null)))
    }

    /** (0.21.27, iOS 0.54.25) 9 December, the 158 for the 09:41 IC (platform A → 7, 4 min walk): the change row by the same
     *  time as the card. 09:33: 8 min; 09:35: 6 min; 09:44: "You’ll miss the 09:41 IC · next 10:11"; 09:37:30: tight. */
    @Test fun field158_theChangeGoesByTheSameTime() {
        val ic = train("ic-0941", 41.0, "7", 4)
        val next = train("ic-1011", 71.0, "7", 4)
        fun g(a: Double) = ChangeGuide.guide(at(a), "A", false, null, ic, listOf(next), null, at(-10.0), hhmm)
        assertEquals("8 min to change", g(33.0).countdown); assertFalse(g(33.0).tight)
        assertEquals("6 min to change", g(35.0).countdown)
        val late = g(44.0)
        assertTrue(late.missed); assertTrue(late.tight)
        assertEquals("You’ll miss the +41 IC · next +71", late.missText)
        assertEquals("ic-1011", late.target.tripId)
        val tight = g(37.5)
        assertEquals("Tight change", tight.countdown); assertEquals("3 min to change — run", tight.note); assertTrue(tight.tight)
    }

    /** (0.21.28, iOS 0.54.26) 9 December, the IC to Breda (there 10:10, +10), bus 1 at 10:13 (+13), the trip's end 10:17
     *  (+17): the change row by the leg's own time says what the big number says; by the trip's end it would be a miss. */
    @Test fun fieldIC_theChangeByTheLegsOwnTime() {
        val bus1 = ChangeGuide.Ride("bus1-1013", "1", false, at(13.0), null, 1)
        val later = ChangeGuide.Ride("bus1-1028", "1", false, at(28.0), null, 1)
        fun g(a: Double) = ChangeGuide.guide(at(a), "8", true, null, bus1, listOf(later), null, at(-24.0), hhmm)
        assertEquals("3 min to change", g(10.0).countdown)
        assertFalse(g(10.0).missed)
        assertTrue("by the trip’s end (10:17) it would be a miss: the change goes by the leg’s own time", g(17.0).missed)
    }

    @Test fun tightUnderThreeMinutes() {
        val f = nl.haltewekker.ride.MissCall.Call.FINE
        assertEquals("Tight change" to "2 min to change", ChangeGuide.countdownWords(f, 2))
        assertEquals("3 min to change" to null, ChangeGuide.countdownWords(f, 3))
        assertEquals("It leaves before you’re there" to null, ChangeGuide.countdownWords(f, -1))
        assertEquals("Tight change" to "4 min to change — run", ChangeGuide.countdownWords(nl.haltewekker.ride.MissCall.Call.TIGHT, 4))
        assertEquals("Tight change" to "Run", ChangeGuide.countdownWords(nl.haltewekker.ride.MissCall.Call.TIGHT, 0))
    }
}
