package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.BusyAsk
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.10.26) iOS `BusyAskTests` (0.43.5): when "Was it full?" is asked, how a tap routes; docs/busy-ask-vectors.json. */
class BusyAskTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/busy-ask-vectors.json", "../docs/busy-ask-vectors.json", "docs/busy-ask-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    @Test fun vectors_timing() {
        for (e in v["timing"]!!.jsonArray) {
            val c = e.jsonObject
            val s = c["secondsToWake"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.doubleOrNull
            assertEquals(c["name"]!!.jsonPrimitive.content, c["want"]!!.jsonPrimitive.content,
                BusyAsk.timing(c["why"]!!.jsonPrimitive.content, c["ringing"]!!.jsonPrimitive.boolean, s).key)
        }
    }

    @Test fun vectors_route() {
        for (e in v["route"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c["want"]!!.jsonPrimitive.content, BusyAsk.route(c["action"]!!.jsonPrimitive.content, c["busyAsk"]!!.jsonPrimitive.boolean,
                "DEFAULT", "BUSY_FULL", "BUSY_BUSY", "BUSY_FINE"))
        }
    }
}
