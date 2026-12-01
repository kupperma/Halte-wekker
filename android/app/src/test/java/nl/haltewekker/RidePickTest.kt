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
import nl.haltewekker.match.RidePick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.12.1, iOS 0.45.1 `RidePickVectorTests`) the "I'm actually on…" list against docs/ride-pick-vectors.json, with 1 December in Breda. */
class RidePickTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/ride-pick-vectors.json", "../docs/ride-pick-vectors.json", "docs/ride-pick-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean ?: false
    private fun JsonObject.ids(k: String) = this[k]!!.jsonArray.map { it.jsonPrimitive.content }

    private fun fit(s: String?) = RidePick.Fit.entries.first { it.key == (s ?: "none") }
    private fun row(c: JsonObject) = RidePick.Row(c.s("tripId") ?: "", c.s("line") ?: "", c.b("isTrain"), c.s("headsign") ?: "", c.dn("metres"),
        c.b("byGPS"), c.b("moves"), c.b("current"), false, fit(c.s("fit")), c.s("stop") ?: "")
    private fun dep(d: JsonObject) = RidePick.StopRide(d.s("tripId") ?: "", d.s("line") ?: "", d.b("isTrain"), d.s("headsign") ?: "", d.s("stop") ?: "",
        d.dn("time") ?: 0.0, d.dn("metres") ?: Double.POSITIVE_INFINITY, d.b("cancelled"))

    @Test fun constants() {
        assertEquals(v.dn("withYouMetres")!!, RidePick.WITH_YOU_METRES, 0.0)
        assertEquals(v.dn("withYouAge")!!, RidePick.WITH_YOU_AGE, 0.0)
        assertEquals(v.dn("stopsNear")!!, RidePick.STOPS_NEAR, 0.0)
        assertEquals(v.dn("stopsBack")!!, RidePick.STOPS_BACK, 0.0)
        assertEquals(v.dn("stopsAhead")!!, RidePick.STOPS_AHEAD, 0.0)
        assertEquals(v["perLine"]!!.jsonPrimitive.int, RidePick.PER_LINE)
        assertEquals(v["searchFrom"]!!.jsonPrimitive.int, RidePick.SEARCH_FROM)
        assertEquals(v["limit"]!!.jsonPrimitive.int, RidePick.LIMIT)
    }

    @Test fun fits() {
        for (e in v["fit"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.s("name"), c.s("expect"), RidePick.fit(c.b("passed"), c.b("byGPS"), c.dn("gpsAge"), c.dn("metres")).key)
        }
    }

    @Test fun rank() {
        val r = v["rank"]!!.jsonObject
        assertEquals(r.ids("expect"), RidePick.rank(r["rows"]!!.jsonArray.map { row(it.jsonObject) }).map { it.tripId })
    }

    @Test fun addStops() {
        for (e in v["addStops"]!!.jsonArray) {
            val c = e.jsonObject
            val rows = c["rows"]!!.jsonArray.map { row(it.jsonObject) }
            val out = RidePick.addStops(rows, c["deps"]!!.jsonArray.map { dep(it.jsonObject) }, c.dn("now") ?: 0.0)
            assertEquals(c.s("name"), c.ids("expect"), out.map { it.tripId })
            for ((id, stop) in c["expectStop"]!!.jsonObject) assertEquals(c.s("name"), stop.jsonPrimitive.content, out.first { it.tripId == id }.stop)
            for (r in out) if (rows.none { it.tripId == r.tripId }) assertTrue(!r.moves && r.fit == RidePick.Fit.NONE && r.stopTime != null)
        }
    }

    /** 1 December: the 5 is in the list with the departures around you, and "5" finds it. */
    @Test fun breda1DecemberFindsTheFive() {
        val c = v["addStops"]!!.jsonArray[0].jsonObject
        val rows = c["rows"]!!.jsonArray.map { row(it.jsonObject) }
        assertTrue(rows.none { it.line == "5" })
        assertTrue(rows.none { it.fit == RidePick.Fit.WITH_YOU })
        val out = RidePick.addStops(rows, c["deps"]!!.jsonArray.map { dep(it.jsonObject) }, 0.0)
        assertEquals(listOf("t5a", "t5b"), RidePick.matching(out, "5").map { it.tripId })
    }

    @Test fun matching() {
        val m = v["matching"]!!.jsonObject
        val rows = m["rows"]!!.jsonArray.map { row(it.jsonObject) }
        for (e in m["cases"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.s("q"), c.ids("expect"), RidePick.matching(rows, c.s("q") ?: "").map { it.tripId })
        }
    }

    @Test fun words() {
        for (e in v["words"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("expect"), RidePick.fitWords(fit(c.s("fit")))) }
        for (e in v["stopDetail"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.s("expect"), RidePick.stopDetail(c.s("stop") ?: "", c.s("time") ?: "", c.b("left")))
        }
    }

    /** The ones the on-board look can't tell from its best (`OnBoardRules.rivals`), with 1 December's look. */
    @Test fun rivals() {
        assertEquals(v.dn("rivalGap")!!, nl.haltewekker.match.OnBoardRules.RIVAL_GAP, 0.0)
        assertEquals(v["rivalMax"]!!.jsonPrimitive.int, nl.haltewekker.match.OnBoardRules.RIVAL_MAX)
        for (e in v["rivals"]!!.jsonArray) {
            val c = e.jsonObject
            val passed = c["passed"]!!.jsonArray.map { val p = it.jsonObject
                nl.haltewekker.match.OnBoardRules.Passed(p.s("id") ?: "", p.s("line") ?: "", p.dn("cost") ?: Double.NaN, p.b("timetableOnly")) }
            assertEquals(c.s("name"), c.ids("expect"), nl.haltewekker.match.OnBoardRules.rivals(passed, c.s("best") ?: ""))
        }
    }
}
