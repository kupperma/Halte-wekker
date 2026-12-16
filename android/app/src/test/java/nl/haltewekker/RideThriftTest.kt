package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import nl.haltewekker.ride.DeadReckon
import nl.haltewekker.ride.RideThrift
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** (0.23.1, power P2 item 1.6) Less waste on a ride (`RideThrift`). Made-up fixes near a made-up spot. */
class RideThriftTest {
    private fun fix(t: Double, north: Double, acc: Double = 10.0, speed: Double = -1.0) =
        Fix(t, GeoPoint(52.0 + north / 111_195.0, 5.0), acc, speed, -1.0)

    // MARK: miss-L1: no bus search while you stand

    @Test fun standingByGoodFixes() {
        assertFalse("no fixes: not known", RideThrift.standing(emptyList(), 1000.0))
        assertFalse("one good fix: not known", RideThrift.standing(listOf(fix(990.0, 0.0)), 1000.0))
        assertTrue("two still good fixes", RideThrift.standing(listOf(fix(900.0, 0.0), fix(995.0, 5.0)), 1000.0))
        assertTrue("walking (1.4 m/s) is not on board", RideThrift.standing(listOf(fix(900.0, 0.0), fix(1000.0, 140.0)), 1000.0))
        assertFalse("3 m/s by the track: moving", RideThrift.standing(listOf(fix(900.0, 0.0), fix(1000.0, 300.0)), 1000.0))
        assertFalse("the newest's own speed 3 m/s: moving", RideThrift.standing(listOf(fix(900.0, 0.0), fix(1000.0, 0.0, speed = 3.0)), 1000.0))
        assertTrue("2.5 m/s is still standing", RideThrift.standing(listOf(fix(900.0, 0.0), fix(1000.0, 0.0, speed = 2.5)), 1000.0))
        assertFalse("the newest fix rough (a train's 165 m): not known", RideThrift.standing(listOf(fix(900.0, 0.0), fix(950.0, 0.0), fix(1000.0, 0.0, acc = 165.0)), 1000.0))
        assertFalse("an unknown accuracy: not known", RideThrift.standing(listOf(fix(900.0, 0.0), fix(1000.0, 0.0, acc = -1.0)), 1000.0))
        // fixes older than 2 minutes don't count: a ride that moved 3 minutes ago and stands now is standing
        assertTrue(RideThrift.standing(listOf(fix(700.0, -2000.0), fix(900.0, 0.0), fix(1000.0, 1.0)), 1000.0))
        // a short stop at a red light within 2 minutes of moving: still moving by the track (the look runs)
        assertFalse(RideThrift.standing(listOf(fix(890.0, -600.0), fix(960.0, 0.0), fix(1000.0, 0.0)), 1000.0))
    }

    /** Only the standing looks go: moving like a vehicle, rough fixes or too few good ones look as before. */
    @Test fun looksAsBeforeUnlessStanding() {
        val still = listOf(fix(900.0, 0.0), fix(950.0, 0.0), fix(1000.0, 0.0))
        assertFalse(RideThrift.looks(false, still.size, still, 1000.0))
        assertTrue("moving like a vehicle", RideThrift.looks(true, still.size, still, 1000.0))
        assertTrue("moving like a vehicle with one fix", RideThrift.looks(true, 1, still.take(1), 1000.0))
        assertFalse("fewer than 3 fixes: no look, as before", RideThrift.looks(false, 2, still.take(2), 1000.0))
        val train = listOf(fix(900.0, 0.0, acc = 170.0), fix(950.0, 0.0, acc = 165.0), fix(1000.0, 0.0, acc = 180.0))
        assertTrue("a train's rough fixes: as before", RideThrift.looks(false, train.size, train, 1000.0))
        val bus = listOf(fix(940.0, 0.0), fix(970.0, 200.0), fix(1000.0, 400.0))
        assertTrue("on a bus by the good fixes", RideThrift.looks(false, bus.size, bus, 1000.0))
    }

    // MARK: and-gps-L5: the network only as the GPS's backup

    @Test fun networkAsBackup() {
        assertTrue("before the first good GPS fix", RideThrift.networkWanted(gps = true, goodAge = null, near = false))
        assertFalse("a good GPS fix 2 s ago", RideThrift.networkWanted(gps = true, goodAge = 2.0, near = false))
        assertFalse(RideThrift.networkWanted(gps = true, goodAge = 14.9, near = false))
        assertTrue("15 s without one", RideThrift.networkWanted(gps = true, goodAge = 15.0, near = false))
        assertTrue("no GPS chip: the network always", RideThrift.networkWanted(gps = false, goodAge = 1.0, near = false))
        assertEquals(DeadReckon.QUIET_AFTER, RideThrift.NET_QUIET, 0.0)
        assertTrue(RideThrift.goodGps(60.0)); assertFalse(RideThrift.goodGps(61.0)); assertFalse(RideThrift.goodGps(-1.0))
    }

    /** Near the stop (or awake), the network is never off: the wake's fixes come exactly as before. */
    @Test fun networkNearTheStopAsBefore() {
        for (age in listOf(null, 0.0, 1.0, 5.0, 14.0, 15.0, 600.0)) {
            assertTrue("$age", RideThrift.networkWanted(gps = true, goodAge = age, near = true))
            assertTrue("$age", RideThrift.networkWanted(gps = false, goodAge = age, near = true))
        }
        // RideNet.near holds within 10 minutes and within the wake distance (the time rule's reach in it) plus 5 km
        assertTrue(nl.haltewekker.ride.RideNet.near(599.0, 50_000.0, 2000.0, awake = false))
        assertTrue(nl.haltewekker.ride.RideNet.near(3600.0, 6900.0, 2000.0, awake = false))
        assertTrue(nl.haltewekker.ride.RideNet.near(3600.0, 50_000.0, 2000.0, awake = true))
        val trainReach = nl.haltewekker.ride.WakeRule.gpsWakeMetres(2000.0, nl.haltewekker.ride.WakeSettings(), isTrain = true)
        assertTrue(nl.haltewekker.ride.RideNet.near(3600.0, trainReach + 4900.0, trainReach, awake = false))
    }

    // MARK: and-gps-L8: no place-guessing in the cheap tiers

    /** On the best GPS the reckoning is never held back (never later than before); on a cheap tier it rests. */
    @Test fun reckonsOnlyOnTheBest() {
        assertTrue(RideThrift.reckons(roughGPS = false, reducedGPS = false, changeLowGPS = false))
        for (r in listOf(true, false)) for (d in listOf(true, false)) for (c in listOf(true, false)) {
            if (r || d || c) assertFalse("$r $d $c", RideThrift.reckons(r, d, c))
        }
    }

    // MARK: and-gps-L9: GPS off after the last stop

    @Test fun noOwnGpsAfterTheLastStop() {
        assertFalse(RideThrift.ownGps(finished = true))
        assertTrue(RideThrift.ownGps(finished = false))
        // a key of its own, not any ride or watch tier
        val keys = setOf(nl.haltewekker.ride.RideAccuracy.REDUCED_MS, nl.haltewekker.ride.GoGPS.ROUGH_MS, 1_000L, 2_000L, 3_000L,
            nl.haltewekker.ride.RideGPS.intervalMs(false), nl.haltewekker.ride.RideGPS.intervalMs(true))
        assertFalse(RideThrift.FINISHED_MS in keys)
    }

    /** A trip started in the last one's 90 s after its last stop asks its GPS at once (`begin`). */
    @Test fun newTripAfterTheLastStopAsksItsGps() {
        val ride = SourceScan.code(java.io.File(nl.haltewekker.travelcore.TravelFiles.root, "android/app/src/main/java/nl/haltewekker/ride/RideService.kt").readText())
        val begin = ride.substringAfter("private fun begin()").substringBefore("private fun ")
        assertTrue(begin.contains("intervalMs == RideThrift.FINISHED_MS && RideStore.state.value?.finished != true"))
    }
}
