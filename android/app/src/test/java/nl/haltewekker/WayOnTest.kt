package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.ride.RideStops
import nl.haltewekker.ride.WakeRules
import nl.haltewekker.ride.WayOn
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/** (0.21.3, iOS 0.54.3 `WayOnVectorTests`) the bus you're on is a way on: a planned leg's line, a planned stop, your place. */
class WayOnTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/way-on-vectors.json", "../docs/way-on-vectors.json", "docs/way-on-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean ?: false
    private fun point(e: JsonElement?) = e!!.jsonObject.let { GeoPoint(it.dn("lat")!!, it.dn("lon")!!) }

    @Test fun constants() {
        assertEquals(v.dn("nearStop")!!, WayOn.NEAR_STOP, 0.0)
        assertEquals(v.dn("closerBy")!!, WayOn.CLOSER_BY, 0.0)
    }

    @Test fun pick() {
        for (e in v["pick"]!!.jsonArray) {
            val c = e.jsonObject
            val name = c.s("name")
            val ways = c["ways"]!!.jsonArray.map { w -> w.jsonArray.map { val o = it.jsonObject; WayOn.Leg(o.s("line") ?: "", o.b("isTrain"), o["to"]?.takeIf { t -> t !is JsonNull }?.let(::point)) } }
            val calls = c["calls"]!!.jsonArray.map { val o = it.jsonObject; RideStops.Call(o.s("name") ?: "", point(o["point"]), o.dn("arrival")) }
            val got = WayOn.pick(ways, c.s("line") ?: "", c.b("isTrain"), calls, point(c["here"]), point(c["dest"]), c.dn("speed")!!)
            val want = c["want"]?.takeIf { it !is JsonNull }?.jsonObject
            if (want == null) { assertNull(name, got); continue }
            assertEquals(name, want.s("kind"), got?.kind?.raw)
            assertEquals(name, want.dn("way")!!.toInt(), got!!.way)
            assertEquals(name, want.dn("leg")!!.toInt(), got.leg)
            assertEquals(name, want.dn("from")!!.toInt(), got.from)
            assertEquals(name, want.dn("exit")!!.toInt(), got.exit)
            assertEquals(name, want.b("keepsRest"), got.keepsRest)
        }
    }

    @Test fun logWords() {
        val p = WayOn.Pick(WayOn.Kind.SAME_LINE, 0, 0, 0, 2, true)
        assertEquals("same line as the planned 170, off at Planned stop", WayOn.logWords(p, "170", "Planned stop"))
    }

    /**
     * (travel S1u, U7, change-19) Taking a better stop or a way on: the legs so far keep their wake distances, each new
     * ride gets the one the settings give its kind. Before, a new train ride took the current (bus) leg's distance and a
     * new bus ride the 2 km default, whatever the settings said.
     */
    @Test fun takenKmsBySettings() {
        // on the first leg (a bus, 0.8 km set by hand), off at a stop, then a train and a bus; settings 1.5 km bus, 6 km train
        assertEquals(listOf(0.8, 6.0, 1.5), WayOn.takenKms(listOf(0.8, 2.0), 0, listOf(true, false), 1.5, 6.0))
        // on the second leg: the first two stay, the rest goes
        assertEquals(listOf(2.0, 5.0, 1.5), WayOn.takenKms(listOf(2.0, 5.0, 9.0), 1, listOf(false), 1.5, 6.0))
        // the defaults give the defaults
        assertEquals(listOf(5.0, 2.0, 5.0), WayOn.takenKms(listOf(5.0), 0, listOf(false, true), WakeRules.BUS_KM, WakeRules.TRAIN_KM))
        // fewer kept than legs (a state from an old version): what there is, then the new rides
        assertEquals(listOf(2.0, 6.0), WayOn.takenKms(listOf(2.0), 3, listOf(true), 1.5, 6.0))
        assertEquals(listOf(1.5), WayOn.takenKms(emptyList(), 0, listOf(false), 1.5, 6.0))
    }
}
