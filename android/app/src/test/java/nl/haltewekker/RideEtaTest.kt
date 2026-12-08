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
}
