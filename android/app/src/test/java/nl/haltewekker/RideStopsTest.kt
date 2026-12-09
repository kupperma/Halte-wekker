package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.ride.RideStops
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.19.9, iOS 0.52.5 `RideStopsVectorTests`) where to get off a bus you didn't plan, every stop on the bar. */
class RideStopsTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/ride-stops-vectors.json", "../docs/ride-stops-vectors.json", "docs/ride-stops-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean ?: false
    private fun point(e: JsonElement?) = e!!.jsonObject.let { GeoPoint(it.dn("lat")!!, it.dn("lon")!!) }
    private fun calls(c: JsonObject) = c["calls"]!!.jsonArray.map { val o = it.jsonObject; RideStops.Call(o.s("name") ?: "", point(o["point"]), o.dn("arrival")) }

    @Test fun constants() {
        assertEquals(v.dn("streets")!!, RideStops.STREETS, 0.0)
        assertEquals(v.dn("minGain")!!.toInt(), RideStops.MIN_GAIN)
        assertEquals(v.dn("sameStop")!!, RideStops.SAME_STOP, 0.0)
        assertEquals(v.dn("gapLabel")!!, RideStops.GAP_LABEL, 0.0)
        assertEquals(v.dn("shown")!!.toInt(), RideStops.SHOWN)
    }

    @Test fun nearest() {
        for (e in v["nearest"]!!.jsonArray) {
            val c = e.jsonObject
            val got = RideStops.nearest(calls(c), c.dn("from")!!.toInt(), c.dn("current")!!.toInt(), point(c["place"]), c.dn("speed")!!)
            assertEquals(c.s("name"), c.dn("want")?.toInt(), got)
        }
    }

    @Test fun notOn() {
        for (e in v["notOn"]!!.jsonArray) {
            val c = e.jsonObject
            val own = c["own"]!!.jsonArray.map { val o = it.jsonObject; RideStops.Own(o.s("name") ?: "", point(o["point"])) }
            assertEquals(c.s("name"), c.s("want"), RideStops.notOn(own, calls(c), c.dn("from")!!.toInt(), c.s("line") ?: "", c.b("isTrain"), c.s("nearest")))
        }
    }

    /** (0.21.28, iOS 0.54.26) The long run under the bar, with its ends: 9 December's IC to Breda, past and before Tilburg. */
    @Test fun run() {
        val cases = v["run"]!!.jsonArray
        assertEquals(true, cases.isNotEmpty())
        for (e in cases) {
            val c = e.jsonObject
            val name = c.s("name")
            val stops = c["stops"]!!.jsonArray.map { val o = it.jsonObject; (o.s("name") ?: "") to o.dn("at") }
            val r = RideStops.run(stops, c.s("endName") ?: "", c.dn("start")!!, c.dn("end")!!, c.dn("now")!!)
            val w = c["want"]?.takeIf { it !is JsonNull }?.jsonObject
            if (w == null) { assertEquals(name, null, r); continue }
            assertEquals(name, w.s("from"), r!!.from)
            assertEquals(name, w.s("to"), r.to)
            assertEquals(name, w.dn("minutes")!!.toInt(), r.minutes)
            assertEquals(name, c.s("words"), RideStops.runWords(r))
        }
    }

    @Test fun bar() {
        for (e in v["bar"]!!.jsonArray) {
            val c = e.jsonObject
            val name = c.s("name")
            val stops = c["stops"]!!.jsonArray.map { if (it is JsonNull) null else it.jsonPrimitive.double }
            val b = RideStops.bar(stops, c.dn("start")!!, c.dn("end")!!, c.dn("now")!!)
            val dots = c["dots"]!!.jsonArray.map { it.jsonPrimitive.double }
            assertEquals(name, dots.size, b.dots.size)
            b.dots.zip(dots).forEach { (g, w) -> assertEquals(name, w, g, 1e-9) }
            val gaps = c["gaps"]!!.jsonArray.map { it.jsonObject }
            assertEquals(name, gaps.size, b.gaps.size)
            b.gaps.zip(gaps).forEach { (g, w) ->
                assertEquals(name, w.dn("from")!!, g.from, 1e-9); assertEquals(name, w.dn("to")!!, g.to, 1e-9)
                assertEquals(name, w.dn("minutes")!!.toInt(), g.minutes)
            }
        }
    }

    @Test fun listAndWords() {
        for (e in v["list"]!!.jsonArray) {
            val c = e.jsonObject
            val l = RideStops.list(c.dn("count")!!.toInt(), c.b("open"))
            assertEquals(c.dn("rows")!!.toInt(), l.first); assertEquals(c.dn("more")!!.toInt(), l.second)
        }
        val w = v["words"]!!.jsonObject
        for (e in w["more"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("want"), RideStops.moreWords(c.dn("n")!!.toInt())) }
        for (e in w["gap"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("want"), RideStops.gapWords(c.dn("minutes")!!.toInt())) }
        for (e in w["set"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("want"), RideStops.setWords(c.s("name") ?: "")) }
    }
}
