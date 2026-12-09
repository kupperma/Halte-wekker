package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.RideTabs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.14) iOS `RideTabsTests` (0.54.12): the ride screen's tab per leg, against docs/ride-tabs-vectors.json. */
class RideTabsTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/ride-tabs-vectors.json", "../docs/ride-tabs-vectors.json", "docs/ride-tabs-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun dbl(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun int(e: JsonElement?): Int? = if (e == null || e is JsonNull) null else e.jsonPrimitive.intOrNull
    private fun bool(e: JsonElement?): Boolean = if (e == null || e is JsonNull) false else e.jsonPrimitive.booleanOrNull ?: false

    private val clock: (Double) -> String = { t ->
        val m = Math.floor(t / 60).toLong()
        String.format(java.util.Locale.ROOT, "%02d:%02d", (m / 60) % 24, m % 60)
    }

    private fun leg(e: JsonElement?): RideTabs.LegIn {
        val d = e!!.jsonObject
        val notices = d["notices"]?.jsonArray?.map { it.jsonObject }?.map { RideTabs.Notice(str(it["kind"]) ?: "", str(it["text"]) ?: "", bool(it["warn"])) } ?: emptyList()
        return RideTabs.LegIn(bool(d["train"]), str(d["line"]) ?: "", str(d["name"]) ?: "", str(d["from"]) ?: "", str(d["to"]) ?: "",
            dep = dbl(d["dep"]), schedDep = dbl(d["schedDep"]), arr = dbl(d["arr"]), schedArr = dbl(d["schedArr"]),
            live = bool(d["live"]), tracked = bool(d["tracked"]), cancelled = bool(d["cancelled"]),
            depPlatform = str(d["depPlatform"]), arrPlatform = str(d["arrPlatform"]), walkBefore = int(d["walkBefore"]) ?: 0,
            notices = notices, sizeText = str(d["sizeText"]), sizeWarn = bool(d["sizeWarn"]), stand = str(d["stand"]),
            alternative = str(d["alternative"]), tightAfter = bool(d["tightAfter"]))
    }

    @Test fun selected() {
        assertTrue(list("selected").isNotEmpty())
        for (c in list("selected")) assertEquals(str(c["name"]), int(c["want"]),
            RideTabs.selected(int(c["current"]) ?: 0, int(c["count"]) ?: 0, int(c["picked"]), int(c["pickedOn"])))
    }

    @Test fun late() {
        for (c in list("late")) assertEquals(str(c["name"]), int(c["want"]), RideTabs.late(leg(c["leg"]), bool(c["current"])))
    }

    /** (0.21.28, iOS 0.54.26) The leg you're on is live by its own position or by its live times (9 December: "now · timetable"). */
    @Test fun onBoard() {
        assertTrue(list("onBoard").isNotEmpty())
        for (c in list("onBoard")) {
            val w = c["want"]!!.jsonObject
            val g = RideTabs.onBoard(bool(c["tracked"]), bool(c["liveTimes"]))
            assertEquals(str(c["name"]), bool(w["tracked"]), g.first)
            assertEquals(str(c["name"]), bool(w["live"]), g.second)
        }
    }

    @Test fun tabs() {
        assertTrue(list("tabs").isNotEmpty())
        for (c in list("tabs")) {
            val name = str(c["name"])
            val legs = c["legs"]!!.jsonArray.map { leg(it) }
            val got = RideTabs.tabs(legs, int(c["current"]) ?: 0, int(c["selected"]) ?: 0, clock)
            val want = c["want"]!!.jsonArray.map { it.jsonObject }
            assertEquals(name, want.size, got.size)
            for ((g, w) in got.zip(want)) {
                assertEquals(name, str(w["chip"]), g.chip)
                assertEquals(name, str(w["at"]), g.at)
                assertEquals(name, str(w["state"]), g.state)
                assertEquals(name, str(w["tone"]), g.tone.key)
                assertEquals(name, bool(w["struck"]), g.struck)
                assertEquals(name, bool(w["selected"]), g.selected)
                assertEquals(name, str(w["aria"]), g.aria)
            }
        }
    }

    @Test fun subAndTitle() {
        for (c in list("sub")) assertEquals(str(c["want"]), RideTabs.sub(leg(c["leg"]), int(c["index"]) ?: 0, int(c["current"]) ?: 0, dbl(c["now"]) ?: 0.0, int(c["gps"])))
        for (c in list("title")) assertEquals(str(c["want"]), RideTabs.title(leg(c["leg"])))
    }

    @Test fun banners() {
        assertTrue(list("banners").isNotEmpty())
        for (c in list("banners")) {
            val name = str(c["name"])
            val got = RideTabs.banners(leg(c["leg"]), bool(c["current"]), clock)
            val want = c["want"]!!.jsonArray.map { it.jsonObject }
            assertEquals(name, want.size, got.size)
            for ((g, w) in got.zip(want)) {
                assertEquals(name, str(w["kind"]), g.kind)
                assertEquals(name, str(w["title"]), g.title)
                assertEquals(name, str(w["detail"]), g.detail)
                assertEquals(name, bool(w["warn"]), g.warn)
            }
        }
    }

    @Test fun change() {
        for (c in list("change")) {
            val name = str(c["name"])
            val got = RideTabs.change(leg(c["a"]), leg(c["b"]))
            val w = c["want"]
            if (w == null || w is JsonNull) { assertNull(name, got); continue }
            val o = w.jsonObject
            assertEquals(name, int(o["minutes"]), got?.minutes)
            assertEquals(name, str(o["text"]), got?.text)
            assertEquals(name, bool(o["warn"]), got?.warn)
        }
        for (c in list("platforms")) assertEquals(str(c["want"]), RideTabs.platforms(str(c["a"]), str(c["b"])))
    }

    @Test fun endAndGreen() {
        for (c in list("end")) assertEquals(str(c["want"]), RideTabs.end(int(c["walk"]) ?: 0, str(c["place"]) ?: "", dbl(c["at"]), clock))
        for (c in list("nextTag")) {
            val t = RideTabs.nextTag(int(c["minutes"]) ?: 0, bool(c["live"]))
            assertEquals(str(c["want"]), t.first)
            assertEquals(bool(c["green"]), t.second)
        }
        for (c in list("greenMinutes")) assertEquals(c["want"]!!.jsonPrimitive.boolean, RideTabs.greenMinutes(int(c["minutes"]), bool(c["live"])))
    }

    @Test fun demoStates() {
        assertEquals(RideTabs.Demo.values().size, list("demo").size)
        for (c in list("demo")) {
            val s = RideTabs.Demo.values().first { it.key == str(c["state"]) }
            val w = c["want"]!!.jsonObject
            val legs = RideTabs.demoLegs(leg(c["first"]), s, dbl(c["now"]) ?: 0.0, clock)
            assertEquals(s.key, int(w["count"]), legs.size)
            assertEquals(s.key, str(w["icState"]), RideTabs.state(legs[1], 1, 0).first)
            val b = RideTabs.banners(legs[1], false, clock)
            assertEquals(s.key, w["banners"]!!.jsonArray.map { str(it) }, b.map { it.kind })
            str(w["detail"])?.let { assertEquals(s.key, it, b.firstOrNull()?.detail) }
            assertEquals(s.key, bool(w["changeWarn"]), RideTabs.change(legs[1], legs[2])?.warn)
        }
    }

    @Test fun stand() {
        assertTrue(list("stand").isNotEmpty())
        for (c in list("stand")) {
            val ls = c["letters"]!!.jsonArray.map { it.jsonObject }.map { (str(it["letter"]) ?: "") to (dbl(it["x"]) ?: 0.0) }
            assertEquals(str(c["want"]), RideTabs.stand(dbl(c["start"]) ?: 0.0, dbl(c["end"]) ?: 0.0, ls))
        }
    }
}
