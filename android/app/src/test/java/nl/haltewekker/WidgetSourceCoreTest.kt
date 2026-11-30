package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.widget.StopBoardCore
import nl.haltewekker.widget.WidgetSourceCore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs
import kotlin.math.roundToInt

/** (0.10.15) iOS `WidgetSourceCoreTests` (0.42.19): the stop widget's sources, against docs/widget-source-vectors.json. */
class WidgetSourceCoreTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/widget-source-vectors.json", "../docs/widget-source-vectors.json", "docs/widget-source-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val now = 1_800_000_000.0
    private fun at(m: Double) = now + m * 60
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun s(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun strings(e: JsonElement?) = e?.jsonArray?.map { it.jsonPrimitive.content } ?: emptyList()

    private fun stop(e: JsonElement?): StopBoardCore.Stop? {
        if (e == null || e is JsonNull) return null
        val m = e.jsonObject
        return StopBoardCore.Stop(s(m["id"])!!, s(m["name"]) ?: "", lat = num(m["lat"]) ?: 0.0, lon = num(m["lon"]) ?: 0.0)
    }

    private fun dep(m: Double, cancelled: Boolean = false) = StopBoardCore.Departure("1", "", at(m), at(m), false, cancelled, false)

    @Test fun slots() {
        val cases = list("slots")
        assertTrue(cases.isNotEmpty())
        for (c in cases) {
            val got = WidgetSourceCore.slots(WidgetSourceCore.Source.of(s(c["source"])), stop(c["first"]), stop(c["second"])).map { it.key }
            assertEquals(s(c["name"]), strings(c["expect"]), got)
        }
    }

    @Test fun nearest() {
        val n = v["nearest"]!!.jsonObject
        val here = n["here"]!!.jsonObject
        val got = WidgetSourceCore.nearest(n["stops"].toString(), num(here["lat"])!!, num(here["lon"])!!, num(n["maxMetres"])!!, num(n["count"])!!.toInt())
        val expect = n["expect"]!!.jsonArray.map { it.jsonObject }
        assertEquals(expect.map { s(it["id"]) }, got.map { it.stop.id })
        for ((g, e) in got.zip(expect)) assertTrue(g.stop.id, abs(g.metres - num(e["metres"])!!) <= 3)
    }

    @Test fun pick() {
        for (c in list("pick")) {
            val cands = strings(c["candidates"]).map { StopBoardCore.Stop(it, it, lat = 0.0, lon = 0.0) }
            val boards = c["boards"]!!.jsonObject.mapValues { (_, l) ->
                l.jsonArray.map { val o = it.jsonObject; dep(num(o["at"]) ?: 0.0, o["cancelled"]?.jsonPrimitive?.booleanOrNull ?: false) }
            }
            val got = WidgetSourceCore.pick(cands, boards, num(c["want"])!!.toInt(), now).map { it.id }
            assertEquals(s(c["name"]), strings(c["expect"]), got)
        }
    }

    @Test fun merge() {
        for (c in list("merge")) {
            val a = c["a"]!!.jsonArray.map { dep(it.jsonPrimitive.doubleOrNull!!) }
            val b = c["b"]!!.jsonArray.map { dep(it.jsonPrimitive.doubleOrNull!!) }
            val got = WidgetSourceCore.merge(a, b, num(c["count"])!!.toInt(), now).map { r ->
                (if (r.board == 0) "a:" else "b:") + ((r.departure.time - now) / 60).roundToInt()
            }
            assertEquals(s(c["name"]), strings(c["expect"]), got)
        }
    }

    @Test fun split() {
        for (c in list("split")) {
            val (a, b) = WidgetSourceCore.split(num(c["total"])!!.toInt(), num(c["a"])!!.toInt(), num(c["b"])!!.toInt())
            assertEquals(c.toString(), c["expect"]!!.jsonArray.map { it.jsonPrimitive.doubleOrNull!!.toInt() }, listOf(a, b))
        }
    }

    private fun hit(o: JsonObject) = WidgetSourceCore.Hit(s(o["id"]) ?: "", s(o["name"]) ?: "", lat = num(o["lat"])!!, lon = num(o["lon"])!!,
        kind = WidgetSourceCore.Kind.of(s(o["kind"])))

    @Test fun hits() {
        for (c in list("hits")) {
            val got = WidgetSourceCore.mergeHits(c["stops"]!!.jsonArray.map { hit(it.jsonObject) }, c["places"]!!.jsonArray.map { hit(it.jsonObject) },
                num(c["maxStops"])!!.toInt(), num(c["maxPlaces"])!!.toInt())
            assertEquals(s(c["name"]), strings(c["expect"]), got.map { it.id })
        }
    }

    @Test fun planPlace() {
        for (c in list("planPlace")) {
            val id = s(c["id"])!!
            assertEquals(id, s(c["expect"]), WidgetSourceCore.planPlace(id))
            assertEquals(id, c["place"]!!.jsonPrimitive.booleanOrNull, WidgetSourceCore.isPlace(id))
        }
    }

    @Test fun askLocation() {
        assertTrue(WidgetSourceCore.isAskLocation(WidgetSourceCore.ASK_LOCATION_LINK))
        assertFalse(WidgetSourceCore.isAskLocation("haltewekker://stop?id=1"))
    }
}
