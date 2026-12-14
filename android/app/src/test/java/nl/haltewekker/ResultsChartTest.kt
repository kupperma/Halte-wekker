package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.ResultsChart
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.19.6) iOS `ResultsChartTests` (0.53.0): the trip results chart; docs/results-chart-vectors.json. */
class ResultsChartTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/results-chart-vectors.json", "../docs/results-chart-vectors.json", "docs/results-chart-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val off: Int get() = v["offset"]!!.jsonPrimitive.int
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun num(e: JsonElement?): Double = e!!.jsonPrimitive.double
    private fun opt(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.double
    private fun bool(e: JsonElement?): Boolean = e?.jsonPrimitive?.booleanOrNull ?: false
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    private fun trip(o: JsonObject) = ResultsChart.Trip(str(o["id"])!!, num(o["start"]), num(o["depart"]), num(o["arrive"]),
        o["legs"]!!.jsonArray.map { it.jsonObject }.map { ResultsChart.Leg(str(it["kind"])!!, str(it["label"])!!, num(it["depart"]), num(it["arrive"])) },
        bool(o["tight"]), str(o["tightWords"]), str(o["via"]), bool(o["cancelled"]))
    private val trips by lazy { v["trips"]!!.jsonArray.map { trip(it.jsonObject) } }
    private fun byId(id: String?) = trips.first { it.id == id }

    @Test fun tickMath() {
        for (c in cases("ticksMath")) {
            val t = num(c["t"])
            assertEquals(num(c["floor"]), ResultsChart.floorTick(t, off), 0.0)
            assertEquals(num(c["ceil"]), ResultsChart.ceilTick(t, off), 0.0)
            assertEquals(num(c["round"]), ResultsChart.roundTick(t, off), 0.0)
        }
    }

    @Test fun limitsAndInitial() {
        for (c in cases("limits")) {
            assertEquals(str(c["name"]), num(c["min"]), ResultsChart.minStart(num(c["now"]), off), 0.0)
            assertEquals(str(c["name"]), num(c["max"]), ResultsChart.maxStart(opt(c["last"]), num(c["now"]), off), 0.0)
        }
        for (c in cases("initial"))
            assertEquals(str(c["name"]), num(c["want"]), ResultsChart.initialStart(num(c["now"]), opt(c["anchor"]), bool(c["arriveBy"]), off), 0.0)
    }

    @Test fun settleStepMore() {
        for (c in cases("settle"))
            assertEquals(str(c["name"]), num(c["want"]), ResultsChart.settle(num(c["start"]), num(c["current"]), num(c["projected"]),
                num(c["min"]), num(c["max"]), bool(c["reduceMotion"]), off), 0.0)
        for (c in cases("step"))
            assertEquals(str(c["name"]), num(c["want"]), ResultsChart.step(num(c["start"]), c["by"]!!.jsonPrimitive.int, num(c["min"]), num(c["max"])), 0.0)
        for (c in cases("needsMore"))
            assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean, ResultsChart.needsMore(num(c["start"]), opt(c["loadedUntil"])))
    }

    @Test fun ticks() {
        for (c in cases("ticks")) {
            val got = ResultsChart.ticks(num(c["view"]), num(c["width"]), off)
            val want = c["want"]!!.jsonArray.map { it.jsonObject }
            assertEquals(str(c["name"]), want.size, got.size)
            got.zip(want).forEach { (g, w) ->
                assertEquals(num(w["t"]), g.t, 0.0)
                assertEquals(num(w["x"]), g.x, 0.01)
                assertEquals(bool(w["full"]), g.full)
                assertEquals(str(w["text"]), g.text)
                assertEquals("${str(c["name"])} ${g.text}", bool(w["visible"]), g.visible)
            }
        }
    }

    @Test fun crossings() {
        for (c in cases("crossings")) {
            val g = ResultsChart.crossings(num(c["from"]), num(c["to"]), num(c["now"]), off)
            val w = c["want"]!!.jsonObject
            assertEquals(str(c["name"]), w["hours"]!!.jsonPrimitive.int, g.hours)
            assertEquals(str(c["name"]), bool(w["now"]), g.now)
        }
    }

    @Test fun stateRowsBest() {
        for (c in cases("state")) assertEquals(str(c["name"]), str(c["want"]), ResultsChart.state(byId(str(c["id"])), num(c["now"])).key)
        val can = v["stateCancelled"]!!.jsonObject
        assertEquals(str(can["want"]), ResultsChart.state(trip(can["trip"]!!.jsonObject), num(can["now"])).key)
        for (c in cases("rows"))
            assertEquals(str(c["name"]), c["want"]!!.jsonArray.map { str(it) }, ResultsChart.rows(trips, num(c["start"]), { ResultsChart.catchable(it, num(c["now"])) }, str(c["best"]), c["max"]!!.jsonPrimitive.int).map { it.id })
        val field = v["fieldTrips"]!!.jsonArray.map { trip(it.jsonObject) }
        for (c in cases("best")) {
            val ids = c["ids"]!!.jsonArray.map { str(it) }
            assertEquals(str(c["name"]), str(c["want"]), ResultsChart.best((trips + field).filter { it.id in ids }, { ResultsChart.catchable(it, num(c["now"])) }, str(c["fastest"])))
        }
    }

    @Test fun segmentsPlaceStrip() {
        for (c in cases("segments")) {
            val got = ResultsChart.segments(byId(str(c["id"])))
            val want = c["want"]!!.jsonArray.map { it.jsonObject }
            assertEquals(want.size, got.size)
            got.zip(want).forEach { (g, w) ->
                assertEquals(str(w["kind"]), g.kind); assertEquals(num(w["from"]), g.from, 0.0); assertEquals(num(w["to"]), g.to, 0.0)
                assertEquals(str(w["label"]), g.label); assertEquals(str(w["mode"]), g.mode)
            }
        }
        for (c in cases("place")) {
            val g = ResultsChart.place(num(c["from"]), num(c["to"]), num(c["origin"]), num(c["width"]), num(c["minWidth"]))
            val w = c["want"]!!.jsonObject
            assertEquals(str(c["name"]), num(w["x"]), g.x, 0.01)
            assertEquals(str(c["name"]), num(w["w"]), g.w, 0.01)
        }
        for (c in cases("strip")) {
            val got = ResultsChart.strip(byId(str(c["id"])))
            val want = c["want"]!!.jsonArray.map { it.jsonObject }
            assertEquals(want.size, got.size)
            got.zip(want).forEach { (g, w) -> assertEquals(str(w["kind"]), g.kind); assertEquals(num(w["f"]), g.f, 0.001) }
        }
    }

    /** (0.20.2) Whole bars: the track fits the rows, the flag's room on the right, labels only where they fit. */
    @Test fun spanScaleFits() {
        for (c in cases("span")) {
            val ids = c["ids"]!!.jsonArray.map { str(it) }
            assertEquals(str(c["name"]), num(c["want"]), ResultsChart.span(trips.filter { it.id in ids }, num(c["start"])), 0.0)
        }
        for (c in cases("scale")) assertEquals(num(c["want"]), ResultsChart.scale(num(c["width"]), num(c["span"])), 0.000001)
        for (c in cases("placeScaled")) {
            val p = ResultsChart.place(num(c["from"]), num(c["to"]), num(c["origin"]), 0.0, num(c["minWidth"]), num(c["scale"]))
            val w = c["want"]!!.jsonObject
            assertEquals(str(c["name"]), num(w["x"]), p.x, 0.01)
            assertEquals(str(c["name"]), num(w["w"]), p.w, 0.01)
        }
        for (c in cases("ticksScaled")) {
            val got = ResultsChart.ticks(num(c["view"]), num(c["width"]), off, num(c["scale"]))
            val want = c["want"]!!.jsonArray.map { it.jsonObject }
            assertEquals(str(c["name"]), want.size, got.size)
            got.zip(want).forEach { (g, w) ->
                assertEquals(num(w["t"]), g.t, 0.0); assertEquals(num(w["x"]), g.x, 0.01)
                assertEquals(str(w["text"]), g.text); assertEquals(bool(w["visible"]), g.visible)
            }
        }
        for (c in cases("labelFits")) assertEquals(bool(c["want"]), ResultsChart.labelFits(num(c["text"]), num(c["bar"])))
        for (c in cases("laterHint")) assertEquals(str(c["want"]), ResultsChart.laterHint(bool(c["atEnd"]), bool(c["loading"])))
    }

    @Test fun words() {
        val w = v["words"]!!.jsonObject
        fun list(k: String) = w[k]!!.jsonArray.map { it.jsonObject }
        for (c in list("hhmm")) assertEquals(str(c["want"]), ResultsChart.hhmm(num(c["t"]), off))
        for (c in list("range")) assertEquals(str(c["want"]), ResultsChart.rangeText(num(c["start"]), off))
        for (c in list("bubble")) assertEquals(str(c["want"]), ResultsChart.bubble(bool(c["later"]), num(c["start"]), off))
        for (c in list("announcement")) assertEquals(str(c["want"]), ResultsChart.announcement(num(c["start"]), c["count"]!!.jsonPrimitive.int, off))
        for (c in list("duration")) assertEquals(str(c["want"]), ResultsChart.duration(c["minutes"]!!.jsonPrimitive.int))
        for (c in list("bestWord")) assertEquals(str(c["want"]), ResultsChart.bestWord(str(c["dest"])!!, bool(c["home"])))
        val extra = v["tagTrips"]!!.jsonArray.map { trip(it.jsonObject) }
        for (c in cases("tags")) {
            val g = ResultsChart.tag((trips + extra).first { it.id == str(c["id"]) }, bool(c["best"]), str(c["bestWord"])!!)
            val want = c["want"]!!.jsonObject
            assertEquals(str(want["text"]), g.text); assertEquals(str(want["tone"]), g.tone)
        }
        for (c in cases("labels"))
            assertEquals(str(c["want"]), byId(str(c["id"])).let { t -> ResultsChart.label(t, ResultsChart.state(t, num(c["now"])).key, bool(c["best"]), str(c["bestWord"])!!, off) })
        val lc = v["labelCancelled"]!!.jsonObject
        assertEquals(str(lc["want"]), trip(lc["trip"]!!.jsonObject).let { t -> ResultsChart.label(t, ResultsChart.state(t, num(lc["now"])).key, false, "Best way home", off) })
    }
}
