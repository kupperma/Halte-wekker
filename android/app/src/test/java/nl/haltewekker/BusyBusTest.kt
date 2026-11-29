package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.BusyBus
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.10.14) iOS `BusyBusTests` (0.42.18): the busy-bus warning, against docs/leave-busy-vectors.json. */
class BusyBusTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/leave-busy-vectors.json", "../docs/leave-busy-vectors.json", "docs/leave-busy-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject["busy"]!!.jsonObject
    }
    private val now = 1_800_000_000.0
    private fun at(m: Double) = now + m * 60
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun level(e: JsonElement?): BusyBus.Level? = when (str(e)) {
        "full" -> BusyBus.Level.FULL; "busy" -> BusyBus.Level.BUSY; "fine" -> BusyBus.Level.FINE; else -> null
    }
    private fun report(r: JsonObject) = BusyBus.Report(str(r["line"])!!, str(r["stop"])!!, num(r["weekday"])!!.toInt(),
        num(r["minute"])!!.toInt(), num(r["level"])!!.toInt(), now - num(r["ageDays"])!! * 86400)

    @Test fun stopKeyVectors() {
        for (c in list("stopKey")) assertEquals(str(c["out"]), BusyBus.stopKey(str(c["in"])!!))
    }

    @Test fun predictVectors() {
        val cases = list("predict")
        assertTrue(cases.isNotEmpty())
        for (c in cases) {
            val got = BusyBus.predict(c["reports"]!!.jsonArray.map { report(it.jsonObject) }, str(c["line"])!!, str(c["stop"])!!,
                num(c["weekday"])!!.toInt(), num(c["minute"])!!.toInt(), now)
            assertEquals(str(c["name"]), level(c["expect"]), got)
        }
    }

    @Test fun lessBusyVectors() {
        for (c in list("lessBusy")) {
            val f = c["full"]!!.jsonObject
            val full = BusyBus.Choice(str(f["id"])!!, at(num(f["dep"])!!), at(num(f["arr"])!!), BusyBus.Level.FULL)
            val among = c["among"]!!.jsonArray.map { it.jsonObject }.map { BusyBus.Choice(str(it["id"])!!, at(num(it["dep"])!!), at(num(it["arr"])!!), level(it["level"])) }
            assertEquals(str(c["name"]), str(c["expect"]), BusyBus.lessBusy(full, among, at(num(c["deadline"])!!), now)?.id)
        }
    }

    @Test fun deadlineVectors() {
        for (c in list("deadline")) {
            assertEquals(at(num(c["expect"])!!), BusyBus.deadline(num(c["beThere"])?.let(::at), at(num(c["fullArrival"])!!)), 0.001)
        }
    }

    @Test fun addReplacesTheSameRideDropsOldKeepsAtMost() {
        val a = BusyBus.Report("305", "veghel", 5, 460, 2, now)
        val b = BusyBus.Report("305", "veghel", 5, 460, 0, now + 60)
        val old = BusyBus.Report("306", "veghel", 5, 460, 2, now - 200 * 86400)
        assertEquals(listOf(b), BusyBus.add(listOf(old, a), b, now))
        var many = emptyList<BusyBus.Report>()
        for (k in 0 until BusyBus.KEEP + 5) many = BusyBus.add(many, BusyBus.Report("305", "s", 1, 0, 1, now + k * 7 * 3600.0), now)
        assertEquals(BusyBus.KEEP, many.size)
    }

    @Test fun crowdForecastAsLevels() {
        assertEquals(BusyBus.Level.FULL, BusyBus.fromCrowd(3))
        assertEquals(BusyBus.Level.BUSY, BusyBus.fromCrowd(2))
        assertEquals(BusyBus.Level.FINE, BusyBus.fromCrowd(1))
        assertNull(BusyBus.fromCrowd(0))
    }

    @Test fun words() {
        assertEquals("Often full", BusyBus.TAG)
        assertEquals("Less busy: 07:41", BusyBus.lessBusyWords("07:41"))
        assertEquals("Was the 305 full?", BusyBus.ask("305").first)
    }
}
