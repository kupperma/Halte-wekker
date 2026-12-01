package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.WrongRide
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.10.25, iOS 0.43.4 `WrongRideTests`) switch at once to the one that fits, against docs/wrong-ride-vectors.json, with the 27 November replay. */
class WrongRideTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/wrong-ride-vectors.json", "../docs/wrong-ride-vectors.json", "docs/wrong-ride-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean ?: false

    private fun look(c: JsonObject) = WrongRide.Look(c.dn("at")!!, c.s("best"), c.b("fits"), c.b("sameKind"), c.dn("heldMetres"))

    @Test fun constants() {
        assertEquals(v.dn("fitOffRoadTrain")!!, WrongRide.OFF_ROAD_TRAIN, 0.0)
        assertEquals(v.dn("fitOffRoadBus")!!, WrongRide.OFF_ROAD_BUS, 0.0)
        assertEquals(v.dn("fitRowGap")!!, WrongRide.ROW_GAP, 0.0)
    }

    @Test fun cases() {
        val cs = v["cases"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cs.size >= 12)
        for (c in cs) assertEquals(c.s("name"), c.s("expect"), WrongRide.switchToFitting(c["looks"]!!.jsonArray.map { look(it.jsonObject) }, c.b("train")))
    }

    @Test fun replay27November() {
        val r = v["replay"]!!.jsonObject
        val fitCost = v.dn("fitCost")!!
        val looks = ArrayList<WrongRide.Look>()
        var switchedAt: Double? = null
        for (row in r["looks"]!!.jsonArray.map { it.jsonObject }) {
            val at = row.dn("at")!!
            val best = row.s("best")
            looks.add(WrongRide.Look(at, best, row.dn("cost")?.let { it < fitCost } ?: false, best != null, row.dn("heldMetres")))
            if (switchedAt == null && WrongRide.switchToFitting(looks, true) != null) switchedAt = at
        }
        assertEquals(r.dn("switchAt"), switchedAt)
        assertTrue(switchedAt!! < r.dn("oldHoldUntil")!!)
        assertTrue(switchedAt > 85)
    }
    @Test fun offRoute() {
        val o = v["offRoute"]!!.jsonObject
        assertEquals(o.dn("offFor")!!, nl.haltewekker.ride.OffRoute.OFF_FOR, 0.0)
        val cases = o["cases"]!!.jsonArray
        assertTrue(cases.size >= 10)
        for (e in cases) {
            val c = e.jsonObject
            val looks = c["looks"]!!.jsonArray.map { val l = it.jsonObject; nl.haltewekker.ride.OffRoute.Look(l.dn("at")!!, l.dn("heldMetres"), l.dn("tripMetres")) }
            assertEquals(c.s("name"), c.b("expect"), nl.haltewekker.ride.OffRoute.due(looks, c.b("train"), c.b("otherFits"), c.b("byHand"), c.b("told")))
        }
        for (e in o["words"]!!.jsonArray) { val c = e.jsonObject; assertEquals(c.s("expect"), nl.haltewekker.ride.OffRoute.title(c.s("line") ?: "", c.b("train"))) }
        for (e in o["body"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.s("expect"), nl.haltewekker.ride.OffRoute.body(c.s("to") ?: "", c.s("line"), c.b("train"), c.s("from"), c.s("at")))
        }
    }

    /** 1 December, Breda, look by look: told once the 5 had gone its own way for a minute. */
    @Test fun offRouteBreda1December() {
        val r = v["offRoute"]!!.jsonObject["replay"]?.jsonObject ?: return
        val looks = ArrayList<nl.haltewekker.ride.OffRoute.Look>()
        var toldAt: Double? = null
        for (e in r["looks"]!!.jsonArray) {
            val l = e.jsonObject
            looks += nl.haltewekker.ride.OffRoute.Look(l.dn("at")!!, l.dn("heldMetres"))
            if (toldAt == null && nl.haltewekker.ride.OffRoute.due(looks, false, false, false, false)) toldAt = l.dn("at")
        }
        assertEquals(r.dn("toldAt"), toldAt)
    }
}
