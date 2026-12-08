package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.MapCameraPolicy
import nl.haltewekker.core.MapCameraPolicy.Action
import nl.haltewekker.core.MapCameraPolicy.Event
import nl.haltewekker.core.MapCameraPolicy.Mode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.25) iOS `MapCameraPolicyTests` (0.54.23): the home map's camera policy; docs/map-camera-vectors.json. */
class MapCameraPolicyTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/map-camera-vectors.json", "../docs/map-camera-vectors.json", "docs/map-camera-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun num(o: JsonObject, k: String): Double? = o[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun str(o: JsonObject, k: String): String? = o[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun bool(o: JsonObject, k: String): Boolean = o[k]?.jsonPrimitive?.boolean ?: false

    @Test fun constants() {
        val c = v["constants"]!!.jsonObject
        assertEquals(num(c, "streetMin")!!, MapCameraPolicy.STREET_MIN, 1e-9)
        assertEquals(num(c, "streetMax")!!, MapCameraPolicy.STREET_MAX, 1e-9)
        assertEquals(num(c, "streetDefault")!!, MapCameraPolicy.STREET_DEFAULT, 1e-9)
        assertEquals(num(c, "streetZoomMin")!!, MapCameraPolicy.STREET_ZOOM_MIN, 1e-9)
        assertEquals(num(c, "streetZoomMax")!!, MapCameraPolicy.STREET_ZOOM_MAX, 1e-9)
        assertEquals(num(c, "streetZoomDefault")!!, MapCameraPolicy.STREET_ZOOM_DEFAULT, 1e-9)
        assertEquals(num(c, "insetDebounce")!!, MapCameraPolicy.INSET_DEBOUNCE, 1e-9)
        assertEquals(num(c, "handOver")!!, MapCameraPolicy.HAND_OVER, 1e-9)
        assertEquals(num(c, "logEvery")!!, MapCameraPolicy.LOG_EVERY, 1e-9)
    }

    @Test fun decide() {
        val cases = v["cases"]!!.jsonArray
        assertTrue(cases.size > 500)
        for (e in cases) {
            val c = e.jsonObject
            val name = str(c, "name") ?: "?"
            val mode = Mode.entries.first { it.raw == str(c, "mode") }
            val event = Event.entries.first { it.raw == str(c, "event") }
            val got = MapCameraPolicy.decide(MapCameraPolicy.Input(mode, event, bool(c, "gestured"), bool(c, "framed"), bool(c, "hadPrevious"), bool(c, "previousFollowing")))
            val want = c["expect"]!!.jsonObject
            assertEquals(name, str(want, "action"), got.action.raw)
            assertEquals(name, bool(want, "gestured"), got.gestured)
            assertEquals(name, bool(want, "framed"), got.framed)
        }
    }

    @Test fun streetZoom() {
        for (e in v["streetDistance"]!!.jsonArray) { val c = e.jsonObject; assertEquals(num(c, "expect")!!, MapCameraPolicy.streetDistance(num(c, "previous")), 1e-9) }
        for (e in v["streetZoom"]!!.jsonArray) { val c = e.jsonObject; assertEquals(num(c, "expect")!!, MapCameraPolicy.streetZoom(num(c, "previous")), 1e-9) }
    }

    @Test fun log() {
        for (e in v["logDue"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(str(c, "name"), bool(c, "expect"), MapCameraPolicy.logDue(str(c, "key")!!, str(c, "lastKey"), num(c, "lastAt"), num(c, "now")!!))
        }
        for (e in v["logLine"]!!.jsonArray) {
            val c = e.jsonObject
            val a = Action.entries.first { it.raw == str(c, "action") }
            assertEquals(str(c, "expect"), MapCameraPolicy.logLine(str(c, "who")!!, str(c, "why")!!, a))
        }
    }
}
