package nl.haltewekker

import nl.haltewekker.S5Trips.T0
import nl.haltewekker.S5Trips.ride
import nl.haltewekker.S5Trips.trip
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.travel.BoardAsk
import nl.haltewekker.travel.DockFresh
import nl.haltewekker.travel.DockLine
import nl.haltewekker.travel.DockLooks
import nl.haltewekker.travel.TripDock
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travelcore.Dock
import nl.haltewekker.travelcore.DockIn
import nl.haltewekker.travelcore.DockLook
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.Feed
import nl.haltewekker.travelcore.LogKind
import nl.haltewekker.travelcore.Origin
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import nl.haltewekker.travelcore.TakeIn
import nl.haltewekker.travelcore.UserIn
import nl.haltewekker.travelcore.Effect
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S6a, SPEC 3.4, 4.12) The host's half of the dock (`DockLooks`): the look's fixes, times and moving toward the
 * stop as the core reads them, and the dock bar and chosen page drawing the core's dock (`view`), with the plain watch
 * (never at the stop, late or gone) before the core's first word. One round trip through the core: a look at the stop
 * gives atStop, the ring at the departure and one `ride dock ·` line.
 */
class DockLooksTest {
    private val stop = GeoPoint(51.5, 5.5)
    private fun at(metresNorth: Double) = GeoPoint(stop.lat + metresNorth / 111_195.0, stop.lon)
    private fun withStop(r: nl.haltewekker.data.Ride) = r.copy(fromLat = stop.lat, fromLon = stop.lon)

    @Test fun keepsAndAges() {
        var hs = emptyList<DockLooks.Heard>()
        for (k in 0 until 30) hs = DockLooks.keep(hs, DockLooks.Heard(at(500.0 - k), 10.0, T0 + k))
        assertEquals(DockLooks.KEEP, hs.size)
        assertEquals(T0 + 29, hs.last().t, 0.0)
        hs = DockLooks.keep(hs, DockLooks.Heard(at(0.0), 10.0, T0 + 29 + DockLooks.KEEP_S + 1))
        assertEquals("older than KEEP_S before the newest: dropped", 1, hs.size)
        assertEquals("a non-finite fix is not kept", hs, DockLooks.keep(hs, DockLooks.Heard(at(0.0), 10.0, Double.NaN)))

        val f = DockLooks.fixes(listOf(DockLooks.Heard(at(100.0), -1.0, T0 - 30)), stop, T0)
        assertEquals(100.0, f[0].metres, 1.0)
        assertEquals("no accuracy given: never good", DockLooks.NO_ACC, f[0].acc, 0.0)
        assertEquals(30.0, f[0].age, 0.0)
        assertTrue("no stop: no fixes", DockLooks.fixes(listOf(DockLooks.Heard(at(1.0), 5.0, T0)), null, T0).isEmpty())
    }

    @Test fun bestAndToward() {
        val old = DockLooks.Heard(at(50.0), 10.0, T0 - 200)
        val rough = DockLooks.Heard(at(60.0), 250.0, T0 - 30)
        val good = DockLooks.Heard(at(70.0), 40.0, T0 - 50)
        assertEquals(good, DockLooks.best(listOf(old, rough, good), T0))
        assertEquals(rough, DockLooks.best(listOf(old, rough), T0))
        assertNull("only old ones: none (plan-16)", DockLooks.best(listOf(old), T0))

        val far = DockLooks.Heard(at(400.0), 20.0, T0 - 20)
        val near = DockLooks.Heard(at(380.0), 20.0, T0 - 5)
        assertTrue(DockLooks.toward(listOf(far, near), stop, T0))
        assertFalse("less than 15 m closer", DockLooks.toward(listOf(far, near.copy(p = at(390.0))), stop, T0))
        assertFalse("away from it", DockLooks.toward(listOf(near, far.copy(t = T0 - 1)), stop, T0))
        assertFalse("one fix", DockLooks.toward(listOf(near), stop, T0))
    }

    /**
     * (S6a review, K10) Watching asks GPS every 3 s, so a walker's two newest fixes are about 4 m apart: toward compares
     * the newest with the oldest usable one up to [DockLooks.TOWARD_S] before it, so walking up to the stop counts.
     */
    @Test fun towardAtWalkingPaceWithFixesEvery3s() {
        // 1.4 m/s toward the stop, a fix every 3 s, from 400 m: 4.2 m between neighbours
        val walk = (0..10).map { k -> DockLooks.Heard(at(400.0 - 1.4 * 3 * k), 10.0, T0 - 30 + 3.0 * k) }
        assertTrue("two neighbours are less than 15 m apart", Geo.metres(walk[9].p, stop) - Geo.metres(walk[10].p, stop) < DockLooks.TOWARD_M)
        assertTrue("walking up to it at 3 s fixes counts", DockLooks.toward(walk, stop, T0))
        assertFalse("only the two newest: not yet 15 m", DockLooks.toward(walk.takeLast(2), stop, T0))
        // standing at 200 m with GPS jitter of a few metres: never toward
        val stand = (0..10).map { k -> DockLooks.Heard(at(200.0 + if (k % 2 == 0) 3.0 else -3.0), 10.0, T0 - 30 + 3.0 * k) }
        assertFalse("standing with jitter", DockLooks.toward(stand, stop, T0))
        // walking away at 3 s fixes: never toward
        assertFalse("walking away", DockLooks.toward(walk.map { it.copy(t = 2 * T0 - it.t - 30) }, stop, T0))
        // a fix older than the window is not the one compared: 60 s ago 100 m further, the last 30 s standing still
        val old = DockLooks.Heard(at(320.0), 10.0, T0 - 60)
        val still = (0..10).map { k -> DockLooks.Heard(at(220.0), 10.0, T0 - 30 + 3.0 * k) }
        assertFalse("standing for the last 30 s", DockLooks.toward(listOf(old) + still, stop, T0))
    }

    /**
     * (S6a review blocker, K10, INV-26) No live time, past sched + 60, still 250 m away walking up: the core says may be
     * late but not at the stop. The dock bar and chosen page draw it as watching: "Walk to", the ring on the leave time,
     * never "I'm on the 5", "At <stop>" or the at-stop ring; at 90 m it is at the stop (the ask confirms it).
     */
    @Test fun mayBeLateOnTheWayIsWalkToNotAtTheStop() {
        val dep = T0 + 600
        val t = trip(withStop(ride("A", dep)))
        val s = State()
        TC.step(s, Event.User(UserIn(dep - 900, take = TakeIn("take", TripKeys.trip(t)), tz = 0)))
        fun look(now: Double, metres: Double) = TC.step(s, Event.Dock(DockIn(now, null, tz = 0, look = DockLook(
            fixes = DockLooks.fixes(listOf(DockLooks.Heard(at(metres), 15.0, now - 5)), stop, now), times = DockLooks.times(t, null),
            leaveAt = t.start, movingToward = true, canWalk = true))))
        look(dep - 60, 400.0)

        val r = look(dep + 90, 250.0)
        assertTrue(r.violations.toString(), r.violations.isEmpty())
        val f = r.frame.dock!!
        assertEquals(Dock.MAY_BE_LATE, f.state)
        assertEquals(false, f.atStop)
        assertEquals(DockLine.Primary.WALK.key, f.primary)
        assertEquals("the ring counts to leaving, not the departure", t.start.toLong(), f.ring!!.target)
        val v = DockLooks.view(t, false, f, riding = false, ended = false, now = dep + 90, departure = dep, canWalk = true)
        assertEquals("drawn as watching on the way", TripDock.State.WATCHING, v.state)
        assertTrue(v.late)
        assertFalse(v.atStop)
        assertEquals(DockLine.Primary.WALK, v.primary)
        assertEquals(t.start, v.ringTarget, 0.0)
        assertEquals("may be late, without 'At <stop>'", DockLooks.Late.ON_THE_WAY, DockLooks.lateWords(v))

        val r2 = look(dep + 150, 160.0)
        assertEquals(false, r2.frame.dock!!.atStop)
        assertEquals(DockLine.Primary.WALK.key, r2.frame.dock!!.primary)

        val r3 = look(dep + 210, 90.0)
        val g = r3.frame.dock!!
        assertEquals(Dock.MAY_BE_LATE, g.state)
        assertEquals(true, g.atStop)
        val w = DockLooks.view(t, false, g, riding = false, ended = false, now = dep + 210, departure = dep, canWalk = true)
        assertEquals(TripDock.State.AT_STOP, w.state)
        assertTrue(w.atStop)
        assertEquals("at the stop the ring counts to the departure", dep, w.ringTarget, 0.0)
        assertEquals(DockLooks.Late.AT_STOP, DockLooks.lateWords(w))
        assertTrue("never 'I'm on the 5' while on the way", listOf(r, r2).none { it.frame.dock!!.primary == DockLine.Primary.ON_IT.key })
    }

    @Test fun lateWordsByTheAtStopBit() {
        val base = DockLooks.View(TripDock.State.WATCHING, T0, late = false, cancelled = false, atStop = false, ask = BoardAsk.Prompt.NONE,
            primary = DockLine.Primary.WALK, needsLocation = false, ringTarget = T0, metres = 300.0, next = null, core = true)
        assertEquals(DockLooks.Late.NONE, DockLooks.lateWords(base))
        assertEquals(DockLooks.Late.ON_THE_WAY, DockLooks.lateWords(base.copy(late = true)))
        assertEquals(DockLooks.Late.AT_STOP, DockLooks.lateWords(base.copy(late = true, atStop = true, state = TripDock.State.AT_STOP)))
        assertEquals("the state alone is not at the stop", DockLooks.Late.ON_THE_WAY, DockLooks.lateWords(base.copy(late = true, state = TripDock.State.AT_STOP)))
        assertEquals(DockLooks.Late.NONE, DockLooks.lateWords(base.copy(late = true, state = TripDock.State.RIDING)))
    }

    @Test fun timesByFeed() {
        val t = trip(ride("A", T0 + 600, sched = T0 + 540))
        val l = DockFresh.Live(DockFresh.Seen(T0 + 660, live = true, cancelled = false), seenAt = T0 - 20, fed = T0 + 700, fedAt = T0 - 400)
        val ts = DockLooks.times(t, l)
        assertEquals(listOf(Feed.TRANSITOUS, Feed.OVAPI, Feed.PLAN), ts.map { it.source })
        assertEquals(T0 - 20, ts[0].asOf!!, 0.0)
        assertEquals("OVapi's own asOf: the core ages it (dock-6)", T0 - 400, ts[1].asOf!!, 0.0)
        assertEquals(Origin.PLANNED, ts[2].origin)
        assertTrue(ts.all { it.owner == "A" && it.stopKey == "S1" && it.scheduled == T0 + 540 })
        val timetable = DockLooks.times(t, DockFresh.Live(DockFresh.Seen(T0 + 540, live = false, cancelled = false), seenAt = T0))
        assertNull("not live: no age, the timetable", timetable[0].asOf)
        assertEquals(1, DockLooks.times(t, null).size)
    }

    @Test fun viewIsTheCoresDock() {
        val t = trip(withStop(ride("A", T0 + 600)))
        // before the core's first word: the plain watch, never at the stop, late or gone
        val plain = DockLooks.view(t, false, null, riding = false, ended = false, now = T0 + 900, departure = T0 + 600, canWalk = false)
        assertFalse(plain.core)
        assertEquals(TripDock.State.WATCHING, plain.state)
        assertFalse(plain.atStop || plain.late)
        assertEquals(BoardAsk.Prompt.NONE, plain.ask)

        // the core's dock: at the stop by the best fix, the ring at the departure, one ride dock line
        val s = State()
        TC.step(s, Event.User(UserIn(T0, take = TakeIn("take", TripKeys.trip(t)), tz = 0)))
        val hs = listOf(DockLooks.Heard(at(40.0), 15.0, T0 + 290))
        val look = DockLook(fixes = DockLooks.fixes(hs, stop, T0 + 300), times = DockLooks.times(t, null), leaveAt = t.start)
        val r = TC.step(s, Event.Dock(DockIn(T0 + 300, null, tz = 0, look = look)))
        val f = r.frame.dock!!
        assertEquals(Dock.AT_STOP, f.state)
        val v = DockLooks.view(t, false, f, riding = false, ended = false, now = T0 + 300, departure = T0 + 600, canWalk = false)
        assertTrue(v.core && v.atStop)
        assertEquals(TripDock.State.AT_STOP, v.state)
        assertEquals("the ring counts to the departure at the stop (dock-14)", T0 + 600, v.ringTarget, 0.0)
        assertEquals(DockLine.Primary.entries.single { it.key == f.primary }, v.primary)
        val lines = r.effects.filterIsInstance<Effect.Log>().filter { it.kind == LogKind.RIDE && it.line.startsWith("ride dock · ") }
        assertEquals(lines.toString(), 1, lines.size)
        // another docked trip's frame is not this one's
        val other = trip(withStop(ride("B", T0 + 1200)))
        assertFalse(DockLooks.view(other, false, f, riding = false, ended = false, now = T0 + 300, departure = T0 + 1200, canWalk = false).core)
        assertEquals(40.0, Geo.metres(at(40.0), stop), 0.5)
    }

    /**
     * (travel S6b fix, SPEC 4.7, INV-27) The home card's walk line for the docked trip is the core's own reading: 300 m
     * straight from the stop is 390 m over streets (x 1.3), at your learned 1.4 m/s a 5 min walk (4 on the straight line)
     * with 1 min spare, as Time to go says it; when to leave is the core's leaveAt counted at the card's own clock. Another
     * trip, or no leave clock: none (the card keeps the planner's line).
     */
    @Test fun walkLineIsTheCoresWalk() {
        val dep = T0 + 1800
        val t = trip(withStop(ride("A", dep)).copy(walkBefore = 6))
        val book = nl.haltewekker.travel.HabitBook(walks = List(6) { 1.4 })
        assertEquals(nl.haltewekker.travelcore.WalkIn(1.4, 6, 1.4), DockLooks.walkIn(book))
        val s = State()
        TC.step(s, Event.User(UserIn(T0, take = TakeIn("take", TripKeys.trip(t)), tz = 0)))
        val now = dep - 900
        val look = DockLook(fixes = DockLooks.fixes(listOf(DockLooks.Heard(at(300.0), 15.0, now - 5)), stop, now),
            times = DockLooks.times(t, null), leaveAt = t.start, walkBefore = 6, stop = "Stop A", what = "bus 5",
            walk = DockLooks.walkIn(book))
        val f = TC.step(s, Event.Dock(DockIn(now, null, tz = 0, look = look))).frame.dock!!
        assertTrue(f.metres.toString(), f.metres!! in 290L..310L)
        assertEquals("on the straight line alone it would read 4 min", 4,
            nl.haltewekker.ride.WalkPlan.shown(6, f.metres!!.toDouble(), 1.4, 6, 1.4).walk)
        assertEquals("saved 1 min: later 0, the planner's walk before the departure", (dep - 360).toLong(), f.leaveAt)
        assertEquals("5 min walk · leave in 6 min (1 min spare)", DockLooks.walkLine(t, f, book, dep - 720))
        assertEquals("counted at the card's clock", "5 min walk · leave now (1 min spare)", DockLooks.walkLine(t, f, book, dep - 380))
        assertEquals("Leave in 6 min", DockLooks.leaveWords(f.leaveAt!!.toDouble(), dep - 720))
        assertNull("another trip: the planner's line", DockLooks.walkLine(trip(withStop(ride("B", dep + 600))), f, book, now))
        assertNull("no leave clock: none", DockLooks.walkLine(t, f.copy(leaveAt = null), book, now))
    }
    /**
     * (travel S7, carried over from S6b, INV-27) The dock bar counts the core's leave time at its own ticking clock, as
     * the home card and the widget do: the frame's words were said at the frame's t (one dock event ago at most).
     */
    @Test fun barCountsTheLeaveTimeAtItsOwnClock() {
        val dep = T0 + 1800
        val t = trip(withStop(ride("A", dep)).copy(walkBefore = 6))
        val s = State()
        TC.step(s, Event.User(UserIn(T0, take = TakeIn("take", TripKeys.trip(t)), tz = 0)))
        val heardAt = dep - 900
        val look = DockLook(fixes = DockLooks.fixes(listOf(DockLooks.Heard(at(300.0), 15.0, heardAt - 5)), stop, heardAt),
            times = DockLooks.times(t, null), leaveAt = t.start, walkBefore = 6, stop = "Stop A", what = "bus 5")
        val f = TC.step(s, Event.Dock(DockIn(heardAt, null, tz = 0, look = look))).frame.dock!!
        val leave = f.leaveAt!!.toDouble()
        assertEquals(DockLooks.leaveWords(leave, heardAt), f.leaveWords)
        val later = leave - 100
        val v = DockLooks.view(t, false, f, riding = false, ended = false, now = later, departure = dep, canWalk = true)
        assertEquals("Leave in 2 min", v.leaveWords)
        assertEquals(DockLooks.leaveWords(leave, later), v.leaveWords)
        assertEquals("Leave now", DockLooks.view(t, false, f, riding = false, ended = false, now = leave - 20, departure = dep, canWalk = true).leaveWords)
    }
}
