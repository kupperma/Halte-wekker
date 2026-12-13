package nl.haltewekker

import nl.haltewekker.data.Ride
import nl.haltewekker.ride.TravelEdits
import nl.haltewekker.ride.TravelSnapshot
import nl.haltewekker.travelcore.EditIn
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.ItinFrame
import nl.haltewekker.travelcore.ItinLeg
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S7, SPEC 4.13, U9) The host's side of the itinerary edits (`TravelEdits`): what `RideService` tells the core
 * about a rebuild of the trip's rides, and when its existing write runs. The core's own rules are in ItineraryTest and
 * docs/travel/tc-itinerary-vectors.json; these cases run the real core with the host's legs and gate.
 */
class TravelEditsTest {
    private val t0 = 1_797_000_000.0

    private fun ride(id: String, line: String, to: String, lat: Double, lon: Double, arr: Double, train: Boolean = false) =
        Ride(id, line, line, train, arr - 900, arr - 900, arr, arr, "from $id", "id-$id", to, toLat = lat, toLon = lon)

    private val r305 = ride("T305a", "305", "Stop B", 51.65, 5.4, t0 + 900)
    private val r9 = ride("T9a", "9", "Stop C", 51.7, 5.3, t0 + 1800)
    private val r7 = ride("T7a", "7", "Stop Z", 51.75, 5.2, t0 + 2400)
    private val trip = listOf(r305, r9, r7)

    private fun take(s: State, rides: List<Ride>) =
        TC.step(s, Event.Edit(EditIn(t0, "take", "user", 1, TravelEdits.legs(rides), dest = "Home")))

    @Test fun legsAreTripIdsLinesAndTheRideFramesStopKeys() {
        val l = TravelEdits.legs(listOf(r305))
        assertEquals("T305a", l[0].ride)
        assertEquals("305", l[0].line)
        assertEquals(TravelSnapshot.stopKey("Stop B", 51.65, 5.4), l[0].to)
    }

    @Test fun inSyncOnlyWithTheSameRidesAndStopsByLegNumber() {
        assertFalse("no itinerary held: seed", TravelEdits.inSync(null, trip))
        assertFalse("S5 part only (no legs): seed", TravelEdits.inSync(ItinFrame(1, emptyList()), trip))
        val s = State()
        take(s, trip)
        val f = TC.step(s, Event.Clock(t0 + 1, 3600)).frame.itinerary
        assertTrue(TravelEdits.inSync(f, trip))
        assertFalse("another stop on the last leg", TravelEdits.inSync(f, listOf(r305, r9, r7.copy(toStop = "Stop Y", toLat = 51.8))))
        assertFalse("another trip", TravelEdits.inSync(f, listOf(r305, r9)))
        val legs = f!!.legs!!.map { it.copy(no = it.no + 1) }
        assertFalse("legs not numbered from 1", TravelEdits.inSync(f.copy(legs = legs), trip))
    }

    @Test fun writesRunOnTheEditEffectOrYourTapOrABrokenCore() {
        val edit = listOf<Effect>(Effect.Edit("stayOn", 2, "engine"))
        assertTrue(TravelEdits.runs(edit, "engine"))
        assertFalse("an automatic rebuild the core refused is not written", TravelEdits.runs(emptyList(), "engine"))
        assertTrue("your tap is never lost", TravelEdits.runs(emptyList(), "user"))
        assertTrue("the core failed: as main", TravelEdits.runs(null, "engine"))
        assertTrue(TravelEdits.offered(listOf(Effect.Offer("betterStop", 1))))
        assertFalse(TravelEdits.offered(emptyList()))
        assertTrue(TravelEdits.offered(null))
    }

    /** DoD S7: a stay-on on a vehicle not confirmed is refused with one `ride edit · refused` line and never written. */
    @Test fun stayOnUnconfirmedIsRefusedOnceAndNotWritten() {
        val s = State()
        take(s, trip)
        val stay = listOf(r305.copy(toStop = "Stop C", toLat = 51.7, toLon = 5.3, arrival = t0 + 1500), r7)
        val g = TravelEdits.gate(900.0, t0 + 2400, null, 4000.0, 900.0, t0 + 2400, "timetable")
        val a = TC.step(s, Event.Edit(EditIn(t0 + 900, "stayOn", "engine", 1, TravelEdits.legs(stay), gate = g)))
        assertFalse(TravelEdits.runs(a.effects, "engine"))
        val b = TC.step(s, Event.Edit(EditIn(t0 + 930, "stayOn", "engine", 1, TravelEdits.legs(stay), gate = g)))
        assertFalse(TravelEdits.runs(b.effects, "engine"))
        val lines = (a.effects + b.effects).filterIsInstance<Effect.Log>().map { it.line }.filter { it.startsWith("ride edit · refused") }
        assertEquals(listOf("ride edit · refused stayOn → ${TravelEdits.legs(stay).last().to} · not confirmed · by engine"), lines)
        // confirmed by its own GPS for 100 s, far from the stop, a change fewer at the same end: written
        val ok = TravelEdits.gate(900.0, t0 + 2400, 100.0, 4000.0, 900.0, t0 + 2400, "gps")
        val c = TC.step(s, Event.Edit(EditIn(t0 + 960, "stayOn", "engine", 1, TravelEdits.legs(stay), gate = ok)))
        assertTrue(TravelEdits.runs(c.effects, "engine"))
        assertTrue(TravelEdits.inSync(c.frame.itinerary, stay))
        assertEquals(listOf("T305a", "T9a", "T7a"), c.frame.itinerary!!.meant)
    }

    @Test fun gateDropsNonFiniteInputs() {
        val g = TravelEdits.gate(130.0, t0, Double.NaN, Double.POSITIVE_INFINITY, Double.NaN, Double.NaN, "gps")
        assertNull(g.confirmedS); assertNull(g.toStopM); assertNull(g.toStopS); assertNull(g.liveEnd)
        assertEquals(130.0, g.legAgeS, 0.0)
    }

    @Test fun ownGpsSinceHoldsWhileTheSameVehicleStaysConfirmed() {
        val a = TravelEdits.ownGpsSince(null, "V1", "V1", true, t0)
        assertEquals("V1" to t0, a)
        assertEquals("kept", "V1" to t0, TravelEdits.ownGpsSince(a, "V1", "V1", true, t0 + 50))
        assertNull("found by its times", TravelEdits.ownGpsSince(a, "V1", "V1", false, t0 + 60))
        assertNull("its own GPS was another's", TravelEdits.ownGpsSince(a, "V1", "V2", true, t0 + 60))
        assertEquals("another vehicle starts again", "V2" to t0 + 70, TravelEdits.ownGpsSince(a, "V2", "V2", true, t0 + 70))
    }

    @Test fun revertKeepsTheLegsBeforeAndWhereYouGotOn() {
        val boarded = r305.copy(fromStop = "Stop A2", fromId = "onboard", departure = t0 + 60)
        val stayed = listOf(boarded.copy(toStop = "Stop C", toLat = 51.7, toLon = 5.3, arrival = t0 + 1500), r7)
        val back = TravelEdits.revertRides(stayed, trip, 0)!!
        assertEquals(listOf("T305a", "T9a", "T7a"), back.map { it.tripId })
        assertEquals("Stop B", back[0].toStop)
        assertEquals("where you got on stays", "Stop A2", back[0].fromStop)
        assertEquals(t0 + 900, back[0].arrival, 0.0)
        // another vehicle on the leg in the auto edit (its own calls' way on): your plan's leg as planned
        val other = listOf(r305.copy(tripId = "V2", toStop = "Stop Y"), r7)
        assertEquals("from T305a", TravelEdits.revertRides(other, trip, 0)!![0].fromStop)
        assertNull("your plan doesn't reach this leg", TravelEdits.revertRides(trip, listOf(r305), 1))
        val kms = TravelEdits.revertKms(listOf(1.0, 2.0), listOf(5.0, 6.0, 7.0), 1, 3) { 9.0 }
        assertEquals(listOf(1.0, 6.0, 7.0), kms)
        assertEquals(listOf(1.0, 9.0, 9.0), TravelEdits.revertKms(listOf(1.0), null, 1, 3) { 9.0 })
    }

    /** INV-31 with the host's legs: a revert after an engine edit gives your plan back, numbered from 1. */
    @Test fun revertThroughTheCoreGivesYourLegsBack() {
        val s = State()
        take(s, trip)
        val stay = listOf(r305.copy(toStop = "Stop C", toLat = 51.7, toLon = 5.3, arrival = t0 + 1500), r7)
        val ok = TravelEdits.gate(900.0, t0 + 2400, 100.0, 4000.0, 900.0, t0 + 2400, "gps")
        TC.step(s, Event.Edit(EditIn(t0 + 960, "stayOn", "engine", 1, TravelEdits.legs(stay), gate = ok)))
        val r = TC.step(s, Event.Edit(EditIn(t0 + 1000, "revert", "engine", 1, emptyList())))
        assertTrue(TravelEdits.runs(r.effects, "engine"))
        assertTrue(TravelEdits.inSync(r.frame.itinerary, trip))
        assertEquals(listOf(1, 2, 3), r.frame.itinerary!!.legs!!.map(ItinLeg::no))
        // nothing of the engine's left: a second revert does nothing (no write)
        val again = TC.step(s, Event.Edit(EditIn(t0 + 1010, "revert", "engine", 1, emptyList())))
        assertFalse(TravelEdits.runs(again.effects, "engine"))
    }
}
