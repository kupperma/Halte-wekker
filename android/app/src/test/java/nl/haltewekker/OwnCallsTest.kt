package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.BetterStop
import nl.haltewekker.match.OwnCalls
import nl.haltewekker.match.TrainRules
import nl.haltewekker.ride.RideTabs
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.21.30) iOS `OwnCallsTests` (0.54.28): the vehicle you're on by its own calls, against docs/own-calls-vectors.json. */
class OwnCallsTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/own-calls-vectors.json", "../docs/own-calls-vectors.json", "docs/own-calls-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun dbl(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun int(e: JsonElement?): Int? = if (e == null || e is JsonNull) null else e.jsonPrimitive.intOrNull
    private fun bool(e: JsonElement?): Boolean = if (e == null || e is JsonNull) false else e.jsonPrimitive.booleanOrNull ?: false
    private fun point(e: JsonElement?): GeoPoint? {
        if (e == null || e is JsonNull) return null
        val o = e.jsonObject
        return GeoPoint(dbl(o["lat"])!!, dbl(o["lon"])!!)
    }
    private fun name(e: JsonElement?): String = str(e?.jsonObject?.get("name")) ?: ""
    private val calls: List<TrainRules.Call> by lazy {
        list("calls").map { TrainRules.Call(GeoPoint(dbl(it["lat"])!!, dbl(it["lon"])!!), dbl(it["at"]), str(it["name"]) ?: "") }
    }

    @Test fun at() {
        for (c in list("at")) assertEquals(str(c["why"]) ?: "", int(c["want"]), OwnCalls.at(point(c["stop"])!!, name(c["stop"]), calls, int(c["from"]) ?: 0))
    }

    @Test fun doesntStop() {
        for (c in list("doesntStop")) {
            val some = int(c["calls"])?.let { calls.take(it) } ?: calls
            assertEquals(str(c["why"]) ?: "", bool(c["want"]), OwnCalls.doesntStop(point(c["stop"])!!, name(c["stop"]), some))
        }
    }

    @Test fun words() {
        for (c in list("words")) assertEquals(str(c["want"]), OwnCalls.words(bool(c["train"]), str(c["stop"])!!))
        for (c in list("lockHeadline")) assertEquals(str(c["want"]), OwnCalls.lockHeadline(str(c["vehicle"])!!, str(c["headsign"]) ?: "", str(c["stop"])!!))
        for (c in list("footer")) assertEquals(str(c["want"]), OwnCalls.footer(bool(c["train"]), str(c["stop"])!!))
        for (c in list("offerText")) assertEquals(str(c["want"]), OwnCalls.offerText(str(c["stop"])!!, str(c["at"])!!, str(c["then"]), str(c["dest"])!!, str(c["destAt"])!!))
        for (c in list("rideWords")) assertEquals(str(c["want"]), OwnCalls.rideWords(str(c["line"])!!, bool(c["train"]), str(c["at"])!!))
        for (c in list("log")) assertEquals(str(c["want"]), OwnCalls.log(str(c["vehicle"])!!, str(c["stop"])!!, str(c["next"]), str(c["last"])))
    }

    @Test fun next() {
        for (c in list("next")) assertEquals(str(c["why"]) ?: "", int(c["want"]), OwnCalls.next(calls, dbl(c["now"])!!))
    }

    @Test fun picks() {
        val home = point(v["home"])!!
        for (c in list("picks")) {
            val want = c["want"]!!.jsonArray.map { it.jsonPrimitive.intOrNull!! }
            assertEquals(str(c["why"]) ?: "", want, OwnCalls.picks(calls, int(c["stop"])!!, bool(c["offPlan"]), home, dbl(c["now"])!!))
        }
    }

    @Test fun best() {
        val b = v["best"]!!.jsonObject
        val options = b["options"]!!.jsonArray.map { it.jsonObject }.map { BetterStop.Option(int(it["stop"])!!, dbl(it["arrival"])!!, int(it["changes"])!!) }
        assertEquals(int(b["want"]), BetterStop.best(Double.MAX_VALUE, Int.MAX_VALUE, options)?.stop)
    }

    @Test fun hub() {
        for (c in list("hub")) {
            val cs = c["calls"]!!.jsonArray.map { it.jsonPrimitive.contentOrNull ?: "" }
            assertEquals(str(c["why"]) ?: "", str(c["want"]), OwnCalls.hub(str(c["current"])!!, str(c["listed"]), listOf("hertogenbosch", "eindhoven"), cs))
        }
    }

    @Test fun legDoneAndTabState() {
        for (c in list("legDone")) assertEquals(str(c["why"]) ?: "", bool(c["want"]), OwnCalls.legDone(int(c["index"])!!, int(c["current"])!!, dbl(c["dep"]), dbl(c["now"])))
        for (c in list("tabState")) {
            val l = RideTabs.LegIn(false, "141", "Bus 141", "Tilburg, Wagnerplein", "Tilburg, Centraal Station", dep = dbl(c["dep"]))
            val (st, tone) = RideTabs.state(l, int(c["index"])!!, int(c["current"])!!, dbl(c["now"]))
            assertEquals(str(c["why"]) ?: "", str(c["want"]), st)
            assertEquals(str(c["tone"]), tone.name.lowercase())
        }
    }

    @Test fun reaches() {
        for (c in list("reaches")) assertEquals(str(c["why"]) ?: "", bool(c["want"]), OwnCalls.reaches(point(c["last"]), point(c["dest"])))
    }
}
