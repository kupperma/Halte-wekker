package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import nl.haltewekker.ride.BoardStart
import nl.haltewekker.ride.WaitStart
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.10.23, iOS 0.43.2 `BoardStartTests`) Starting the ride by itself sooner, on the one you're on (`BoardStart`): a stop
 * near with more legs after it, the way it watched, the planned bus by its route; against docs/board-start-vectors.json.
 */
class BoardStartTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/board-start-vectors.json", "../docs/board-start-vectors.json", "docs/board-start-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val t0 = 8_000_000.0

    private fun point(e: JsonElement): GeoPoint { val n = e.jsonArray.map { it.jsonPrimitive.double }; return GeoPoint(n[0], n[1]) }
    private fun fixes(c: JsonObject) = c["fixes"]!!.jsonArray.map { e ->
        val n = e.jsonArray.map { it.jsonPrimitive.double }
        Fix(t0 + n[0], GeoPoint(n[1], n[2]), n[3], n[4], -1.0)
    }
    private fun JsonObject.d(k: String) = this[k]!!.jsonPrimitive.double
    private fun JsonObject.name() = this["name"]?.jsonPrimitive?.content ?: ""

    @Test fun refuses() {
        val list = v["refuses"]!!.jsonArray
        assertTrue(list.size >= 5)
        for (e in list) {
            val c = e.jsonObject
            val d = c["stopMetres"]!!.let { if (it is JsonNull) null else it.jsonPrimitive.double }
            val got = BoardStart.refuses(d, c.d("accuracy"), c["legsLeft"]!!.jsonPrimitive.int, c["movingNow"]!!.jsonPrimitive.boolean)
            assertEquals(c.name(), c["expect"]!!.jsonPrimitive.boolean, got)
        }
    }

    @Test fun movingNow() {
        for (e in v["movingNow"]!!.jsonArray) {
            val c = e.jsonObject
            assertEquals(c.name(), c["expect"]!!.jsonPrimitive.boolean, BoardStart.movingNow(fixes(c), t0 + c.d("now")))
        }
    }

    @Test fun way() {
        for (e in v["way"]!!.jsonArray) {
            val c = e.jsonObject
            val screen = c["onScreen"]!!.jsonArray.map { it.jsonPrimitive.content }
            val watched = c["watched"]!!.jsonPrimitive.contentOrNull
            val got = BoardStart.way(c["tripId"]!!.jsonPrimitive.content, screen, watched) { it }
            assertEquals(c.name(), c["expect"]!!.jsonPrimitive.contentOrNull, got)
        }
    }

    @Test fun onRoute() {
        val list = v["onRoute"]!!.jsonArray
        assertTrue(list.size >= 10)
        for (e in list) {
            val c = e.jsonObject
            val stops = c["stops"]!!.jsonArray.map { point(it) }
            val started = c["started"]!!.let { if (it is JsonNull) null else point(it) }
            val r = BoardStart.onRoute(stops, point(c["from"]!!), t0 + c.d("departure"), started, fixes(c), t0 + c.d("now"))
            assertEquals(c.name(), c["expect"]!!.jsonPrimitive.boolean, r.fits)
            assertEquals(c.name(), c["why"]!!.jsonPrimitive.content, r.why)
        }
    }

    @Test fun gpsSure() = assertEquals(v["gpsSure"]!!.jsonPrimitive.double, WaitStart.GPS_SURE, 0.0)

    @Test fun needed() {
        val rules = WaitStart.Rules(oneLook = 100.0, close = 30.0)
        for (e in v["needed"]!!.jsonArray) {
            val c = e.jsonObject
            val k = WaitStart.Candidate("a", "305·0001", "305", c.d("cost"), planned = c["planned"]!!.jsonPrimitive.boolean,
                plannedLine = c["plannedLine"]!!.jsonPrimitive.boolean, byRoute = c["byRoute"]!!.jsonPrimitive.boolean,
                gpsAge = c["gpsAge"]?.jsonPrimitive?.doubleOrNull)
            assertEquals(c.name(), c["expect"]!!.jsonPrimitive.int, WaitStart.needed(k, rules))
        }
    }

    /** A late bus without its own GPS, look by look through `WaitStart.step` as the planned one by its route: the third look starts it, never while you stand. */
    @Test fun routeCandidateStartsOnTheThirdLook() {
        val rules = WaitStart.Rules(oneLook = 100.0, close = 30.0)
        val k = WaitStart.Candidate("p", "305·0001", "305", 130.0, reaches = true, planned = true, plannedLine = true, byRoute = true)
        var s = WaitStart.State()
        val fast = WaitStart.Moving(34.0, 11.0)
        val calls = ArrayList<WaitStart.Call>()
        repeat(3) { val o = WaitStart.step(s, fast, WaitStart.Hint.NONE, listOf(k), rules); s = o.state; calls.add(o.call) }
        assertEquals(WaitStart.Call.Start("p"), calls.last())
        assertEquals(WaitStart.Call.Hold("seen 1 of 3 looks"), calls.first())
        val still = WaitStart.step(s, WaitStart.Moving(0.0, 0.0), WaitStart.Hint.NONE, listOf(k), rules)
        assertEquals(WaitStart.Call.Hold("standing"), still.call)
    }
}
