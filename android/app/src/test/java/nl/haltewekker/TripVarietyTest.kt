package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.ResultsChart
import nl.haltewekker.travel.TripVariety
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.20.2) iOS `TripVarietyTests` (0.53.2): one row per first line first, the rest by arrival; the vias. docs/trip-variety-vectors.json. */
class TripVarietyTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/trip-variety-vectors.json", "../docs/trip-variety-vectors.json", "docs/trip-variety-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun num(e: JsonElement?): Double = e!!.jsonPrimitive.double
    private fun bool(e: JsonElement?): Boolean = e?.jsonPrimitive?.booleanOrNull ?: false
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun pair(e: JsonElement) = e.jsonArray.let { num(it[0]) to num(it[1]) }

    private fun trip(o: JsonObject) = ResultsChart.Trip(str(o["id"])!!, num(o["start"]), num(o["depart"]), num(o["arrive"]),
        o["legs"]!!.jsonArray.map { it.jsonObject }.map { ResultsChart.Leg(str(it["kind"])!!, str(it["label"])!!, num(it["depart"]), num(it["arrive"])) },
        bool(o["tight"]))
    private val trips by lazy { v["trips"]!!.jsonArray.map { trip(it.jsonObject) } }

    @Test fun keys() {
        for (c in cases("keys")) {
            val id = str(c["id"])!!
            val t = trips.firstOrNull { it.id == id } ?: ResultsChart.Trip(id, 0.0, 0.0, 0.0, emptyList())
            assertEquals(id, str(c["want"]), TripVariety.key(t))
        }
    }

    @Test fun rowsAndPick() {
        for (c in cases("rows"))
            assertEquals(str(c["name"]), c["want"]!!.jsonArray.map { str(it) },
                ResultsChart.rows(trips, num(c["start"]), { ResultsChart.catchable(it, num(c["now"])) }, str(c["best"]), c["max"]!!.jsonPrimitive.int).map { it.id })
        for (c in cases("pick")) {
            val ids = c["ids"]!!.jsonArray.map { str(it) }
            assertEquals(str(c["name"]), c["want"]!!.jsonArray.map { str(it) },
                TripVariety.pick(trips.filter { it.id in ids }, { ResultsChart.catchable(it, num(c["now"])) }, str(c["best"]), c["max"]!!.jsonPrimitive.int).map { it.id })
        }
    }

    @Test fun viasDistance() {
        for (c in cases("vias")) {
            val deps = c["departures"]!!.jsonArray.map { it.jsonObject }.map { TripVariety.Departure(str(it["line"])!!, str(it["toId"])!!, num(it["toLat"]), num(it["toLon"])) }
            val f = pair(c["from"]!!); val t = pair(c["to"]!!)
            val got = TripVariety.vias(deps, f.first, f.second, t.first, t.second, c["covered"]!!.jsonArray.map(::pair), c["max"]!!.jsonPrimitive.int)
            assertEquals(str(c["name"]), c["want"]!!.jsonArray.map { str(it) }, got)
        }
        for (c in cases("distance")) {
            val a = pair(c["a"]!!); val b = pair(c["b"]!!)
            assertEquals(num(c["want"]), TripVariety.distance(a.first, a.second, b.first, b.second), 1.0)
        }
    }
}
