package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.travel.PlanMapFit
import nl.haltewekker.travel.PlanPick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.10.26) iOS `PlanPickTests` (0.43.5): the pick, Go's trip, a new answer, Other times, the map; docs/plan-pick-vectors.json. */
class PlanPickTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/plan-pick-vectors.json", "../docs/plan-pick-vectors.json", "docs/plan-pick-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun way(e: JsonElement?): PlanPick.Way? {
        if (e == null || e is JsonNull) return null
        val o = e.jsonObject
        return PlanPick.Way(str(o["id"]) ?: "", str(o["firstTrip"]) ?: "", o["lines"]!!.jsonArray.map { it.jsonPrimitive.content },
            o["depart"]!!.jsonPrimitive.double, str(o["time"]) ?: "")
    }
    private fun ways(e: JsonElement?): List<PlanPick.Way> = (e as? JsonArray)?.mapNotNull { way(it) } ?: emptyList()
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun vectors_goId() {
        val all = ways(v["ways"])
        for (c in cases("goId")) assertEquals(str(c["name"]), str(c["want"]), PlanPick.goId(str(c["pick"]), all, str(c["fastest"])))
    }

    @Test fun vectors_afterReplan() {
        val cs = cases("afterReplan")
        assertTrue(cs.size >= 4)
        for (c in cs) {
            val got = PlanPick.afterReplan(way(c["previous"]), ways(c["ways"]), str(c["fastest"]))
            val want = c["want"]!!.jsonObject
            assertEquals(str(c["name"]), str(want["id"]), got.id)
            assertEquals(str(c["name"]), str(want["note"]), got.note)
        }
    }

    @Test fun vectors_otherTimes() {
        for (c in cases("otherTimes")) {
            val got = PlanPick.otherTimes(way(c["picked"])!!, ways(c["candidates"]), ways(c["shown"]), c["max"]!!.jsonPrimitive.int).map { it.id }
            assertEquals(str(c["name"]), c["want"]!!.jsonArray.map { it.jsonPrimitive.content }, got)
        }
    }

    @Test fun vectors_goTitle() {
        for (c in cases("goTitle")) assertEquals(str(c["want"]), PlanPick.goTitle(str(c["time"]), str(c["stop"]) ?: ""))
        for (c in cases("goHint")) assertEquals(str(c["want"]), PlanPick.goHint(str(c["stop"]) ?: ""))
    }

    @Test fun vectors_mapFit() {
        for (c in cases("mapFit")) {
            val name = str(c["name"])
            val pts = c["points"]!!.jsonArray.map { p -> p.jsonArray.let { GeoPoint(it[0].jsonPrimitive.double, it[1].jsonPrimitive.double) } }
            val w = c["width"]!!.jsonPrimitive.double; val h = c["height"]!!.jsonPrimitive.double
            val top = c["top"]!!.jsonPrimitive.double; val given = c["bottom"]!!.jsonPrimitive.double; val side = c["side"]!!.jsonPrimitive.double
            val bottom = minOf(given, h - top - h * PlanMapFit.MIN_WINDOW)
            val r = PlanMapFit.fit(pts, w, h, top, given, side)
            assertNotNull(name, r)
            assertTrue(name, r!!.latDelta <= c["maxLatDelta"]!!.jsonPrimitive.double)
            for (p in pts) {
                val y = (0.5 - (p.lat - r.lat) / r.latDelta) * h
                val x = (0.5 + (p.lon - r.lon) / r.lonDelta) * w
                assertTrue("$name y", y >= top - 0.5 && y <= h - bottom + 0.5)
                assertTrue("$name x", x >= side - 0.5 && x <= w - side + 0.5)
            }
        }
    }
}
