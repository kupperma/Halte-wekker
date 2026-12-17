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
import nl.haltewekker.live.TripLines
import nl.haltewekker.live.TripRoutes
import nl.haltewekker.live.TripUpdates
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/**
 * (0.23.3, power wave P4, PLAN 3.1) The relay's bus times for the lines you watch (`TripLines`), against
 * docs/trip-lines-vectors.json (iOS checks the same): the line-set key, which feed answers which ask, the age rule, the
 * answer's shape and the fallback rule. Plus: an answer cut from the whole feed reads exactly as the whole feed.
 */
class TripLinesTest {
    private fun file(name: String) = listOf("../../docs/$name", "../docs/$name", "docs/$name").map(::File).first { it.exists() }
    private val v: JsonObject by lazy { Json.parseToJsonElement(file("trip-lines-vectors.json").readText()).jsonObject }

    private fun JsonObject.list(k: String) = this[k]!!.jsonArray.map { it.jsonObject }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun JsonObject.d(k: String) = num(this[k])
    private fun JsonObject.s(k: String) = str(this[k])
    private fun JsonObject.b(k: String) = this[k]!!.jsonPrimitive.boolean
    private fun JsonObject.name() = s("name") ?: toString()

    @Test fun constants() {
        val c = v["constants"]!!.jsonObject
        assertEquals(c.s("path"), TripLines.PATH)
        assertEquals(c.s("param"), TripLines.PARAM)
        assertEquals(c.d("maxLines")!!.toInt(), TripLines.MAX_LINES)
        assertEquals(c.d("wantFor")!!, TripLines.WANT_FOR, 0.0)
        assertEquals(c.d("maxAge")!!, TripLines.MAX_AGE, 0.0)
        assertEquals(c.d("ahead")!!, TripLines.AHEAD, 0.0)
        assertEquals(c.d("pauseGone")!!, TripLines.PAUSE_GONE, 0.0)
        assertEquals(c.d("pauseFail")!!, TripLines.PAUSE_FAIL, 0.0)
        assertEquals(c.d("relayWait")!!, TripLines.RELAY_WAIT, 0.0)
    }

    @Test fun line() {
        for (c in v.list("line")) assertEquals(c.toString(), c.s("want"), TripLines.line(c.s("routeId")))
    }

    @Test fun lineSet() {
        for (c in v.list("lineSet")) {
            val asks = c.list("asks").map { TripLines.Ask(it.s("trip")!!, it.s("route"), it.d("at")!!) }
            assertEquals(c.name(), c.s("want"), TripLines.lineSet(asks, c.d("now")!!))
        }
    }

    @Test fun covers() {
        for (c in v.list("covers")) assertEquals(c.toString(), c.b("want"), TripLines.covers(c.s("keptLines"), c.s("need")))
    }

    @Test fun fresh() {
        for (c in v.list("fresh")) assertEquals(c.name(), c.b("want"), TripLines.fresh(c.d("feedTs"), c.d("servedAt")!!, c.d("newestSeen")))
    }

    @Test fun wellFormed() {
        for (c in v.list("wellFormed")) assertEquals(c.name(), c.b("want"), TripLines.wellFormed(hex(c.s("hex")!!)))
    }

    @Test fun after() {
        for (c in v.list("after")) {
            val w = c["want"]!!.jsonObject
            val a = TripLines.after(c["status"]!!.jsonPrimitive.int, c.b("wellFormed"), c.b("fresh"))
            assertEquals(c.toString(), TripLines.After(w.b("use"), w.d("pause")!!), a)
        }
    }

    @Test fun useRelay() {
        for (c in v.list("useRelay")) assertEquals(c.toString(), c.b("want"), TripLines.useRelay(c.s("key"), c.d("pausedUntil"), c.d("now")!!))
    }

    /** The well-formed answers parse as feeds with their header time (what `fresh` is given). */
    @Test fun wellFormedAnswersParse() {
        for (c in v.list("wellFormed").filter { it.b("want") }) {
            val f = TripUpdates.parse(hex(c.s("hex")!!), setOf("900001"))
            assertEquals(c.name(), 1_893_492_000.0, f.timestamp!!, 0.0)
        }
    }

    /** An answer as the relay cuts it (OVapi's header, then only some entities, each byte for byte) reads the asked
     *  trip exactly as the whole feed does: the same stops, times and delays, so the ride's arrival is the same. */
    @Test fun cutAnswerReadsAsTheWholeFeed() {
        fun vint(n: Long): ByteArray { val o = java.io.ByteArrayOutputStream(); var x = n; do { var b = (x and 0x7f).toInt(); x = x ushr 7; if (x != 0L) b = b or 0x80; o.write(b) } while (x != 0L); return o.toByteArray() }
        fun fld(f: Int, b: ByteArray) = vint((f * 8 + 2).toLong()) + vint(b.size.toLong()) + b
        fun n(f: Int, x: Long) = vint((f * 8).toLong()) + vint(x)
        fun s(f: Int, t: String) = fld(f, t.toByteArray())
        val ts = 1_893_492_000L
        val header = fld(1, s(1, "2.0") + n(2, 0) + n(3, ts))
        fun stu(seq: Int, stop: String, t: Long, delay: Long) = fld(2, n(1, seq.toLong()) + fld(2, n(1, delay) + n(2, t)) + s(4, stop))
        fun ent(trip: String, route: String, vararg st: ByteArray) =
            fld(2, s(1, "e-$trip") + fld(3, fld(1, s(1, trip) + s(3, "20300101") + s(5, route)) + st.fold(ByteArray(0)) { a, b -> a + b }))
        val e1 = ent("900001", "7001", stu(1, "500001", ts + 60, 30), stu(2, "500002", ts + 180, 45))
        val e2 = ent("900002", "7002", stu(1, "500003", ts + 90, 0))
        val e3 = ent("900003", "7001", stu(3, "500004", ts + 400, 120))
        val whole = header + e1 + e2 + e3
        val cut = header + e1 + e3
        assertEquals(true, TripLines.wellFormed(cut))
        val a = TripUpdates.parse(whole, setOf("900001", "900003"))
        val b = TripUpdates.parse(cut, setOf("900001", "900003"))
        assertEquals(a, b)
        assertEquals(TripUpdates.arrival(a.trips["900001"], "500002", ts + 100.0), TripUpdates.arrival(b.trips["900001"], "500002", ts + 100.0))
        assertEquals(ts + 180.0, TripUpdates.arrival(b.trips["900001"], "500002", ts + 100.0)!!, 0.0)
        assertNull(TripUpdates.parse(cut, setOf("900002")).trips["900002"])
    }

    /** (Android host) When an ask fetches: the pace as before; a kept relay answer without its line fetches at once
     *  (a few KB), but never while a failing fetch's back-off runs; the whole feed answers every ask. */
    @Test fun fetchNow() {
        assertEquals(true, TripLines.fetchNow(true, 0, null, "7001", paced = true, due = true))
        assertEquals(false, TripLines.fetchNow(true, 0, null, "7001", paced = true, due = false))
        assertEquals(false, TripLines.fetchNow(true, 0, null, null, paced = false, due = true))
        assertEquals(true, TripLines.fetchNow(true, 0, "7001", "7002", paced = false, due = false))
        assertEquals(true, TripLines.fetchNow(true, 0, "7001", null, paced = true, due = false))
        assertEquals(false, TripLines.fetchNow(true, 0, "7001,7002", "7002", paced = true, due = false))
        assertEquals(false, TripLines.fetchNow(true, 1, "7001", "7002", paced = true, due = false))
        assertEquals(true, TripLines.fetchNow(true, 1, "7001", "7002", paced = true, due = true))
        assertEquals(false, TripLines.fetchNow(false, 0, null, "7001", paced = false, due = true))
        assertEquals(true, TripLines.fetchNow(false, 0, null, "7001", paced = true, due = true))
    }

    @Test fun headerTimeAndDate() {
        assertEquals(1_893_492_000.0, TripLines.headerTime(hex(v.list("wellFormed").first().s("hex")!!))!!, 0.0)
        assertNull(TripLines.headerTime(ByteArray(0)))
        assertEquals(1_893_492_000.0, TripLines.httpDate("Tue, 01 Jan 2030 10:00:00 GMT")!!, 0.0)
        assertNull(TripLines.httpDate("yesterday"))
        assertNull(TripLines.httpDate(null))
    }

    /** The feed's fetch asks the relay only by its key and falls back to OVapi's whole feed in the same fetch; the ride's
     *  arrival still reads only a feed its own last fetch gave, parsed by `TripUpdates.parse` as the whole feed is. */
    @Test fun feedHostAsksRelayThenWholeFeed() {
        val src = SourceRules.source("android/app/src/main/java/nl/haltewekker/live/TripUpdatesFeed.kt")
        assertEquals(emptyList<String>(), SourceRules.problems(src, "private suspend fun fetchIfDue\\(",
            listOf("TripLines\\.useRelay\\(key, pausedUntil, now\\)",
                "Net\\.get\\(RealPositions\\.RELAY \\+ TripLines\\.PATH, listOf\\(TripLines\\.PARAM to key!!\\), limit = TripLines\\.RELAY_WAIT\\)",
                "TripLines\\.after\\(a\\.status, ts != null, fresh\\)",
                "if \\(good == null\\) \\{\\s*val a = Net\\.get\\(TripUpdates\\.FEED_URL\\)"),
            listOf("tripId=", "stopId", "fromId")))
        assertEquals(emptyList<String>(), SourceRules.problems(src, "suspend fun arrival\\(",
            listOf("val b = \\(if \\(k\\.fresh\\) k\\.data else null\\)", "TripUpdates\\.arrival\\(TripUpdates\\.parse\\(b, setOf\\(t\\)\\)\\.trips\\[t\\], s, scheduled\\)"),
            emptyList()))
    }

    @Test fun routesLearntOnlyTogether() {
        TripRoutes.clear()
        TripRoutes.note("20300101_10:00_nl-OpenOV_900001", "nl-OpenOV_7001")
        TripRoutes.note("20300101_10:05_nl-OpenOV_900002", null)
        TripRoutes.note(null, "nl-OpenOV_7002")
        assertEquals("nl-OpenOV_7001", TripRoutes.of("20300101_10:00_nl-OpenOV_900001"))
        assertNull(TripRoutes.of("20300101_10:05_nl-OpenOV_900002"))
        TripRoutes.clear()
    }

    private fun hex(h: String) = ByteArray(h.length / 2) { i -> h.substring(2 * i, 2 * i + 2).toInt(16).toByte() }
}
