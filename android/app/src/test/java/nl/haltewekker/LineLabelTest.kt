package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.data.LineLabel
import nl.haltewekker.data.SafePick
import nl.haltewekker.data.TransitParse
import nl.haltewekker.ui.ds.DSWords
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import java.io.File

/** (0.19.3) iOS `LineLabelTests` (0.52.3): docs/line-label-vectors.json and docs/safe-pick-vectors.json. */
class LineLabelTest {
    private fun vectors(name: String): JsonObject {
        val f = listOf("../../docs/$name.json", "../docs/$name.json", "docs/$name.json").map(::File).first { it.exists() }
        return Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun cases(v: JsonObject, k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun vectors_label() {
        val v = vectors("line-label-vectors")
        for (c in cases(v, "label")) {
            val got = LineLabel.label(str(c["mode"]) ?: "", c["train"]!!.jsonPrimitive.boolean, str(c["short"]), str(c["display"]), str(c["long"]),
                str(c["tripShort"]), str(c["agency"]), str(c["tripId"]))
            assertEquals(str(c["name"]), str(c["want"]), got)
            assertNotEquals("?", got)
        }
    }

    @Test fun vectors_trainLabel() {
        for (c in cases(vectors("line-label-vectors"), "trainLabel")) assertEquals(str(c["in"]), str(c["want"]), LineLabel.trainLabel(str(c["in"]) ?: ""))
    }

    @Test fun vectors_isRide() {
        for (c in cases(vectors("line-label-vectors"), "isRide")) {
            val got = LineLabel.isRide(str(c["mode"]) ?: "", c["start"]!!.jsonPrimitive.double, c["end"]!!.jsonPrimitive.double, str(c["fromId"]), str(c["toId"]))
            assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean, got)
        }
    }

    @Test fun vectors_via() {
        for (c in cases(vectors("line-label-vectors"), "via")) {
            val rides = c["rides"]!!.jsonArray.map { r -> r.jsonArray.let { LineLabel.Leg(it[0].jsonPrimitive.content, it[1].jsonPrimitive.content, it[2].jsonPrimitive.content) } }
            assertEquals(str(c["name"]), str(c["want"]), LineLabel.via(rides))
        }
    }

    @Test fun vectors_chipText() {
        for (c in cases(vectors("line-label-vectors"), "chipText"))
            assertEquals(str(c["want"]), DSWords.chipText(str(c["line"]) ?: "", DSWords.Mode.of(str(c["mode"]) ?: "")!!))
    }

    @Test fun vectors_safePick() {
        val v = vectors("safe-pick-vectors")
        for (c in cases(v, "suggested")) {
            val ways = c["ways"]!!.jsonArray.map { it.jsonObject }.map { SafePick.Way(str(it["id"]) ?: "", it["arrive"]!!.jsonPrimitive.double, it["tight"]!!.jsonPrimitive.boolean) }
            assertEquals(str(c["name"]), str(c["want"]), SafePick.suggested(ways, str(c["fastest"])))
            assertEquals(str(c["name"]), c["fastestTight"]!!.jsonPrimitive.boolean, SafePick.fastestTight(ways, str(c["fastest"])))
        }
        for (c in cases(v, "words")) assertEquals(str(c["want"]), SafePick.fastestWord(c["tight"]!!.jsonPrimitive.boolean))
        assertEquals(str(v["surest"]), SafePick.SUREST)
    }

    /** The field answer (Transitous, 2 Dec 2026 20:21, 's-Hertogenbosch to Veghel): the live-added train is IC, not "?". */
    @Test fun fieldPlan() {
        val body = """
        {"itineraries":[{"startTime":"2026-12-02T19:21:00Z","endTime":"2026-12-02T20:17:00Z","legs":[
          {"mode":"WALK","startTime":"2026-12-02T19:21:00Z","endTime":"2026-12-02T19:24:00Z","from":{"name":"START"},"to":{"name":"'s-Hertogenbosch"}},
          {"mode":"OTHER","startTime":"2026-12-02T19:24:00Z","endTime":"2026-12-02T19:45:00Z","scheduledStartTime":"2026-12-02T19:24:00Z",
           "from":{"name":"'s-Hertogenbosch","stopId":"nl-OpenOV_4001942"},"to":{"name":"Eindhoven Centraal","stopId":"nl-OpenOV_4001912"},
           "routeShortName":"?","routeLongName":"?","tripShortName":"?","displayName":"?","agencyName":"","realTime":true,
           "tripId":"20261202_19:24_nl-OpenOV_2026-12-02:IFF:IC:303571","headsign":"Venlo"},
          {"mode":"WALK","startTime":"2026-12-02T19:45:00Z","endTime":"2026-12-02T19:47:00Z","from":{"name":"Eindhoven Centraal"},"to":{"name":"Eindhoven, Centraal Station"}},
          {"mode":"BUS","startTime":"2026-12-02T19:47:00Z","endTime":"2026-12-02T20:09:00Z","routeShortName":"305","displayName":"305",
           "from":{"name":"Eindhoven, Centraal Station","stopId":"nl-OpenOV_x"},"to":{"name":"Veghel, Busstation","stopId":"nl-OpenOV_4266695"}},
          {"mode":"WALK","startTime":"2026-12-02T20:09:00Z","endTime":"2026-12-02T20:17:00Z","from":{"name":"Veghel, Busstation"},"to":{"name":"END"}}]}]}
        """.trimIndent()
        val t = TransitParse.parsePlan(body).single()
        assertEquals(listOf("IC", "305"), t.rides.map { it.line })
        assertEquals("", t.rides[0].num)
        assertEquals("IC to Eindhoven Centraal, then bus 305",
            LineLabel.via(t.rides.map { LineLabel.Leg(it.line, LineLabel.kind(it.mode, it.isTrain), it.toStop) }))
    }
}
