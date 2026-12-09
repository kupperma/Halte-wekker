package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.RideBar
import nl.haltewekker.ride.RideEta
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.23, iOS 0.54.21 `RideEtaVectorTests`) the time at your stop reconciled with the distance left; 8 December's 305. */
class RideEtaTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/ride-eta-vectors.json", "../docs/ride-eta-vectors.json", "docs/ride-eta-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean ?: false
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content

    @Test fun constants() {
        val want = mapOf("busFloor" to RideEta.BUS_FLOOR, "trainFloor" to RideEta.TRAIN_FLOOR, "busCap" to RideEta.BUS_CAP, "trainCap" to RideEta.TRAIN_CAP,
            "cityMetres" to RideEta.CITY_METRES, "busCity" to RideEta.BUS_CITY, "trainCity" to RideEta.TRAIN_CITY, "busDwell" to RideEta.BUS_DWELL,
            "trainDwell" to RideEta.TRAIN_DWELL, "atStop" to RideEta.AT_STOP, "arrivingMetres" to RideEta.ARRIVING_METRES, "showFrom" to RideEta.SHOW_FROM,
            "showUntil" to RideEta.SHOW_UNTIL, "deadBand" to RideEta.DEAD_BAND, "speedWindow" to RideEta.SPEED_WINDOW, "movingFrom" to RideEta.MOVING_FROM,
            "speedMinMoving" to RideEta.SPEED_MIN_MOVING)
        for ((k, x) in want) assertEquals(k, v.dn(k)!!, x, 1e-9)
    }

    @Test fun soonest() {
        for (e in v["soonest"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.s("name"), c.dn("want")!!, RideEta.soonest(c.dn("remaining")!!, c.dn("speed"), c.dn("stopsLeft")!!.toInt(), c.b("isTrain")), 1e-4)
        }
    }

    /** 8 December: predicted 10:09, now 10:10, 4.2 km left, 23 km/h → about 10:17–10:20, not 0 min. */
    @Test fun field() {
        val c = v["field"]!!.jsonObject
        val now = c.dn("now")!!
        val s = RideEta.soonest(c.dn("remaining")!!, c.dn("speed"), c.dn("stopsLeft")!!.toInt(), false)
        val st = RideEta.Steady()
        val got = st.update(c.dn("predicted"), now + s)!!
        assertEquals(c.dn("want")!!, got, 1e-3)
        assertTrue(got >= c.dn("wantAtLeast")!! && got <= c.dn("wantAtMost")!!)
        assertTrue(st.overrides)
        val cd = RideBar.countdown(got, 4200.0, now)!!
        assertEquals("min", cd.unit)
        assertNotEquals("0", cd.value)
    }

    @Test fun speed() {
        for (e in v["speed"]!!.jsonArray) {
            val c = e.jsonObject
            val samples = c["samples"]!!.jsonArray.map { val o = it.jsonObject; RideEta.Sample(o.dn("t")!!, o.dn("remaining")!!) }
            val got = RideEta.speed(samples, c.dn("now")!!)
            val w = c.dn("want")
            if (w == null) assertNull(c.s("name"), got) else assertEquals(c.s("name"), w, got!!, 1e-6)
        }
    }

    @Test fun steady() {
        for (e in v["steady"]!!.jsonArray) {
            val c = e.jsonObject
            val st = RideEta.Steady()
            val want = c["want"]!!.jsonArray
            c["steps"]!!.jsonArray.forEachIndexed { k, x ->
                val o = x.jsonObject
                val got = st.update(o.dn("predicted"), o.dn("soonest"))
                val w = want[k].takeIf { it !is JsonNull }?.jsonPrimitive?.double
                assertEquals("${c.s("name")} step $k", w, got)
            }
        }
    }

    @Test fun progress() {
        for (e in v["progress"]!!.jsonArray) {
            val c = e.jsonObject
            val got = RideEta.progress(c.dn("remaining"), c.dn("total"))
            val w = c.dn("want")
            if (w == null) assertNull(got) else assertEquals(w, got!!, 1e-9)
        }
    }

    @Test fun countdown() {
        for (e in v["countdown"]!!.jsonArray) {
            val c = e.jsonObject
            val got = RideBar.countdown(c.dn("eta"), c.dn("metres"), c.dn("now")!!)
            val w = c["want"]?.takeIf { it !is JsonNull }?.jsonObject
            if (w == null) assertNull(c.s("name"), got) else assertEquals(c.s("name"), RideBar.Countdown(w.s("value")!!, w.s("unit")!!), got)
        }
    }

    // (0.21.27, iOS 0.54.25) the order of trust: 9 December's 158 ("+11 · There at 09:44" by the floor; the bus said 09:35)

    @Test fun trustConstants() {
        val want = mapOf("busImpossible" to RideEta.BUS_IMPOSSIBLE, "trainImpossible" to RideEta.TRAIN_IMPOSSIBLE, "lateFrom" to RideEta.LATE_FROM,
            "backSlack" to RideEta.BACK_SLACK, "crossGap" to RideEta.CROSS_GAP, "lookFresh" to RideEta.LOOK_FRESH, "ovEvery" to RideEta.OV_EVERY,
            "ovFresh" to RideEta.OV_FRESH)
        for ((k, x) in want) assertEquals(k, v.dn(k)!!, x, 1e-9)
    }

    @Test fun impossible() {
        for (e in v["impossible"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.toString(), c.b("want"), RideEta.impossible(c.dn("eta")!!, c.dn("now")!!, c.dn("remaining"), c.b("isTrain")))
        }
    }

    @Test fun trust() {
        for (e in v["trust"]!!.jsonArray) {
            val c = e.jsonObject
            val name = c.s("name") ?: ""
            val tr = RideEta.Trust()
            val steps = c["steps"]!!.jsonArray
            val want = c["want"]!!.jsonArray
            assertEquals(name, steps.size, want.size)
            for ((k, se) in steps.withIndex()) {
                val st = se.jsonObject
                val got = tr.update(st.dn("now")!!, st.dn("live"), st.dn("scheduled"), st.dn("late"), st.dn("remaining"), st.dn("speed"),
                    st.dn("stopsLeft")!!.toInt(), st.b("isTrain"))
                val w = want[k]
                if (w is JsonNull) { assertNull("$name step $k", got); continue }
                val wo = w.jsonObject
                val p = got!!
                assertEquals("$name step $k", wo.dn("eta")!!, p.eta, 1e-3)
                assertEquals("$name step $k", wo.s("source"), p.source.raw)
                assertEquals("$name step $k", wo.dn("delay")?.toInt(), p.delay)
                c.dn("notAfter")?.let { assertTrue(name, p.eta <= it) }
                c.dn("wantAtLeast")?.let { assertTrue(name, p.eta >= it) }
                c.dn("wantAtMost")?.let { assertTrue(name, p.eta <= it) }
            }
        }
    }

    /** The 158 at 08:50: the 0.54.21 floor made it 09:44; the order of trust keeps the timetable (never "+N" without live data). */
    @Test fun field158() {
        val c = v["field158"]!!.jsonObject
        val now = c.dn("now")!!
        val sched = c.dn("scheduled")!!
        val floor = RideEta.soonest(c.dn("remaining")!!, c.dn("speed"), c.dn("stopsLeft")!!.toInt(), false)
        assertEquals(c.dn("floorSoonest")!!, floor, 1e-3)
        assertTrue("what made +11", now + floor - sched > 10 * 60)
        assertTrue(!RideEta.impossible(sched, now, c.dn("remaining"), false))
        val p = RideEta.Trust().update(now, null, sched, null, c.dn("remaining"), c.dn("speed"), c.dn("stopsLeft")!!.toInt(), false)!!
        assertEquals(sched, p.eta, 1e-9)
        assertNull("no +N without live data", p.delay)
    }

    /** (0.21.28, iOS 0.54.26) The IC to Breda at 09:46: 0.54.21's `Steady` made it 10:17 over its own 10:10; the order of
     *  trust keeps 10:10 (35 km in 24 min isn't impossible for a train). */
    @Test fun fieldIC() {
        val c = v["fieldIC"]!!.jsonObject
        val now = c.dn("now")!!
        val sched = c.dn("scheduled")!!
        val r = c.dn("remaining")
        val n = c.dn("stopsLeft")!!.toInt()
        val shown = RideEta.Steady().update(sched, now + RideEta.soonest(r!!, c.dn("speed"), n, true))
        assertEquals("what said 10:17", c.dn("oldShown")!!, shown!!, 1e-3)
        assertTrue(!RideEta.impossible(sched, now, r, true))
        val p = RideEta.Trust().update(now, null, sched, null, r, c.dn("speed"), n, true)!!
        assertEquals(sched, p.eta, 1e-9)
        assertEquals(sched, RideEta.screen(p.eta, sched, sched, c.dn("tripArrival")).leg!!, 1e-9)
    }

    /** (0.21.28, iOS 0.54.26) One time for the leg on the hero, your stop, the bar and the change; the trip's end only on its card. */
    @Test fun screen() {
        val cases = v["screen"]!!.jsonArray
        assertTrue(cases.isNotEmpty())
        for (e in cases) {
            val c = e.jsonObject
            val name = c.s("name") ?: ""
            val now = c.dn("now")!!
            val t = c["trust"]?.takeIf { it !is JsonNull }?.jsonObject
            val p = t?.let { RideEta.Trust().update(now, it.dn("live"), it.dn("scheduled"), it.dn("late"), it.dn("remaining"), it.dn("speed"),
                it.dn("stopsLeft")!!.toInt(), it.b("isTrain")) }
            val got = RideEta.screen(p?.eta, c.dn("legArrival"), c.dn("legTo"), c.dn("tripArrival"))
            val w = c["want"]!!.jsonObject
            assertEquals(name, w.dn("leg"), got.leg)
            assertEquals(name, w.dn("destination"), got.destination)
            assertEquals(name, w.s("source"), p?.source?.raw)
            w.dn("minutes")?.let { m ->
                val cd = RideBar.countdown(got.leg, c.dn("metres"), now)
                assertEquals(name, "${m.toInt()}", cd?.value)
                assertEquals(name, "min", cd?.unit)
            }
        }
    }

    @Test fun late() {
        for (e in v["late"]!!.jsonArray) {
            val c = e.jsonObject
            val name = c.s("name") ?: ""
            val stops = c["stops"]!!.jsonArray.map { RideEta.Stop(it.jsonObject.dn("remaining")!!, it.jsonObject.dn("scheduled")!!) }
            val l = RideEta.Late()
            for (se in c["samples"]!!.jsonArray) l.note(RideEta.Sample(se.jsonObject.dn("t")!!, se.jsonObject.dn("remaining")!!), stops)
            val wp = c.dn("wantPassed")
            if (wp != null) assertEquals(name, wp, l.passed!!, 1e-3) else assertNull(name, l.passed)
            val got = l.lateness(stops, c.dn("now")!!)
            val w = c.dn("want")
            if (w != null) assertEquals(name, w, got!!, 1e-3) else assertNull(name, got)
        }
    }

    @Test fun tripUpdateArrival() {
        fun ev(o: kotlinx.serialization.json.JsonElement?): nl.haltewekker.live.TripUpdates.Event? {
            if (o == null || o is JsonNull) return null
            val j = o.jsonObject
            return nl.haltewekker.live.TripUpdates.Event(j.dn("delay")?.toInt(), j.dn("time"))
        }
        for (e in v["tripUpdateArrival"]!!.jsonArray) {
            val c = e.jsonObject
            val t = c["trip"]!!.jsonObject
            val stops = t["stops"]!!.jsonArray.map { se ->
                val s = se.jsonObject
                nl.haltewekker.live.TripUpdates.Stop(null, s.s("stopId") ?: "", ev(s["arrival"]), ev(s["departure"]), s.b("skipped"))
            }
            val trip = nl.haltewekker.live.TripUpdates.Trip(stops, t.b("cancelled"))
            val got = nl.haltewekker.live.TripUpdates.arrival(trip, c.s("stopKey") ?: "", c.dn("scheduled")!!)
            val w = c.dn("want")
            if (w != null) assertEquals(c.s("name"), w, got!!, 1e-6) else assertNull(c.s("name"), got)
        }
    }

    @Test fun sourceLog() {
        assertEquals("eta · 09:35 live · +2 min (was timetable 09:33)",
            RideEta.sourceLog(RideEta.Pick(0.0, RideEta.Source.LIVE, 2), "09:35", RideEta.Source.TIMETABLE, "09:33"))
        assertEquals("eta · 10:19 physics", RideEta.sourceLog(RideEta.Pick(0.0, RideEta.Source.PHYSICS, null), "10:19", null, null))
    }
}
