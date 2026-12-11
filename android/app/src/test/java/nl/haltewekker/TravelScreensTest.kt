package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.TripStop
import nl.haltewekker.ride.TravelScreens
import nl.haltewekker.travelcore.Calls
import nl.haltewekker.travelcore.Feed
import nl.haltewekker.travelcore.Frame
import nl.haltewekker.travelcore.RideFrame
import nl.haltewekker.travelcore.RidePhase
import nl.haltewekker.travelcore.Source
import nl.haltewekker.travelcore.TimeView
import nl.haltewekker.travelcore.ToFrame
import nl.haltewekker.travelcore.VehicleFrame
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S1c, SPEC 4.5, INV-01) What the ride screen, its tabs and friends' Wait for me read of the frame
 * (`TravelScreens`): only a frame of the leg you're on, no time while it doesn't call at your stop, and the vehicle's own
 * calls cut where NS says it ends today.
 */
class TravelScreensTest {
    private fun time(at: Long, source: Source, delay: Int?, stale: Boolean = false) =
        TimeView(at, at - 60L * (delay ?: 0), source, Feed.OVAPI, at - 30, 30, source == Source.LIVE, stale, delay, "")

    private fun ride(legNo: Int = 1, calls: Calls = Calls.YES, cutAt: String? = null, arrival: TimeView? = time(1_000_000, Source.LIVE, 3),
                     how: String = "live", kind: String = "bus", line: String = "4") = RideFrame(
        key = "k", legNo = legNo, legCount = 2, phase = RidePhase.RIDING, tz = 60, known = true, planned = true, boardIndex = 0,
        vehicle = VehicleFrame("v", line, kind, "Centraal", if (kind == "train") "Intercity" else "Bus $line", how, "ovapi"),
        to = ToFrame("Stop A", "A", "A", "a", calls, null, "A", false, cutAt),
        arrival = if (calls == Calls.NO) null else arrival, metres = 900, distanceText = "900 m", progress = 0.5, nextStop = null,
        lockTitle = "", dockTitle = "", kicker = "You’re on", words = null, showChange = false,
    )

    @Test fun onlyTheLegYoureOn() {
        val f = Frame(1_000_000, null, ride(legNo = 2))
        assertNull(TravelScreens.ride(f, 0))
        assertEquals(2, TravelScreens.ride(f, 1)?.legNo)
        assertNull(TravelScreens.friendsAt(f, 0))
        assertEquals(1_000_000.0, TravelScreens.friendsAt(f, 1)!!, 0.0)
        assertNull(TravelScreens.ride(Frame(1_000_000, null, null), 0))
    }

    @Test fun noTimeWhileItDoesntCallThere() {
        val f = Frame(1_000_000, null, ride(calls = Calls.NO))
        assertTrue(TravelScreens.notCalling(f.ride))
        assertNull(TravelScreens.friendsAt(f, 0))
        assertFalse(TravelScreens.shown(f.ride!!, 999_000.0).calling)
    }

    @Test fun shownDelayAsTheTab() {
        val s = TravelScreens.shown(ride(arrival = time(1_000_000, Source.LIVE, 3)), 999_000.0)
        assertEquals(3, s.delay)
        assertTrue(s.calling)
        assertNull(TravelScreens.shown(ride(arrival = time(1_000_000, Source.TIMETABLE, null)), 999_000.0).delay)
    }

    @Test fun ownCallsCutWhereItEndsToday() {
        fun stop(n: String, t: Double) = TripStop(n, GeoPoint(52.0, 5.0), t, t)
        val stops = listOf(stop("Utrecht Centraal", 1.0), stop("'s-Hertogenbosch", 2.0), stop("Eindhoven Centraal", 3.0))
        assertEquals(2, TravelScreens.ownCalls(stops, "'s-Hertogenbosch").size)
        assertEquals(3, TravelScreens.ownCalls(stops, null).size)
        assertEquals(3, TravelScreens.ownCalls(stops, "Nowhere").size)
        val cut = ride(calls = Calls.NO, cutAt = "'s-Hertogenbosch", kind = "train", line = "IC")
        assertEquals("'s-Hertogenbosch" to 2.0, TravelScreens.ownEnd(cut, "Eindhoven Centraal", stops))
        assertNull(TravelScreens.ownEnd(ride(), "Eindhoven Centraal", stops))
        assertEquals("Eindhoven Centraal", TravelScreens.ownEnd(ride(calls = Calls.NO), "Eindhoven Centraal", stops)?.first)
    }

    @Test fun howWordsByTheFramesOwnKind() {
        assertEquals("On bus 4, by its live times.", TravelScreens.howWords(ride()))
        assertEquals("On IC (you said so).", TravelScreens.howWords(ride(how = "hand", kind = "train", line = "IC")))
        assertEquals("Found you on bus 4.", TravelScreens.howWords(ride(how = "gps")))
        assertEquals("bus", TravelScreens.kindWord(ride(kind = "bus"), legIsTrain = true))
        assertEquals("train", TravelScreens.kindWord(null, legIsTrain = true))
    }
}
