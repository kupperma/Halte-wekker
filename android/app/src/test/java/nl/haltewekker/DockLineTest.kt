package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.BoardAsk
import nl.haltewekker.travel.DockLine
import nl.haltewekker.travel.TripDock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.0) iOS `DockLineTests` (0.54.0): the D6 trip dock's line, ring and button; docs/dock-line-vectors.json. */
class DockLineTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/dock-line-vectors.json", "../docs/dock-line-vectors.json", "docs/dock-line-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String = if (e == null || e is JsonNull) "" else e.jsonPrimitive.contentOrNull ?: ""
    private fun num(e: JsonElement?): Double = e!!.jsonPrimitive.double
    private fun opt(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.double
    private fun bool(e: JsonElement?): Boolean = e?.jsonPrimitive?.booleanOrNull ?: false
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun rides(e: JsonElement?) = e!!.jsonArray.map { it.jsonObject }.map { DockLine.Ride(num(it["departure"]), num(it["arrival"]), str(it["label"]), bool(it["isTrain"])) }
    private fun part(o: JsonObject) = DockLine.Part(DockLine.Kind.of(str(o["kind"])), num(o["x"]), num(o["w"]), num(o["start"]), o["ride"]?.jsonPrimitive?.intOrNull)
    private fun parts(e: JsonElement?) = e!!.jsonArray.map { part(it.jsonObject) }
    private fun label(e: JsonElement?): DockLine.Label? = if (e == null || e is JsonNull) null else e.jsonObject.let { DockLine.Label(str(it["text"]), num(it["x"]), num(it["w"])) }
    private fun state(s: String) = TripDock.State.of(s)
    private fun ask(s: String) = BoardAsk.Prompt.values().first { it.key == s }

    @Test fun constants() {
        val c = v["constants"]!!.jsonObject
        assertEquals(num(c["gap"]), DockLine.GAP, 0.0)
        assertEquals(num(c["tick"]), DockLine.TICK, 0.0)
        assertEquals(num(c["minWalk"]), DockLine.MIN_WALK, 0.0)
        assertEquals(num(c["minChip"]), DockLine.MIN_CHIP, 0.0)
        assertEquals(num(c["minWalkSeconds"]), DockLine.MIN_WALK_SECONDS, 0.0)
        assertEquals(num(c["chipPad"]), DockLine.CHIP_PAD, 0.0)
        assertEquals(num(c["labelGap"]), DockLine.LABEL_GAP, 0.0)
        assertEquals(num(c["walker"]), DockLine.WALKER, 0.0)
        assertEquals(c["ringFull"]!!.jsonPrimitive.int, DockLine.RING_FULL)
        assertEquals(num(c["walkShare"]), DockLine.WALK_SHARE, 0.0)
        assertEquals(num(c["walkEndShare"]), DockLine.WALK_END_SHARE, 0.0)
        assertEquals(num(c["freshFix"]), DockLine.FRESH_FIX, 0.0)
        assertEquals(num(c["minStartMetres"]), DockLine.MIN_START_METRES, 0.0)
        assertEquals(num(c["earlyShare"]), DockLine.EARLY_SHARE, 0.0)
        assertEquals(num(c["earlyMetres"]), DockLine.EARLY_METRES, 0.0)
        assertEquals(num(c["atStopMetres"]), DockLine.AT_STOP_METRES, 0.0)
        assertEquals(num(c["awayMetres"]), DockLine.AWAY_METRES, 0.0)
    }

    @Test fun layouts() {
        for (c in cases("layouts")) {
            val n = str(c["name"])
            val got = DockLine.parts(num(c["width"]), num(c["leave"]), rides(c["rides"]), num(c["end"]))
            val want = parts(c["parts"])
            assertEquals(n, want.size, got.size)
            for ((g, w) in got.zip(want)) {
                assertEquals(n, w.kind, g.kind)
                assertEquals(n, w.x, g.x, 0.01)
                assertEquals(n, w.w, g.w, 0.01)
                assertEquals(n, w.start, g.start, 0.0)
                assertEquals(n, w.ride, g.ride)
            }
        }
    }

    @Test fun chipLabels() {
        for (c in cases("chipLabel")) assertEquals(str(c["name"]), bool(c["shows"]), DockLine.chipLabelShows(num(c["chipWidth"]), num(c["labelWidth"])))
        for (c in cases("chipLabelX")) assertEquals(num(c["x"]), DockLine.chipLabelX(part(c["part"]!!.jsonObject), num(c["labelWidth"])), 0.01)
    }

    @Test fun times() {
        for (c in cases("times")) {
            val n = str(c["name"])
            val got = DockLine.times(parts(c["parts"]), num(c["width"]), c["texts"]!!.jsonArray.map { str(it) },
                c["widths"]!!.jsonArray.map { num(it) }, str(c["arrive"]), num(c["arriveWidth"]))
            val want = c["labels"]!!.jsonArray.mapNotNull { label(it) }
            assertEquals(n, bool(c["fits"]), got.fits)
            assertEquals(n, want.size, got.labels.size)
            for ((g, w) in got.labels.zip(want)) {
                assertEquals(n, w.text, g.text)
                assertEquals(n, w.x, g.x, 0.01)
                assertEquals(n, w.w, g.w, 0.0)
            }
        }
    }

    @Test fun walker() {
        val w = v["walker"]!!.jsonObject
        val leave = num(w["leave"]); val dep = num(w["departure"])
        val ps = DockLine.parts(num(w["width"]), leave, rides(w["rides"]), num(w["end"]))
        val walk = ps.first { it.kind == DockLine.Kind.WALK }
        for (c in w["cases"]!!.jsonArray.map { it.jsonObject }) {
            val n = str(c["name"])
            if (c["parts"] != null) {
                assertNull(n, DockLine.walkerX(parts(c["parts"]), 0.0))
                continue
            }
            assertEquals(n, num(c["walked"]), DockLine.walked(num(c["now"]), leave, dep), 0.0001)
            val x = DockLine.walkerX(ps, DockLine.walked(num(c["now"]), leave, dep))!!
            assertEquals(n, opt(c["x"])!!, x, 0.01)
            assertTrue(n, x + DockLine.WALKER <= walk.end + 0.001)
        }
    }

    /** (0.21.1) The first walk at least its share of the line, the walk at the end at most its share, the tick the end. */
    @Test fun shares() {
        for (c in cases("layouts")) {
            val n = str(c["name"]); val width = num(c["width"])
            val got = DockLine.parts(width, num(c["leave"]), rides(c["rides"]), num(c["end"]))
            got.firstOrNull { it.kind == DockLine.Kind.WALK }?.let { assertTrue(n, it.w >= DockLine.WALK_SHARE * width - 0.01) }
            got.firstOrNull { it.kind == DockLine.Kind.WALK_END }?.let { assertTrue(n, it.w <= maxOf(DockLine.MIN_CHIP, DockLine.WALK_END_SHARE * width) + 0.01) }
            got.lastOrNull()?.let { assertEquals(n, width, it.end + DockLine.GAP + DockLine.TICK, 0.01) }
        }
    }

    /** (0.21.1) The walker by the distance covered (a fresh position), else the clock; ready before the leave time. */
    @Test fun walk() {
        for (c in cases("walk")) {
            val n = str(c["name"])
            val got = DockLine.walk(num(c["now"]), num(c["leave"]), num(c["departure"]), opt(c["start"]), opt(c["metres"]), opt(c["fixAge"]))
            assertEquals(n, num(c["walked"]), got.walked, 0.0001)
            assertEquals(n, bool(c["ready"]), got.ready)
            assertEquals(n, bool(c["byPlace"]), got.byPlace)
            assertEquals(n, bool(c["waiting"]), got.waiting)
        }
        for (c in cases("walkStart")) {
            val n = str(c["name"])
            val got = DockLine.walkStart(opt(c["previous"]), opt(c["metres"]), num(c["timeWalked"]))
            val want = opt(c["start"])
            if (want == null) assertNull(n, got) else assertEquals(n, want, got!!, 0.01)
        }
    }

    @Test fun spot() {
        assertEquals("Stop C", DockLine.spot(false, " C "))
        assertEquals("Platform 4b", DockLine.spot(true, "spoor 4b"))
        assertNull(DockLine.spot(false, ""))
        assertNull(DockLine.spot(false, null))
        assertNull(DockLine.spot(false, "Busstation noord"))
    }

    @Test fun you() {
        for (c in cases("you")) {
            val n = str(c["name"])
            val got = DockLine.you(num(c["walkerX"]), num(c["width"]), part(c["walk"]!!.jsonObject), label(c["first"]))
            assertEquals(n, num(c["x"]), got.x, 0.01)
            assertEquals(n, bool(c["shows"]), got.shows)
        }
    }

    @Test fun ring() {
        for (c in cases("ring")) {
            val n = str(c["name"])
            val m = DockLine.minutes(num(c["target"]), num(c["now"]))
            assertEquals(n, c["minutes"]!!.jsonPrimitive.int, m)
            assertEquals(n, num(c["progress"]), DockLine.progress(m), 0.0001)
            assertEquals(n, str(c["tone"]), DockLine.tone(m).key)
            val (num, unit) = DockLine.ringText(m)
            assertEquals(n, str(c["number"]), num)
            assertEquals(n, str(c["unit"]), unit)
        }
        for (c in cases("ringTargets")) {
            val s = str(c["state"])
            assertEquals(s, if (str(c["target"]) == "leave") 1.0 else 2.0, DockLine.ringTarget(state(s), 1.0, 2.0), 0.0)
        }
    }

    /** (0.21.20, iOS 0.54.18, field: "5:41" over "h" ran into the ring) the ring's words; far off, the time itself, empty. */
    @Test fun ringFace() {
        for (c in cases("ringFace")) {
            val n = str(c["name"])
            val m = c["minutes"]!!.jsonPrimitive.int
            val top = c["top"]?.let { if (it is JsonNull) null else str(it) }
            assertEquals(n, DockLine.Face(top, str(c["number"]), str(c["unit"]), bool(c["far"])), DockLine.face(m, bool(c["atStop"]), str(c["time"])))
            assertEquals(n, num(c["progress"]), DockLine.faceProgress(m), 0.0001)
        }
        val k = v["constants"]!!.jsonObject
        assertEquals(k["ringFar"]!!.jsonPrimitive.int, DockLine.RING_FAR)
        assertEquals(k["ctaMax"]!!.jsonPrimitive.int, DockLine.CTA_MAX)
        for (c in v["words"]!!.jsonObject["stopName"]!!.jsonArray.map { it.jsonObject })
            org.junit.Assert.assertTrue(str(c["walk"]), str(c["walk"]).length <= DockLine.CTA_MAX)
    }

    @Test fun primary() {
        for (c in cases("primary")) {
            val got = DockLine.primary(state(str(c["state"])), ask(str(c["ask"])), bool(c["canWalk"]), bool(c["hasNext"]), bool(c["planned"]), bool(c["atStop"]))
            assertEquals(c.toString(), str(c["primary"]), got.key)
        }
    }

    /** (0.21.11, iOS 0.54.9) At the stop you board at: a fresh position within 60 m, or a walk of 0 with nothing saying you're away. */
    @Test fun atBoardingStop() {
        for (c in cases("atBoardingStop"))
            assertEquals(str(c["name"]), bool(c["atStop"]), DockLine.atBoardingStop(num(c["walkSeconds"]), opt(c["metres"]), opt(c["fixAge"])))
    }

    /** (0.21.11) Waiting at the stop on a walk of 0: the walk is still drawn, the walker stands at its end, by the chip. */
    @Test fun waitingWalker() {
        val w = v["waitingWalker"]!!.jsonObject
        val l = cases("layouts").first { str(it["name"]) == str(w["layout"]) }
        val ps = DockLine.parts(num(l["width"]), num(l["leave"]), rides(l["rides"]), num(l["end"]))
        val x = DockLine.walkerX(ps, num(w["walked"]))!!
        assertEquals(num(w["x"]), x, 0.01)
        val chip = ps.first { it.kind == DockLine.Kind.RIDE }
        assertEquals(num(w["chipX"]), chip.x, 0.01)
        assertEquals(chip.x, x + DockLine.WALKER + DockLine.GAP, 0.01)
    }

    @Test fun words() {
        val w = v["words"]!!.jsonObject
        for (c in w["titles"]!!.jsonArray.map { it.jsonObject }) assertEquals(str(c["title"]), DockLine.title(str(c["line"]), bool(c["isTrain"]), str(c["time"])))
        for (c in w["subs"]!!.jsonArray.map { it.jsonObject })
            assertEquals(str(c["sub"]), DockLine.sub(state(str(c["state"])), str(c["leave"]), str(c["stop"]), str(c["arrive"]), str(c["time"]),
                c["from"]?.let { if (it is JsonNull) null else str(it) }))
        for (c in w["arrive"]!!.jsonArray.map { it.jsonObject }) assertEquals(str(c["word"]), DockLine.arriveWord(bool(c["home"]), str(c["place"])))
        for (c in w["ringSpoken"]!!.jsonArray.map { it.jsonObject })
            assertEquals(str(c["words"]), DockLine.ringSpoken(c["minutes"]!!.jsonPrimitive.int, bool(c["atStop"]), c["time"]?.let { if (it is JsonNull) null else str(it) }))
        for (c in w["stopName"]!!.jsonArray.map { it.jsonObject }) {
            val spot = c["spot"]?.let { if (it is JsonNull) null else str(it) }
            assertEquals(str(c["name"]), DockLine.stopName(str(c["stop"]), spot))
            assertEquals(str(c["walk"]), DockLine.walkTitle(str(c["stop"]), spot))
        }
        for (c in w["waitTitle"]!!.jsonArray.map { it.jsonObject }) assertEquals(str(c["title"]), DockLine.waitTitle(str(c["line"]), bool(c["isTrain"])))
        for (c in w["spoken"]!!.jsonArray.map { it.jsonObject }) {
            val rs = c["rides"]!!.jsonArray.map { it.jsonObject }.map { str(it["line"]) to bool(it["isTrain"]) }
            assertEquals(str(c["words"]), DockLine.spoken(c["walk"]!!.jsonPrimitive.int, str(c["stop"]), rs, str(c["firstTime"]), str(c["arrive"]), str(c["arriveTime"])))
        }
    }
}
