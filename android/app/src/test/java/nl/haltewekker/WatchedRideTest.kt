package nl.haltewekker

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.travel.DockFresh
import nl.haltewekker.travel.DockFreshLoop
import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft
import nl.haltewekker.travel.WatchedRide
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S1a, SPEC 4.4) The watched ride on Android: `WatchedRide.input` builds each look for the core from the
 * request's ways and the service's own live departures (`WaitStore.live`, asked by `DockFreshLoop` in `RideService`,
 * so with the phone locked too); `WatchedRide.again` is Watch again (dock-7). Host tests of dock-6 and dock-7
 * (docs/travel/tc-claims.json `hostTests`).
 */
class WatchedRideTest {
    private val a = 1_797_000_000.0
    private val stop = GeoPoint(51.4416, 5.4697)
    /** 40 m north of the stop. */
    private val near = WatchedRide.Fix(GeoPoint(stop.lat + 40 / 110_540.0, stop.lon), 0.0)
    private val far = WatchedRide.Fix(GeoPoint(stop.lat + 1500 / 110_540.0, stop.lon), 0.0)

    private fun way(tripId: String, scheduled: Double, live: Double? = null) = DoorTrip(
        listOf(Ride(tripId = tripId, line = "305", name = "305", isTrain = false, departure = live ?: scheduled, scheduledDeparture = scheduled,
            arrival = scheduled + 900, scheduledArrival = scheduled + 900, fromStop = "Stop", fromId = "stop:a", toStop = "School",
            live = live != null, fromLat = stop.lat, fromLon = stop.lon)),
        scheduled - 300, scheduled + 1200)

    /** Looks every 60 s from `from` to `to` through one State; the times of the stopWatching effects. */
    private fun stops(from: Double, to: Double, look: (Double) -> nl.haltewekker.travelcore.WatchIn): List<Double> {
        val s = State()
        val out = mutableListOf<Double>()
        var t = from
        while (t <= to) {
            if (TC.step(s, Event.Watch(look(t))).effects.any { it is Effect.StopWatching }) out += t
            t += 60
        }
        return out
    }

    /**
     * dock-6 (keeps dock-4), Android with the phone locked: the bus is 25 min late by its own trip's answer, which the
     * service asked (no UI). The anchor is that live time and DockHold holds while you wait 40 m away: no stop at the old
     * rule's 20 minutes. Without the live time it would stop there (it has left by the timetable).
     */
    @Test fun lateBusLockedKeepsAnchor() {
        assertEquals(40.0, Geo.metres(near.p, stop), 0.5)
        val w = way("T305a", a)
        val key = WatchedRide.key(w)
        assertEquals("T305a|1797000000", key)
        val live = mapOf(key to DockFresh.Live(seen = DockFresh.Seen(a + 1500, live = true, cancelled = false), seenAt = a + 60))
        val look = WatchedRide.input(listOf(w), live, near, a + 1200, 3600, watching = true, idle = true, movedMax = 40.0)
        assertEquals(key, look.dockedKey)
        assertEquals("305·305a", look.line)
        assertEquals(a + 1500, look.anchor!!, 0.0)
        assertEquals(DueLeft.Verdict.TO_COME, look.verdict)
        assertEquals(DockHold.Why.WAITING, look.hold)
        assertEquals(emptyList<Double>(), stops(a, a + 1560) { WatchedRide.input(listOf(w), live, near, it, 3600, true, true, 40.0) })
        // OVapi's trip updates alone (no answer of its own trip) do the same
        val fed = mapOf(key to DockFresh.Live(fed = a + 1500, fedAt = a + 60))
        assertEquals(a + 1500, WatchedRide.input(listOf(w), fed, near, a + 1200, 3600, true, true, 40.0).anchor!!, 0.0)
        // no live time at all: it has left by the timetable 20 minutes ago, nothing holds it
        assertEquals(listOf(a + 1200), stops(a, a + 1560) { WatchedRide.input(listOf(w), emptyMap(), near, it, 3600, true, true, 40.0) })
        // the live key is the timetable's: a new live time keeps it (Ride.id would change)
        assertEquals(key, WatchedRide.key(way("T305a", a, live = a + 1500)))
    }

    /** dock-6: no live time for run A; the watched way is the first not left (run B), so the anchor follows it. */
    @Test fun nextWayWhenFirstLeft() {
        val ways = listOf(way("T305a", a), way("T305b", a + 1800))
        val before = WatchedRide.input(ways, emptyMap(), near, a + 60, 3600, true, true, 40.0)
        assertEquals("T305a|1797000000", before.dockedKey)
        assertEquals(DueLeft.Verdict.TO_COME, before.verdict)
        val after = WatchedRide.input(ways, emptyMap(), near, a + 420, 3600, true, true, 40.0)
        assertEquals("T305b|1797001800", after.dockedKey)
        assertEquals(a + 1800, after.anchor!!, 0.0)
        // all left: the last
        assertEquals("T305b|1797001800", WatchedRide.watched(ways, emptyMap(), near, a + 3000)?.let(WatchedRide::key))
        val none = WatchedRide.input(emptyList(), emptyMap(), near, a, 3600, true, true, 0.0)
        assertNull(none.dockedKey)
        assertNull(none.anchor)
        assertFalse(nl.haltewekker.travelcore.Watch.mayStop(none))
    }

    /**
     * dock-6 after Take next (S1a review): Take next and Watch again build the request as [next, …, departed], so the
     * departed run is last. Once the later run C has also left, the watched way is C (it left last), not the list's
     * last (the departed run A, 30 minutes older): a late C with no live time keeps the watching to C + 20 min.
     */
    @Test fun takeNextOrderKeepsLatest() {
        val c = way("T305c", a + 1800)
        val gone = way("T305a", a)
        val ways = listOf(c, gone)
        assertEquals("C has left (no live time, past its grace)", DueLeft.Verdict.LEFT,
            DockHold.verdict(WatchedRide.hold(c, null, near, a + 2100)))
        assertEquals("T305c|1797001800", WatchedRide.watched(ways, emptyMap(), near, a + 2100)?.let(WatchedRide::key))
        assertEquals(a + 1800, WatchedRide.input(ways, emptyMap(), near, a + 2100, 3600, true, true, 40.0).anchor!!, 0.0)
        // the stop comes at C + 20 min (the first look then), never at a + 2100 (the departed run's clock)
        assertEquals(listOf(a + 3000), stops(a, a + 3600) { WatchedRide.input(ways, emptyMap(), near, it, 3600, true, true, 40.0) })
        // a later live time on the departed run makes it the one that left last
        val late = mapOf(WatchedRide.key(gone) to DockFresh.Live(seen = DockFresh.Seen(a + 2400, live = true, cancelled = false)))
        assertEquals("T305a|1797000000", WatchedRide.watched(ways, late, near, a + 2500)?.let(WatchedRide::key))
        // equal anchors: the later in the list (the SPEC's "the last" for a list in departure order)
        val twin = way("T306a", a + 1800)
        assertEquals("T306a|1797001800", WatchedRide.watched(listOf(gone, c, twin), emptyMap(), near, a + 3000)?.let(WatchedRide::key))
    }

    /**
     * Watch again with no next way (S1a review): the departed trip is docked again with the same key. The watching that
     * ended forgot its stops (a look with watching off, `RideService.stopWatch`/`startWatch`), so the new watching stops
     * again at its first look, as on main, instead of keeping GPS on for up to 3 hours.
     */
    @Test fun sameKeyWatchedAgainStopsAgain() {
        val gone = way("T305a", a)
        assertEquals("no next: the docked one", gone, WatchedRide.again(gone, emptyMap(), near, a + 1500, null))
        val s = State()
        fun look(t: Double, watching: Boolean) = TC.step(s, Event.Watch(
            if (watching) WatchedRide.input(listOf(gone), emptyMap(), near, t, 3600, true, true, 40.0)
            else WatchedRide.input(emptyList(), emptyMap(), null, t, 3600, watching = false, idle = false, movedMax = 0.0)
        )).effects.filterIsInstance<Effect.StopWatching>().size
        assertEquals("the first watching stops at a + 20 min", 1, look(a + 1200, true))
        assertEquals("once", 0, look(a + 1206, true))
        assertEquals("it ends (stopWatch)", 0, look(a + 1207, false))
        assertEquals("Watch again: it begins (startWatch)", 0, look(a + 1500, false))
        assertEquals("and stops again at its first look", 1, look(a + 1506, true))
        assertEquals("once", 0, look(a + 1512, true))
    }

    /**
     * A sheet or Plan closed (`TripDockStore.rewatch`, S1a review): while the watching runs the docked trip stays, also
     * when DockHold calls it left (a late bus with no live time stays the one a ride boarded by its route starts on);
     * with no watching running, as Watch again.
     */
    @Test fun rewatchKeepsDockedWhileWatching() {
        val gone = way("T305a", a)
        val next = way("T305b", a + 1800)
        assertEquals(gone, WatchedRide.rewatch(gone, emptyMap(), near, a + 360, next, watching = true))
        assertEquals(gone, WatchedRide.rewatch(gone, emptyMap(), far, a + 1260, next, watching = true))
        assertEquals(next, WatchedRide.rewatch(gone, emptyMap(), far, a + 1260, next, watching = false))
        assertEquals(gone, WatchedRide.rewatch(gone, emptyMap(), far, a + 1260, null, watching = false))
        // the watching itself already follows the next run while the docked one has left
        assertEquals("T305b|1797001800", WatchedRide.input(listOf(gone, next), emptyMap(), near, a + 360, 3600, true, true, 40.0).dockedKey)
    }

    /** dock-7: Watch again after the watching stopped on a departed run docks the dock's next one, never the departed one. */
    @Test fun watchAgainDocksNext() {
        val gone = way("T305a", a)
        val next = way("T305b", a + 1800)
        assertEquals(next, WatchedRide.again(gone, emptyMap(), far, a + 1260, next))
        assertEquals("no next: the docked one", gone, WatchedRide.again(gone, emptyMap(), far, a + 1260, null))
        assertEquals("still to come: the docked one", gone, WatchedRide.again(gone, emptyMap(), far, a - 120, next))
        val late = mapOf(WatchedRide.key(gone) to DockFresh.Live(seen = DockFresh.Seen(a + 1500, live = true, cancelled = false)))
        assertEquals("late by its live time: the docked one", gone, WatchedRide.again(gone, late, far, a + 1260, next))
        // the first look after Watch again does not stop again
        assertEquals(emptyList<Double>(), stops(a + 1260, a + 1620) { WatchedRide.input(listOf(next), emptyMap(), far, it, 3600, true, true, 0.0) })
    }

    /** The service's asks for the watched way (the dock's gates, moved from `rememberDockDue`): at most once a minute. */
    @Test fun freshLoopGates() {
        assertFalse("too early", DockFreshLoop.due(null, a, a, a - DockFresh.ASK_BEFORE - 1))
        assertTrue(DockFreshLoop.due(null, a, a, a - 600))
        assertFalse("once a minute", DockFreshLoop.due(a - 630, a, a, a - 600))
        assertTrue(DockFreshLoop.due(a - 660, a, a, a - 600))
        assertFalse("long gone", DockFreshLoop.due(null, a, a, a + DueLeft.GRACE + DueLeft.PASS_GRACE + 1))
        assertTrue("a bus with no live time near its time", DockFreshLoop.fedDue(null, false, false, false, a, null, a - 300))
        assertFalse("a train", DockFreshLoop.fedDue(null, true, false, false, a, null, a - 300))
        assertFalse("once a minute", DockFreshLoop.fedDue(a - 330, false, false, false, a, null, a - 300))
        assertTrue("OVapi has it later", DockFreshLoop.fedDue(null, false, true, false, a, a + 900, a + 600))
        assertFalse("…until just after that", DockFreshLoop.fedDue(null, false, true, false, a, a + 900, a + 961))
        assertTrue(WatchedRide.cancelled(way("T305a", a), DockFresh.Live(seen = DockFresh.Seen(null, false, true))))
        // the service's line for each ask (SPEC Appendix B), local clock text from the phone's offset
        assertEquals("ride dock · fresh 305·0001 16:05 live", nl.haltewekker.travelcore.Log.fresh("305·0001", a + 1500, 3600, false, true))
        assertEquals("ride dock · fresh 305·0001 15:40 timetable", nl.haltewekker.travelcore.Log.fresh("305·0001", a, 3600, false, false))
        assertEquals("ride dock · fresh 305·0001 15:40 cancelled", nl.haltewekker.travelcore.Log.fresh("305·0001", a, 3600, true, true))
        assertFalse(WatchedRide.cancelled(way("T305a", a), null))
    }
}
