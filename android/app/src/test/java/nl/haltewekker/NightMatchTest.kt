package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import nl.haltewekker.ride.ChangeLook
import nl.haltewekker.ride.MovingWith
import nl.haltewekker.ride.WaitStart
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.21.31, iOS 0.54.29 `NightMatchTests`) The night fix of 10 December, which vehicle you are on, against
 * docs/night-match-vectors.json (iOS checks the same; `confirm` is iOS only): a rough fix never judges a bus, a tie is
 * no pick, not again on the one you just ended a ride on, another kind than planned only by its own fresh GPS, and after
 * a change not the one you got off (`ChangeLook`).
 */
class NightMatchTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/night-match-vectors.json", "../docs/night-match-vectors.json", "docs/night-match-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val t0 = 9_000_000.0

    private fun fix(e: JsonElement): Fix {
        val n = e.jsonArray.map { it.jsonPrimitive.double }
        return Fix(t0 + n[0], GeoPoint(n[1], n[2]), n[3], n[4], -1.0)
    }
    private fun JsonObject.d(k: String) = this[k]!!.jsonPrimitive.double
    private fun JsonObject.dn(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.b(k: String) = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.booleanOrNull

    private fun vehicle(c: JsonObject) = MovingWith.Vehicle(c.s("id")!!, c["isTrain"]!!.jsonPrimitive.boolean, GeoPoint(c.d("lat"), c.d("lon")),
        t0 + c.d("at"), c.dn("bearing"), c.dn("speed"), null)

    @Test fun rough() {
        val cases = v["rough"]!!.jsonArray
        assertTrue(cases.size >= 6)
        for (e in cases) {
            val c = e.jsonObject
            val name = c.s("name")!!
            val now = t0 + c.d("now")
            val y = MovingWith.you(c["you"]!!.jsonArray.map { fix(it) }, now)
            assertNotNull(name, y)
            val r = MovingWith.judge(vehicle(c["vehicle"]!!.jsonObject), y!!, now)
            val want = c.s("expect")!!
            if (want == "fit") {
                assertNotNull(name, r.fit)
                c.dn("maxCost")?.let { assertTrue(name, r.fit!!.cost <= it) }
                c.dn("minCost")?.let { assertTrue(name, r.fit!!.cost >= it) }
                c.b("sameWay")?.let { assertEquals(name, it, r.fit!!.sameWay) }
            } else {
                assertEquals(name, want, r.miss?.words)
            }
        }
    }

    @Test fun pickNineDecember() {
        val c = v["pick"]!!.jsonObject
        val now = t0 + c.d("now")
        val out = MovingWith.pick(c["vehicles"]!!.jsonArray.map { vehicle(it.jsonObject) }, c["you"]!!.jsonArray.map { fix(it) }, now)
        assertEquals(c["fits"]!!.jsonPrimitive.int, out.first.size)
        assertEquals(c["rough"]!!.jsonPrimitive.int, out.second[MovingWith.Miss.ROUGH])
    }

    @Test fun settle() {
        for (e in v["settle"]!!.jsonArray) {
            val c = e.jsonObject
            val fits = c["fits"]!!.jsonArray.map { r ->
                val a = r.jsonArray
                MovingWith.Fit(a[0].jsonPrimitive.content, 0.0, a[1].jsonPrimitive.double, null, 10.0)
            }
            val (got, tied) = MovingWith.settle(fits)
            assertEquals(c.s("name"), c["expect"]!!.jsonArray.map { it.jsonPrimitive.content }, got.map { it.id })
            assertEquals(c.s("name"), c["tied"]!!.jsonPrimitive.int, tied)
        }
    }

    @Test fun ended() {
        for (e in v["ended"]!!.jsonArray) {
            val c = e.jsonObject
            val rides = c["rides"]!!.jsonObject.mapValues { t0 + it.value.jsonPrimitive.double }
            val want = c["expect"]!!.jsonArray.map { it.jsonPrimitive.content }.toSet()
            assertEquals(c.s("name"), want, WaitStart.ended(rides, t0 + c.d("now")))
        }
    }

    @Test fun sinceEightDecember() {
        val c = v["since"]!!.jsonObject
        val fixes = c["fixes"]!!.jsonArray.map { fix(it) }
        val now = t0 + c.d("now")
        val all = WaitStart.moving(fixes, now)
        val since = WaitStart.moving(WaitStart.since(fixes, t0 + c.d("ended")), now)
        assertTrue("all ${all.seconds}", all.seconds >= c.d("allAtLeast"))
        assertTrue("since ${since.seconds}", since.seconds <= c.d("sinceAtMost"))
        assertEquals(fixes.size, WaitStart.since(fixes, null).size)
    }

    @Test fun step() {
        val rules = WaitStart.Rules(oneLook = 20.0, close = 60.0)
        val moving = WaitStart.Moving(60.0, 12.0)
        for (e in v["step"]!!.jsonArray) {
            val c = e.jsonObject
            val name = c.s("name")!!
            val ended = c["ended"]!!.jsonArray.map { it.jsonPrimitive.content }.toSet()
            val cands = c["candidates"]!!.jsonArray.map { it.jsonObject }.map { o ->
                WaitStart.Candidate(id = o.s("id")!!, label = o.s("id")!!, line = "", cost = o.d("cost"), gpsAge = o.dn("gpsAge"), gpsFor = o.dn("gpsFor"),
                    reaches = o.b("reaches"), toward = o.b("toward"), planned = o.b("planned") ?: false,
                    plannedLine = o.b("plannedLine") ?: false, otherKind = o.b("otherKind") ?: false)
            }.filter { it.id !in ended }
            var s = WaitStart.State()
            var started: Pair<String, Int>? = null
            val told = mutableListOf<String>()      // the wrong-bus alerts it gave
            for (n in 1..c["looks"]!!.jsonPrimitive.int) {
                if (started != null) break
                val out = WaitStart.step(s, moving, WaitStart.Hint.NONE, cands, rules)
                s = out.state
                val call = out.call
                if (call is WaitStart.Call.Start) started = call.id to n
                if (call is WaitStart.Call.WrongBus) told += call.id
            }
            val want = c.s("expect")!!
            if (want == "hold") {
                assertNull(name, started)
                assertEquals(name, emptyList<String>(), told)
            } else if (want.startsWith("wrongBus:")) {
                assertNull(name, started)
                assertEquals(name, listOf(want.removePrefix("wrongBus:")), told)
            } else {
                assertEquals(name, emptyList<String>(), told)
                assertEquals(name, want, started?.let { "start:" + it.first })
                c["at"]?.let { assertEquals(name, it.jsonPrimitive.int, started?.second) }
            }
        }
    }

    @Test fun changeLook() {
        val cl = v["changeLook"]!!.jsonObject
        for (e in cl["excluded"]!!.jsonArray) {
            val c = e.jsonObject
            val want = c["expect"]!!.jsonArray.map { it.jsonPrimitive.content }.toSet()
            assertEquals(c.s("name"), want, ChangeLook.excluded(c.s("changeFrom"), c.s("leg"), c["index"]!!.jsonPrimitive.int))
        }
        for (e in cl["accepts"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.s("name"), c.b("expect"), ChangeLook.accepts(c.b("foundIsTrain")!!, c.b("byGPS")!!, c.b("legIsTrain")!!, c["index"]!!.jsonPrimitive.int))
        }
    }
}
