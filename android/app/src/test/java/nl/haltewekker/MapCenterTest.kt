package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.MapCenter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.18) iOS `MapCenterTests` (0.54.16): the map centres in the part its overlays leave free; docs/map-center-vectors.json. */
class MapCenterTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/map-center-vectors.json", "../docs/map-center-vectors.json", "docs/map-center-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun num(o: JsonObject, k: String): Double? = o[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double

    @Test fun limits() {
        assertEquals(v["gap"]!!.jsonPrimitive.double, MapCenter.GAP, 1e-9)
        assertEquals(v["minFree"]!!.jsonPrimitive.double, MapCenter.MIN_FREE, 1e-9)
    }

    @Test fun vectors() {
        val cases = v["cases"]!!.jsonArray
        assertTrue(cases.size > 8)
        for (e in cases) {
            val c = e.jsonObject
            val name = c["name"]!!.jsonPrimitive.content
            val w = c["want"]!!.jsonObject
            val got = MapCenter.insets(num(c, "mapTop")!!, num(c, "mapBottom")!!, num(c, "topCover"), num(c, "bottomCover"))
            assertEquals(name, w["top"]!!.jsonPrimitive.double, got.top, 1e-9)
            assertEquals(name, w["bottom"]!!.jsonPrimitive.double, got.bottom, 1e-9)
        }
    }
}
