package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import nl.haltewekker.match.VehicleMatch
import nl.haltewekker.ride.MovingWith
import nl.haltewekker.ride.WaitStart
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.10.20, iOS 0.42.25 `MovingWithTests`) What moves with you by its own GPS when your fixes are too rough for the
 * matcher, against docs/moving-with-vectors.json (the vectors iOS checks too), and the replay of the 30 November wait
 * on a train: a start within a minute once NS's positions are in.
 */
class MovingWithTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/moving-with-vectors.json", "../docs/moving-with-vectors.json", "docs/moving-with-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val t0 = 8_000_000.0

    private fun fix(e: kotlinx.serialization.json.JsonElement): Fix {
        val n = e.jsonArray.map { it.jsonPrimitive.double }
        return Fix(t0 + n[0], GeoPoint(n[1], n[2]), n[3], n[4], -1.0)
    }
    private fun JsonObject.d(k: String) = this[k]!!.jsonPrimitive.double
    private fun JsonObject.dn(k: String) = this[k]?.jsonPrimitive?.double

    private fun vehicle(c: JsonObject): MovingWith.Vehicle {
        val prev = c.dn("prevLat")?.let { GeoPoint(it, c.d("prevLon")) }
        return MovingWith.Vehicle(c["id"]!!.jsonPrimitive.content, c["isTrain"]!!.jsonPrimitive.boolean, GeoPoint(c.d("lat"), c.d("lon")),
            t0 + c.d("at"), c.dn("bearing"), c.dn("speed"), prev)
    }

    @Test fun judge() {
        val j = v["judge"]!!.jsonObject
        val you = j["you"]!!.jsonArray.map { fix(it) }
        val now = t0 + j.d("now")
        val y = MovingWith.you(you, now)
        assertNotNull(y)
        val cases = j["cases"]!!.jsonArray
        assertTrue(cases.size >= 8)
        for (e in cases) {
            val c = e.jsonObject
            val name = c["name"]!!.jsonPrimitive.content
            val r = MovingWith.judge(vehicle(c["vehicle"]!!.jsonObject), y!!, now)
            val want = c["expect"]!!.jsonPrimitive.content
            if (want == "fit") {
                assertNotNull(name, r.fit)
                c.dn("maxCost")?.let { assertTrue(name, r.fit!!.cost <= it) }
                c.dn("minCost")?.let { assertTrue(name, r.fit!!.cost >= it) }
                c["sameWay"]?.let { assertEquals(name, it.jsonPrimitive.boolean, r.fit!!.sameWay) }
            } else {
                assertEquals(name, want, r.miss?.words)
            }
        }
    }

    @Test fun lines() {
        for (e in v["lines"]!!.jsonArray) {
            val c = e.jsonObject
            val misses = c["misses"]?.jsonObject?.mapKeys { k -> MovingWith.Miss.values().first { it.words == k.key } }
                ?.mapValues { it.value.jsonPrimitive.int } ?: emptyMap()
            val got = MovingWith.part(c["name"]!!.jsonPrimitive.content, c["count"]!!.jsonPrimitive.int, misses, c["why"]?.jsonPrimitive?.content)
            assertEquals(c["expect"]!!.jsonPrimitive.content, got)
        }
        assertEquals("no candidates · ns 0 · ovapi 0 · transitous 0", MovingWith.emptyLine("ns 0", "ovapi 0", "transitous 0"))
    }

    @Test fun replay_trainWait_startsWithinAMinute() {
        val r = v["replay"]!!.jsonObject
        val fixes = r["fixes"]!!.jsonArray.map { fix(it) }
        val from = r.d("candidatesFrom"); val every = r.d("every"); val within = r.d("within")
        val want = r["expect"]!!.jsonPrimitive.content
        // the root cause: no fix under 150 m, so the matcher never had enough to judge by
        assertTrue(fixes.none { it.accuracy < VehicleMatch.MAX_ACCURACY })
        // as in the log: moving like a train by every fix, rough ones too, by the first look
        val by = t0 + r.d("movingBy")
        assertEquals(null, WaitStart.movingRule(WaitStart.moving(fixes.filter { it.t <= by }, by), WaitStart.Hint.NONE))
        val vehicles = r["vehicles"]!!.jsonArray.map { it.jsonObject }
        val end = fixes.last().t - t0
        var s = WaitStart.State()
        var started: Pair<Double, String>? = null
        var t = 30.0
        while (t <= end && started == null) {
            val now = t0 + t
            val seen = fixes.filter { it.t <= now }
            val m = WaitStart.moving(seen, now)
            val vs = vehicles.mapNotNull { o ->
                val list = o["fixes"]!!.jsonArray.map { it.jsonObject }.filter { t0 + it.d("t") <= now }
                val f = list.lastOrNull() ?: return@mapNotNull null
                val p = list.getOrNull(list.size - 2)
                MovingWith.Vehicle(o["id"]!!.jsonPrimitive.content, o["isTrain"]!!.jsonPrimitive.boolean, GeoPoint(f.d("lat"), f.d("lon")),
                    t0 + f.d("t"), f.dn("bearing"), f.dn("speed"), p?.let { GeoPoint(it.d("lat"), it.d("lon")) })
            }
            val fits = MovingWith.pick(vs, seen, now).first
            val cands = fits.map { WaitStart.Candidate(id = it.id, label = it.id, line = "IC", cost = it.cost, gpsAge = it.gpsAge, reaches = true) }
            val out = WaitStart.step(s, m, WaitStart.Hint.NONE, cands, WaitStart.RULES)
            s = out.state
            (out.call as? WaitStart.Call.Start)?.let { started = t to it.id }
            t += every
        }
        assertNotNull("never started", started)
        assertEquals(want, started!!.second)
        assertTrue("started at ${started!!.first}", started!!.first - from <= within)
    }
}
