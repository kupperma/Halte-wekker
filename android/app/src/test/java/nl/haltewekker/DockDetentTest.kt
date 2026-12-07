package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.ChosenTrip
import nl.haltewekker.travel.DockDetent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.roundToLong

/** (0.21.19) iOS `DockDetentTests` (0.54.17): the T2 chosen trip page at each height of the open dock; docs/dock-detent-vectors.json. */
class DockDetentTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/dock-detent-vectors.json", "../docs/dock-detent-vectors.json", "docs/dock-detent-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double = e!!.jsonPrimitive.double
    private fun bool(e: JsonElement?): Boolean = if (e == null || e is JsonNull) false else e.jsonPrimitive.booleanOrNull ?: false
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull

    @Test fun constants() {
        val c = v["constants"]!!.jsonObject
        val want = listOf("ringCompact" to DockDetent.RING_COMPACT, "ringCompactLarge" to DockDetent.RING_COMPACT_LARGE,
            "ringSize" to ChosenTrip.ringSize(false), "ringSizeLarge" to ChosenTrip.ringSize(true),
            "largeTextScale" to DockDetent.LARGE_TEXT_SCALE, "header" to DockDetent.HEADER, "heroRowPad" to DockDetent.HERO_ROW_PAD,
            "heroRowWords" to DockDetent.HERO_ROW_WORDS, "times" to DockDetent.TIMES, "steps" to DockDetent.STEPS,
            "hereLine" to DockDetent.HERE_LINE, "cta" to DockDetent.CTA, "plain" to DockDetent.PLAIN, "gap" to DockDetent.GAP,
            "bottomPad" to DockDetent.BOTTOM_PAD, "question" to DockDetent.QUESTION)
        for ((k, x) in want) assertEquals(k, num(c[k]), x, 0.001)
        assertEquals(DockDetent.RING_COMPACT, (ChosenTrip.ringSize(false) / 1.618).roundToLong().toDouble(), 0.001)
    }

    @Test fun fit() {
        val cases = v["fit"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size > 10)
        for (c in cases) {
            val name = str(c["name"]) ?: ""
            val i = c["input"]!!.jsonObject
            val w = c["want"]!!.jsonObject
            val input = DockDetent.Input(str(i["detent"]) ?: "", num(i["height"]), bool(i["largeText"]), bool(i["here"]), bool(i["times"]),
                DockDetent.Button.of(str(i["button"])), bool(i["look"]), bool(i["standing"]))
            val want = DockDetent.Fit(bool(w["header"]), bool(w["row"]), num(w["ring"]), bool(w["waitInline"]), bool(w["lookPinned"]),
                bool(w["here"]), bool(w["times"]), bool(w["steps"]), bool(w["details"]))
            assertEquals(name, want, DockDetent.fit(input))
        }
    }

    /** Dragging up never takes a section away. */
    @Test fun moreRoomNeverLess() {
        var last: DockDetent.Fit? = null
        var h = 150.0
        while (h <= 800.0) {
            val f = DockDetent.fit(DockDetent.Input("medium", h, times = true, look = true))
            last?.let { l ->
                assertTrue("look $h", !l.lookPinned || f.lookPinned)
                assertTrue("times $h", !l.times || f.times)
                assertTrue("steps $h", !l.steps || f.steps)
            }
            last = f
            h += 5.0
        }
    }
}
