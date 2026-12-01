package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ui.ds.DSWords
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.11.0) iOS `DSWordsTests` (0.44.0): the DS components' TalkBack words; docs/ds-label-vectors.json. */
class DSWordsTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/ds-label-vectors.json", "../docs/ds-label-vectors.json", "docs/ds-label-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun mode(e: JsonElement?) = DSWords.Mode.of(str(e) ?: "")!!
    private fun strs(e: JsonElement?) = e!!.jsonArray.map { it.jsonPrimitive.content }

    @Test fun chip_and_lineWord() {
        for (c in cases("chip")) assertEquals(str(c["want"]), DSWords.chip(str(c["line"]) ?: "", mode(c["mode"]), str(c["state"]) ?: "live"))
        for (c in cases("lineWord")) assertEquals(str(c["want"]), DSWords.lineWord(str(c["line"]) ?: "", mode(c["mode"])))
    }

    @Test fun list_trip_stop() {
        for (c in cases("list")) assertEquals(str(c["want"]), DSWords.list(strs(c["items"])))
        for (c in cases("trip")) {
            val legs = c["legs"]!!.jsonArray.map { l ->
                val a = strs(l)
                if (a[1] == "walk") DSWords.Leg.walking else DSWords.Leg.ride(a[0], DSWords.Mode.of(a[1])!!)
            }
            val cm = c["changeMinutes"]?.let { if (it is JsonNull) null else it.jsonPrimitive.intOrNull }
            assertEquals(str(c["want"]), DSWords.trip(str(c["leave"])!!, str(c["arrive"])!!, legs, str(c["change"]), cm, str(c["tag"])))
        }
        for (c in cases("stop")) assertEquals(str(c["want"]), DSWords.stop(str(c["name"])!!, str(c["walk"]), strs(c["lines"]), str(c["leave"]), str(c["tag"])))
    }

    @Test fun dock_banner_error_hold_segment_toast() {
        for (c in cases("dock")) assertEquals(str(c["want"]), DSWords.dock(str(c["title"])!!, str(c["status"]) ?: ""))
        for (c in cases("banner")) assertEquals(str(c["want"]), DSWords.banner(str(c["kind"])!!, str(c["text"])!!))
        for (c in cases("error")) assertEquals(str(c["want"]), DSWords.error(str(c["text"])!!, str(c["age"])))
        for (c in cases("hold")) assertEquals(str(c["want"]), DSWords.hold(str(c["title"])!!))
        for (c in cases("segment")) assertEquals(str(c["want"]), DSWords.segment(str(c["option"])!!, c["index"]!!.jsonPrimitive.int, c["count"]!!.jsonPrimitive.int))
        for (c in cases("toastSeconds"))
            assertEquals(c["want"]!!.jsonPrimitive.double, DSWords.toastSeconds(c["seconds"]!!.jsonPrimitive.double, c["screenReader"]!!.jsonPrimitive.boolean), 0.0)
    }
}
