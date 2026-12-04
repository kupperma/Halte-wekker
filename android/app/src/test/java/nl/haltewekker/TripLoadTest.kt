package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.TripLoad
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import java.io.File

/** (0.21.2) iOS `TripLoadTests` (0.54.2): failed or not, the one retry, the last good answer, the empty card. docs/trip-load-vectors.json. */
class TripLoadTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/trip-load-vectors.json", "../docs/trip-load-vectors.json", "docs/trip-load-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.double
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private val now get() = num(v["now"])!!
    private fun show(s: String?) = TripLoad.Show.values().first { it.word == s }

    @Test fun toast() {
        assertEquals(str(v["toast"]), TripLoad.TOAST)
        assertFalse(TripLoad.TOAST.contains("Transitous"))
    }

    @Test fun failed() {
        for (c in cases("failed"))
            assertEquals(c.toString(), c["want"]!!.jsonPrimitive.boolean, TripLoad.failed(c["trips"]!!.jsonPrimitive.int, c["errors"]!!.jsonPrimitive.int))
    }

    @Test fun retry() {
        for (c in cases("retry"))
            assertEquals(str(c["name"]), num(c["want"]),
                TripLoad.retryDelay(c["attempt"]!!.jsonPrimitive.int, c["failed"]!!.jsonPrimitive.boolean, num(c["coolingLeft"])))
    }

    @Test fun stale() {
        for (c in cases("stale")) {
            val o = c["stale"]
            val s = if (o == null || o is JsonNull) null else o.jsonObject.let {
                TripLoad.Stale(num(it["savedAt"])!!, num(it["fromLat"]), num(it["fromLon"]), it["departures"]!!.jsonArray.map { d -> num(d)!! })
            }
            val f = c["from"]!!.jsonArray
            assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean, TripLoad.staleUsable(s, now, num(f[0]), num(f[1])))
        }
    }

    @Test fun decideTextEmptyNote() {
        for (c in cases("decide"))
            assertEquals(str(c["want"]), TripLoad.decide(c["fresh"]!!.jsonPrimitive.int, c["failed"]!!.jsonPrimitive.boolean, c["staleOK"]!!.jsonPrimitive.boolean).word)
        for (c in cases("staleText")) assertEquals(str(c["want"]), TripLoad.staleText(num(c["age"])!!))
        for (c in cases("empty")) {
            val got = TripLoad.empty(show(str(c["show"])), c["board"]!!.jsonPrimitive.boolean)
            val w = c["want"]
            if (w == null || w is JsonNull) assertEquals(null, got)
            else {
                val o = w.jsonObject
                assertEquals(TripLoad.Empty(str(o["title"])!!, str(o["detail"])!!, str(o["primary"])!!, str(o["secondary"])), got)
            }
        }
        for (c in cases("note")) assertEquals(str(c["want"]), TripLoad.note(show(str(c["show"]))))
    }
}
