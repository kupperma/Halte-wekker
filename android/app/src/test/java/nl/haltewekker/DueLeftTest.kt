package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.live.TripUpdates
import nl.haltewekker.travel.DueLeft
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.26) iOS `DueLeftTests` (0.54.24): has the first bus really left, and OVapi's trip updates; docs/due-left-vectors.json. */
class DueLeftTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/due-left-vectors.json", "../docs/due-left-vectors.json", "docs/due-left-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun flag(o: JsonObject, k: String): Boolean = o[k]?.jsonPrimitive?.boolean ?: false
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun constants() {
        val c = v["constants"]!!.jsonObject
        assertEquals(num(c["passGrace"])!!, DueLeft.PASS_GRACE, 0.0)
        assertEquals(num(c["grace"])!!, DueLeft.GRACE, 0.0)
        assertEquals(num(c["nearMetres"])!!, DueLeft.NEAR_METRES, 0.0)
        assertEquals(num(c["maxLate"])!!, DueLeft.MAX_LATE, 0.0)
        assertEquals(num(c["askBefore"])!!, DueLeft.ASK_BEFORE, 0.0)
    }

    @Test fun vectors_verdict() {
        val cs = cases("verdict")
        assertTrue(cs.size >= 10)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val input = DueLeft.Input(num(i["scheduled"])!!, num(i["live"]), num(i["metres"]), flag(i, "moving"), num(i["now"])!!)
            assertEquals(str(c["name"]), str(c["want"]), DueLeft.verdict(input).key)
            assertEquals(str(c["name"]), num(c["departure"])!!, DueLeft.departure(input), 0.0)
        }
    }

    @Test fun vectors_asks() {
        for (c in cases("asks")) {
            val i = c["in"]!!.jsonObject
            assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean,
                DueLeft.asks(flag(i, "isTrain"), flag(i, "live"), flag(i, "cancelled"), num(i["scheduled"])!!, num(i["now"])!!))
        }
    }

    @Test fun vectors_words() {
        for (c in cases("words")) {
            c["title"]?.jsonObject?.let { assertEquals(str(c["want"]), DueLeft.title(str(it["name"])!!)) }
            c["sub"]?.jsonObject?.let { assertEquals(str(c["want"]), DueLeft.sub(str(it["stop"])!!, str(it["arrive"])!!, str(it["time"])!!, str(it["next"]))) }
        }
    }

    private fun bytes(hex: String) = ByteArray(hex.length / 2) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() }

    @Test fun vectors_feed() {
        val f = v["feed"]!!.jsonObject
        val data = bytes(str(f["hex"])!!)
        val want = f["want"]!!.jsonArray.map { it.jsonPrimitive.content }.toSet()
        val feed = TripUpdates.parse(data, want)
        assertEquals(num(f["timestamp"]), feed.timestamp)
        assertEquals(f["trips"]!!.jsonPrimitive.int, feed.trips.size)
        for (c in f["departures"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(str(c["name"]), num(c["want"]), TripUpdates.departure(feed.trips[str(c["trip"])], str(c["stop"])!!, num(c["scheduled"])!!))
        }
        assertTrue(TripUpdates.parse(data, emptySet()).trips.isEmpty())
        TripUpdates.parse(data.copyOf(data.size / 2), want)
        TripUpdates.parse(byteArrayOf(-1, -1, -1, 0x0a, -103), want)
    }

    @Test fun vectors_stopKey_logLine() {
        for (c in cases("stopKey")) assertEquals(str(c["want"]), TripUpdates.stopKey(str(c["in"])!!))
        for (c in cases("logLine")) assertEquals(str(c["want"]), TripUpdates.logLine(str(c["line"])!!, str(c["trip"])!!, num(c["delay"])))
    }
}
