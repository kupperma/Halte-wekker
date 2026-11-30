package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import nl.haltewekker.ride.VehicleSpeed
import nl.haltewekker.ride.WaitStart
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.10.17, iOS 0.42.21 `VehicleSpeedTests`) Moving at bus or train speed by your fixes, rough ones too, and any vehicle
 * heading your way (`VehicleSpeed`), against docs/vehicle-speed-vectors.json (the vectors iOS checks too).
 */
class VehicleSpeedTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/vehicle-speed-vectors.json", "../docs/vehicle-speed-vectors.json", "docs/vehicle-speed-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val t0 = 8_000_000.0

    private fun fix(e: kotlinx.serialization.json.JsonElement): Fix {
        val n = e.jsonArray.map { it.jsonPrimitive.double }
        assertEquals(5, n.size)
        return Fix(t0 + n[0], GeoPoint(n[1], n[2]), n[3], n[4], -1.0)
    }
    private fun fixes(c: JsonObject) = c["fixes"]!!.jsonArray.map { fix(it) }
    private fun JsonObject.d(k: String) = this[k]!!.jsonPrimitive.double
    private fun JsonObject.name() = this["name"]?.jsonPrimitive?.content ?: ""

    @Test fun stepSpeed() {
        val list = v["step"]!!.jsonArray
        assertTrue(list.size >= 5)
        for (e in list) {
            val c = e.jsonObject
            val a = fix(c["a"]!!); val b = fix(c["b"]!!)
            assertEquals(c.name(), c.d("expect"), VehicleSpeed.stepSpeed(a, b), 0.5)
            assertEquals(c.name(), c.d("expect"), WaitStart.stepSpeed(a, b), 0.5)
        }
    }

    @Test fun moving() {
        val list = v["moving"]!!.jsonArray
        assertTrue(list.size >= 5)
        for (e in list) {
            val c = e.jsonObject
            val m = WaitStart.moving(fixes(c), t0 + c.d("now"))
            c["minSeconds"]?.let { assertTrue(c.name(), m.seconds >= it.jsonPrimitive.double) }
            c["maxSeconds"]?.let { assertTrue(c.name(), m.seconds <= it.jsonPrimitive.double) }
            val rule = WaitStart.movingRule(m, WaitStart.Hint.NONE)
            if ((c["notRide"] as? JsonPrimitive)?.boolean == true) assertNotNull(c.name(), rule)
            else if (c.containsKey("rule")) {
                val want = c["rule"]
                assertEquals(c.name(), if (want == null || want is JsonNull) null else want.jsonPrimitive.content, rule)
            }
        }
    }

    @Test fun suspect() {
        val list = v["suspect"]!!.jsonArray
        assertTrue(list.size >= 5)
        for (e in list) {
            val c = e.jsonObject
            assertEquals(c.name(), c["expect"]!!.jsonPrimitive.boolean, VehicleSpeed.suspect(fixes(c), t0 + c.d("now")))
        }
    }

    @Test fun detectWithinAMinute() {
        for (e in v["detect"]!!.jsonArray) {
            val c = e.jsonObject
            val all = fixes(c)
            val every = c.d("every"); val moved = c.d("movedAt"); val within = c.d("within")
            val end = all.last().t - t0
            var found: Double? = null
            var t = every
            while (t <= end && found == null) {
                val now = t0 + t
                val seen = all.filter { it.t <= now }
                if (WaitStart.movingRule(WaitStart.moving(seen, now), WaitStart.Hint.NONE) == null) found = t
                t += every
            }
            assertNotNull(c.name(), found)
            assertTrue(found!! > moved)
            assertTrue(c.name(), found - moved <= within)
        }
    }

    @Test fun kind() {
        for (e in v["kind"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c["expect"]!!.jsonPrimitive.content, VehicleSpeed.kind(c.d("speed"), c.d("stretch")).raw)
        }
        assertTrue(VehicleSpeed.fits(VehicleSpeed.Kind.ANY, false))
        assertTrue(!VehicleSpeed.fits(VehicleSpeed.Kind.TRAIN, false))
        assertTrue(VehicleSpeed.fits(VehicleSpeed.Kind.TRAIN, true))
    }

    @Test fun heading() {
        for (e in v["heading"]!!.jsonArray) {
            val c = e.jsonObject
            val h = c["here"]!!.jsonArray.map { it.jsonPrimitive.double }
            val g = c["goal"]!!.jsonArray.map { it.jsonPrimitive.double }
            val stops = c["stops"]!!.jsonArray.map { s ->
                val a = s as JsonArray
                WaitStart.Stop(a[0].jsonPrimitive.content, GeoPoint(a[1].jsonPrimitive.double, a[2].jsonPrimitive.double), null)
            }
            assertEquals(c.name(), c["expect"]!!.jsonPrimitive.boolean, VehicleSpeed.heading(stops, GeoPoint(h[0], h[1]), GeoPoint(g[0], g[1]), t0))
        }
    }

    // MARK: any train heading your way, when none takes you on to your stops

    private fun cand(id: String, line: String, gps: Double?, reaches: Boolean?, toward: Boolean?) =
        WaitStart.Candidate(id = id, label = "$line·${id.takeLast(4)}", line = line, cost = 8.0, gpsAge = gps, gpsFor = 90.0,
            reaches = reaches, toward = toward)

    private val rules = WaitStart.Rules(oneLook = 20.0, close = 60.0)
    private val riding = WaitStart.Moving(40.0, 25.0)

    @Test fun anyTrainHeadingYourWay_startsOnIt_notWrongBus() {
        var s = WaitStart.State()
        val calls = ArrayList<WaitStart.Call>()
        repeat(3) {
            val out = WaitStart.step(s, riding, WaitStart.Hint.NONE, listOf(cand("spr-6431", "SPR", 20.0, false, true)), rules)
            s = out.state; calls.add(out.call)
        }
        assertEquals(WaitStart.Call.Hold("seen 1 of 2 looks (your way)"), calls[0])
        assertEquals(WaitStart.Call.Start("spr-6431"), calls[1])
    }

    @Test fun byItsTimes_needsThreeLooks() {
        var s = WaitStart.State()
        var first: Int? = null
        for (k in 1..4) {
            val out = WaitStart.step(s, riding, WaitStart.Hint.NONE, listOf(cand("spr-6431", "SPR", null, false, true)), rules)
            s = out.state
            if (out.call is WaitStart.Call.Start && first == null) first = k
        }
        assertEquals(3, first)
    }

    @Test fun notYourWay_stillTheWrongBusAlert() {
        val out = WaitStart.step(WaitStart.State(), riding, WaitStart.Hint.NONE, listOf(cand("ic-3541", "IC", 10.0, false, false)), rules)
        assertEquals(WaitStart.Call.WrongBus("ic-3541"), out.call)
    }

    @Test fun standing_neverStarts() {
        val out = WaitStart.step(WaitStart.State(), WaitStart.Moving(0.0, 0.0), WaitStart.Hint.NONE,
            listOf(cand("spr-6431", "SPR", 20.0, false, true)), rules)
        assertEquals(WaitStart.Call.Hold("standing"), out.call)
    }

    @Test fun how() {
        assertEquals("by speed · 52 km/h for 40 s", VehicleSpeed.how(WaitStart.Moving(40.0, 14.5), VehicleSpeed.Kind.ANY))
        assertEquals("by speed · 144 km/h for 35 s · train only", VehicleSpeed.how(WaitStart.Moving(35.0, 40.0), VehicleSpeed.Kind.TRAIN))
    }
}
