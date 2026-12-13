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
}
