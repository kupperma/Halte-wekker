package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.TrainNotice
import nl.haltewekker.travel.BusyBus
import nl.haltewekker.travel.HereLine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.12) iOS `HereLineTests` (0.54.10): H3 "Trip line with you"; docs/here-line-vectors.json. */
class HereLineTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/here-line-vectors.json", "../docs/here-line-vectors.json", "docs/here-line-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun isNull(e: JsonElement?) = e == null || e is JsonNull
    private fun str(e: JsonElement?): String = if (isNull(e)) "" else e!!.jsonPrimitive.contentOrNull ?: ""
    private fun optStr(e: JsonElement?): String? = if (isNull(e)) null else e!!.jsonPrimitive.contentOrNull
    private fun num(e: JsonElement?): Double = e!!.jsonPrimitive.double
    private fun int(e: JsonElement?): Int? = if (isNull(e)) null else e!!.jsonPrimitive.intOrNull
    private fun bool(e: JsonElement?): Boolean = if (isNull(e)) false else e!!.jsonPrimitive.booleanOrNull ?: false
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    private val utc = java.time.format.DateTimeFormatter.ofPattern("HH:mm").withZone(java.time.ZoneOffset.UTC)
    private val fmt: (Double) -> String = { t -> utc.format(java.time.Instant.ofEpochSecond(t.toLong())) }

    private fun level(s: String?) = when (s) { "fine" -> BusyBus.Level.FINE; "busy" -> BusyBus.Level.BUSY; "full" -> BusyBus.Level.FULL; else -> null }

    private fun leg(e: JsonElement?): HereLine.Leg {
        val d = e!!.jsonObject
        val ns = (d["notices"]?.jsonArray ?: emptyList()).map { it.jsonObject }.map { n ->
            HereLine.Notice(TrainNotice.Kind.values().firstOrNull { it.key == str(n["kind"]) } ?: TrainNotice.Kind.INFO, str(n["text"]), bool(n["warn"]),
                TrainNotice.Cut.values().firstOrNull { it.key == str(n["cut"]) } ?: TrainNotice.Cut.NO)
        }
        return HereLine.Leg(num(d["departure"]), num(d["arrival"]), num(d["scheduledDeparture"]), num(d["scheduledArrival"]), str(d["line"]), bool(d["isTrain"]),
            live = if (isNull(d["live"])) true else bool(d["live"]), cancelled = bool(d["cancelled"]), tripId = str(d["tripId"]),
            fromStop = str(d["fromStop"]), toStop = str(d["toStop"]), headsign = str(d["headsign"]), platform = optStr(d["platform"]),
            walkBefore = int(d["walkBefore"]) ?: 0, notices = ns, cars = int(d["cars"]), standAt = optStr(d["standAt"]),
            crowd = int(d["crowd"]) ?: 0, bus = level(optStr(d["bus"])))
    }
    private fun legs(e: JsonElement?) = e!!.jsonArray.map { leg(it) }
    private fun load(o: JsonObject) = HereLine.Load(int(o["level"]) ?: -1, str(o["word"]), str(o["source"]))

    @Test fun constants() {
        val c = v["constants"]!!.jsonObject
        assertEquals(num(c["lead"]), HereLine.LEAD, 0.0)
        assertEquals(num(c["gap"]), HereLine.GAP, 0.0)
        assertEquals(num(c["tick"]), HereLine.TICK, 0.0)
        assertEquals(num(c["minRide"]), HereLine.MIN_RIDE, 0.0)
        assertEquals(num(c["minChange"]), HereLine.MIN_CHANGE, 0.0)
        assertEquals(num(c["minWalkEnd"]), HereLine.MIN_WALK_END, 0.0)
        assertEquals(num(c["hit"]), HereLine.HIT, 0.0)
        assertEquals(num(c["badgeChar"]), HereLine.BADGE_CHAR, 0.0)
        assertEquals(num(c["badgePad"]), HereLine.BADGE_PAD, 0.0)
        assertEquals(num(c["timeChar"]), HereLine.TIME_CHAR, 0.0)
        assertEquals(num(c["labelGap"]), HereLine.LABEL_GAP, 0.0)
    }

    @Test fun layouts() {
        for (c in cases("layouts")) {
            val n = str(c["name"])
            val width = num(c["width"]); val end = num(c["end"]); val ls = legs(c["legs"]); val tight = int(c["tight"])
            val parts = HereLine.parts(width, ls, end)
            val want = c["parts"]!!.jsonArray.map { it.jsonObject }
            assertEquals(n, want.size, parts.size)
            for ((p, w) in parts.zip(want)) {
                assertEquals(n, str(w["kind"]), p.kind.key)
                assertEquals(n, num(w["x"]), p.x, 0.01)
                assertEquals(n, num(w["w"]), p.w, 0.01)
                assertEquals(n, int(w["leg"]), p.leg)
            }
            val hits = HereLine.hits(parts, width)
            val wh = c["hits"]!!.jsonArray.map { it.jsonObject }
            assertEquals(n, wh.size, hits.size)
            for ((h, w) in hits.zip(wh)) {
                assertEquals(n, str(w["key"]), h.key)
                assertEquals(n, num(w["x"]), h.x, 0.01)
                assertEquals(n, num(w["w"]), h.w, 0.01)
            }
            val badges = HereLine.badges(parts, ls, tight, width)
            val wb = c["badges"]!!.jsonArray.map { it.jsonObject }
            assertEquals(n, wb.map { str(it["text"]) }, badges.map { it.text })
            for ((b, w) in badges.zip(wb)) {
                assertEquals(n, str(w["key"]), b.key)
                assertEquals(n, num(w["x"]), b.x, 0.01)
                assertEquals(n, num(w["w"]), b.w, 0.01)
            }
            val times = HereLine.times(parts, ls, end, width, fmt)
            val wt = c["times"]!!.jsonArray.map { it.jsonObject }
            assertEquals(n, wt.map { str(it["text"]) }, times.map { it.text })
            for ((t, w) in times.zip(wt)) {
                assertEquals(n, num(w["x"]), t.x, 0.01)
                assertEquals(n, bool(w["late"]), t.late)
                assertEquals(n, bool(w["cancelled"]), t.cancelled)
                assertEquals(n, bool(w["arrive"]), t.arrive)
            }
            assertEquals(n, str(c["attention"]), HereLine.attention(ls, tight))
        }
    }

    @Test fun chips() {
        for (c in cases("chips")) {
            val n = str(c["name"]); val l = leg(c["leg"])
            val chip = HereLine.chip(l)
            assertEquals(n, str(c["state"]), chip.state.key)
            assertEquals(n, optStr(c["badge"]), chip.badge)
            assertEquals(n, int(c["delay"]), HereLine.delay(l))
            assertEquals(n, bool(c["short"]), HereLine.short(l))
        }
    }

    @Test fun details() {
        for (c in cases("details")) {
            val n = str(c["name"])
            val d = HereLine.detail(str(c["key"]), legs(c["legs"]), num(c["end"]), str(c["place"]), int(c["tight"]), optStr(c["next"]), fmt)
            if (isNull(c["detail"])) { assertNull(n, d); continue }
            val w = c["detail"]!!.jsonObject
            assertNotNull(n, d)
            d!!
            assertEquals(n, str(w["tone"]), d.tone.key)
            assertEquals(n, str(w["title"]), d.title)
            assertEquals(n, bool(w["titleWarn"]), d.titleWarn)
            assertEquals(n, str(w["sub"]), d.sub)
            assertEquals(n, optStr(w["banner"]), d.banner)
            assertEquals(n, optStr(w["next"]), d.next)
            val lines = w["lines"]!!.jsonArray.map { it.jsonObject }
            assertEquals(n, lines.map { HereLine.Line(str(it["text"]), bool(it["warn"])) }, d.lines)
            if (isNull(w["load"])) assertNull(n, d.load) else assertEquals(n, load(w["load"]!!.jsonObject), d.load)
        }
    }

    @Test fun loads() {
        for (c in cases("loads")) assertEquals(str(c["name"]), load(c["load"]!!.jsonObject), HereLine.load(leg(c["leg"])))
    }

    @Test fun next() {
        for (c in cases("next")) {
            val ways = c["ways"]!!.jsonArray.map { it.jsonObject }.map { w ->
                HereLine.Way(str(w["id"]), num(w["arrive"]), bool(w["tight"]), w["rides"]!!.jsonArray.map { str(it) })
            }
            assertEquals(str(c["name"]), optStr(c["next"]), HereLine.next(ways, str(c["avoid"])))
        }
        for (c in cases("nextWords")) assertEquals(str(c["words"]), HereLine.nextWords(str(c["name"]), str(c["leaves"]), str(c["arrive"])))
    }

    @Test fun standAt() {
        for (c in cases("standAt")) {
            val ls = c["letters"]!!.jsonArray.map { it.jsonArray.let { a -> str(a[0]) to num(a[1]) } }
            assertEquals(str(c["name"]), optStr(c["standAt"]), HereLine.standAt(num(c["start"]), num(c["end"]), ls))
        }
    }

    @Test fun selected() {
        for (c in cases("selected")) {
            assertEquals(str(c["name"]), str(c["selected"]),
                HereLine.selected(optStr(c["previous"]), c["keys"]!!.jsonArray.map { str(it) }, str(c["attention"])))
        }
    }

    @Test fun waitGreen() {
        for (c in cases("wait")) assertEquals(bool(c["green"]), HereLine.waitGreen(int(c["minutes"]) ?: 0, bool(c["live"])))
    }

    @Test fun demoStates() {
        for (s in HereLine.Demo.values()) {
            val d = HereLine.demo(s, 1_796_713_000.0)
            val parts = HereLine.parts(342.0, d.legs, d.end)
            assertFalse(s.key, parts.isEmpty())
            val keys = HereLine.keys(parts)
            for (k in keys) assertNotNull("${s.key} $k", HereLine.detail(k, d.legs, d.end, d.place, d.tight, d.next, fmt))
            assertTrue(s.key, HereLine.attention(d.legs, d.tight) in keys)
        }
        assertEquals(HereLine.ChipState.CANCELLED, HereLine.chip(HereLine.demo(HereLine.Demo.CANCELLED, 0.0).legs[1]).state)
        assertEquals(HereLine.ChipState.LATE, HereLine.chip(HereLine.demo(HereLine.Demo.LATE, 0.0).legs[1]).state)
        assertEquals(HereLine.ChipState.SHORT, HereLine.chip(HereLine.demo(HereLine.Demo.SHORT, 0.0).legs[1]).state)
        assertEquals(HereLine.ChipState.ENDS_EARLY, HereLine.chip(HereLine.demo(HereLine.Demo.ENDS_EARLY, 0.0).legs[1]).state)
        assertEquals("Not known", HereLine.load(HereLine.demo(HereLine.Demo.UNKNOWN_BUSY, 0.0).legs[1]).word)
        assertNotNull(HereLine.demo(HereLine.Demo.CANCELLED, 0.0).next)
    }
}
