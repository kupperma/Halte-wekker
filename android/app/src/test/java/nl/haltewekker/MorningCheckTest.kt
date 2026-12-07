package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.school.MorningCheck
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/** (0.21.13, iOS 0.54.11 `MorningCheckTests`) the morning trip check against docs/morning-check-vectors.json. */
class MorningCheckTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/morning-check-vectors.json", "../docs/morning-check-vectors.json", "docs/morning-check-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean ?: false

    /** Seconds after midnight as "07:43" (UTC). */
    private fun hhmm(t: Double): String { val m = t.toInt() / 60; return "%02d:%02d".format((m / 60) % 24, m % 60) }

    private fun ride(o: JsonObject) = MorningCheck.Ride(o.s("label")!!, o.b("train"), o.s("from") ?: "", o.s("to") ?: "",
        o.dn("plannedDep")!!, o.dn("dep"), o.dn("plannedArr")!!, o.dn("need") ?: 0.0, o.b("cancelled"), o.s("endsAt"), o.s("cut") ?: "no", o.b("shorter"))

    @Test fun constants() {
        assertEquals(v.dn("windowStart")!!, MorningCheck.WINDOW_START, 0.0)
        assertEquals(v.dn("windowEnd")!!, MorningCheck.WINDOW_END, 0.0)
        assertEquals(v["lateMinutes"]!!.jsonPrimitive.int, MorningCheck.LATE_MINUTES)
    }

    @Test fun due() {
        for (e in v["due"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.s("name"), c.b("want"), MorningCheck.due(c.dn("now")!!, c.dn("leave")!!, c.b("done")))
        }
    }

    @Test fun decide() {
        for (e in v["decide"]!!.jsonArray) {
            val c = e.jsonObject
            val name = c.s("name")
            val rides = c["rides"]!!.jsonArray.map { ride(it.jsonObject) }
            val instead = c["instead"]?.takeIf { it !is JsonNull }?.jsonObject?.let { MorningCheck.Instead(it.s("label")!!, it.b("train"), it.dn("dep")!!) }
            val got = MorningCheck.decide(rides, instead, ::hhmm)
            val want = c["want"]?.takeIf { it !is JsonNull }?.jsonObject
            if (want == null) { assertNull(name, got); continue }
            assertNotNull(name, got)
            assertEquals(name, want.s("kind"), got!!.kind.key)
            assertEquals(name, want.s("title"), got.title)
            assertEquals(name, want["also"]?.jsonArray?.map { it.jsonPrimitive.content } ?: emptyList<String>(), got.also)
        }
    }

    @Test fun place() {
        assertEquals("Eindhoven", MorningCheck.place("Eindhoven Centraal"))
        assertEquals("Veghel", MorningCheck.place("Veghel, Busstation"))
        assertEquals("Breda", MorningCheck.place("Breda"))
    }

    @Test fun body() {
        assertEquals("Morning check of your trip to school.", MorningCheck.body(MorningCheck.Warning(MorningCheck.Kind.LATE, "x", emptyList())))
        assertEquals("Also: a. b.", MorningCheck.body(MorningCheck.Warning(MorningCheck.Kind.LATE, "x", listOf("a", "b"))))
    }
}
