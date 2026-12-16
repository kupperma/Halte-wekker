package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import nl.haltewekker.ride.DeadReckon
import nl.haltewekker.ride.RideThrift
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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

    /**
     * (review fix) The far tier's GPS every 25 s: the network is not asked again between two of its fixes (35 s, not
     * 15 s), only once one is late; the best (2 s) and the watch (1 s, 3 s) keep 15 s.
     */
    @Test fun networkQuietFollowsTheGpsPace() {
        for (ms in listOf(1_000L, 2_000L, 3_000L, 5_000L)) assertEquals("$ms", RideThrift.NET_QUIET, RideThrift.netQuiet(ms), 0.0)
        val far = RideThrift.netQuiet(nl.haltewekker.ride.RideGPS.intervalMs(true))
        assertEquals(35.0, far, 0.0)
        // a fix every 25 s: the network stays off from fix to fix
        for (age in listOf(0.0, 10.0, 24.0, 25.0, 30.0)) assertFalse("$age", RideThrift.networkWanted(gps = true, goodAge = age, near = false, quiet = far))
        assertTrue("one fix missed", RideThrift.networkWanted(gps = true, goodAge = 35.0, near = false, quiet = far))
        assertTrue("near the stop: always", RideThrift.networkWanted(gps = true, goodAge = 10.0, near = true, quiet = far))
    }

    /** (review fix) Every place the GPS listener goes also takes the network backup's own listener (the service's end too). */
    @Test fun networkListenerGoesWithTheGps() {
        val ride = SourceScan.code(java.io.File(nl.haltewekker.travelcore.TravelFiles.root, "android/app/src/main/java/nl/haltewekker/ride/RideService.kt").readText())
        val onDestroy = ride.substringAfter("override fun onDestroy()").substringBefore("super.onDestroy()")
        assertTrue(onDestroy.contains("netOff()"))
        // each removal of the GPS listener has netOff() within the next lines
        val lines = ride.lines()
        val sites = lines.indices.filter { lines[it].contains("removeUpdates(listener)") }
        assertTrue(sites.size >= 4)
        for (i in sites) assertTrue("line ${i + 1}", lines.subList(i, minOf(lines.size, i + 3)).any { it.contains("netOff()") })
    }

    /**
     * (second review) The network off as the GPS's backup always has its wait: a change of pace right after a good fix
     * (which drops the old wait) never leaves it off past `quiet` s after that fix. A small run of the service's backup:
     * a good fix, a pace change a second later, then no GPS (a train, a tunnel); the network is back at 15 s, not at the
     * next tick.
     */
    @Test fun networkBackupKeepsItsWait() {
        for (q in listOf(RideThrift.NET_QUIET, 35.0)) for (age in listOf(0.0, 1.0, 10.0, q - 0.5)) {
            assertFalse(RideThrift.networkWanted(gps = true, goodAge = age, near = false, quiet = q))
            assertEquals("$age", q - age, RideThrift.netWait(backup = true, on = false, goodAge = age, quiet = q)!!, 1e-9)
        }
        assertEquals(0.0, RideThrift.netWait(true, false, 40.0, RideThrift.NET_QUIET)!!, 0.0)
        assertNull("on already", RideThrift.netWait(true, true, 2.0, RideThrift.NET_QUIET))
        assertNull("not a backup (rough tiers, the watch's rough)", RideThrift.netWait(false, false, 2.0, RideThrift.NET_QUIET))
        assertNull("no good fix yet: on anyway", RideThrift.netWait(true, false, null, RideThrift.NET_QUIET))
        // the run: the service's applyNet with a wait it starts whenever netWait says, and a pace change that drops it
        var on = true; var waitUntil: Double? = null
        val good = 100.0
        fun apply(now: Double) {
            on = RideThrift.networkWanted(true, now - good, near = false)
            RideThrift.netWait(true, on, now - good, RideThrift.NET_QUIET)?.let { if (waitUntil == null) waitUntil = now + it }
        }
        apply(good)                                     // the good fix: off, the wait starts
        assertFalse(on)
        waitUntil = null; on = false; apply(good + 1)   // a change of pace a second later: netOff drops the wait, applyNet again
        var t = good + 1
        var backAt: Double? = null
        while (t < good + 60 && backAt == null) {
            if (waitUntil?.let { t >= it } == true) { waitUntil = null; apply(t); if (on) backAt = t }
            t += 0.25
        }
        assertEquals(good + RideThrift.NET_QUIET, backAt!!, 0.25)
        // the service: applyNet starts it (not only a good fix), and the wait asks applyNet again
        val ride = SourceScan.code(java.io.File(nl.haltewekker.travelcore.TravelFiles.root, "android/app/src/main/java/nl/haltewekker/ride/RideService.kt").readText())
        val applyNet = ride.substringAfter("private fun applyNet(now: Double)").substringBefore("private fun ")
        assertTrue(applyNet.contains("RideThrift.netWait(netBackup, netOn,") && applyNet.contains("startNetWait()"))
        val wait = ride.substringAfter("private fun startNetWait()").substringBefore("private fun ")
        assertTrue(wait.contains("applyNet(Iso.now())"))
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

    /**
     * On the best GPS the reckoning is never held back (never later than before); on a cheap tier it rests only while
     * `reckonMayPause` says its time rule could not ring.
     */
    @Test fun reckonsOnlyOnTheBest() {
        for (p in listOf(true, false)) assertTrue(RideThrift.reckons(roughGPS = false, reducedGPS = false, changeLowGPS = false, mayPause = p))
        for (r in listOf(true, false)) for (d in listOf(true, false)) for (c in listOf(true, false)) {
            if (r || d || c) {
                assertFalse("$r $d $c", RideThrift.reckons(r, d, c, mayPause = true))
                assertTrue("$r $d $c: it could ring, so it reckons", RideThrift.reckons(r, d, c, mayPause = false))
            }
        }
    }

    /**
     * (review fix) Wake by distance with your minutes at 7 or more, on the reduced tier (it holds until 6 minutes, by
     * distance only to your wake distance): the time rule could ring on a reckoned place, so it reckons there, as before.
     */
    @Test fun reckonsWhereItsTimeRuleCouldRing() {
        // a bus 6 km from the stop by your last good fix (1 minute old), 8 minutes to go: reach 7 min = 11.8 km
        assertFalse(RideThrift.reckonMayPause(480.0, 6000.0, 20.0, 60.0, 10.0, minutes = 7, isTrain = false))
        // the same 40 km away, an hour to go: it may rest
        assertTrue(RideThrift.reckonMayPause(3600.0, 40_000.0, 20.0, 20.0, 10.0, minutes = 7, isTrain = false))
        // within 10 minutes by the live time, or within your minutes (12) and a step: it reckons
        assertFalse(RideThrift.reckonMayPause(599.0, 90_000.0, 20.0, 20.0, 10.0, minutes = 2, isTrain = false))
        assertFalse(RideThrift.reckonMayPause(12 * 60.0 + 9, 90_000.0, 20.0, 20.0, 10.0, minutes = 12, isTrain = false))
        // anything not known: it reckons
        assertFalse(RideThrift.reckonMayPause(3600.0, null, 20.0, 20.0, 10.0, 2, false))
        assertFalse(RideThrift.reckonMayPause(3600.0, 40_000.0, null, 20.0, 10.0, 2, false))
        assertFalse(RideThrift.reckonMayPause(3600.0, 40_000.0, 20.0, null, 10.0, 2, false))
        assertFalse(RideThrift.reckonMayPause(Double.NaN, 40_000.0, 20.0, 20.0, 10.0, 2, false))
        // no live time: by the distance alone
        assertTrue(RideThrift.reckonMayPause(null, 40_000.0, 20.0, 20.0, 10.0, 2, false))
        // the fix ages: the nearest you can be comes nearer, and at last it reckons again
        assertFalse(RideThrift.reckonMayPause(null, 40_000.0, 20.0, 900.0, 10.0, 2, false))
    }

    /**
     * Never later than before, for both wake settings and every minutes value (learned extra minutes too): wherever it may
     * rest, a reckoned place anywhere you could be by then (the vehicle's own GPS, at up to the bound's speed, or the
     * reckoning's own pace, a step on, 1.5 km off the route's side) cannot ring by the time rule (`DeadReckon.decide`), by
     * any live time or speed. So the old build could not ring there either.
     */
    @Test fun reckonRestNeverLater() {
        var rested = 0
        for (train in listOf(false, true)) for (minutes in 1..15) for (by in nl.haltewekker.ride.WakeBy.values())
        for (d in listOf(2_000.0, 5_000.0, 9_000.0, 14_000.0, 20_000.0, 30_000.0, 45_000.0, 70_000.0, 120_000.0))
        for (acc in listOf(5.0, 60.0, 100.0)) for (age in listOf(0.0, 25.0, 120.0, 300.0, 900.0))
        for (s in listOf(null, 300.0, 600.0, 900.0, 1800.0, 3600.0)) for (own in listOf(-1.0, 20.0, 60.0)) {
            if (!RideThrift.reckonMayPause(s, d, acc, age, own, minutes, train)) continue
            rested++
            val top = maxOf(if (train) RideThrift.BOUND_TRAIN else RideThrift.BOUND_BUS, own)
            // the nearest a reckoned place can be: the fix's own error, the bound's speed over its age and two steps,
            // the route's side step (RouteLeft.OFF_ROUTE) and the timetable's 50 m
            val nearest = d - acc - top * (age + 2 * DeadReckon.EVERY) - nl.haltewekker.ride.RouteLeft.OFF_ROUTE - 50
            for (left in listOf(nearest, nearest + 500)) for (speed in listOf(4.0, 10.0, 28.0, 45.0, 85.0)) for (live in listOf(null, 60.0, 300.0)) {
                val i = nl.haltewekker.ride.WakeRule.Input(by = by, minutes = minutes, isTrain = train, metres = left, routeMetres = left,
                    wakeMetres = 1500.0, liveArrival = live?.let { 1000.0 + it }, liveAge = live?.let { 10.0 }, speed = speed,
                    fromStartMetres = 50_000.0, now = 1000.0)
                assertEquals("$train $minutes $by $d $acc $age $s $own $left $speed $live", null, DeadReckon.decide(i))
            }
        }
        assertTrue("it rests somewhere (the saving: far tiers with the usual minutes)", rested > 1000)
        // the usual setting (bus 2, train 3 min) on the far tier (more than the wake distance and 12 km or 18.7 km away,
        // a fix every 25 s): it rests
        assertTrue(RideThrift.reckonMayPause(1200.0, 15_000.0, 10.0, 25.0, 25.0, minutes = 2, isTrain = false))
        assertTrue(RideThrift.reckonMayPause(1200.0, 22_000.0, 10.0, 25.0, 40.0, minutes = 3, isTrain = true))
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
