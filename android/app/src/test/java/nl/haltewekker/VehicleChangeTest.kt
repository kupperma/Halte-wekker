package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.ride.Phase
import nl.haltewekker.ride.RideState
import nl.haltewekker.ride.VehicleChange
import nl.haltewekker.ride.VehicleSource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (U1, SPEC 7.3, ride-3) A vehicle change in `RideService.setVehicle`: when another trip owns the leg's wake inputs
 * after it, the old one's own times go (`VehicleChange.real`, `.cleared`); finding the planned ride, or the same one
 * again, keeps them. The service's own fields (`wakeLive`, `wakeRoute`, `etaStops`, `etaTripReset`) are pinned in
 * `setVehicle` by `HostGrepTest.vehicleChangeLetsGo`. A synthetic day and neutral stops only.
 */
class VehicleChangeTest {
    private val t0 = 1_797_000_000.0

    /** Made-up points (no real place): Hub H, Stop B and Stop C. */
    private val hubH = GeoPoint(0.010, 0.010)
    private val stopB = GeoPoint(0.020, 0.020)
    private val stopC = GeoPoint(0.030, 0.030)

    /** Leg 1: the planned 306 (trip P) from Stop A to Hub H; leg 2: the planned 1 (trip N) from Hub H to Stop B. */
    private val leg1 = Ride("P", "306", "306", false, t0, t0, t0 + 1800, t0 + 1800, "Stop A", "a", "Hub H", toLat = hubH.lat, toLon = hubH.lon)
    private val leg2 = Ride("N", "1", "1", false, t0 + 2400, t0 + 2400, t0 + 3000, t0 + 3000, "Hub H", "h", "Stop B",
        fromLat = hubH.lat, fromLon = hubH.lon, toLat = stopB.lat, toLon = stopB.lon)

    /** On leg `index` with `vehicle` (null: none yet), and the times of the trip the wake inputs were asked for. */
    private fun riding(vehicle: String?, index: Int = 0, rides: List<Ride> = listOf(leg1, leg2)) = RideState(
        trip = DoorTrip(rides, t0, t0 + 3300), destination = "Stop B", index = index, phase = Phase.SLEEPING,
        startedAt = t0, legStart = t0, wakeKm = listOf(2.0, 2.0), vehicleTripId = vehicle, vehicleLine = vehicle?.let { "306" },
        vehicleSource = if (vehicle == null) VehicleSource.NONE else VehicleSource.BY_GPS,
        eta = t0 + 1740, nextStop = "Stop C", delayMin = 2, shownEta = t0 + 1740, distance = 6000.0)

    @Test fun ownerIsTheVehicleElseThePlannedRide() {
        assertEquals("P", VehicleChange.owner(riding(null)))
        assertEquals("Q", VehicleChange.owner(riding("Q")))
        assertEquals("N", VehicleChange.owner(riding(null, index = 1)))
        assertNull(VehicleChange.owner(riding(null, index = 2)))
    }

    @Test fun realOnlyWhenAnotherTripOwnsTheWake() {
        // ride-3: no vehicle yet (the planned 306's times asked), a 158 found: the 306's times are not the 158's
        assertTrue(VehicleChange.real(riding(null), "Q"))
        // the planned ride itself found: its own times stay
        assertFalse(VehicleChange.real(riding(null), "P"))
        // the same one again (a hand pick of the one it had, a switch back to it)
        assertFalse(VehicleChange.real(riding("Q"), "Q"))
        // another one picked, chosen or switched to
        assertTrue(VehicleChange.real(riding("Q"), "R"))
        assertTrue(VehicleChange.real(riding("Q"), "P"))
        // "Pick again" (none): the found one's times aren't the planned ride's
        assertTrue(VehicleChange.real(riding("Q"), null))
        assertFalse(VehicleChange.real(riding("P"), null))
        // the leg's end (the state already on the next leg, the old vehicle still on it): another trip, unless it is the
        // next leg's own (staying on)
        assertTrue(VehicleChange.real(riding("Q", index = 1), null))
        assertFalse(VehicleChange.real(riding("N", index = 1), null))
        // a ride started on what was found (a new state: no vehicle, the planned first leg)
        assertTrue(VehicleChange.real(riding(null), "Q"))
    }

    @Test fun answerOnlyForTheLegAndVehicleItWasAskedFor() {
        // asked for the planned 306 (no vehicle yet) on leg 1, for Hub H, still so: written
        assertTrue(VehicleChange.answerFor(riding(null), "P", 0, hubH))
        // the planned 306 found while asked: still its own answer
        assertTrue(VehicleChange.answerFor(riding("P"), "P", 0, hubH))
        // a 158 found, picked or switched to while the 306's answer was on its way: not written (its calls neither)
        assertFalse(VehicleChange.answerFor(riding("Q"), "P", 0, hubH))
        assertFalse(VehicleChange.answerFor(riding(null), "Q", 0, hubH))
        // the leg ended while asked: the old leg's answer is not the next leg's
        assertFalse(VehicleChange.answerFor(riding(null, index = 1), "P", 0, hubH))
        assertFalse(VehicleChange.answerFor(riding("P", index = 1), "P", 0, hubH))
        // the ride ended, or no leg when asked
        assertFalse(VehicleChange.answerFor(null, "P", 0, hubH))
        assertFalse(VehicleChange.answerFor(riding(null), "P", null, hubH))
    }

    /**
     * Review low (U1U8): the tick asks the 306 for Hub H, the change stop; meanwhile stay-on finds it goes on to Stop B
     * (`applyStay`: one leg to Stop B, the wake inputs cleared). The same leg and the same vehicle, but the answer is
     * the skipped stop's: its road, live arrival and eta are not written. The last stop moved (`moveLastStop`, the
     * home stop) is the same case on the last leg.
     */
    @Test fun answerNotForAStopThatMovedWhileAsked() {
        val stayed = listOf(leg1.copy(toStop = "Stop B", toLat = stopB.lat, toLon = stopB.lon, arrival = t0 + 3000))
        assertFalse(VehicleChange.answerFor(riding("P", rides = stayed), "P", 0, hubH))
        assertFalse(VehicleChange.answerFor(riding(null, rides = stayed), "P", 0, hubH))
        // the answer asked for the new stop is the leg's own
        assertTrue(VehicleChange.answerFor(riding("P", rides = stayed), "P", 0, stopB))
        // on the last leg the stop moved to Stop C while the 1's answer for Stop B was on its way
        val moved = listOf(leg1, leg2.copy(toStop = "Stop C", toLat = stopC.lat, toLon = stopC.lon))
        assertTrue(VehicleChange.answerFor(riding(null, index = 1), "N", 1, stopB))
        assertFalse(VehicleChange.answerFor(riding(null, index = 1, rides = moved), "N", 1, stopB))
        // a rewrite that keeps the leg's stop (the board stop, a later leg): the answer is still the leg's own
        val boardMoved = listOf(leg1.copy(fromStop = "Stop A2", fromId = "a2"), leg2.copy(departure = t0 + 2700))
        assertTrue(VehicleChange.answerFor(riding("P", rides = boardMoved), "P", 0, hubH))
    }

    @Test fun clearedDropsOnlyTheOldTimes() {
        val s = riding("Q")
        val c = VehicleChange.cleared(s)
        assertNull(c.eta)
        assertNull(c.nextStop)
        assertNull(c.delayMin)
        // nothing else: the plan's time is the leg's again, the alarm's distance and the shown time stay as they were
        assertEquals(s.copy(eta = null, nextStop = null, delayMin = null), c)
        assertEquals(leg1.arrival, c.legArrival)
        assertEquals(s.wakeKm, c.wakeKm)
        assertEquals(s.shownEta, c.shownEta)
        assertEquals(s.vehicleTripId, c.vehicleTripId)
    }
}
