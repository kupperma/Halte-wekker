package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.live.LiveReason
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.18) iOS `LiveReasonTests` (0.54.16): why there's no live position; docs/live-reason-vectors.json. */
class LiveReasonTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/live-reason-vectors.json", "../docs/live-reason-vectors.json", "docs/live-reason-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun num(o: JsonObject, k: String): Double? = o[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double

    @Test fun limits() {
        assertEquals(v["downAfter"]!!.jsonPrimitive.double, LiveReason.DOWN_AFTER, 1e-9)
        assertEquals(v["staleAfter"]!!.jsonPrimitive.double, LiveReason.STALE_AFTER, 1e-9)
    }

    @Test fun vectors() {
        val now = 1_796_679_420.0
        val cases = v["cases"]!!.jsonArray
        assertTrue(cases.size > 10)
        for (e in cases) {
            val c = e.jsonObject
            val name = c["name"]!!.jsonPrimitive.content
            val x = LiveReason.Input(c["on"]!!.jsonPrimitive.boolean, c["inFeed"]!!.jsonPrimitive.boolean, c["failures"]!!.jsonPrimitive.int,
                num(c, "lastOKAge"), num(c, "feedAge"), num(c, "firstDepartureIn")?.let { now + it }, now,
                c["startsHere"]?.jsonPrimitive?.boolean ?: false)
            val got = LiveReason.pick(x)
            assertEquals(name, c["want"]!!.jsonPrimitive.content, got.raw)
            assertEquals(name, c["text"]!!.jsonPrimitive.content, got.text(c["train"]!!.jsonPrimitive.boolean))
        }
    }
}
