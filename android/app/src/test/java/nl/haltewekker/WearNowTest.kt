package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.weather.WearNow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.19.x) iOS `WearNowTests`: What to wear's Now, against docs/wear-now-vectors.json. */
class WearNowTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/wear-now-vectors.json", "../docs/wear-now-vectors.json", "docs/wear-now-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun nul(e: JsonElement?) = e == null || e is JsonNull
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun str(e: JsonElement?): String? = if (nul(e)) null else e!!.jsonPrimitive.contentOrNull
    private fun int(e: JsonElement?): Int = e!!.jsonPrimitive.int
    private fun bool(e: JsonElement?): Boolean = !nul(e) && e!!.jsonPrimitive.boolean
    private fun ref(e: JsonElement?): WearNow.Ref? = if (nul(e)) null else e!!.jsonObject.let { WearNow.Ref(str(it["id"])!!, bool(it["toHome"]), int(it["leave"])) }

    @Test fun current() {
        assertTrue(list("current").isNotEmpty())
        for (c in list("current")) {
            val trips = c["trips"]!!.jsonArray.map { it.jsonObject }.map {
                WearNow.Candidate(str(it["id"])!!, WearNow.Source.valueOf(str(it["source"])!!.uppercase()), int(it["leave"]), int(it["end"]), bool(it["toHome"]))
            }
            assertEquals(str(c["name"]), str(c["want"]), WearNow.current(trips, int(c["now"]))?.id)
        }
    }

    @Test fun options() {
        assertTrue(list("options").isNotEmpty())
        for (c in list("options")) {
            val want = c["want"]!!.jsonArray.map { str(it)!! }
            assertEquals(str(c["name"]), want, WearNow.options(ref(c["now"]), ref(c["out"]), ref(c["back"])).map { it.word })
        }
    }

    @Test fun picker() {
        for (c in list("picker")) assertEquals(bool(c["want"]), WearNow.picker(int(c["count"])))
    }

    @Test fun lead() {
        for (c in list("lead")) assertEquals(str(c["want"]),
            WearNow.lead(bool(c["toHome"]), str(c["dest"]) ?: "", int(c["leave"]), int(c["arrive"]), int(c["now"])))
    }

    @Test fun trim() {
        for (c in list("trim")) {
            val legs = c["legs"]!!.jsonArray.map { a -> a.jsonArray.let { int(it[0]) to int(it[1]) } }
            val w = c["want"]!!.jsonObject
            assertEquals(str(c["name"]), WearNow.Trim(int(w["from"]), int(w["start"]), bool(w["walk"])), WearNow.trim(legs, int(c["start"]), int(c["now"])))
        }
    }
}
