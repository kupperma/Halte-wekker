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
import nl.haltewekker.travel.ByTrain
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.14.0) iOS `ByTrainTests` (0.47.0): plan by train time, the day's trains and the planned dock; docs/bytrain-vectors.json. */
class ByTrainTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/bytrain-vectors.json", "../docs/bytrain-vectors.json", "docs/bytrain-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun d(o: JsonObject, k: String): Double = o[k]!!.jsonPrimitive.double
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun vectors_rows() {
        val cs = cases("rows")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val trains = c["trains"]!!.jsonArray.map { it.jsonObject }.map { ByTrain.Train(str(it["id"])!!, str(it["line"])!!, d(it, "dep"), d(it, "arr")) }
            val got = ByTrain.rows(trains, c["out"]!!.jsonPrimitive.boolean, d(c, "now"), d(c, "from"), d(c, "to"), c["max"]!!.jsonPrimitive.int)
            assertEquals(str(c["name"]), c["want"]!!.jsonArray.map { str(it) }, got.map { it.id })
        }
    }

    @Test fun vectors_askAt() {
        for (c in cases("askAt")) assertEquals(str(c["name"]), d(c, "want"), ByTrain.askAt(c["day"]!!.jsonPrimitive.int, d(c, "now"), d(c, "dayStart")), 0.0)
    }

    @Test fun vectors_status() {
        for (c in cases("status")) assertEquals(str(c["name"]), str(c["want"]), ByTrain.status(d(c, "leave"), d(c, "now"), str(c["time"])!!, str(c["day"])))
    }

    @Test fun vectors_shows() {
        for (c in cases("shows")) assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean, ByTrain.shows(d(c, "departure"), d(c, "now"), c["hidden"]!!.jsonPrimitive.boolean))
    }

    @Test fun vectors_watchesNow() {
        for (c in cases("watchesNow")) assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean, ByTrain.watchesNow(d(c, "leave"), d(c, "departure"), d(c, "now")))
    }

    @Test fun vectors_words() {
        for (c in cases("title")) assertEquals(str(c["want"]), ByTrain.title(c["out"]!!.jsonPrimitive.boolean, str(c["far"])!!, str(c["day"])!!))
        for (c in cases("a11y")) assertEquals(str(c["want"]), ByTrain.a11y(str(c["line"])!!, str(c["dep"])!!, str(c["from"])!!, str(c["arr"])!!, str(c["to"])!!, str(c["friend"])))
    }
}
