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
import nl.haltewekker.ride.TravelSnapshot
import nl.haltewekker.ride.VehicleSource
import nl.haltewekker.travelcore.Calls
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
        distance = metres, legStartMetres = 40_000.0, lastFixAt = t0 + 1020)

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
        assertEquals("hand", TravelSnapshot.how(VehicleSource.BY_HAND))
        assertEquals("the iOS word (SPEC 3.3)", "timetable", TravelSnapshot.how(VehicleSource.BY_TIMES))
        assertEquals("gps", TravelSnapshot.how(VehicleSource.BY_GPS))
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
        wakeKm = listOf(0.8), vehicleTripId = vehicle, vehicleLine = line, vehicleSource = VehicleSource.BY_GPS,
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
}
