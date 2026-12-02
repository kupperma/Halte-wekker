package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.OpenTrip
import nl.haltewekker.travel.TripDock
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.15.0) iOS `OpenTripTests` (0.48.0): Fastest trip as the open dock; docs/open-trip-vectors.json. */
class OpenTripTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/open-trip-vectors.json", "../docs/open-trip-vectors.json", "docs/open-trip-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun str(o: JsonObject, k: String): String? = o[k]?.let { if (it is JsonNull) null else it.jsonPrimitive.contentOrNull }
    private fun bool(o: JsonObject, k: String): Boolean = o[k]!!.jsonPrimitive.boolean

    @Test fun shown() {
        for (c in list("shown")) {
            val i = c["in"]!!.jsonObject
            val got = OpenTrip.shown(OpenTrip.Input(bool(i, "newLook"), bool(i, "open"), bool(i, "docked"), bool(i, "idle"), bool(i, "firstRun")))
            assertEquals(str(c, "name"), str(c, "want"), got.key)
        }
    }

    @Test fun close() {
        for (c in list("close")) assertEquals(str(c, "name"), str(c, "want"), OpenTrip.onClose(bool(c, "arrived"), c["browsing"]?.let { bool(c, "browsing") } ?: false).key)
    }

    @Test fun step() {
        for (c in list("step")) {
            val got = OpenTrip.step(bool(c, "wanted"), bool(c, "shown"), c["others"]!!.jsonPrimitive.int)
            assertEquals(str(c, "name"), str(c, "want"), got.key)
        }
    }

    @Test fun heading() {
        for (c in list("heading")) {
            val i = c["in"]!!.jsonObject
            assertEquals(str(c, "name"), str(c, "want"), OpenTrip.heading(str(i, "dest") ?: "", bool(i, "home"), bool(i, "chosen"), str(i, "label")))
        }
    }

    @Test fun undo() {
        assertEquals(OpenTrip.UNDO_SECONDS, v["undoSeconds"]!!.jsonPrimitive.double, 0.0)
        val cases = list("undo")
        assertEquals(10, cases.size)
        for (c in cases) assertEquals(str(c, "state"), bool(c, "want"), OpenTrip.undoOnClear(TripDock.State.of(str(c, "state")!!)))
    }

    @Test fun words() {
        for (c in list("cleared")) assertEquals(str(c, "want"), OpenTrip.clearedWords(str(c, "time")))
        for (c in list("checked")) assertEquals(str(c, "want"), OpenTrip.checkedWords(str(c, "time")!!))
    }

    /** Closing the open trip before you're there never lets the trip go. */
    @Test fun closingKeepsWatching() {
        assertEquals(OpenTrip.Close.DOCK, OpenTrip.onClose(false))
        assertEquals(OpenTrip.Shown.DOCK, OpenTrip.shown(OpenTrip.Input(newLook = true, open = true, docked = true, idle = true, firstRun = false)))
    }
}
