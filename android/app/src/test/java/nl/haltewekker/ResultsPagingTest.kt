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
import nl.haltewekker.travel.ResultsPaging
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.21.22) iOS `ResultsPagingTests` (0.54.20): the next page, Later's state, words and taps. docs/results-paging-vectors.json. */
class ResultsPagingTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/results-paging-vectors.json", "../docs/results-paging-vectors.json", "docs/results-paging-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val off by lazy { v["offset"]!!.jsonPrimitive.int }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.double
    private fun bool(e: JsonElement?): Boolean = e!!.jsonPrimitive.boolean
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun nextAndFrom() {
        for (c in cases("nextAt")) assertEquals(num(c["want"])!!, ResultsPaging.nextAt(num(c["cursor"])!!), 0.0)
        for (c in cases("askFrom")) assertEquals(str(c["name"]), num(c["want"]), ResultsPaging.askFrom(num(c["loadedUntil"]), num(c["cursor"])))
    }

    @Test fun dayEnd() {
        for (c in cases("dayEnd")) assertEquals(str(c["name"]), num(c["want"])!!, ResultsPaging.dayEnd(num(c["t"])!!, off), 0.0)
    }

    @Test fun outcome() {
        for (c in cases("outcome")) {
            val w = c["want"]!!.jsonObject
            val got = ResultsPaging.outcome(num(c["after"])!!, c["departs"]!!.jsonArray.map { it.jsonPrimitive.double }, bool(c["failed"]), off)
            assertEquals(str(c["name"]), ResultsPaging.Outcome(num(w["cursor"])!!, num(w["keepBefore"])!!, bool(w["end"]), bool(w["failed"])), got)
        }
    }

    @Test fun laterAndWords() {
        for (c in cases("later")) {
            val got = ResultsPaging.later(num(c["start"])!!, num(c["hi"])!!, bool(c["loading"]), bool(c["end"]), bool(c["failed"]))
            assertEquals(str(c["name"]), str(c["want"]), got.raw)
        }
        for (c in cases("words")) {
            val l = ResultsPaging.Later.entries.first { it.raw == str(c["later"]) }
            assertEquals(str(c["hint"]), ResultsPaging.hint(l))
            assertEquals(bool(c["on"]), ResultsPaging.laterOn(l))
            assertEquals(str(c["tap"]), ResultsPaging.tap(l).raw)
        }
    }

    @Test fun pullAndPending() {
        for (c in cases("pulledPast")) assertEquals(bool(c["want"]), ResultsPaging.pulledPast(num(c["offset"])!!, num(c["maxOffset"])!!))
        for (c in cases("stepAfterLoad")) assertEquals(bool(c["want"]), ResultsPaging.stepAfterLoad(num(c["start"])!!, num(c["hi"])!!, bool(c["pending"])))
    }
}
