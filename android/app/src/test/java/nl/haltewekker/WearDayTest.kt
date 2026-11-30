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
import nl.haltewekker.weather.WearDay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.10.21) iOS `WearDayTests` (0.42.26): the What to wear sheet's day, hours and layer changes, against docs/wear-vectors.json. */
class WearDayTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/wear-vectors.json", "../docs/wear-vectors.json", "docs/wear-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun int(e: JsonElement?): Int = num(e)?.toInt() ?: 0
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun bool(e: JsonElement?): Boolean? = if (e == null || e is JsonNull) null else e.jsonPrimitive.booleanOrNull
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun ride(e: JsonElement?, day: Int): WearDay.Ride? =
        if (e == null || e is JsonNull) null else e.jsonObject.let { WearDay.Ride(day, int(it["leave"]), int(it["arrive"])) }

    @Test fun gradeVectors() {
        val cases = list("grade")
        assertTrue(cases.isNotEmpty())
        for (c in cases) assertEquals(int(c["expect"]), WearDay.grade(num(c["feels"])!!))
    }

    @Test fun titleVectors() {
        for (c in list("title")) {
            assertEquals(str(c["title"]), WearDay.title(int(c["day"]), int(c["leave"])))
            assertEquals(str(c["tab"]), WearDay.tab(int(c["day"]), int(c["leave"])))
        }
    }

    @Test fun hoursVectors() {
        for (c in list("hours")) {
            val back = num(c["back"])?.toInt()
            assertEquals(str(c["name"]), int(c["first"]) to int(c["last"]), WearDay.hours(int(c["leave"]), int(c["arrive"]), back))
        }
    }

    @Test fun choicesVectors() {
        val cases = list("choices")
        assertTrue(cases.isNotEmpty())
        for (c in cases) {
            val name = str(c["name"])
            val got = WearDay.choices(int(c["now"]), ride(c["today"], 0), ride(c["tomorrow"], 1))
            val want = c["expect"]!!.jsonArray.map { it.jsonObject }
            assertEquals(name, want.size, got.size)
            for ((g, w) in got.zip(want)) {
                assertEquals(name, int(w["day"]), g.day)
                assertEquals(name, int(w["leave"]), g.leave)
                assertEquals(name, bool(w["known"]), g.known)
                assertEquals(name, str(w["tab"]), g.tab)
                assertEquals(name, str(w["title"]), g.title)
                assertEquals(name, int(w["first"]), g.firstHour)
                assertEquals(name, int(w["last"]), g.lastHour)
            }
        }
    }

    @Test fun leadVectors() {
        for (c in list("lead")) {
            val ch = WearDay.Choice(int(c["day"]), int(c["leave"]), int(c["leave"]) + 60, bool(c["known"]) ?: false, "", "", 0, 0)
            assertEquals(str(c["expect"]), WearDay.lead(ch, str(c["place"]) ?: ""))
        }
    }

    @Test fun changesVectors() {
        val cases = list("changes")
        assertTrue(cases.isNotEmpty())
        for (c in cases) {
            val feels = c["feels"]!!.jsonArray.map { num(it)!! }
            val want = c["expect"]!!.jsonArray.map { it.jsonObject }.map { w ->
                WearDay.Change(int(w["index"]), int(w["from"]), int(w["to"]), num(w["feels"])!!, num(w["was"])!!, int(w["wasIndex"]))
            }
            assertEquals(str(c["name"]), want, WearDay.changes(feels, int(c["start"])))
        }
    }

    @Test fun clock() {
        assertEquals("07:12", WearDay.clock(432))
        assertEquals("00:05", WearDay.clock(1445))
    }
}
