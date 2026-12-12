package nl.haltewekker

import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.TripStop
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.ride.TravelScreens
import nl.haltewekker.travelcore.Calls
import nl.haltewekker.travelcore.Change
import nl.haltewekker.travelcore.ChangeFrame
import nl.haltewekker.travelcore.InsteadRow
import nl.haltewekker.travelcore.NextRideFrame
import nl.haltewekker.travelcore.TripFrame
import nl.haltewekker.travelcore.Feed
import nl.haltewekker.travelcore.Frame
import nl.haltewekker.travelcore.NextStopFrame
import nl.haltewekker.travelcore.RideFrame
import nl.haltewekker.travelcore.RowFrame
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
                     how: String = "live", kind: String = "bus", line: String = "4", words: String? = null,
                     stops: List<RowFrame>? = null, nextStop: NextStopFrame? = null) = RideFrame(
        key = "k", legNo = legNo, legCount = 2, phase = RidePhase.RIDING, tz = 60, known = true, planned = true, boardIndex = 0,
        vehicle = VehicleFrame("v", line, kind, "Centraal", if (kind == "train") "Intercity" else "Bus $line", how, "ovapi"),
        to = ToFrame("Stop A", "A", "A", "a", calls, null, "A", false, cutAt),
        arrival = if (calls == Calls.NO) null else arrival, metres = 900, distanceText = "900 m", progress = 0.5, nextStop = nextStop,
        lockTitle = "", dockTitle = "", kicker = "You’re on", words = words, showChange = false, stops = stops,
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

    private fun row(i: Int, n: String, state: String, at: Long?, m: Long? = null, lat: Double? = 52.0) = RowFrame(i, n, "k$i", lat, lat?.let { 5.0 }, state, at, m)

    /**
     * (S1c review, K15; travel S4) The hero's count while it doesn't call at your stop goes to its own next call by where
     * it is (the frame's rows), never past NS's cut.
     */
    @Test fun ownNextStopsAtTheCut() {
        val past = listOf(row(0, "Utrecht Centraal", "passed", 100), row(1, "'s-Hertogenbosch", "passed", 200), row(2, "Eindhoven Centraal", "next", 300))
        assertEquals("Eindhoven Centraal", TravelScreens.ownNextRow(ride(calls = Calls.NO, stops = past))?.name)
        assertNull(TravelScreens.ownNextRow(ride(calls = Calls.NO, cutAt = "'s-Hertogenbosch", stops = past)))     // past the last stop it reaches today
        val early = listOf(row(0, "Utrecht Centraal", "passed", 100), row(1, "'s-Hertogenbosch", "next", 200), row(2, "Eindhoven Centraal", "ahead", 300))
        val n = TravelScreens.ownNextRow(ride(calls = Calls.NO, cutAt = "'s-Hertogenbosch", stops = early))!!
        assertEquals("'s-Hertogenbosch", n.name)
        assertEquals(200.0, n.at, 0.0)
        assertEquals(100.0, n.before!!, 0.0)
        assertNull(TravelScreens.ownNextRow(ride(stops = early)))                  // it calls at your stop: no own count
        // its own calls still to come, its last one last, up to the cut; where it ends with its time there
        assertEquals(listOf("'s-Hertogenbosch", "Eindhoven Centraal"), TravelScreens.ownAhead(ride(calls = Calls.NO, stops = early))?.map { it.name })
        // all passed up to the cut: its last stop alone, never the stop past the cut
        assertEquals(listOf("'s-Hertogenbosch"), TravelScreens.ownAhead(ride(calls = Calls.NO, cutAt = "'s-Hertogenbosch", stops = past))?.map { it.name })
        assertNull(TravelScreens.ownAhead(ride(stops = early)))
        assertEquals("'s-Hertogenbosch" to 200.0, TravelScreens.ownEndRow(ride(calls = Calls.NO, cutAt = "'s-Hertogenbosch", stops = early), "Eindhoven Centraal"))
        assertEquals("Eindhoven Centraal" to 300.0, TravelScreens.ownEndRow(ride(calls = Calls.NO, stops = early), "Eindhoven Centraal"))
        assertNull(TravelScreens.ownEndRow(ride(stops = early), "Eindhoven Centraal"))
    }

    /**
     * (travel S4, ride-2, live-20, DoD) The stops still to come go by where the bus is: a late bus with no live times
     * keeps Stop C and Stop D although their times went by; without rows, the frame's next stop alone (never yours).
     */
    @Test fun aheadByWhereTheBusIs() {
        val rows = listOf(row(0, "Stop A", "passed", 1_000), row(1, "Stop B", "passed", 1_100), row(2, "Stop C", "next", 1_200),
            row(3, "Stop D", "ahead", 1_300), row(4, "Stop A", "yours", 1_400))
        val late = TravelScreens.ahead(ride(stops = rows))
        assertEquals(listOf("Stop C", "Stop D"), late.map { it.name })   // at 1_350 by the clock both would be gone
        assertEquals(1_200.0, late[0].at!!, 0.0)
        // (S4 review fix) the row you got on at is still to come while it is next, so the list starts where "Next:" (the
        // frame's next stop) says; once passed it is gone; the bar's dots never count it
        val before = listOf(row(0, "Stop A", "next", 1_000), row(1, "Stop B", "ahead", 1_100), row(2, "Stop C", "yours", 1_200))
        val f = ride(stops = before, nextStop = NextStopFrame("Stop A", 1_000))
        assertEquals(listOf("Stop A", "Stop B"), TravelScreens.ahead(f).map { it.name })
        assertEquals(f.nextStop!!.name, TravelScreens.ahead(f).first().name)
        assertEquals(listOf("Stop B"), TravelScreens.ahead(ride(stops = before.mapIndexed { i, x ->
            when (i) { 0 -> x.copy(state = "passed"); 1 -> x.copy(state = "next"); else -> x } })).map { it.name })
        assertEquals(listOf(0.5), TravelScreens.dots(ride(stops = before), 1_000.0, 1_200.0))
        assertEquals(1_000.0, TravelScreens.boardAt(ride(stops = before))!!, 0.0)
        // no rows: the frame's next stop, never your stop; nothing without a frame
        assertEquals(listOf("Stop B"), TravelScreens.ahead(ride(nextStop = NextStopFrame("Stop B", 1_100))).map { it.name })
        assertEquals(emptyList<String>(), TravelScreens.ahead(ride(nextStop = NextStopFrame("Stop A", 1_100))).map { it.name })
        assertEquals(emptyList<String>(), TravelScreens.ahead(null).map { it.name })
    }

    /** (travel S4, ride-12) The bar's dots: by road metres when known, else by time between the bar's ends; passed stops none. */
    @Test fun dotsByRoadThenTime() {
        val byRoad = listOf(row(0, "A", "passed", 0, 0), row(1, "B", "passed", 100, 1_000), row(2, "C", "next", 200, 3_000),
            row(3, "D", "ahead", 300, 6_000), row(4, "E", "yours", 1_000, 10_000))
        assertEquals(listOf(0.3, 0.6), TravelScreens.dots(ride(stops = byRoad), 0.0, 1_000.0))
        val byTime = byRoad.map { it.copy(m = null) }
        assertEquals(listOf(0.2, 0.3), TravelScreens.dots(ride(stops = byTime), 0.0, 1_000.0))
        assertEquals(emptyList<Double>(), TravelScreens.dots(null, 0.0, 1_000.0))
    }

    /** (travel S4) The long run among the stops still to come by where the vehicle is: "Tilburg → Breda · no stops · 14 min". */
    @Test fun longRunByPosition() {
        val rows = listOf(row(0, "Eindhoven Centraal", "passed", 0), row(1, "Tilburg", "next", 600), row(2, "Breda", "yours", 1_440))
        val r = TravelScreens.longRun(ride(stops = rows), "Breda", 0.0, 1_440.0, 300.0)!!
        assertEquals("Tilburg → Breda · no stops · 14 min", nl.haltewekker.ride.RideStops.runWords(r))
        // the train runs late without live times: Tilburg's time went by but it hasn't got there; the run still starts there
        val late = TravelScreens.longRun(ride(stops = rows), "Breda", 0.0, 1_440.0, 700.0)!!
        assertEquals("Tilburg", late.from)
        assertEquals(14, late.minutes)
        assertNull(TravelScreens.longRun(ride(stops = rows.take(2) + row(2, "Breda", "yours", 900)), "Breda", 0.0, 900.0, 300.0))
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

    // ------------------------------------------------------------------ S3a: the next ride, its words and the one trip end

    private fun change(call: String = Change.PENDING, show: Boolean = true, dep: TimeView? = time(1_001_200, Source.LIVE, 2)) = ChangeFrame(
        3600, 1, 2, 1_000_960, NextRideFrame("T9a|1001080|stop:b", "9", "bus", "bus 9", "Stop B", dep, null, false),
        call == Change.PENDING, call, if (call == Change.MISSED) Change.OUTSIDE else null, show,
        if (call == Change.MISSED) listOf(InsteadRow("T8a|1001500|stop:b", "8", "bus", "bus 8", "Stop B", time(1_001_500, Source.TIMETABLE, null), null))
        else emptyList(), 120)

    /** (S3a, SPEC 4.8) The panel and the notification: the guide's words while pending, the core's once missed, none hidden. */
    @Test fun changeWordsByTheFrame() {
        val pending = Frame(1_000_000, null, ride(), change = change())
        assertEquals(TravelScreens.ChangeWords(null, "Change: 4 min"), TravelScreens.changeWords(pending, null, "Change: 4 min"))
        val c = change(call = Change.MISSED)
        val missed = TravelScreens.changeWords(Frame(1_000_000, null, ride(), change = c), "the guide's miss", "Change: 4 min")
        assertEquals(TravelScreens.ChangeWords(Change.missedWords(c), null), missed)
        assertTrue(missed.miss!!.startsWith("No bus 9 soon · take bus 8 at "))
        val hidden = Frame(1_000_000, null, ride(), change = change(show = false))
        assertEquals(TravelScreens.ChangeWords(null, null), TravelScreens.changeWords(hidden, null, "Change: 4 min"))
        // no change section yet: S1b's rule (the ride frame's showChange); no ride frame: the guide's as they are
        assertEquals(TravelScreens.ChangeWords(null, null), TravelScreens.changeWords(Frame(1_000_000, null, ride()), null, "Change: 4 min"))
        assertEquals(TravelScreens.ChangeWords("m", "l"), TravelScreens.changeWords(Frame(1_000_000, null, null), "m", "l"))
    }

    /**
     * (travel S3b, SPEC 4.8) By the call: a counted one has the guide's line and no miss; one that offers a ride instead
     * (missed, cancelled, maybe) is the miss in the core's words; look out and made the line in the core's words.
     */
    @Test fun changeWordsByTheCall() {
        fun f(call: String) = Frame(1_000_000, null, ride(), change = change(call = call).copy(call = call))
        assertEquals(TravelScreens.ChangeWords(null, "Tight change"), TravelScreens.changeWords(f(Change.TIGHT), "a stale miss", "Tight change"))
        assertEquals(TravelScreens.ChangeWords("The bus 9 is cancelled", null), TravelScreens.changeWords(f(Change.CANCELLED), null, "4 min to change"))
        assertEquals(TravelScreens.ChangeWords("May have missed the bus 9", null), TravelScreens.changeWords(f(Change.MAYBE), null, "4 min to change"))
        assertEquals(TravelScreens.ChangeWords(null, "The bus 9 should be leaving now · look out for it"),
            TravelScreens.changeWords(f(Change.LOOK_OUT), null, "4 min to change"))
        assertEquals(TravelScreens.ChangeWords(null, "On the bus 9"), TravelScreens.changeWords(f(Change.MADE), "a stale miss", "4 min to change"))
        // a cancelled next ride: no departure, struck, "cancelled"
        val d = TravelScreens.nextDep(f(Change.CANCELLED))!!
        assertNull(d.at); assertTrue(d.cancelled); assertEquals("cancelled", d.shown!!.label)
        assertFalse(TravelScreens.nextDep(f(Change.PENDING))!!.cancelled)
    }

    /** (S3a, INV-13, change-14) The tabs, friends and the live link count down to the frame's next ride, pending only. */
    @Test fun nextDepFromTheFrame() {
        val d = TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change()))!!
        assertEquals(1, d.leg)
        assertEquals(1_001_200.0, d.at!!, 0.0)
        assertEquals(1_001_080.0, d.scheduled!!, 0.0)
        assertTrue(d.live)
        assertEquals(2, d.late)
        assertFalse(TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change(dep = time(1_001_080, Source.TIMETABLE, null))))!!.live)
        assertNull(TravelScreens.nextDep(Frame(1_000_000, null, ride())))
        assertNull("no change shown: none", TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change(show = false))))
    }

    /**
     * (S3a review, medium) A missed next ride (F16: the last 306 of the day gone, the plan's next run tomorrow) shows no
     * departure on the tab, the live page or the live link: the reader gets the leg with no time, never falls back to the
     * plan's, and the tab says "missed".
     */
    @Test fun missedNextRideHasNoDeparture() {
        val m = TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change(call = Change.MISSED)))!!
        assertEquals(1, m.leg)
        assertNull(m.at)
        assertNull(m.late)
        assertFalse(m.live)
        val tab = nl.haltewekker.ride.RideTabs.LegIn(false, "306", "Bus 306", "Stop B", "Stop C", dep = m.at, schedDep = m.scheduled,
            live = m.live, shown = m.shown)
        assertEquals("missed" to nl.haltewekker.ride.RideTabs.Tone.MUTED, nl.haltewekker.ride.RideTabs.state(tab, 1, 0))
        assertEquals("–", nl.haltewekker.ride.RideTabs.tabs(listOf(tab, tab), 0, 0, { "x" })[1].at)
    }

    /**
     * (S3a review, low) The board's times at a change are lent (last live, no age of their own): the next tab never says
     * "on time" for one, and the live link sends no 0 from it; a lent delay still shows as +N. A live time says "on time".
     */
    @Test fun lentNextDepartureNeverLooksLive() {
        fun time(at: Long, source: Source, delay: Int?, stale: Boolean = false) =
            this.time(at, source, delay, stale).copy(label = nl.haltewekker.travelcore.Time.label(source, delay))
        fun tab(d: TravelScreens.NextDep) = nl.haltewekker.ride.RideTabs.state(nl.haltewekker.ride.RideTabs.LegIn(false, "1", "Bus 1", "Stop B",
            "Stop C", dep = d.at, schedDep = d.scheduled, live = d.live, shown = d.shown), 1, 0)
        val lent = TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change(dep = time(1_001_080, Source.LAST_LIVE, 0, stale = true))))!!
        assertNull("no 0 from a lent time", lent.late)
        assertEquals("last known", tab(lent).first)
        val lentLate = TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change(dep = time(1_001_260, Source.LAST_LIVE, 3, stale = true))))!!
        assertEquals(3, lentLate.late)
        assertEquals("+3", tab(lentLate).first)
        val live = TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change(dep = time(1_001_080, Source.LIVE, 0))))!!
        assertEquals(0, live.late)
        assertEquals("on time" to nl.haltewekker.ride.RideTabs.Tone.OK, tab(live))
    }

    /** (S3a review, medium) "Walk there" at the change leaves when the frame's change says, never at the plan's time. */
    @Test fun walkThereLeavesByTheFrame() {
        val nx = nl.haltewekker.data.Ride("T9a", "9", "9", false, 1_001_080.0, 1_001_080.0, 1_002_000.0, 1_002_000.0, "Stop B", "stop:b", "Stop C",
            fromLat = 51.65, fromLon = 5.40)
        val d = TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change()))
        assertEquals(1_001_200.0, nl.haltewekker.ui.screens.changeWalk(nx, d, 1)!!.leaves!!, 0.0)
        val gone = TravelScreens.nextDep(Frame(1_000_000, null, ride(), change = change(call = Change.MISSED)))
        assertNull("missed: no time, not the plan's", nl.haltewekker.ui.screens.changeWalk(nx, gone, 1)!!.leaves)
        assertNull("another leg's change: none", nl.haltewekker.ui.screens.changeWalk(nx, d, 2)!!.leaves)
        assertNull(nl.haltewekker.ui.screens.changeWalk(nx.copy(fromLat = null), d, 1))
    }

    /** (S3a, INV-36) The trip end, door kind, only with a frame of the leg you're on; the walk in whole minutes. */
    @Test fun doorEndFromTheFrame() {
        val f = Frame(1_000_000, null, ride(legNo = 2), trip = TripFrame(time(1_002_000, Source.LIVE, 2), 1_002_420, 420, 1))
        assertEquals(1_002_420.0, TravelScreens.doorEnd(f, 1)!!, 0.0)
        assertNull(TravelScreens.doorEnd(f, 0))
        assertNull(TravelScreens.doorEnd(f.copy(trip = TripFrame(null, null, 420, 1)), 1))
        assertEquals(7, TravelScreens.walkAfterMin(f))
        assertEquals(0, TravelScreens.walkAfterMin(f.copy(trip = null)))
    }
}
