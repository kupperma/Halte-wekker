package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.data.NSLiveMerge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/** NS's live board in Fastest trip (iOS 0.42.8 `nsLive`), against docs/ns-live-vectors.json (iOS `NSLiveMergeTests`). */
class NSLiveMergeTest {
    private val cases: List<JsonObject> by lazy {
        val f = listOf("../../docs/ns-live-vectors.json", "../docs/ns-live-vectors.json", "docs/ns-live-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject["cases"]!!.jsonArray.map { it.jsonObject }
    }
    private val now = 1_800_000_000.0
    private fun at(m: Double) = now + m * 60
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String = if (e == null || e is JsonNull) "" else e.jsonPrimitive.contentOrNull ?: ""

    @Test fun vectors() {
        for (c in cases) {
            val name = str(c["name"])
            val board = c["board"]!!.jsonArray.map { it.jsonObject }.map { b -> NSLiveMerge.Dep(str(b["num"]), num(b["planned"])?.let(::at), num(b["actual"])?.let(::at)) }
            val ways = c["ways"]!!.jsonArray.map { it.jsonObject }.map { w ->
                NSLiveMerge.Way(at(w["start"]!!.jsonPrimitive.double), at(w["end"]!!.jsonPrimitive.double), w["legs"]!!.jsonArray.map { it.jsonObject }.map { l ->
                    NSLiveMerge.Leg(str(l["tripId"]), str(l["num"]), l["train"]!!.jsonPrimitive.boolean, at(num(l["dep"])!!), at(num(l["schedDep"])!!),
                        at(num(l["arr"])!!), at(num(l["schedArr"])!!), l["live"]!!.jsonPrimitive.boolean, str(l["to"]), num(l["walk"])!!.toInt())
                })
            }
            val got = NSLiveMerge.apply(ways, board, now)
            val want = c["out"]!!.jsonArray.map { it.jsonObject }
            assertEquals(name, want.size, got.size)
            for ((w, g) in want.zip(got)) {
                if (!w["kept"]!!.jsonPrimitive.boolean) { assertNull(name, g); continue }
                assertNotNull(name, g)
                assertEquals(name, at(num(w["start"])!!), g!!.start, 0.5)
                assertEquals(name, at(num(w["end"])!!), g.end, 0.5)
                assertEquals(name, w["deps"]!!.jsonArray.map { at(it.jsonPrimitive.double) }, g.legs.map { it.departure })
                assertEquals(name, w["arrs"]!!.jsonArray.map { at(it.jsonPrimitive.double) }, g.legs.map { it.arrival })
                assertEquals(name, w["live"]!!.jsonArray.map { it.jsonPrimitive.boolean }, g.legs.map { it.live })
            }
        }
    }

    @Test fun parsesTheBoard() {
        val t = """{"payload":{"departures":[{"product":{"number":"3540"},"plannedDateTime":"2026-11-30T14:38:00+0100","actualDateTime":"2026-11-30T14:48:00+0100"},
            {"product":{"number":"800"},"plannedDateTime":"2026-11-30T14:40:00+0100"}]}}"""
        val d = NSLiveMerge.parse(t)!!
        assertEquals(listOf("3540", "800"), d.map { it.num })
        assertEquals(600.0, d[0].actual!! - d[0].planned!!, 0.1)
        assertNull(d[1].actual)
        assertNull(NSLiveMerge.parse("nope"))
    }
}
