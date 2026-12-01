package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.ride.ChangeChoices
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.12.2, iOS 0.45.2 `ChangeChoicesTests`) The change list from every stop letter and the quiet "Faster:", against docs/change-choices-vectors.json. */
class ChangeChoicesTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/change-choices-vectors.json", "../docs/change-choices-vectors.json", "docs/change-choices-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.d(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.doubleOrNull
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content

    private fun options(c: JsonObject) = c["options"]!!.jsonArray.map { it.jsonObject }.map { o ->
        val dep = o.d("departure") ?: 0.0
        ChangeChoices.Option(o.s("tripId") ?: "", o.s("line") ?: "", o.s("letter") ?: "", o.s("stop") ?: "", dep, o.d("scheduled") ?: dep, true,
            o["cancelled"]?.jsonPrimitive?.booleanOrNull ?: false, o.d("arrival") ?: 0.0, o.d("walk") ?: 0.0,
            origin = o["origin"]?.jsonPrimitive?.booleanOrNull ?: false)
    }

    @Test fun constants() {
        assertEquals(v.d("gain")!!, ChangeChoices.GAIN, 0.0)
        assertEquals(v.d("spare")!!, ChangeChoices.SPARE, 0.0)
        assertEquals(v.d("radius")!!, ChangeChoices.RADIUS, 0.0)
        assertEquals(v.d("detour")!!, ChangeChoices.DETOUR, 0.0)
    }

    @Test fun rank() {
        val cases = v["rank"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 5)
        for (c in cases) assertEquals(c.s("name"), c["expect"]!!.jsonArray.map { it.jsonPrimitive.content },
            ChangeChoices.rank(options(c), c.d("now") ?: 0.0).map { it.tripId })
    }

    @Test fun faster() {
        val cases = v["faster"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 10)
        for (c in cases) {
            val f = ChangeChoices.faster(options(c), c.s("planned") ?: "", c.d("plannedArrival"), c.d("now") ?: 0.0)
            assertEquals(c.s("name"), c.s("expect"), f?.option?.tripId)
            c["sooner"]?.let { assertEquals(c.s("name"), it.jsonPrimitive.int, f?.sooner) }
        }
    }

    @Test fun reach() {
        for (c in v["reach"]!!.jsonArray.map { it.jsonObject }) {
            val calls = c["calls"]!!.jsonArray.map { it.jsonObject }.map { k -> ChangeChoices.Call(k.s("stopId") ?: "", k.d("lat") ?: 0.0, k.d("lon") ?: 0.0, k.d("arrival")) }
            val got = ChangeChoices.reach(calls, c["ids"]!!.jsonArray.map { it.jsonPrimitive.content }, GeoPoint(c.d("lat")!!, c.d("lon")!!))
            assertEquals(c.s("name"), c.d("expect"), got)
        }
    }

    @Test fun walk() {
        for (c in v["walk"]!!.jsonArray.map { it.jsonObject })
            assertEquals("$c", c["expect"]!!.jsonPrimitive.double, ChangeChoices.walkSeconds(c.d("metres")!!, c.d("speed")!!), 0.0)
    }

    @Test fun text() {
        for (c in v["text"]!!.jsonArray.map { it.jsonObject })
            assertEquals(c.s("expect"), ChangeChoices.text(c.s("line")!!, c.s("letter")!!, c.s("stop")!!, c.s("dep")!!, c.s("dest")!!, c.s("arr")!!))
    }
}
