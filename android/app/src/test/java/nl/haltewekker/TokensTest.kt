package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ui.theme.HWTokens
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * (0.11.0, overhaul phase 1) The generated ui/theme/Tokens.kt against design/tokens.json (iOS TokensTests reads the
 * same file): every value, the radius rule (inner = outer − padding), text contrast ≥ 4.5:1, the motion limit.
 */
class TokensTest {
    private val t: JsonObject by lazy {
        val f = listOf("../../design/tokens.json", "../design/tokens.json", "design/tokens.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun o(k: String) = t[k]!!.jsonObject
    private fun hex(s: String): Long = s.removePrefix("#").toLong(16)
    private fun d(e: kotlinx.serialization.json.JsonElement?) = e?.jsonPrimitive?.doubleOrNull

    @Test fun colours_match() {
        for (m in listOf("light", "dark")) {
            val p = o("color")[m]!!.jsonObject
            assertTrue(p.size >= 14)
            // every generated colour is in the JSON and every JSON colour is generated
            val fields = HWTokens.Palette::class.java.declaredFields.filter { it.type == java.lang.Long.TYPE }
            assertEquals("$m: a colour missing or extra", p.size, fields.size)
            for ((k, v) in p) assertEquals("$m.$k", hex(v.jsonPrimitive.content), HWTokens.color(m, k))
        }
    }

    @Test fun modes_match() {
        val ms = o("mode")
        assertEquals(ms.keys, HWTokens.modes.keys)
        for ((k, v) in ms) {
            val g = HWTokens.modes[k]!!
            val x = v.jsonObject
            assertEquals(k, hex(x["fill"]!!.jsonPrimitive.content), g.fill)
            assertEquals(k, hex(x["fillDark"]!!.jsonPrimitive.content), g.fillDark)
            assertEquals(k, hex(x["text"]!!.jsonPrimitive.content), g.text)
        }
        // the contrast fix: dark text on the bus and sprinter chips
        assertEquals(0x14171AL, HWTokens.bus.text)
        assertEquals(0x14171AL, HWTokens.train.text)
        // (0.21.23) one train token: NS blue for every NS train (the intercity was indigo)
        assertEquals(0x0A93B5L, HWTokens.train.fill)
    }

    @Test fun type_space_radius_elevation_motion_icon_match() {
        val ty = o("type")
        assertEquals(ty.keys, HWTokens.types.keys)
        for ((k, v) in ty) {
            val x = v.jsonObject
            val g = HWTokens.types[k]!!
            assertEquals(k, d(x["size"])!!, g.size.toDouble(), 0.0)
            assertEquals(k, d(x["line"])!!, g.line.toDouble(), 0.0)
            assertEquals(k, x["weight"]!!.jsonPrimitive.content, g.weight)
            assertEquals(k, x["rounded"]?.jsonPrimitive?.booleanOrNull ?: false, g.rounded)
        }
        val sp = o("space")
        assertEquals(sp.keys, HWTokens.spaces.keys)
        for ((k, v) in sp) assertEquals(k, v.jsonPrimitive.double, HWTokens.spaces[k]!!.toDouble(), 0.0)
        val ra = o("radius").filterKeys { it != "pairs" }
        assertEquals(ra.keys, HWTokens.radii.keys)
        for ((k, v) in ra) assertEquals(k, v.jsonPrimitive.double, HWTokens.radii[k]!!.toDouble(), 0.0)
        val el = o("elevation")
        assertEquals(el.keys, HWTokens.elevations.keys)
        for ((k, v) in el) {
            val x = v.jsonObject
            val g = HWTokens.elevations[k]!!
            assertEquals(k, d(x["blur"])!!, g.blur.toDouble(), 1e-6); assertEquals(k, d(x["y"])!!, g.y.toDouble(), 1e-6)
            assertEquals(k, d(x["opacity"])!!, g.opacity.toDouble(), 1e-6); assertEquals(k, d(x["dp"])!!, g.dp.toDouble(), 1e-6)
        }
        val mo = o("motion")
        val maxMs = mo["maxMs"]!!.jsonPrimitive.double
        assertEquals(maxMs, HWTokens.motion_maxMs.toDouble(), 0.0)
        val ms = mo.filterKeys { it != "maxMs" }
        assertEquals(ms.keys, HWTokens.motions.keys)
        for ((k, v) in ms) {
            val x = v.jsonObject
            val g = HWTokens.motions[k]!!
            assertEquals(k, d(x["ms"])!!, g.ms.toDouble(), 0.0)
            assertEquals(k, x["spring"]?.jsonPrimitive?.booleanOrNull ?: false, g.spring)
            assertEquals(k, d(x["damping"]) ?: 1.0, g.damping.toDouble(), 1e-6)
            assertEquals(k, d(x["scale"]) ?: 1.0, g.scale.toDouble(), 1e-6)
            // Doherty: an eased animation (not a spring) never runs over the limit
            if (!g.spring) assertTrue(k, g.ms <= maxMs)
        }
        val ic = o("icon")
        assertEquals(ic.keys, HWTokens.icons.keys)
        for ((k, v) in ic) assertEquals(k, v.jsonPrimitive.double, HWTokens.icons[k]!!.toDouble(), 0.0)
        assertTrue(HWTokens.space_hit >= 44f)
        assertEquals(16f, HWTokens.space_edge, 0f)
    }

    /** Inner radius = outer radius − padding, for every nested pair. */
    @Test fun radius_rule() {
        val pairs = o("radius")["pairs"]!!.jsonArray.map { it.jsonObject }
        assertEquals(pairs.size, HWTokens.radiusPairs.size)
        for ((p, g) in pairs.zip(HWTokens.radiusPairs)) {
            assertEquals(p["name"]!!.jsonPrimitive.content, g.name)
            assertEquals(d(p["outer"])!!, g.outer.toDouble(), 0.0)
            assertEquals(d(p["padding"])!!, g.padding.toDouble(), 0.0)
            assertEquals(d(p["inner"])!!, g.inner.toDouble(), 0.0)
            assertEquals(g.name, g.outer - g.padding, g.inner, 0f)
            assertEquals(g.name, g.outer, HWTokens.radii[g.name]!!, 0f)
        }
    }

    private fun lum(c: Long): Double {
        val ch = listOf((c shr 16) and 0xff, (c shr 8) and 0xff, c and 0xff).map { v ->
            val x = v / 255.0
            if (x <= 0.03928) x / 12.92 else ((x + 0.055) / 1.055).pow(2.4)
        }
        return 0.2126 * ch[0] + 0.7152 * ch[1] + 0.0722 * ch[2]
    }
    private fun contrast(a: Long, b: Long): Double { val la = lum(a); val lb = lum(b); return (max(la, lb) + 0.05) / (min(la, lb) + 0.05) }

    @Test fun contrast_AA() {
        assertEquals(21.0, contrast(0x000000L, 0xFFFFFFL), 0.01)
        val pairs = o("contrast")["pairs"]!!.jsonArray.map { p -> p.jsonArray.map { it.jsonPrimitive.content } }
        assertTrue(pairs.size >= 15)
        for (m in listOf("light", "dark")) for (p in pairs) {
            val fg = HWTokens.color(m, p[0]); val bg = HWTokens.color(m, p[1])
            assertNotNull(p[0], fg); assertNotNull(p[1], bg)
            assertTrue("$m: ${p[0]} on ${p[1]}", contrast(fg!!, bg!!) >= 4.5)
        }
        for ((k, g) in HWTokens.modes) {
            assertTrue("$k chip", contrast(g.text, g.fill) >= 4.5)
            assertTrue("$k chip, dark", contrast(g.text, g.fillDark) >= 4.5)
        }
    }
}
