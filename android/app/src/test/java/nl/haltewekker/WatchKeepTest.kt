package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import nl.haltewekker.ride.WatchKeep
import nl.haltewekker.ride.WatchTrace
import nl.haltewekker.ride.WatchKeep.Event
import nl.haltewekker.ride.WatchKeep.State
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** (0.21.3, iOS 0.54.3 `WatchKeepTests`) closing the sheet with a trip docked keeps watching; ×, clear, start, end, time-out stop it. */
class WatchKeepTest {
    private fun run(vararg es: Event): Pair<State, List<String>> {
        var s = State()
        val off = ArrayList<String>()
        for (e in es) { val (n, why) = WatchKeep.step(s, e); s = n; why?.let(off::add) }
        return s to off
    }

    @Test fun dockedSheetClosedKeepsWatching() {
        val (s, off) = run(Event.DOCK, Event.CLOSE, Event.LOOK, Event.CLOSE)
        assertTrue(s.watching); assertTrue(s.docked); assertTrue(off.isEmpty())
    }

    @Test fun onlyLookedClosedStops() {
        val (s, off) = run(Event.LOOK, Event.CLOSE)
        assertFalse(s.watching); assertEquals(listOf("closed"), off)
    }

    @Test fun theStopsOnlyThese() {
        for (e in listOf(Event.CROSS, Event.CLEAR, Event.START, Event.END, Event.TIME_OUT)) {
            val (s, off) = run(Event.DOCK, Event.CLOSE, e)
            assertFalse(e.name, s.watching); assertFalse(e.name, s.docked); assertEquals(e.name, listOf(e.why), off)
        }
        assertEquals("dock cleared", Event.CROSS.why)
        assertEquals("the trip started", Event.START.why)
    }

    @Test fun nothingWatchedNothingSaid() {
        assertNull(WatchKeep.step(State(), Event.CLOSE).second)
        assertNull(WatchKeep.step(State(), Event.CROSS).second)
    }

    @Test fun closeStops() {
        assertFalse(WatchKeep.closeStops(docked = true))
        assertTrue(WatchKeep.closeStops(docked = false))
    }

    @Test fun endedUnseen() {
        // newest first: 3 December's 158, the log just ends while it watched
        val cut = listOf(1200.0 to "wait · moving 0 m/s 0 s · no candidates · held by standing", 60.0 to "wait · watching on · its look", 0.0 to "wait · watching off · closed")
        assertEquals(1200.0, WatchTrace.endedUnseen(cut)!!, 0.0)
        assertNull(WatchTrace.endedUnseen(listOf(1300.0 to "wait · watching off · the trip started") + cut))
        assertNull(WatchTrace.endedUnseen(listOf(1300.0 to "start · hand · no vehicle yet") + cut))
        assertNull(WatchTrace.endedUnseen(listOf(1300.0 to WatchTrace.unseenLine("19:20")) + cut))
        assertNull(WatchTrace.endedUnseen(emptyList()))
    }

    @Test fun gpsWords() {
        val f = { t: Double -> Fix(t, GeoPoint(51.6, 5.3), 8.0, 4.2, 0.0) }
        assertEquals("gps 2 in 30 s, newest 2 s ±8 m, 4 m/s", WatchTrace.gpsWords(listOf(f(50.0), f(98.0), f(10.0)), 100.0))
        assertEquals("gps none in 30 s", WatchTrace.gpsWords(listOf(f(10.0)), 100.0))
    }
}
