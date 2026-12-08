package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.ChosenTrip
import nl.haltewekker.travel.DockLine
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.22.0) iOS `ChosenTripTests` (0.55.0): the T2 chosen trip page's ring, times, steps and button; docs/chosen-trip-vectors.json. */
class ChosenTripTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/chosen-trip-vectors.json", "../docs/chosen-trip-vectors.json", "docs/chosen-trip-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String = if (e == null || e is JsonNull) "" else e.jsonPrimitive.contentOrNull ?: ""
    private fun optStr(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun num(e: JsonElement?): Double = e!!.jsonPrimitive.double
    private fun opt(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.double
    private fun bool(e: JsonElement?): Boolean = e?.jsonPrimitive?.booleanOrNull ?: false
    private fun strs(e: JsonElement?): List<String> = e!!.jsonArray.map { str(it) }
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun constants() {
        val c = v["constants"]!!.jsonObject
        assertEquals(c["ringFull"]!!.jsonPrimitive.int, ChosenTrip.RING_FULL)
        assertEquals(num(c["ringSize"]), ChosenTrip.ringSize(false), 0.001)
        assertEquals(num(c["ringSizeLarge"]), ChosenTrip.ringSize(true), 0.001)
        assertEquals(num(c["heroShare"]), ChosenTrip.HERO_SHARE, 0.001)
        assertEquals(c["soon"]!!.jsonPrimitive.int, ChosenTrip.SOON)
        assertEquals(c["now"]!!.jsonPrimitive.int, ChosenTrip.NOW)
    }

    @Test fun ring() {
        for (c in cases("ring")) {
            val r = ChosenTrip.ring(c["minutes"]!!.jsonPrimitive.int)
            assertEquals("tone ${c["minutes"]}", str(c["tone"]), r.tone.key)
            assertEquals("progress ${c["minutes"]}", num(c["progress"]), r.progress, 0.001)
        }
    }

    @Test fun times() {
        for (c in cases("times")) {
            val all = c["all"]!!.jsonArray.map { it.jsonObject }.map { ChosenTrip.Time(str(it["id"]), num(it["departure"]), strs(it["lines"])) }
            val got = ChosenTrip.times(str(c["anchor"]), all, num(c["now"]))
            assertEquals(str(c["name"]), strs(c["expect"]), got)
            assert(got.size <= 3)
        }
    }

    @Test fun steps() {
        for (c in cases("steps")) {
            val rides = c["rides"]!!.jsonArray.map { it.jsonObject }.map {
                ChosenTrip.Ride(str(it["line"]), bool(it["isTrain"]), num(it["departure"]), num(it["arrival"]), str(it["fromStop"]), str(it["toStop"]),
                    optStr(it["platform"]), it["walkBefore"]!!.jsonPrimitive.int)
            }
            val got = ChosenTrip.steps(num(c["leave"]), num(c["end"]), rides, str(c["dest"]), bool(c["home"]), c["walkAfter"]!!.jsonPrimitive.int)
            val want = c["expect"]!!.jsonArray.map { it.jsonObject }
            val name = str(c["name"])
            assertEquals(name, want.size, got.size)
            for ((k, w) in want.withIndex()) {
                assertEquals("$name kind $k", str(w["kind"]), got[k].kind.key)
                assertEquals("$name at $k", num(w["at"]), got[k].at, 0.001)
                assertEquals("$name what $k", str(w["what"]), got[k].what)
                assertEquals("$name ride $k", w["ride"]?.let { if (it is JsonNull) null else it.jsonPrimitive.intOrNull }, got[k].ride)
                assertEquals("$name board $k", bool(w["board"]), got[k].board)
            }
            assertEquals(name, str(c["title"]), ChosenTrip.stepsTitle(got.size))
        }
    }

    @Test fun between() {
        for (c in cases("between")) {
            val ts = c["times"]!!.jsonArray.map { opt(it) }
            assertEquals(str(c["name"]), strs(c["expect"]),
                ChosenTrip.between(strs(c["names"]), ts, num(c["departure"]), num(c["arrival"]), str(c["from"]), str(c["to"])))
        }
    }

    @Test fun summary() {
        for (c in cases("summary")) assertEquals(str(c["expect"]), ChosenTrip.summary(str(c["duration"]), strs(c["changes"])))
    }

    @Test fun button() {
        for (c in cases("button")) {
            val p = DockLine.Primary.values().first { it.key == str(c["primary"]) }
            val (kind, title) = ChosenTrip.button(bool(c["docked"]), p, str(c["time"]), str(c["walkTitle"]), str(c["lineName"]), optStr(c["nextTime"]))
            val e = c["expect"]!!.jsonObject
            assertEquals(str(c["name"]), str(e["kind"]), kind.key)
            assertEquals(str(c["name"]), optStr(e["title"]), title)
        }
    }

    /** (0.21.25, iOS 0.54.23) The in-app notice never covers the page's header and ring. */
    @Test fun noticeSpot() {
        for (e in v["noticeSpot"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(str(c["kind"]), str(c["expect"]), ChosenTrip.noticeSpot(str(c["kind"]), c["pageUp"]!!.jsonPrimitive.booleanOrNull ?: false).raw)
        }
    }
}
