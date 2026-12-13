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
        assertTrue("your tap is never lost, even when the core failed", TravelEdits.runs(null, "user"))
        // (S7 fix) a failed core degrades as iOS does (SPEC 2.5): no automatic rewrite, no offer
        assertFalse("the core failed: the automatic rebuild is not written", TravelEdits.runs(null, "engine"))
        assertTrue(TravelEdits.offered(listOf(Effect.Offer("betterStop", 1))))
        assertFalse(TravelEdits.offered(emptyList()))
        assertFalse("the core failed: nothing offered", TravelEdits.offered(null))
    }

    private val r157 = ride("T157a", "157", "Stop Q", 51.66, 5.41, t0 + 950)

    /** (S7 fix, match-5) How a trip goes to the core when it does not hold it yet (as iOS `ItinStart.edits`). */
    @Test fun seedFollowsHowTheTripStarted() {
        val mine = TravelEdits.legs(trip)
        val guess = TravelEdits.legs(listOf(r157, r9, r7))
        val a = TravelEdits.seed(mine, yours = true, plan = null, canSwitch = true)
        assertEquals(mine, a.take); assertNull(a.then)
        // the app started on a guess 157 while your 305 plan was docked: your plan is your take, the guess the engine's
        val auto = TravelEdits.seed(guess, yours = false, plan = mine, canSwitch = true)
        assertEquals(mine, auto.take); assertEquals(guess, auto.then)
        // started on your plan's own vehicle: only your take
        assertNull(TravelEdits.seed(mine, yours = false, plan = mine, canSwitch = true).then)
        // nothing docked (the region start): your take of the stops only, then the engine's switch
        val bare = TravelEdits.seed(guess, yours = false, plan = null, canSwitch = true)
        assertEquals(listOf("", "", ""), bare.take.map { it.ride }); assertEquals(guess.map { it.to }, bare.take.map { it.to })
        assertEquals(guess, bare.then)
        // the core already past leg 1 (an engine edit from leg 1 would rewrite a done leg), or a trip that is yours
        // though the app started it (your pick, your edit since): taken again as it is
        assertNull(TravelEdits.seed(guess, yours = false, plan = mine, canSwitch = false).then)
        assertEquals(guess, TravelEdits.seed(guess, yours = true, plan = mine, canSwitch = true).take)
    }

    private fun seedThrough(s: State, started: List<Ride>, plan: List<Ride>?): nl.haltewekker.travelcore.Step {
        val seed = TravelEdits.seed(TravelEdits.legs(started), yours = false, plan = plan?.let { TravelEdits.legs(it) }, canSwitch = true)
        var st = TC.step(s, Event.Edit(EditIn(t0, "take", "user", 1, seed.take, dest = "Home")))
        seed.then?.let { st = TC.step(s, Event.Edit(EditIn(t0, "vehicleSwitch", "engine", 1, it))) }
        return st
    }

    /**
     * (S7 fix, match-5, the review's case) Bus 305 docked; the app starts by itself on a guess 157. Through the real core
     * with the host's seed: meant stays the 305, so when the matcher later finds the 305 it is no wrong bus and your usual
     * line learns the 305. Before the fix the guess was your take and meant was the 157.
     */
    @Test fun anAutomaticStartOnAGuessKeepsYourDockedPlanMeant() {
        val s = State()
        val plan = listOf(r305, r9, r7)
        val guess = listOf(r157, r9, r7)
        val sw = seedThrough(s, guess, plan)
        assertTrue("the switch applied", sw.effects.any { it is Effect.Edit })
        assertTrue(sw.violations.isEmpty())
        val f = sw.frame.itinerary
        assertTrue("the core holds the trip as it runs: no seed again", TravelEdits.inSync(f, guess))
        assertEquals(listOf("T305a", "T9a", "T7a"), f!!.meant)
        val m = TravelEdits.meantRide(f, 0, guess, plan)!!
        assertEquals("on the 305 now: the ride you meant, no wrong bus", "T305a", m.tripId)
        assertEquals("the plan's stop, for 'it goes there anyway'", "Stop B", m.toStop)
        assertTrue(nl.haltewekker.match.UsualLine.learnsFound("305", false, m.line, m.isTrain))
        assertFalse(nl.haltewekker.match.UsualLine.learnsFound("157", false, m.line, m.isTrain))
    }

    /** (S7 fix, match-5) A trip the app started with no plan of yours: no ride meant, the wrong-bus check silent. */
    @Test fun anAutomaticStartWithNoPlanMeansNoRide() {
        val s = State()
        val guess = listOf(r157, r9, r7)
        val a = seedThrough(s, guess, null)
        assertTrue(a.violations.isEmpty())
        val f = a.frame.itinerary
        assertTrue(TravelEdits.inSync(f, guess))
        assertEquals(listOf("", "", ""), f!!.meant)
        assertNull("nothing meant: no wrong-bus notice", TravelEdits.meantRide(f, 0, guess, null))
        // nothing planned: the usual line learns the line you rode (as main with no planned line)
        assertTrue(nl.haltewekker.match.UsualLine.learnsFound("157", false, null, null))
        // a hand start is your take, as before: meant is the trip
        val h = State()
        val hs = TravelEdits.seed(TravelEdits.legs(trip), yours = true, plan = null, canSwitch = true)
        val b = TC.step(h, Event.Edit(EditIn(t0, "take", "user", 1, hs.take, dest = "Home")))
        assertEquals("T305a", TravelEdits.meantRide(b.frame.itinerary, 0, trip, trip)!!.tripId)
    }

    @Test fun meantRideIsTheTripsOwnWhileTheCoreIsAPassBehind() {
        assertEquals("T157a", TravelEdits.meantRide(null, 0, listOf(r157, r9), listOf(r305, r9))!!.tripId)
        assertNull(TravelEdits.meantRide(null, 5, listOf(r157, r9), null))
    }

    /** (S7 fix, INV-32, the review's F11 case) The leg's age runs from when you got on: a wait at the change does not count. */
    @Test fun legAgeRunsFromWhenTheVehicleWasFound() {
        // arrived at the change at t0 (the leg's start), waited 7 min, the IC found at t0 + 420: at t0 + 480 the leg is 60 s old
        assertEquals(60.0, TravelEdits.legAge(t0 + 480, t0, "IC1", "IC1", t0 + 420), 0.0)
        // found before the leg started (the same vehicle on from the leg before): from the leg's start
        assertEquals(480.0, TravelEdits.legAge(t0 + 480, t0, "IC1", "IC1", t0 - 100), 0.0)
        // the record is of another vehicle (just switched) or there is none: too young to rebuild
        assertEquals(0.0, TravelEdits.legAge(t0 + 480, t0, "IC2", "IC1", t0 + 420), 0.0)
        assertEquals(0.0, TravelEdits.legAge(t0 + 480, t0, null, "IC1", t0 + 420), 0.0)
        // through the gate: a stay-on a minute after boarding is refused ("leg under 2 min"), though the leg began 8 min ago
        val s = State()
        take(s, trip)
        val stay = listOf(r305.copy(toStop = "Stop C", toLat = 51.7, toLon = 5.3, arrival = t0 + 1500), r7)
        val g = TravelEdits.gate(TravelEdits.legAge(t0 + 480, t0, "T305a", "T305a", t0 + 420), t0 + 2400, 100.0, 4000.0, 900.0, t0 + 2400, "gps")
        val a = TC.step(s, Event.Edit(EditIn(t0 + 480, "stayOn", "engine", 1, TravelEdits.legs(stay), gate = g)))
        assertFalse(TravelEdits.runs(a.effects, "engine"))
        assertTrue(a.effects.filterIsInstance<Effect.Log>().any { it.line.endsWith("leg under 2 min · by engine") })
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
