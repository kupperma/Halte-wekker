package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import nl.haltewekker.ride.ChangeWait
import nl.haltewekker.ride.GoGPS
import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (0.23.3, power wave P4, carry-over from P3; Android only, as D12 / D18) The change's own rough wait (0.10.9) gets the
 * first stop's quiet-network guard (`GoGPS.changeStep`): rough only on a network whose fixes can show a move; a network
 * that stays quiet holds the best GPS 5 minutes, doubling; without a network provider the best. It only adds GPS.
 * Made-up places and times only.
 */
class ChangeQuietTest {
    private val t0 = 200_000.0
    private val good = Fix(t0, GeoPoint(52.0, 5.0), 30.0, -1.0, -1.0)

    @Test fun roughOnlyOnANetworkThatCanTell() {
        // stood 3 minutes at the change, the next one 10 minutes off: the change's wait; heard 10 s ago: rough
        assertTrue(ChangeWait.low(200.0, 600.0, moving = false, inVehicle = false))
        assertTrue(GoGPS.trusted(good, 10.0, network = true))
        var st = GoGPS.changeStep(false, GoGPS.Hold(), low = true, network = true, trusted = true, now = t0)
        assertTrue(st.rough); assertFalse(st.untrusted)
        // no network provider: the best (it used to be the GPS chip once a minute every 300 m)
        assertFalse(GoGPS.changeStep(false, GoGPS.Hold(), low = true, network = false, trusted = true, now = t0).rough)
        // the network stays quiet (nothing heard for 41 s): the best, held 5 minutes
        assertFalse(GoGPS.trusted(good, 41.0, network = true))
        st = GoGPS.changeStep(true, st.hold, low = true, network = true, trusted = false, now = t0 + 60)
        assertFalse(st.rough); assertTrue(st.untrusted)
        assertEquals(t0 + 60 + GoGPS.HOLD, st.hold.until!!, 0.0)
        // heard again, still held: the best until the hold ends, then rough again
        assertFalse(GoGPS.changeStep(false, st.hold, low = true, network = true, trusted = true, now = t0 + 200).rough)
        assertTrue(GoGPS.changeStep(false, st.hold, low = true, network = true, trusted = true, now = t0 + 60 + GoGPS.HOLD).rough)
        // a second quiet stretch holds 10 minutes, then 20, at most 30
        val two = GoGPS.changeStep(true, st.hold, low = true, network = true, trusted = false, now = t0 + 1000)
        assertEquals(t0 + 1000 + 2 * GoGPS.HOLD, two.hold.until!!, 0.0)
        val three = GoGPS.changeStep(true, two.hold, low = true, network = true, trusted = false, now = t0 + 2000)
        assertEquals(t0 + 2000 + 4 * GoGPS.HOLD, three.hold.until!!, 0.0)
        val four = GoGPS.changeStep(true, three.hold, low = true, network = true, trusted = false, now = t0 + 4000)
        assertEquals(t0 + 4000 + GoGPS.HOLD_MOST, four.hold.until!!, 0.0)
        // a rough cell fix (200 m or worse) is not trusted
        assertFalse(GoGPS.trusted(Fix(t0, GeoPoint(52.0, 5.0), 600.0, -1.0, -1.0), 5.0, network = true))
    }

    /** Not the change's wait (moving, near the next one's time, in a vehicle): the best at once, and no hold counted. */
    @Test fun notWaitingIsTheBest() {
        assertFalse(ChangeWait.low(200.0, 120.0, moving = false, inVehicle = false))       // 2 minutes to go
        assertFalse(ChangeWait.low(200.0, 600.0, moving = true, inVehicle = false))
        assertFalse(ChangeWait.low(100.0, 600.0, moving = false, inVehicle = false))       // not stood 3 minutes yet
        val no = GoGPS.changeStep(true, GoGPS.Hold(), low = false, network = true, trusted = false, now = t0)
        assertFalse(no.rough); assertFalse(no.untrusted); assertEquals(0, no.hold.fails)
    }

    /** Only adds GPS: never rough where the change's wait (`ChangeWait.low`) says the best, whatever the network. */
    @Test fun onlyAddsGps() {
        val holds = listOf(GoGPS.Hold(), GoGPS.Hold(1, t0 + 100), GoGPS.Hold(3, t0 - 5))
        for (was in listOf(false, true)) for (h in holds) for (net in listOf(false, true)) for (tr in listOf(false, true)) {
            assertFalse(GoGPS.changeStep(was, h, low = false, network = net, trusted = tr, now = t0).rough)
            val s = GoGPS.changeStep(was, h, low = true, network = net, trusted = tr, now = t0)
            if (s.rough) assertTrue(net && tr && !h.held(t0))
        }
    }

    @Test fun logLines() {
        assertEquals("gps · waiting at a change: network location every 20 s until 3 min before the next one", GoGPS.changeLine(true))
        assertEquals("gps · the best again at the change", GoGPS.changeLine(false))
    }

    /** The host: the change's wait asks the network every 20 s with no filter (`ROUGH_MS`), through the guard; the long
     *  ride's own rough tier (`REDUCED_MS`, 300 m) is unchanged. */
    @Test fun hostAsksThroughTheGuard() {
        val text = TravelFiles.repo("android/app/src/main/java/nl/haltewekker/ride/RideService.kt").readText()
        val b = SourceScan.body(text, "private fun gpsTier\\(") ?: throw AssertionError("no gpsTier")
        assertTrue(b.contains("GoGPS.changeStep(wasLow = atChange && cur.changeLowGPS"))
        assertTrue(b.contains("val changeLow = atChange && changeStep.rough"))
        assertTrue(b.contains("requestLocation(if (reduced) RideAccuracy.REDUCED_MS else if (changeLow || firstLow) GoGPS.ROUGH_MS else RideGPS.intervalMs(far))"))
        assertFalse(b.contains("reduced || changeLow"))
    }
}
