package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.TripStop
import nl.haltewekker.data.VehicleKind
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
                     how: String = "live", kind: String = "bus", line: String = "4", words: String? = null) = RideFrame(
        key = "k", legNo = legNo, legCount = 2, phase = RidePhase.RIDING, tz = 60, known = true, planned = true, boardIndex = 0,
        vehicle = VehicleFrame("v", line, kind, "Centraal", if (kind == "train") "Intercity" else "Bus $line", how, "ovapi"),
        to = ToFrame("Stop A", "A", "A", "a", calls, null, "A", false, cutAt),
        arrival = if (calls == Calls.NO) null else arrival, metres = 900, distanceText = "900 m", progress = 0.5, nextStop = null,
        lockTitle = "", dockTitle = "", kicker = "You’re on", words = words, showChange = false,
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

    private fun stop(n: String, t: Double, lat: Double = 52.0) = TripStop(n, GeoPoint(lat, 5.0), t, t)
    private val icStops = listOf(stop("Utrecht Centraal", 100.0, 52.09), stop("'s-Hertogenbosch", 200.0, 51.69), stop("Eindhoven Centraal", 300.0, 51.44))

    /**
     * (S1c review, high: K12, INV-01, INV-06) Friends and the live link send the frame's leg: its arrival and the page's
     * minutes late (0 "on time" only from a live time), and while it doesn't call at your stop no time and where it ends.
     */
    @Test fun shareIsTheFramesLeg() {
        val live = TravelScreens.share(Frame(1_000_000, null, ride(arrival = time(1_000_000, Source.LIVE, 0))), 0, null, emptyList())!!
        assertEquals(1_000_000.0, live.eta!!, 0.0)
        assertEquals(0, live.pageLate)                              // on time: live
        assertNull(live.endsAt)
        val lastLive0 = TravelScreens.share(Frame(1_000_000, null, ride(arrival = time(1_000_000, Source.LAST_LIVE, 0, stale = true))), 0, null, emptyList())!!
        assertNull(lastLive0.pageLate)                              // a last live time at 0: the page says nothing
        val timetable = TravelScreens.share(Frame(1_000_000, null, ride(arrival = time(1_000_000, Source.TIMETABLE, 0))), 0, null, emptyList())!!
        assertEquals(1_000_000.0, timetable.eta!!, 0.0)
        assertNull(timetable.pageLate)                              // never "on time" from a timetable
        val physics = TravelScreens.share(Frame(1_000_000, null, ride(arrival = time(1_000_000, Source.PHYSICS, null))), 0, null, emptyList())!!
        assertNull(physics.pageLate)
        val late = TravelScreens.share(Frame(1_000_000, null, ride(arrival = time(1_000_000, Source.LATE, 4))), 0, null, emptyList())!!
        assertEquals(4, late.pageLate)
        // no frame of this leg: nothing (never another leg's time)
        assertNull(TravelScreens.share(Frame(1_000_000, null, ride(legNo = 2)), 0, null, emptyList()))
        // the planned IC that doesn't call at your stop: no time, where it goes and its last stop's place
        val off = TravelScreens.share(Frame(1_000_000, null, ride(calls = Calls.NO, kind = "train", line = "IC")), 0, "Eindhoven Centraal", icStops)!!
        assertNull(off.eta)
        assertNull(off.pageLate)
        assertEquals("Eindhoven Centraal", off.endsAt)
        assertEquals(51.44, off.endPoint!!.lat, 0.0)
        // NS says it ends at 's-Hertogenbosch today: there, at its place
        val cut = TravelScreens.share(Frame(1_000_000, null, ride(calls = Calls.NO, cutAt = "'s-Hertogenbosch", kind = "train", line = "IC")), 0, "Eindhoven Centraal", icStops)!!
        assertEquals("'s-Hertogenbosch", cut.endsAt)
        assertEquals(51.69, cut.endPoint!!.lat, 0.0)
        // a cut stop not among its known stops: its name, no place
        val far = TravelScreens.share(Frame(1_000_000, null, ride(calls = Calls.NO, cutAt = "Tilburg", kind = "train", line = "IC")), 0, null, icStops)!!
        assertEquals("Tilburg", far.endsAt)
        assertNull(far.endPoint)
    }

    /** (S1c review, K15) The hero's count while it doesn't call at your stop goes to its own next call, never past NS's cut. */
    @Test fun ownNextStopsAtTheCut() {
        assertEquals("Eindhoven Centraal", TravelScreens.ownNext(icStops, null, 250.0)?.name)
        assertNull(TravelScreens.ownNext(icStops, "'s-Hertogenbosch", 250.0))     // past the last stop it reaches today
        val n = TravelScreens.ownNext(icStops, "'s-Hertogenbosch", 150.0)!!
        assertEquals("'s-Hertogenbosch", n.name)
        assertEquals(200.0, n.at, 0.0)
        assertEquals(100.0, n.before!!, 0.0)
    }

    /** (S1c review) The tab's footer for a cut says the frame's words, not "doesn't stop there". */
    @Test fun footerSaysTheCut() {
        val cut = ride(calls = Calls.NO, cutAt = "'s-Hertogenbosch", kind = "train", line = "IC", words = "This train ends at 's-Hertogenbosch today")
        assertEquals("This train ends at 's-Hertogenbosch today", TravelScreens.footer(cut, true, "Breda"))
        assertEquals("No change at Breda: this train doesn’t stop there",
            TravelScreens.footer(ride(calls = Calls.NO, kind = "train", line = "IC", words = "This train doesn’t stop at Breda"), true, "Breda"))
        assertNull(TravelScreens.footer(ride(), false, "Breda"))
        assertNull(TravelScreens.footer(null, false, "Breda"))
    }

    /** (S1c review) A planned tram or metro keeps its own pill (the frame knows trains and buses only); a bus instead is a bus. */
    @Test fun pillKindKeepsTramAndMetro() {
        assertEquals(VehicleKind.TRAM, TravelScreens.pillKind("bus", "1", VehicleKind.TRAM, "1"))
        assertEquals(VehicleKind.METRO, TravelScreens.pillKind("bus", "E", VehicleKind.METRO, "E"))
        assertEquals(VehicleKind.BUS, TravelScreens.pillKind("bus", "305", VehicleKind.TRAM, "1"))
        assertEquals(VehicleKind.BUS, TravelScreens.pillKind("replacementBus", "IC", VehicleKind.IC, "IC"))
        assertEquals(VehicleKind.BUS, TravelScreens.pillKind("bus", "305", VehicleKind.BUS, "305"))
        assertEquals(VehicleKind.TRAM, TravelScreens.pillKind(null, "1", VehicleKind.TRAM, "1"))
    }

    /**
     * (S1c review) The core says the one you're on doesn't stop at your stop while the old look doesn't (the planned train,
     * a cut): the panel shows, and its spinner turns only while a look runs, never as its resting state.
     */
    @Test fun offPanelSpinsOnlyWhileLooking() {
        assertEquals(TravelScreens.OffBody.TITLE_ONLY, TravelScreens.offBody(offer = false, looking = false, none = false))
        assertEquals(TravelScreens.OffBody.LOOKING, TravelScreens.offBody(offer = false, looking = true, none = false))
        assertEquals(TravelScreens.OffBody.NONE_FOUND, TravelScreens.offBody(offer = false, looking = false, none = true))
        assertEquals(TravelScreens.OffBody.OFFER, TravelScreens.offBody(offer = true, looking = true, none = true))
    }
}
