package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.ArrivalAlert
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.23, iOS 0.54.21 `ArrivalAlertVectorTests`) how loud the wake-up is, by whether you're clearly awake. */
class ArrivalAlertTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/arrival-alert-vectors.json", "../docs/arrival-alert-vectors.json", "docs/arrival-alert-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean ?: false
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun level(s: String?) = ArrivalAlert.Level.entries.firstOrNull { it.raw == s } ?: ArrivalAlert.Level.NONE
    private fun screen(s: String?) = ArrivalAlert.Screen.entries.firstOrNull { it.raw == s } ?: ArrivalAlert.Screen.LOCKED

    @Test fun constants() {
        assertEquals(v.dn("escalateAfter")!!, ArrivalAlert.ESCALATE_AFTER, 0.0)
        assertEquals(v.dn("finalMetres")!!, ArrivalAlert.FINAL_METRES, 0.0)
    }

    @Test fun cases() {
        for (e in v["cases"]!!.jsonArray) {
            val c = e.jsonObject
            val i = ArrivalAlert.Input(screen(c.s("screen")), c.b("gentleWhenAwake"), c.b("acked"), level(c.s("current")), c.dn("since"), c.dn("metres"), c.dn("startedMetres"))
            val got = ArrivalAlert.decide(i)
            assertEquals(c.s("name"), level(c.s("want")), got)
            assertTrue(ArrivalAlert.why(i, got).isNotEmpty())
        }
    }

    @Test fun lockedAlwaysFull() {
        for (cur in ArrivalAlert.Level.entries) for (g in listOf(true, false)) {
            assertEquals(ArrivalAlert.Level.FULL, ArrivalAlert.decide(ArrivalAlert.Input(ArrivalAlert.Screen.LOCKED, g, false, cur, 1.0, 3000.0, 3000.0)))
        }
    }

    @Test fun words() {
        for (e in v["stopKey"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.s("want"), ArrivalAlert.stopKey(c.dn("lat")!!, c.dn("lon")!!))
        }
        val t = v["cardTitle"]!!.jsonObject
        assertEquals(t.s("want"), ArrivalAlert.cardTitle(t.s("stop")!!))
    }
}
