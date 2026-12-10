package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.data.TransitParse
import nl.haltewekker.data.TripStop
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
        assertEquals("times", TravelSnapshot.how(VehicleSource.BY_TIMES))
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
}
