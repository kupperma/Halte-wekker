package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.HomeSearchCore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.20.0) iOS `HomeSearchCoreTests` (0.53.0): the chips, the last way home, the minutes' colour, search's order. */
class HomeSearchCoreTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/home-search-vectors.json", "../docs/home-search-vectors.json", "docs/home-search-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun int(e: JsonElement?): Int? = if (e == null || e is JsonNull) null else e.jsonPrimitive.intOrNull
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.content
    private fun strs(e: JsonElement?): List<String>? = if (e == null || e is JsonNull) null else e.jsonArray.map { it.jsonPrimitive.content }
    private fun cases(part: String) = v[part]!!.jsonObject["cases"]!!.jsonArray.map { it.jsonObject }

    @Test fun chips() {
        assertEquals(int(v["chips"]!!.jsonObject["calendarWindow"]), HomeSearchCore.CALENDAR_WINDOW)
        val all = cases("chips")
        assertTrue(all.size > 15)
        for (c in all) {
            val places = c["places"]!!.jsonArray.map { it.jsonObject }.map { HomeSearchCore.ChipPlace(str(it["id"])!!, str(it["kind"])!!) }
            val cal = c["calendar"]!!.jsonObject.mapValues { int(it.value)!! }
            val got = HomeSearchCore.rank(places, str(c["at"]), cal, strs(c["recents"]) ?: emptyList(), int(c["minuteOfDay"])!!,
                c["weekend"]!!.jsonPrimitive.boolean, strs(c["previous"]))
            assertEquals(str(c["name"]), strs(c["want"]), got)
        }
    }

    @Test fun eta() {
        val all = v["eta"]!!.jsonArray.map { it.jsonObject }
        assertTrue(all.size > 5)
        for (c in all) {
            val n = str(c["name"])!!; val m = int(c["minutes"])
            assertEquals(str(c["label"]), HomeSearchCore.chipLabel(n, m))
            assertEquals(str(c["spokenSuggested"]), HomeSearchCore.chipSpoken(n, m, selected = false))
            assertEquals(str(c["spokenSelected"]), HomeSearchCore.chipSpoken(n, m, selected = true))
        }
    }

    @Test fun lastHome() {
        val p = v["lastHome"]!!.jsonObject
        assertEquals(num(p["showFrom"])!!, HomeSearchCore.LAST_HOME_SHOW_FROM, 0.0)
        assertEquals(num(p["urgentFrom"])!!, HomeSearchCore.LAST_HOME_URGENT_FROM, 0.0)
        for (c in cases("lastHome")) assertEquals(str(c["name"]), str(c["want"]), HomeSearchCore.lastHome(num(c["now"])!!, num(c["leave"])).key)
    }

    @Test fun minutes() {
        assertEquals(int(v["minutes"]!!.jsonObject["liveMax"]), HomeSearchCore.LIVE_MAX)
        for (c in cases("minutes")) assertEquals("${c["minutes"]}", str(c["want"]), HomeSearchCore.minutesTone(int(c["minutes"])).key)
    }

    @Test fun search() {
        assertEquals(int(v["search"]!!.jsonObject["minQuery"]), HomeSearchCore.MIN_QUERY)
        for (c in cases("search")) {
            val saved = c["saved"]!!.jsonArray.map { it.jsonObject }.map { HomeSearchCore.Saved(str(it["id"])!!, str(it["name"])!!) }
            val hits = c["hits"]!!.jsonArray.map { it.jsonObject }.map { HomeSearchCore.Hit(str(it["id"])!!, str(it["name"])!!, str(it["kind"])!!) }
            assertEquals(str(c["name"]), strs(c["want"]), HomeSearchCore.order(str(c["query"])!!, saved, hits))
        }
    }
}
