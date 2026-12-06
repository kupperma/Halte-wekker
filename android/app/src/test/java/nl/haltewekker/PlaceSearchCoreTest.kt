package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.PlaceSearchCore
import nl.haltewekker.core.PlaceSearchCore.Candidate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.4) iOS `PlaceSearchCoreTests` (0.54.4): docs/place-search-vectors.json, with the KW1C Veghel field case. */
class PlaceSearchCoreTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/place-search-vectors.json", "../docs/place-search-vectors.json", "docs/place-search-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun num(e: JsonElement?): Double = e?.jsonPrimitive?.doubleOrNull ?: 0.0
    private fun strs(e: JsonElement?): List<String> = e!!.jsonArray.map { it.jsonPrimitive.content }
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun cand(o: JsonObject) = Candidate(str(o["id"]) ?: "", str(o["name"]) ?: "", str(o["town"]) ?: "", str(o["area"]) ?: "",
        str(o["street"]) ?: "", num(o["lat"]), num(o["lon"]), str(o["kind"]) ?: "place", str(o["country"]) ?: "")
    private fun list(k: String) = v[k]!!.jsonArray.map { cand(it.jsonObject) }
    private val aliases by lazy { v["aliases"]!!.jsonArray.map { strs(it) } }

    @Test fun words() {
        for (c in cases("words")) assertEquals(str(c["in"]), strs(c["want"]), PlaceSearchCore.words(str(c["in"])!!))
    }

    @Test fun queries() {
        for (c in cases("queries")) assertEquals(str(c["q"]), strs(c["want"]), PlaceSearchCore.queries(str(c["q"])!!, aliases))
    }

    @Test fun towns() {
        for (c in cases("towns")) {
            val areas = c["areas"]!!.jsonArray.map { it.jsonObject }.map {
                PlaceSearchCore.Area(str(it["name"]) ?: "", num(it["adminLevel"]), it["default"]?.jsonPrimitive?.booleanOrNull ?: false)
            }
            val w = c["want"]!!.jsonObject
            assertEquals(str(w["town"]) to str(w["area"]), PlaceSearchCore.town(areas))
        }
    }

    @Test fun dedupeKeepsTheSameNameFarApart() {
        for (c in cases("dedupe")) {
            assertEquals(c["want"]!!.jsonArray.map { cand(it.jsonObject) }, PlaceSearchCore.dedupe(c["in"]!!.jsonArray.map { cand(it.jsonObject) }))
        }
    }

    @Test fun rank() {
        val sets = mapOf("kw1c" to list("kw1c"), "kw1c+kw1cVeghel" to list("kw1cVeghel") + list("kw1c"), "sintLucas" to list("sintLucas"))
        for (c in cases("rank")) {
            val name = str(c["name"])!!
            val near = c["near"]?.takeIf { it !is JsonNull }?.jsonArray?.let { GeoPoint(it[0].jsonPrimitive.double, it[1].jsonPrimitive.double) }
            val got = PlaceSearchCore.rank(str(c["q"])!!, sets.getValue(str(c["set"])!!), near, aliases, num(c["limit"]).toInt())
            assertEquals(name, strs(c["want"]), got.map { it.id })
            assertEquals(name, strs(c["subs"]), got.map(PlaceSearchCore::sub))
        }
    }

    @Test fun kw1cShowsBothCampuses() {
        val towns = PlaceSearchCore.rank("Koning Willem I College", list("kw1c"), null, aliases).map { it.town }
        assertTrue("Veghel" in towns)
        assertTrue("'s-Hertogenbosch" in towns)
        assertEquals("Veghel", PlaceSearchCore.rank("Koning Willem I College", list("kw1c"), GeoPoint(51.6155, 5.5440), aliases).first().town)
    }

    @Test fun placesFirst() {
        val stops = list("kw1cVeghel").filter { it.kind == "stop" }
        val places = (list("kw1c") + list("kw1cVeghel")).filter { it.kind != "stop" }
        for (c in cases("placesFirst")) {
            assertEquals(str(c["q"]), c["want"]!!.jsonPrimitive.booleanOrNull, PlaceSearchCore.placesFirst(str(c["q"])!!, stops, places, aliases))
        }
    }

    @Test fun subs() {
        for (c in cases("subs")) assertEquals(str(c["want"]), PlaceSearchCore.sub(cand(c["c"]!!.jsonObject)))
    }

    @Test fun reverseStreet() {
        val r = v["reverse"]!!.jsonObject
        val set = r["set"]!!.jsonArray.map { cand(it.jsonObject) }
        for (c in r["cases"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(str(c["want"]), PlaceSearchCore.streetNear(set, num(c["lat"]), num(c["lon"])))
        }
    }
}
