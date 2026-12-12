package nl.haltewekker

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.data.TransitParse
import nl.haltewekker.data.TripStop
import nl.haltewekker.match.OwnCalls
import nl.haltewekker.match.TrainRules
import nl.haltewekker.ride.Phase
import nl.haltewekker.ride.RideState
import nl.haltewekker.ride.RideTick
import nl.haltewekker.ride.TravelSnapshot
import nl.haltewekker.ride.VehicleSource
import nl.haltewekker.ride.BetterCard
import nl.haltewekker.ride.TrainNotice
import nl.haltewekker.ride.TrainNoticeStore
import nl.haltewekker.travelcore.CutAtIn
import nl.haltewekker.travelcore.Calls
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.Feed
import nl.haltewekker.travelcore.Origin
import nl.haltewekker.travelcore.Project
import nl.haltewekker.travelcore.RidePhase
import nl.haltewekker.travelcore.Source
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S1b, SPEC 3.4) The Android ride snapshot (`TravelSnapshot`): what `RideService` sends the core, from the ride's
 * state and the owners it keeps beside its legacy values, and what the surfaces then show (`Project`). Public stations
 * and a synthetic day only.
 */
class TravelSnapshotTest {
    private val t0 = 1_800_000_000.0
    private val breda = GeoPoint(51.5955, 4.7798)
    private val tilburg = GeoPoint(51.5606, 5.0835)
    private val bosch = GeoPoint(51.6906, 5.2936)
    private val eindhoven = GeoPoint(51.4433, 5.4814)
    private val zwolle = GeoPoint(52.5048, 6.0911)

    /** The planned Intercity P from Breda to Eindhoven, in 50 min. */
    private val leg = Ride("P", "IC", "Intercity", true, t0, t0, t0 + 3000, t0 + 3000, "Breda", "b", "Eindhoven",
        headsign = "Eindhoven", fromLat = breda.lat, fromLon = breda.lon, toLat = eindhoven.lat, toLon = eindhoven.lon)

    private fun state(vehicle: String? = null, phase: Phase = Phase.SLEEPING, metres: Double? = 20_000.0) = RideState(
        trip = DoorTrip(listOf(leg), t0, t0 + 3300), destination = "Eindhoven", phase = phase, startedAt = t0, legStart = t0,
        wakeKm = listOf(5.0), vehicleTripId = vehicle, vehicleLine = vehicle?.let { "IC" }, vehicleSource = if (vehicle == null) VehicleSource.NONE else VehicleSource.BY_GPS,
        vehicleOwnGps = vehicle, distance = metres, legStartMetres = 40_000.0, lastFixAt = t0 + 1020)

    private fun stop(name: String, p: GeoPoint, at: Double) = TripStop(name, p, at, at, at, scheduledArrival = at)

    /** The Intercity V to Zwolle: Breda, Tilburg, 's-Hertogenbosch, Zwolle (not Eindhoven). */
    private val toZwolle = TransitParse.LiveTrip("IC", "Zwolle", "RAIL", "", true,
        listOf(stop("Breda", breda, t0), stop("Tilburg", tilburg, t0 + 900), stop("'s-Hertogenbosch", bosch, t0 + 1800), stop("Zwolle", zwolle, t0 + 4800)),
        emptyList())

    private val now = t0 + 1200

    @Test fun notCallingShowsNoCountdownNoThere() {
        val k = TravelSnapshot.Kept(calls = TravelSnapshot.calls("V", toZwolle, false, now - 30))
        val i = TravelSnapshot.build(state("V").copy(headsign = "Zwolle"), k, now, 3600)!!
        val step = TC.step(State(), Event.Ride(i))
        assertTrue(step.violations.isEmpty())
        val r = step.frame.ride!!
        assertEquals(Calls.NO, r.to.calls)
        assertNull(r.arrival)
        val n = Project.notification(r, now)
        assertNull(n.chronometer)
        assertFalse(n.text, n.parts.any { it.startsWith("there ") })
        assertEquals("Intercity to Zwolle · doesn’t stop at Eindhoven", n.title)
        val d = Project.dockRide(r, now)
        assertNull(d.countdown)
        assertTrue(d.detail, d.detail.startsWith("Next stop 's-Hertogenbosch"))
        assertNull(Project.activity(r, now, null).legTo)
        for (text in listOf(n.title, n.text, d.title, d.detail)) assertFalse(text, text.contains("to Eindhoven"))
    }

    @Test fun ownLiveAnswerIsLiveAndShownOnce() {
        val live = now + 2520                               // 12 min after the timetable's time there
        val k = TravelSnapshot.Kept(live = live to now - 10, liveOwner = "P", liveAsOf = now - 40, answerOwner = "P", schedAt = t0 + 3000)
        val i = TravelSnapshot.build(state("P"), k, now, 3600)!!
        assertEquals(1, i.times.size)
        assertEquals(Feed.TRANSITOUS, i.times[0].source)
        val r = TC.step(State(), Event.Ride(i)).frame.ride!!
        assertEquals(Source.LIVE, r.arrival!!.source)
        assertEquals(40L, r.arrival!!.ageS)
        val n = Project.notification(r, now)
        assertEquals(live.toLong(), n.chronometer)
        assertEquals(n.chronometer, Project.dockRide(r, now).arrival)
        assertTrue(n.text, n.parts.contains("12 min late"))
    }

    @Test fun anOldAnswerIsLastKnown() {
        val k = TravelSnapshot.Kept(live = (now + 2400) to now - 600, liveOwner = "P", liveAsOf = now - 600, answerOwner = "P", schedAt = t0 + 3000)
        val r = TC.step(State(), Event.Ride(TravelSnapshot.build(state("P"), k, now, 3600)!!)).frame.ride!!
        assertEquals(Source.LAST_LIVE, r.arrival!!.source)
        assertTrue(r.arrival!!.stale)
        assertTrue(Project.notification(r, now).parts.any { it.startsWith("last known ") })
    }

    @Test fun anotherTripsTimeNeverBinds() {
        // the answer was for Q (another vehicle than the one you're on): its time is dropped, logged once
        val k = TravelSnapshot.Kept(live = (now + 600) to now, liveOwner = "Q", liveAsOf = now, answerOwner = "Q", schedAt = t0 + 2000)
        val step = TC.step(State(), Event.Ride(TravelSnapshot.build(state("P"), k, now, 3600)!!))
        val r = step.frame.ride!!
        assertTrue(r.arrival == null || r.arrival!!.source != Source.LIVE)
        assertTrue(step.effects.toString(), step.effects.toString().contains("INV-02 owner"))
    }

    @Test fun beforeAVehicleThePlannedTripsAnswerBinds() {
        val k = TravelSnapshot.Kept(live = (now + 1700) to now, liveOwner = "P", liveAsOf = now, answerOwner = "P", schedAt = t0 + 3000)
        val i = TravelSnapshot.build(state(null), k, now, 3600)!!
        assertNull(i.vehicle)
        val r = TC.step(State(), Event.Ride(i)).frame.ride!!
        assertFalse(r.known)
        assertEquals(Source.LIVE, r.arrival!!.source)
        assertEquals("To Eindhoven", r.dockTitle)
    }

    @Test fun ovapiTimeAndOwners() {
        val k = TravelSnapshot.Kept(answerOwner = "P", schedAt = t0 + 3000, mine = 3, ov = (now + 2000) to now - 20, ovOwner = "P")
        val i = TravelSnapshot.build(state("P"), k, now, 3600)!!
        // the timetable's time at your stop (no live one from Transitous), and OVapi's
        assertEquals(listOf(Feed.TRANSITOUS, Feed.OVAPI), i.times.map { it.source })
        assertNull(i.times[0].at)
        assertEquals(Origin.FETCHED, i.times[1].origin)
        assertEquals(listOf(3, 3), i.times.map { it.callIndex })
        // a time of another trip than the answer's carries no call index
        val j = TravelSnapshot.build(state("P"), k.copy(ovOwner = "Q"), now, 3600)!!
        assertNull(j.times[1].callIndex)
        assertNull(j.times[1].scheduled)
    }

    @Test fun phasesAndHow() {
        assertEquals(RidePhase.RIDING, TravelSnapshot.phase(Phase.SLEEPING))
        assertEquals(RidePhase.RIDING, TravelSnapshot.phase(Phase.AWAKE))
        assertEquals(RidePhase.RIDING, TravelSnapshot.phase(Phase.ALARM))
        assertEquals(RidePhase.ENDED, TravelSnapshot.phase(Phase.FINISHED))
        assertEquals("hand", TravelSnapshot.how(VehicleSource.BY_HAND, false))
        assertEquals("by hand, whatever the matcher saw", "hand", TravelSnapshot.how(VehicleSource.BY_HAND, true))
        assertEquals("the iOS word (SPEC 3.3)", "timetable", TravelSnapshot.how(VehicleSource.BY_TIMES, false))
        assertEquals("timetable", TravelSnapshot.how(VehicleSource.BY_TIMES, true))
        assertEquals("timetable", TravelSnapshot.how(VehicleSource.NONE, true))
        assertEquals("gps", TravelSnapshot.how(VehicleSource.BY_GPS, true))
        // (S1u review) BY_GPS is also written for a find by its times while you move: without its own GPS, its timetable
        assertEquals("timetable", TravelSnapshot.how(VehicleSource.BY_GPS, false))
        val ended = TravelSnapshot.build(state("P", Phase.FINISHED), TravelSnapshot.Kept(), now, 3600)!!
        assertNull(TC.step(State(), Event.Ride(ended)).frame.ride)
    }

    @Test fun snapshotFields() {
        val k = TravelSnapshot.Kept(along = 18_000.0, road = 41_000.0, roadOwner = "P", stopsLeft = 2, nextStopOwner = "P", routeVersion = 3,
            calls = TravelSnapshot.calls("P", toZwolle, true, null))
        val i = TravelSnapshot.build(state("P").copy(nextStop = "Tilburg", speed = 1.0, choosing = listOf("a", "b")), k, now, 3600)!!
        assertEquals(20_000.0, i.straightM!!, 0.0)
        assertEquals(40_000.0, i.startStraightM!!, 0.0)
        assertEquals(180.0, i.fixAge!!, 0.0)
        assertNull("a walking speed is no vehicle's", i.speed)
        assertEquals("Tilburg", i.nextStop!!.name)
        assertEquals(3, i.routeVersion)
        assertEquals(2, i.choosing)
        assertEquals(Origin.SAVED, i.calls!!.origin)
        assertEquals(4, i.calls!!.list.size)
        assertEquals("Eindhoven", i.leg.headsign)
        assertEquals("Eindhoven", i.vehicle!!.headsign)
        assertEquals("Intercity", i.vehicle!!.title)
        assertNotNull(i.legacyArrival)
        // another vehicle than the planned one: not the planned ride's headsign
        assertEquals("", TravelSnapshot.build(state("V"), k, now, 3600)!!.vehicle!!.headsign)
    }

    // ------------------------------------------------------------------ S1b review

    /** A city bus line (synthetic, the shape of a real city leg): calls every 600 m; you got on at the hub (9); the
     *  stop before yours (11) is 363 m from yours (12), the one after (13) 420 m. */
    private val lat = 51.52
    private fun lonAt(m: Double) = 5.10 + m / (kotlin.math.cos(lat * Math.PI / 180) * 111_320)
    private val busPos = listOf(0.0, 600.0, 1200.0, 1800.0, 2400.0, 3000.0, 3600.0, 4200.0, 4800.0, 5400.0, 6000.0, 6600.0, 6963.0, 7383.0, 8083.0)
    private val stopT = GeoPoint(lat, lonAt(6963.0))
    private val hub = GeoPoint(lat, lonAt(5400.0))
    private fun busTrip(shift: Double = 0.0) = TransitParse.LiveTrip("1", "Stop C14", "BUS", "", true,
        busPos.mapIndexed { i, m -> stop(when (i) { 9 -> "Hub H"; 11 -> "Stop S"; 12 -> "Stop T"; else -> "Stop C$i" }, GeoPoint(lat, lonAt(m)), t0 + 90 * i + shift) },
        emptyList())
    private val busLeg = Ride("B1", "1", "1", false, t0 + 810, t0 + 810, t0 + 1080, t0 + 1080, "Hub H", "h", "Stop T",
        headsign = "Stop C14", fromLat = hub.lat, fromLon = hub.lon, toLat = stopT.lat, toLon = stopT.lon)
    private fun busState(vehicle: String, line: String) = RideState(
        trip = DoorTrip(listOf(busLeg), t0, t0 + 1300), destination = "Stop T", phase = Phase.SLEEPING, startedAt = t0, legStart = t0 + 810,
        wakeKm = listOf(0.8), vehicleTripId = vehicle, vehicleLine = line, vehicleSource = VehicleSource.BY_GPS, vehicleOwnGps = vehicle,
        distance = 1500.0, legStartMetres = 1563.0, lastFixAt = t0 + 900)

    /** Your stop's call as the host picks it (`OnBoardLook.wakeTrip`'s `mine`, which `etaMine` and the OVapi ask use). */
    private fun mine(t: TransitParse.LiveTrip): Int = t.stops.indices.minByOrNull { Geo.metres(t.stops[it].point, stopT) }!!

    @Test fun stopBeforeYoursNearStillBindsYourOwnCall() {
        val trip = busTrip()
        val calls = trip.stops.map { TrainRules.Call(it.point, it.arrival, it.name) }
        // the shape of the finding: the first call after the board within 400 m is the stop before yours
        assertEquals(11, OwnCalls.at(stopT, "Stop T", calls, 10))
        assertEquals(12, mine(trip))
        val now = t0 + 900
        val sched = t0 + 1080
        val k = TravelSnapshot.Kept(live = (sched + 240) to now - 10, liveOwner = "B1", liveAsOf = now - 40, answerOwner = "B1",
            schedAt = sched, mine = mine(trip), ov = (sched + 180) to now - 20, ovOwner = "B1", calls = TravelSnapshot.calls("B1", trip, false, now - 40))
        val i = TravelSnapshot.build(busState("B1", "1"), k, now, 3600)!!
        assertEquals(listOf(12, 12), i.times.map { it.callIndex })
        val step = TC.step(State(), Event.Ride(i))
        assertTrue(step.violations.isEmpty())
        val r = step.frame.ride!!
        assertEquals(12, r.to.index)
        assertEquals(Source.LIVE, r.arrival!!.source)
        assertEquals(Feed.OVAPI, r.arrival!!.feed)
        assertEquals((sched + 180).toLong(), r.arrival!!.at)
        assertFalse(step.effects.toString(), step.effects.toString().contains("INV-02"))
        val n = Project.notification(r, now)
        assertEquals(r.arrival!!.at, n.chronometer)
        assertTrue(n.text, n.parts.contains("3 min late"))
    }

    @Test fun anotherLineOnTheSameRoadHasItsOwnTimeThere() {
        // bus 5 instead of the planned 1: its own answer's live time at its own call there is shown, not nothing
        val trip = busTrip(shift = 300.0)
        val now = t0 + 900
        val sched = t0 + 1380
        val k = TravelSnapshot.Kept(live = (sched + 300) to now, liveOwner = "B5", liveAsOf = now - 40, answerOwner = "B5",
            schedAt = sched, mine = mine(trip), calls = TravelSnapshot.calls("B5", trip, false, now - 40))
        val r = TC.step(State(), Event.Ride(TravelSnapshot.build(busState("B5", "5"), k, now, 3600)!!)).frame.ride!!
        assertFalse(r.planned)
        assertEquals(12, r.to.index)
        assertEquals(Source.LIVE, r.arrival!!.source)
        assertEquals((sched + 300).toLong(), r.arrival!!.at)
        assertNotNull(Project.dockRide(r, now).countdown)
    }

    @Test fun lastLegPlannedRideSkippingYourStop() {
        // the planned Intercity on the trip's last (only) leg runs to Zwolle without Eindhoven; the trip look found no call
        // near Eindhoven, so the calls come from the answer it kept
        val k0 = TravelSnapshot.Kept()
        val before = TC.step(State(), Event.Ride(TravelSnapshot.build(state("P"), k0, now, 3600)!!)).frame.ride!!
        assertEquals("without its calls it can only count down by the plan", Calls.UNKNOWN, before.to.calls)
        val calls = TravelSnapshot.keptCalls("P", toZwolle to now - 60, null)!!
        assertEquals(Origin.FETCHED, calls.origin)
        assertEquals(now - 60, calls.asOf!!, 0.0)
        val step = TC.step(State(), Event.Ride(TravelSnapshot.build(state("P").copy(headsign = "Zwolle"), TravelSnapshot.Kept(calls = calls), now, 3600)!!))
        assertTrue(step.violations.isEmpty())
        val r = step.frame.ride!!
        assertTrue(r.planned)
        assertEquals(Calls.NO, r.to.calls)
        assertNull(r.arrival)
        assertNull(r.metres)
        val n = Project.notification(r, now)
        assertNull(n.chronometer)
        assertEquals("Intercity to Zwolle · doesn’t stop at Eindhoven", n.title)
        for (text in listOf(n.title, n.text, Project.dockRide(r, now).title)) assertFalse(text, text.contains("to Eindhoven"))
        assertFalse(n.text, n.parts.any { it.startsWith("there ") || it.endsWith(" to go") })
        assertNull(Project.dockRide(r, now).countdown)
        // the saved copy when no answer is kept; nothing without either
        assertEquals(Origin.SAVED, TravelSnapshot.keptCalls("P", null, toZwolle)!!.origin)
        assertNull(TravelSnapshot.keptCalls("P", null, null))
    }

    @Test fun nextOnlyWhereTheHostShowsIt() {
        val k = TravelSnapshot.Kept(answerOwner = "P", schedAt = t0 + 3000, nextStopOwner = "P")
        val r = TC.step(State(), Event.Ride(TravelSnapshot.build(state("P").copy(nextStop = "Tilburg"), k, now, 3600)!!)).frame.ride!!
        assertTrue(Project.notification(r, now).parts.contains("Next: Tilburg"))
        assertFalse("the alarm's and the awake notification leave it out", Project.notification(r, now, next = false).parts.any { it.startsWith("Next:") })
    }

    // ------------------------------------------------------------------ S1u (U3): the way on adopted

    /** The off-plan card the host makes for a vehicle that doesn't call at Eindhoven: off at 's-Hertogenbosch, on by bus. */
    private fun card(owner: String?, offPlan: Boolean = true) = BetterCard("'s-Hertogenbosch", bosch.lat, bosch.lon, t0 + 1800,
        DoorTrip(listOf(Ride("B", "1", "", false, t0 + 2100, t0 + 2100, t0 + 3000, t0 + 3000, "'s-Hertogenbosch", "", "Eindhoven",
            fromLat = bosch.lat, fromLon = bosch.lon, toLat = eindhoven.lat, toLon = eindhoven.lon)), t0 + 2100, t0 + 3100),
        "Get off at 's-Hertogenbosch", "better stop", offPlan = offPlan, owner = owner)

    private fun adoptions(s: RideState, k: TravelSnapshot.Kept, st: State = State()): List<Effect.AdoptWayOn> =
        TC.step(st, Event.Ride(TravelSnapshot.build(s, k, now, 3600)!!)).effects.filterIsInstance<Effect.AdoptWayOn>()

    @Test fun wayOnAdoptedThenNoticeOnceTheLegMoved() {
        for (v in listOf("V", "P")) {           // another one, and the planned ride itself (F1), both not calling at Eindhoven
            val k = TravelSnapshot.Kept(calls = TravelSnapshot.calls(v, toZwolle, false, now - 30))
            val s = state(v).copy(better = card(v))
            val w = TravelSnapshot.wayOn(s)!!
            assertEquals(v, w.owner)
            assertEquals(TravelSnapshot.stopKey("'s-Hertogenbosch", bosch.lat, bosch.lon), w.key)
            val st = State()
            val a = adoptions(s, k, st).single()
            assertEquals(2, a.callIndex)
            assertEquals(0, a.legNo)
            assertEquals(v, a.vehicleKey)
            assertTrue(TravelSnapshot.adoptable(s, a, now))
            assertTrue("once per leg, vehicle and stop", adoptions(s, k, st).isEmpty())
            // the host's "Do this" without the tap: this leg ends at 's-Hertogenbosch, the card goes
            val moved = s.copy(better = null, trip = s.trip.copy(rides = listOf(leg.copy(tripId = v, toStop = "'s-Hertogenbosch",
                toLat = bosch.lat, toLon = bosch.lon, arrival = t0 + 1800))))
            val next = TC.step(st, Event.Ride(TravelSnapshot.build(moved, k, now + 5, 3600)!!))
            val n = next.effects.filterIsInstance<Effect.Notice>().single()
            assertEquals("Your stop changed to 's-Hertogenbosch; the alarm moved", n.title)
            assertEquals("This train doesn’t stop at Eindhoven", n.body)
            assertEquals(a.id, n.id)
            assertEquals(Calls.YES, next.frame.ride!!.to.calls)
            assertTrue(next.violations.isEmpty())
            assertTrue("the notice once", TC.step(st, Event.Ride(TravelSnapshot.build(moved, k, now + 10, 3600)!!)).effects.none { it is Effect.Notice })
        }
    }

    @Test fun wayOnOnlyAsleepOrAwakeOnItsOwnersConfirmedVehicle() {
        val k = TravelSnapshot.Kept(calls = TravelSnapshot.calls("V", toZwolle, false, now - 30))
        val s = state("V").copy(better = card("V"))
        val a = adoptions(s, k).single()
        assertNotNull(TravelSnapshot.wayOn(s.copy(phase = Phase.AWAKE)))
        // while it rings nothing moves (and no way on goes to the core)
        assertNull(TravelSnapshot.wayOn(s.copy(phase = Phase.ALARM)))
        assertFalse(TravelSnapshot.adoptable(s.copy(phase = Phase.ALARM), a, now))
        // a card that isn't off the plan, or of no vehicle (from before S1u): none
        assertNull(TravelSnapshot.wayOn(s.copy(better = card("V", offPlan = false))))
        assertNull(TravelSnapshot.wayOn(s.copy(better = card(null))))
        assertFalse(TravelSnapshot.adoptable(s.copy(better = card("V", offPlan = false)), a, now))
        assertFalse(TravelSnapshot.adoptable(s.copy(better = null), a, now))
        // another vehicle's card, another vehicle now, another leg, another stop: not taken
        assertTrue(adoptions(state("V").copy(better = card("W")), k).isEmpty())
        assertFalse(TravelSnapshot.adoptable(s.copy(better = card("W")), a, now))
        assertFalse(TravelSnapshot.adoptable(s.copy(vehicleTripId = "W"), a, now))
        assertFalse(TravelSnapshot.adoptable(s.copy(index = 1), a, now))
        assertFalse(TravelSnapshot.adoptable(s, a.copy(stopKey = "elsewhere"), now))
        // not confirmed: found by its timetable or picked by hand, the card stays a "Do this"
        assertTrue(adoptions(s.copy(vehicleSource = VehicleSource.BY_TIMES), k).isEmpty())
        assertTrue(adoptions(s.copy(vehicleSource = VehicleSource.BY_HAND), k).isEmpty())
        // still weighing two: none
        assertTrue(adoptions(s.copy(choosing = listOf("V", "W")), k).isEmpty())
        // it calls at Eindhoven after all: an ordinary faster way, never adopted
        val calling = TransitParse.LiveTrip("IC", "Eindhoven", "RAIL", "", true, toZwolle.stops.take(3) + stop("Eindhoven", eindhoven, t0 + 3000), emptyList())
        assertTrue(adoptions(s, TravelSnapshot.Kept(calls = TravelSnapshot.calls("V", calling, false, now - 30))).isEmpty())
    }

    // ------------------------------------------------------------------ S1u review

    /**
     * (S1u review, blocker) Only the vehicle's own GPS confirms it. The tick's detect writes `BY_GPS` also for a find by
     * its times while you move (the morning's bus 8 or 5 on bus 1's first stretch), the watch start for the planned bus by
     * its route alone: those stay "timetable", so the core never takes their way on by itself (the card stays a "Do
     * this", which the core still asks for: it doesn't call at your stop).
     */
    @Test fun foundByItsTimesWhileMovingIsNotConfirmed() {
        val k = TravelSnapshot.Kept(calls = TravelSnapshot.calls("V", toZwolle, false, now - 30))
        val byTimes = state("V").copy(better = card("V"), vehicleSource = VehicleSource.BY_GPS, vehicleOwnGps = null)
        val i = TravelSnapshot.build(byTimes, k, now, 3600)!!
        assertEquals("timetable", i.vehicle!!.how)
        assertNotNull("the way on still goes to the core", i.wayOn)
        val step = TC.step(State(), Event.Ride(i))
        assertTrue(step.effects.none { it is Effect.AdoptWayOn })
        assertTrue("not calling: its way on is looked for (a Do this)", TravelSnapshot.coreSkips(step.frame.ride, byTimes.index, "V"))
        assertEquals("You’re on", step.frame.ride!!.kicker)
        // own GPS evidence of another vehicle (the one before a switch) counts for nothing
        assertTrue(adoptions(byTimes.copy(vehicleOwnGps = "W"), k).isEmpty())
        // its own GPS: confirmed, taken by itself
        assertEquals(1, adoptions(byTimes.copy(vehicleOwnGps = "V"), k).size)
    }

    /** (S1u review) An offer made early is not taken once the vehicle is about at (or past) its stop: the card stays. */
    @Test fun wayOnNotTakenWhenItsStopIsNoLongerAhead() {
        val k = TravelSnapshot.Kept(calls = TravelSnapshot.calls("V", toZwolle, false, now - 30))
        val s = state("V").copy(better = card("V"))
        val a = adoptions(s, k).single()
        val at = t0 + 1800                                  // the card's time at 's-Hertogenbosch
        assertTrue(TravelSnapshot.adoptable(s, a, at - TravelSnapshot.WAY_ON_AHEAD - 1))
        assertFalse(TravelSnapshot.adoptable(s, a, at - TravelSnapshot.WAY_ON_AHEAD))
        assertFalse(TravelSnapshot.adoptable(s, a, at + 120))
    }

    /**
     * (S1u review, parity with iOS `TravelSnap.notCalling`) Its way on is looked for on any known vehicle the frame says
     * doesn't call at this leg's stop, the planned one and one picked by hand too; never for another leg, another
     * vehicle, one that calls there, or before a vehicle is known.
     */
    @Test fun coreSkipsAnyKnownVehicleNotCalling() {
        val k = TravelSnapshot.Kept(calls = TravelSnapshot.calls("P", toZwolle, false, now - 30))
        fun frame(s: RideState, kk: TravelSnapshot.Kept = k) = TC.step(State(), Event.Ride(TravelSnapshot.build(s, kk, now, 3600)!!)).frame.ride
        val hand = state("P").copy(vehicleSource = VehicleSource.BY_HAND, vehicleOwnGps = null)
        assertTrue("the planned ride, picked by hand (F1)", TravelSnapshot.coreSkips(frame(hand), 0, "P"))
        assertTrue(TravelSnapshot.coreSkips(frame(state("P")), 0, "P"))
        assertFalse("another leg", TravelSnapshot.coreSkips(frame(state("P")), 1, "P"))
        assertFalse("another vehicle", TravelSnapshot.coreSkips(frame(state("P")), 0, "V"))
        assertFalse("no vehicle yet", TravelSnapshot.coreSkips(frame(state(null)), 0, "P"))
        assertFalse(TravelSnapshot.coreSkips(null, 0, "P"))
        val calling = TransitParse.LiveTrip("IC", "Eindhoven", "RAIL", "", true, toZwolle.stops.take(3) + stop("Eindhoven", eindhoven, t0 + 3000), emptyList())
        assertFalse("it calls there", TravelSnapshot.coreSkips(frame(state("P"), TravelSnapshot.Kept(calls = TravelSnapshot.calls("P", calling, false, now - 30))), 0, "P"))
        // a hand pick's way on stays a "Do this"
        assertTrue(adoptions(hand.copy(better = card("P")), k).isEmpty())
    }

    // ------------------------------------------------------------------ S1c

    /** (S1c, INV-07, match-12) The vehicle's own kind and its title by it, not the leg's. */
    @Test fun vehicleOwnKindAndTitle() {
        fun vehicle(s: RideState) = TravelSnapshot.build(s, TravelSnapshot.Kept(), now, 3600)!!.vehicle!!
        // not known (the funnel had no kind): the leg's
        assertEquals("train", vehicle(state("V")).kind)
        // a train found on a bus leg is a train
        val busLeg = leg.copy(line = "305", name = "", isTrain = false)
        val train = vehicle(state("V").copy(trip = DoorTrip(listOf(busLeg), t0, t0 + 3300), vehicleLine = "IC", vehicleIsTrain = true))
        assertEquals("train", train.kind)
        assertEquals("Intercity", train.title)
        // the bus that runs instead of the leg's IC carries its line: a replacement bus, never "Intercity"
        val instead = vehicle(state("V").copy(vehicleLine = "IC", vehicleIsTrain = false))
        assertEquals("replacementBus", instead.kind)
        assertEquals("Bus", instead.title)
        // another bus taken instead of the train keeps its own line
        val bus = vehicle(state("V").copy(vehicleLine = "305", vehicleIsTrain = false))
        assertEquals("bus", bus.kind)
        assertEquals("Bus 305", bus.title)
        // the leg itself still says what was planned
        assertEquals("train", TravelSnapshot.build(state("V").copy(vehicleLine = "305", vehicleIsTrain = false), TravelSnapshot.Kept(), now, 3600)!!.leg.kind)
        assertFalse(TravelSnapshot.busInstead(null, "IC", true, "IC"))
        assertFalse(TravelSnapshot.busInstead(false, "IC", false, "IC"))
        assertTrue(TravelSnapshot.busInstead(false, " ic", true, "IC"))
        assertFalse(TravelSnapshot.busInstead(false, "", true, ""))
    }

    /** (S1c, rule 11) The vehicle's source: irail when iRail laid its times over the answer, else its newest own time's feed. */
    @Test fun vehicleSourceIrailOrOwnFeed() {
        fun source(k: TravelSnapshot.Kept, v: String = "P") = TravelSnapshot.build(state(v), k, now, 3600)!!.vehicle!!.source
        val live = TravelSnapshot.Kept(live = (now + 1800) to now, liveOwner = "P", liveAsOf = now - 60, answerOwner = "P", schedAt = t0 + 3000)
        assertEquals("transitous", source(live))
        assertEquals("irail", source(live.copy(overlaid = true)))
        assertEquals("the newest own time", "ovapi", source(live.copy(ov = (now + 1700) to now - 20, ovOwner = "P")))
        assertEquals("transitous", source(live.copy(ov = (now + 1700) to now - 200, ovOwner = "P")))
        assertNull("no own times: none", source(live, "V"))
        assertEquals("not another trip's", "transitous", source(live.copy(ov = (now + 1700) to now - 20, ovOwner = "Q")))
        val i = TravelSnapshot.build(state("P"), live.copy(overlaid = true), now, 3600)!!
        assertEquals("irail", TC.step(State(), Event.Ride(i)).frame.ride!!.vehicle.source)
    }

    /** (S1c, rule 2, INV-03) NS's "ends early" for the planned train cuts its calls while it is the one you're on. */
    @Test fun endsEarlyCutsThePlannedTrain() {
        val early = listOf(TrainNotice.Notice(TrainNotice.Kind.BUSY), TrainNotice.Notice(TrainNotice.Kind.ENDS_EARLY, "'s-Hertogenbosch"))
        val cut = TravelSnapshot.cutAt(early, "P")!!
        assertEquals(CutAtIn("P", null, "'s-Hertogenbosch"), cut)
        assertNull(TravelSnapshot.cutAt(early, ""))
        assertNull(TravelSnapshot.cutAt(listOf(TrainNotice.Notice(TrainNotice.Kind.BUSY)), "P"))
        assertNull(TravelSnapshot.cutAt(listOf(TrainNotice.Notice(TrainNotice.Kind.ENDS_EARLY, " ")), "P"))
        val toEindhoven = TransitParse.LiveTrip("IC", "Eindhoven", "RAIL", "", true, toZwolle.stops.take(3) + stop("Eindhoven", eindhoven, t0 + 3000), emptyList())
        fun frame(v: String) = TC.step(State(), Event.Ride(TravelSnapshot.build(state(v),
            TravelSnapshot.Kept(calls = TravelSnapshot.calls(v, toEindhoven, false, now - 30), cutAt = cut), now, 3600)!!)).frame.ride!!
        val r = frame("P")
        assertEquals(Calls.NO, r.to.calls)
        assertEquals("'s-Hertogenbosch", r.to.cutAt)
        assertNull(r.arrival)
        assertTrue(r.words.orEmpty(), r.words.orEmpty().startsWith("This train ends at 's-Hertogenbosch today"))
        // another vehicle than the planned train: its own calls, no cut
        val v = frame("V")
        assertEquals(Calls.YES, v.to.calls)
        assertNull(v.to.cutAt)
    }

    /**
     * (S1c review, rule 2) The cut outlives its train leaving the board: NS drops a train once it has left, so the next
     * read (the ride's look, the live link's notes) has no row for it, and the cut stays for that leg. A row without the
     * notice lifts it; another leg starts from none.
     */
    @Test fun cutStaysWhenTheTrainLeavesTheBoard() {
        val early = listOf(TrainNotice.Notice(TrainNotice.Kind.ENDS_EARLY, "'s-Hertogenbosch"))
        val t = t0 + 600
        fun board(vararg r: TrainNoticeStore.Row) = mapOf("ut" to r.toList())
        val withNotice = board(TrainNoticeStore.Row("0001", t, "Eindhoven", early), TrainNoticeStore.Row("0002", t + 900, "Venlo", emptyList()))
        val gone = board(TrainNoticeStore.Row("0002", t + 900, "Venlo", emptyList()))
        val lifted = board(TrainNoticeStore.Row("0001", t, "Eindhoven", emptyList()))
        // the planned train's row: by number and time, else by time; not another train's, not a number from another day
        assertEquals("0001", TrainNoticeStore.row(withNotice, "ut", "0001", t)?.num)
        assertNull(TrainNoticeStore.row(gone, "ut", "0001", t))
        assertNull("the same number hours off", TrainNoticeStore.row(withNotice, "ut", "0001", t + 7200))
        assertEquals("0001", TrainNoticeStore.row(withNotice, "ut", "", t + 30)?.num)
        assertNull(TrainNoticeStore.row(withNotice, "nope", "0001", t))
        // what the screens read stays: only the rows with a notice
        assertEquals(early, TrainNoticeStore.notices(withNotice, "ut", "0001", t))
        assertEquals(emptyList<TrainNotice.Notice>(), TrainNoticeStore.notices(withNotice, "ut", "", t + 900))
        assertEquals(emptyList<TrainNotice.Notice>(), TrainNoticeStore.notices(lifted, "ut", "0001", t))

        val key = "0|P|$t"
        fun keep(k: TravelSnapshot.KeptCut?, rows: Map<String, List<TrainNoticeStore.Row>>, key: String = "0|P|$t") =
            TravelSnapshot.keepCut(k, key, TrainNoticeStore.row(rows, "ut", "0001", t), "P")
        val first = keep(null, withNotice)
        assertEquals(CutAtIn("P", null, "'s-Hertogenbosch"), first.cut)
        val left = keep(first, gone)
        assertEquals("the train left the board: the cut stays", first.cut, left.cut)
        assertEquals(first.cut, keep(left, emptyMap()).cut)
        assertNull("NS lifted it", keep(left, lifted).cut)
        assertNull("another leg starts from none", keep(left, gone, key = "1|Q|$t").cut)
        assertNull("no read yet, no cut", keep(null, gone).cut)
        assertEquals(key, first.key)
        // the frame keeps the cut while the train is off the board
        val toEindhoven = TransitParse.LiveTrip("IC", "Eindhoven", "RAIL", "", true, toZwolle.stops.take(3) + stop("Eindhoven", eindhoven, t0 + 3000), emptyList())
        val r = TC.step(State(), Event.Ride(TravelSnapshot.build(state("P"),
            TravelSnapshot.Kept(calls = TravelSnapshot.calls("P", toEindhoven, false, now - 30), cutAt = left.cut), now, 3600)!!)).frame.ride!!
        assertEquals(Calls.NO, r.to.calls)
        assertEquals("'s-Hertogenbosch", r.to.cutAt)
    }

    /**
     * (S1c, SPEC 4.3 `offPlan`, Android task 3) A taken off-plan way on rewrites the leg to that stop (`takeBetterStop`),
     * so the leg's own stop is the pick and the core finds it in the vehicle's calls (calls yes, a countdown to it);
     * `offPlan` stays null. An offer not taken is the way on (rule 13), never the target.
     */
    @Test fun offPlanTakenIsTheLegsStop() {
        val k = TravelSnapshot.Kept(calls = TravelSnapshot.calls("V", toZwolle, false, now - 30))
        val taken = state("V").copy(trip = state("V").trip.copy(rides = listOf(leg.copy(tripId = "V", toStop = "'s-Hertogenbosch",
            toLat = bosch.lat, toLon = bosch.lon, arrival = t0 + 1800))))
        val i = TravelSnapshot.build(taken, k, now, 3600)!!
        assertNull(i.offPlan)
        val r = TC.step(State(), Event.Ride(i)).frame.ride!!
        assertEquals("'s-Hertogenbosch", r.to.name)
        assertEquals(Calls.YES, r.to.calls)
        assertFalse(r.notCalling)
        assertNotNull(r.arrival)
        val offered = TravelSnapshot.build(state("V").copy(better = card("V")), k, now, 3600)!!
        assertNull(offered.offPlan)
        assertNotNull(offered.wayOn)
        assertEquals(Calls.NO, TC.step(State(), Event.Ride(offered)).frame.ride!!.to.calls)
    }

    /** (S1c, live-7) A live time from a kept answer keeps that answer's age; it lends no fetch time of the ask's. */
    @Test fun keptAnswerKeepsItsAge() {
        val k = TravelSnapshot.Kept(live = (now + 2400) to now, liveOwner = "P", liveAsOf = now - 600, liveCached = true, answerOwner = "P", schedAt = t0 + 3000)
        val i = TravelSnapshot.build(state("P"), k, now, 3600)!!
        assertEquals(now - 600, i.times[0].asOf!!, 0.0)
        assertEquals(now - 600, i.times[0].fetchedAt!!, 0.0)
        val r = TC.step(State(), Event.Ride(i)).frame.ride!!
        assertEquals(Source.LAST_LIVE, r.arrival!!.source)
        assertEquals(600L, r.arrival!!.ageS)
        assertEquals(now, TravelSnapshot.build(state("P"), k.copy(liveCached = false), now, 3600)!!.times[0].fetchedAt!!, 0.0)
    }

    // ------------------------------------------------------------------ S3a fix: the change snapshot

    /** A two-leg day: bus 5 to Breda (arrives at [arr]), then the Intercity P2 to Eindhoven at [dep] (walk 4 min). */
    private fun changeState(arr: Double, dep: Double, depLive: Double = dep, lastArr: Double = dep + 1800, lastLive: Boolean = false) = RideState(
        trip = DoorTrip(listOf(
            Ride("B5", "5", "5", false, arr - 1200, arr - 1200, arr, arr, "Breda Noord", "bn", "Breda", headsign = "Breda",
                toLat = breda.lat, toLon = breda.lon),
            Ride("P2", "IC", "Intercity", true, depLive, dep, if (lastLive) lastArr + 240 else lastArr, lastArr, "Breda", "b", "Eindhoven",
                live = lastLive, walkBefore = 4, headsign = "Eindhoven", fromLat = breda.lat, fromLon = breda.lon,
                toLat = eindhoven.lat, toLon = eindhoven.lon)),
            arr - 1500, lastArr + 600),
        destination = "Eindhoven", phase = Phase.SLEEPING, startedAt = arr - 1500, legStart = arr - 1200, wakeKm = listOf(1.0))

    private fun boardRow(trip: String, at: Double, headsign: String, sched: Double = at) =
        nl.haltewekker.data.BoardDeparture(trip, "b", "Breda", "IC", headsign, at, sched, true, false, "7", train = true)

    /**
     * (S3a review, high) Evening: bus 5 runs late, you get to Breda at T; the planned Intercity left at T - 4 min (the
     * board's lent time). The board has an Intercity your way at T + 1 (a 4 min walk: you do not make it), one the other
     * way at T + 5, and one your way at T + 16. Offered instead (words and Switch): the T + 16 one, never the T + 1 one
     * nor the other way's. The Switch waits for the guide's minute (`RideTick.windowMiss`).
     */
    @Test fun missedChangeOffersOnlyARideYouMakeYourWay() {
        val arr = t0 + 3600
        val now = arr - 600
        val s = changeState(arr, arr - 240)
        val board = listOf(boardRow("P2", arr - 240, "Eindhoven"), boardRow("Q1", arr + 60, "Eindhoven"),
            boardRow("R1", arr + 300, "Roosendaal"), boardRow("Q2", arr + 960, "Eindhoven"))
        val need = nl.haltewekker.ride.ChangeGuide.need(4, null) * 60
        val c = TravelSnapshot.change(s, false, board, now - 30, arr, 3600, need)
        assertEquals("the other way does not call at the leg's end", listOf(true, false, true), c.options.map { it.callsAtLegEnd })
        assertEquals(240.0, c.walkS!!, 0.0)
        val f = nl.haltewekker.travelcore.Change.frame(now, c, 1, false)!!
        assertEquals(nl.haltewekker.travelcore.Change.MISSED, f.call)
        assertEquals(Source.LAST_LIVE, f.ride.dep!!.source)
        assertEquals("only the T + 16 one", listOf(TravelSnapshot.rideKey("Q2", arr + 960, "b")), f.instead.map { it.key })
        assertEquals("Missed the Intercity · take Intercity at " + nl.haltewekker.travelcore.Num.hhmm(arr + 960, 3600),
            nl.haltewekker.travelcore.Change.missedWords(f))
        // the hold: "May have left" for a minute, then told (with the Switch); back in the window: taken back
        val key = "1|P2"
        val a = nl.haltewekker.ride.RideTick.windowMiss(nl.haltewekker.ride.MissCall.Hold(), true, key, now)!!
        assertEquals(nl.haltewekker.ride.MissCall.Call.MAYBE, a.call)
        val b = nl.haltewekker.ride.RideTick.windowMiss(a.hold, true, key, now + 45)!!
        assertEquals(nl.haltewekker.ride.MissCall.Call.MAYBE, b.call)
        val told = nl.haltewekker.ride.RideTick.windowMiss(b.hold, true, key, now + 60)!!
        assertEquals(nl.haltewekker.ride.MissCall.Call.MISSED, told.call)
        assertNull("in the window: the guide's own call", nl.haltewekker.ride.RideTick.windowMiss(told.hold, false, key, now + 75))
        assertTrue("and its step takes the told miss back",
            nl.haltewekker.ride.MissCall.step(told.hold, nl.haltewekker.ride.MissCall.Call.FINE, key, now + 75).retract)
    }

    private fun poolRow(trip: String, line: String, at: Double, arrival: Double, stop: String = "b2", lat: Double? = null, lon: Double? = null,
                        walk: Double = 120.0) =
        nl.haltewekker.ride.ChangeChoices.Option(trip, line, "D", "Breda", at, at, true, false, arrival, walk, false, stop, lat, lon, "Eindhoven")

    /**
     * (travel S3b, SPEC 4.7, 4.8) What the call reads beyond the board: the next ride's own GPS read at the change (and
     * its fix age), its trip, where you are, the ride you move with, your walk and the feeding vehicle's own fix age; the
     * options are the planned line's board rows and the choices pool's other lines, which all call at the leg's end
     * (change-15: a board row of the planned line the other way calls there only when the pool has it).
     */
    @Test fun changeSendsTheCallsInputs() {
        val arr = t0 + 3600
        val s = changeState(arr, arr + 600)
        val board = listOf(boardRow("P2", arr + 600, "Eindhoven"), boardRow("R1", arr + 300, "Roosendaal"), boardRow("Q2", arr + 960, "Eindhoven"))
        val you = GeoPoint(breda.lat + 0.001, breda.lon)
        val pool = listOf(poolRow("B158", "158", arr + 420, arr + 2400, lat = breda.lat, lon = breda.lon + 0.002),
            poolRow("R1", "IC", arr + 300, arr + 2700, stop = "b"), poolRow("P2", "IC", arr + 600, arr + 2400, stop = "b"))
        val walk = nl.haltewekker.travelcore.WalkIn(1.4, 6, 1.2)
        val x = TravelSnapshot.ChangeExtra(seenLeft = false, seenAgeS = 20.0, you = you, movingWithTrip = "B158", walk = walk,
            arriveGpsAgeS = 30.0, pool = pool, poolAt = arr - 60)
        val c = TravelSnapshot.change(s, false, board, arr - 30, arr, 3600, 240.0, x)
        assertEquals(false, c.planned.ownGpsLeft)
        assertEquals(20.0, c.planned.ownGpsAgeS!!, 0.0)
        assertEquals("P2", c.planned.trip)
        assertEquals(30.0, c.arrive!!.gpsAgeS!!, 0.0)
        assertEquals(walk, c.walk)
        assertEquals(Geo.metres(you, breda), c.you!!.metresToStop!!, 0.5)
        val b158 = TravelSnapshot.rideKey("B158", arr + 420, "b2")
        assertEquals("the ride you move with by its key", b158, c.you!!.movingWithKey)
        assertEquals(listOf(TravelSnapshot.rideKey("R1", arr + 300, "b"), TravelSnapshot.rideKey("Q2", arr + 960, "b"), b158), c.options.map { it.key })
        assertEquals("R1 the other way calls there by the pool; Q2 by its way; the 158 by the pool", listOf(true, true, true), c.options.map { it.callsAtLegEnd })
        assertEquals(arr + 2700, c.options[0].arrSched!!, 0.0)
        val o158 = c.options[2]
        assertEquals("B158", o158.trip)
        assertEquals(arr + 2400, o158.arrSched!!, 0.0)
        assertEquals(arr - 60, o158.depTimes.single().fetchedAt!!, 0.0)
        assertEquals(Geo.metres(you, GeoPoint(breda.lat, breda.lon + 0.002)), o158.metresToStop!!, 0.5)
        // nothing read: none sent
        val bare = TravelSnapshot.change(s, false, board, arr - 30, arr, 3600, 240.0)
        assertNull(bare.planned.ownGpsLeft); assertNull(bare.planned.ownGpsAgeS); assertNull(bare.you); assertNull(bare.walk)
        assertEquals("without the pool R1 runs the other way", listOf(false, true), bare.options.map { it.callsAtLegEnd })
        // a read without its age is sent without one; no read never with an age
        assertNull(TravelSnapshot.change(s, false, board, null, arr, 3600, null, TravelSnapshot.ChangeExtra(seenAgeS = 20.0)).planned.ownGpsAgeS)
    }

    /**
     * (travel S3b, change-15, SPEC 4.8) The switch target is the core's first ride instead, by its RideKey: its board row,
     * else its choices pool row (its stop letter, walk and stop); none for a key it was not sent.
     */
    @Test fun switchTargetByRideKey() {
        val arr = t0 + 3600
        val s = changeState(arr, arr + 600)
        val next = s.trip.rides[1]
        val board = listOf(boardRow("Q2", arr + 960, "Eindhoven"))
        val pool = listOf(poolRow("B158", "158", arr + 420, arr + 2400, lat = breda.lat, lon = breda.lon + 0.002, walk = 180.0))
        val q = TravelSnapshot.switchTarget(TravelSnapshot.rideKey("Q2", arr + 960, "b"), board, pool, next)!!
        assertEquals("Q2", q.tripId); assertEquals("7", q.platform); assertEquals(4, q.walk); assertEquals("b", q.stopId)
        assertEquals(TravelSnapshot.rideKey("Q2", arr + 960, "b"), q.key)
        val b = TravelSnapshot.switchTarget(TravelSnapshot.rideKey("B158", arr + 420, "b2"), board, pool, next)!!
        assertEquals("B158", b.tripId); assertEquals("D", b.platform); assertEquals(3, b.walk); assertEquals("b2", b.stopId); assertFalse(b.isTrain)
        assertEquals(GeoPoint(breda.lat, breda.lon + 0.002), b.from)
        assertNull(TravelSnapshot.switchTarget("X|1|b", board, pool, next))
    }

    /**
     * (travel S3b, INV-18, change-5, logs-9) The choices shown are the core's, in its order, each by its pool row (the
     * board's own row of a trip first), "run" as the core says; a choice without a pool row is left out; no choices: none.
     */
    @Test fun choicesAreTheCores() {
        val at = t0 + 3600
        val planned = nl.haltewekker.ride.ChangeChoices.Option("P2", "IC", "", "Breda", at + 30, at, false, false, at + 2400, 0.0, true, "b")
        val boardOwn = planned.copy(departure = at + 90, live = true, origin = true)
        val b158 = poolRow("B158", "158", at + 420, at + 2300)
        val pool = listOf(boardOwn, b158, planned)
        fun row(key: String, run: Boolean, yours: Boolean) = nl.haltewekker.travelcore.ChoiceRow(key, "", "bus", "", null, null, null,
            if (run) nl.haltewekker.travelcore.Reach.CAN_RUN else nl.haltewekker.travelcore.Reach.TO_COME, yours, run)
        val core = listOf(row(TravelSnapshot.rideKey("B158", at + 420, "b2"), false, false), row(TravelSnapshot.rideKey("P2", at, "b"), true, true),
            row("Q9|1|b", false, false))
        val rows = TravelSnapshot.choiceRows(pool, core)
        assertEquals(listOf("B158", "P2"), rows.map { it.tripId })
        assertEquals(listOf(false, true), rows.map { it.run })
        assertTrue("the board's own row of the planned trip", rows[1].live && rows[1].origin)
        assertEquals(emptyList<nl.haltewekker.ride.ChangeChoices.Option>(), TravelSnapshot.choiceRows(pool, null))
        assertEquals(emptyList<nl.haltewekker.ride.ChangeChoices.Option>(), TravelSnapshot.choiceRows(pool, emptyList()))
    }

    /** (travel S3b, SPEC 4.8) The guide's call is the core's: counted ones counted down, the rest as the guide says them. */
    @Test fun guideCallByTheCore() {
        val m = nl.haltewekker.ride.MissCall.Call.FINE
        fun call(c: String) = TravelSnapshot.guideCall(nl.haltewekker.travelcore.ChangeFrame(3600, 1, 2, 0, nl.haltewekker.travelcore.NextRideFrame(
            "k", "9", "bus", "bus 9", null, null, null, false), true, c, null, true, emptyList(), null))
        assertEquals(m, call(nl.haltewekker.travelcore.Change.PENDING))
        assertEquals(nl.haltewekker.ride.MissCall.Call.TIGHT, call(nl.haltewekker.travelcore.Change.TIGHT))
        assertEquals(nl.haltewekker.ride.MissCall.Call.LOOK_OUT, call(nl.haltewekker.travelcore.Change.LOOK_OUT))
        assertEquals(nl.haltewekker.ride.MissCall.Call.MAYBE, call(nl.haltewekker.travelcore.Change.MAYBE))
        assertEquals(nl.haltewekker.ride.MissCall.Call.MISSED, call(nl.haltewekker.travelcore.Change.MISSED))
        assertEquals(nl.haltewekker.ride.MissCall.Call.MISSED, call(nl.haltewekker.travelcore.Change.CANCELLED))
        assertEquals(m, call(nl.haltewekker.travelcore.Change.MADE))
        assertEquals(m, TravelSnapshot.guideCall(null))
    }

    /**
     * (S3b review, medium; F10 shape) The connecting ride has no GPS of its own and no live time. You get on it at the
     * change; the detect look finds it by its timetable while you move like a vehicle (`RideTick.movesWith`), so the
     * call is made from its time + 180 s on, never "May have missed" until the start gate starts the leg. Without that
     * find it is "May have missed" (you are 30 m from its stop).
     */
    @Test fun ridingTheNextRideByItsTimetableIsMade() {
        val off = t0 + 3600
        val sched = off + 120
        val s = changeState(off - 30, sched).copy(index = 1, changeArrived = off)
        val at = RideTick.atChange(s.index, s.vehicleTripId, s.changeArrived, true)
        assertTrue("at the change", at)
        assertTrue(RideTick.movesWith(byGPS = false, atChange = at, moving = true))
        val now = sched + 200
        val near = GeoPoint(breda.lat + 0.00027, breda.lon)
        val with = TravelSnapshot.change(s, true, emptyList(), null, off, 3600, x = TravelSnapshot.ChangeExtra(you = near, movingWithTrip = "P2"))
        assertEquals("the ride you move with is the planned one", with.planned.key, with.you!!.movingWithKey)
        val made = nl.haltewekker.travelcore.Change.called(now, with, 2, false, false, null, false).frame!!
        assertEquals(nl.haltewekker.travelcore.Change.MADE, made.call)
        assertEquals("On the Intercity", nl.haltewekker.travelcore.Change.words(made))
        val without = TravelSnapshot.change(s, true, emptyList(), null, off, 3600, x = TravelSnapshot.ChangeExtra(you = near))
        assertNull(without.you!!.movingWithKey)
        assertEquals(nl.haltewekker.travelcore.Change.MAYBE, nl.haltewekker.travelcore.Change.called(now, without, 2, false, false, null, false).frame!!.call)
    }

    /**
     * (S3a review, highs; F10 shape) Morning: you get off the Intercity at the change 90 s after the connecting bus's
     * planned time, and the bus has no live time (only the board's lent time, or nothing). It is not called missed: the
     * window gives it the look-out grace of 3 min; past that it is.
     */
    @Test fun noLiveBusAtTheChangeIsLookedOutForFirst() {
        val off = t0 + 3600
        for (rows in listOf(emptyList(), listOf(boardRow("P2", off - 90, "Eindhoven")))) {
            val s = changeState(off - 30, off - 90).copy(index = 1, changeArrived = off)
            val c = TravelSnapshot.change(s, true, rows, off - 20, off, 3600)
            val f = nl.haltewekker.travelcore.Change.frame(off + 30, c, 2, false)!!
            assertEquals(nl.haltewekker.travelcore.Change.PENDING, f.call)
            assertTrue(f.inWindow)
            val late = nl.haltewekker.travelcore.Change.frame(off + 30, TravelSnapshot.change(changeState(off - 30, off - 181).copy(index = 1,
                changeArrived = off), true, emptyList(), null, off, 3600), 2, false)!!
            assertEquals(nl.haltewekker.travelcore.Change.MISSED, late.call)
        }
    }

    /**
     * (S3a review, medium) The trip end does not jump at the leg boundary. Bus 5, the Intercity to Tilburg, then bus 3,
     * which runs 4 min late in the planner. On leg 1 the end is the planner's last arrival (`trip.lastArr`); on leg 2,
     * the change to the last ride, it is that ride's arrival as the change has it: the planner's too, not the timetable's.
     */
    @Test fun tripEndKeepsThePlannerArrivalAcrossTheChange() {
        val arr = t0 + 3600
        val last = Ride("Z3", "3", "3", false, arr + 2400, arr + 2400, arr + 3600 + 240, arr + 3600, "Tilburg", "t", "Eindhoven",
            live = true, walkBefore = 2, headsign = "Eindhoven", toLat = eindhoven.lat, toLon = eindhoven.lon)
        val two = changeState(arr, arr + 600, lastArr = arr + 1800)
        val trip = DoorTrip(two.trip.rides + last, two.trip.start, last.arrival + 300)
        val lastArr = last.arrival
        for (index in 0..1) {
            val s = two.copy(trip = trip, index = index)
            assertEquals(lastArr, TravelSnapshot.trip(s)!!.lastArr!!, 0.0)
            val c = TravelSnapshot.change(s, false, emptyList(), null, if (index == 0) arr else arr + 1800, 3600)
            val t = if (index == 0) arr - 600 else arr + 1200
            val f = nl.haltewekker.travelcore.Change.frame(t, c, index + 1, false)!!
            val end = nl.haltewekker.travelcore.Trip.frame(t, index + 1, 3, null, TravelSnapshot.trip(s)!!, f)
            assertEquals("leg ${index + 1}: the planner's last arrival", lastArr.toLong(), end.end!!.at)
        }
        assertEquals("the change to the last ride carries its planner arrival", lastArr,
            TravelSnapshot.change(two.copy(trip = trip, index = 1), false, emptyList(), null, arr + 1800, 3600).planned.arrSched!!, 0.0)
    }

    /**
     * (travel S4, SPEC 4.10) The calls placed on the vehicle's road (from where you got on to your stop): each within
     * 150 m gets its metres along it, the ones off it (before you got on, after your stop) none; only on its own road.
     * The live flag goes with a live answer, never the copy saved on the phone.
     */
    @Test fun callsAlongTheRoad() {
        val road = listOf(GeoPoint(lat, lonAt(5400.0)), GeoPoint(lat, lonAt(6963.0)))
        val c = TravelSnapshot.calls("B1", busTrip(), false, t0)
        assertTrue(c.live)
        assertFalse(TravelSnapshot.calls("B1", busTrip(), true, null).live)
        val placed = TravelSnapshot.alongCalls(c, road, "B1")!!
        assertNull(placed.list[8].alongM)                              // 600 m before where you got on
        assertEquals(0.0, placed.list[9].alongM!!, 1.0)                // Hub H, where you got on
        assertEquals(1200.0, placed.list[11].alongM!!, 1.0)            // Stop S
        assertEquals(1563.0, placed.list[12].alongM!!, 1.0)            // Stop T, your stop
        assertNull(placed.list[13].alongM)                             // past your stop
        // another vehicle's road, or none: no metres
        assertNull(TravelSnapshot.alongCalls(c, road, "B2")!!.list[11].alongM)
        assertNull(TravelSnapshot.alongCalls(c, emptyList(), "B1")!!.list[11].alongM)
    }

    /**
     * (travel S4 review fix) Stops further off the road shape than 150 m (a bus station's bay, your stop on a side street):
     * your stop's call is the road's end (the road was cut there), Stop S its own place held between the calls around it;
     * a call 600 m off, past your stop or before where you got on still gets none. Before the fix your stop got none and
     * the core never had "you" (your own position on the vehicle).
     */
    @Test fun callsOffTheRoadShapeArePlacedBetweenTheirNeighbours() {
        val road = listOf(GeoPoint(lat, lonAt(5400.0)), GeoPoint(lat, lonAt(6963.0)))
        val north = 0.0027                                                          // about 300 m
        val t = busTrip()
        val off = t.copy(stops = t.stops.mapIndexed { i, st ->
            when (i) {
                10 -> st.copy(point = GeoPoint(lat + 0.0054, st.point.lon))         // Stop C10, 600 m off
                11 -> st.copy(point = GeoPoint(lat + north, st.point.lon))          // Stop S, 300 m off
                12 -> st.copy(point = GeoPoint(lat + north * 0.8, st.point.lon))    // Stop T, your stop, 240 m off
                else -> st
            }
        })
        val c = TravelSnapshot.calls("B1", off, false, t0)
        val mine = mine(t)
        assertEquals(12, mine)
        val placed = TravelSnapshot.alongCalls(c, road, "B1", mine)!!
        assertEquals(0.0, placed.list[9].alongM!!, 1.0)                // Hub H, where you got on (on the road)
        assertNull(placed.list[10].alongM)                             // 600 m off: none
        assertEquals(1200.0, placed.list[11].alongM!!, 1.0)            // Stop S, between Hub H and your stop
        assertEquals(1563.0, placed.list[12].alongM!!, 1.0)            // Stop T: the road's end
        assertNull(placed.list[13].alongM)                             // past your stop
        assertNull(placed.list[8].alongM)                              // before where you got on
        val unknownMine = TravelSnapshot.alongCalls(c, road, "B1", null)!!
        assertNull(unknownMine.list[12].alongM)                        // your stop not known: no end to hold it to
        assertNull(unknownMine.list[11].alongM)                        // nothing placed after Stop S
        // a stale index that is not at the road's end places nothing at the end
        assertNull(TravelSnapshot.alongCalls(c, road, "B1", 11)!!.list[12].alongM)
        // within 150 m nothing changes (as callsAlongTheRoad)
        assertEquals(TravelSnapshot.alongCalls(TravelSnapshot.calls("B1", t, false, t0), road, "B1"),
            TravelSnapshot.alongCalls(TravelSnapshot.calls("B1", t, false, t0), road, "B1", mine))
    }

    /** (travel S4) The vehicle's own GPS on its road: placed within 150 m, its fix time as asOf; never another vehicle's road. */
    @Test fun anchorOnTheRoad() {
        val road = listOf(GeoPoint(lat, lonAt(5400.0)), GeoPoint(lat, lonAt(6963.0)))
        val fix = nl.haltewekker.live.GPSFix(lat + 0.0005, lonAt(6000.0), null, t0 + 900)
        val a = TravelSnapshot.anchor("B1", fix, road, "B1")!!
        assertEquals("B1", a.owner)
        assertEquals(600.0, a.alongM!!, 1.0)
        assertEquals(t0 + 900, a.asOf!!, 0.0)
        assertNull(TravelSnapshot.anchor("B1", fix, road, "B2"))
        assertNull(TravelSnapshot.anchor("B1", null, road, "B1"))
        assertNull(TravelSnapshot.anchor("B1", fix.copy(lat = lat + 0.01), road, "B1"))   // 1.1 km off the road
    }

    /**
     * (travel S4, carried over from S3b change-22) The legs a Switch or Faster rewrote are kept with the ride's saved state
     * (`RideStore`'s JSON), so a restart of the service still tells the core "took another"; an older saved ride reads none.
     */
    @Test fun switchedLegsSurviveARestart() {
        val json = kotlinx.serialization.json.Json { ignoreUnknownKeys = true; encodeDefaults = true }
        val s = state().copy(switchedLegs = listOf(RideTick.switchedKey(1, "t9")))
        val back = json.decodeFromString(RideState.serializer(), json.encodeToString(RideState.serializer(), s))
        assertEquals(s.switchedLegs, back.switchedLegs)
        assertTrue(RideTick.switched(back.switchedLegs, 1, "t9"))
        val old = json.encodeToString(RideState.serializer(), state()).replace(Regex(",?\"switchedLegs\":\\[\\]"), "")
        assertFalse(old.contains("switchedLegs"))
        assertEquals(emptyList<String>(), json.decodeFromString(RideState.serializer(), old).switchedLegs)
    }
}
