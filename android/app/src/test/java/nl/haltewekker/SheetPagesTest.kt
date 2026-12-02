package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.SheetPages
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.16.0) iOS `SheetPagesTests` (0.49.0): the pages inside one sheet; docs/sheet-pages-vectors.json. */
class SheetPagesTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/sheet-pages-vectors.json", "../docs/sheet-pages-vectors.json", "docs/sheet-pages-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun strings(o: JsonObject, k: String): List<String> = o[k]!!.jsonArray.map { it.jsonPrimitive.content }

    @Test fun constants() {
        assertEquals(v["maxDepth"]!!.jsonPrimitive.int, SheetPages.MAX_DEPTH)
        assertEquals(v["parents"]!!.jsonObject.mapValues { it.value.jsonPrimitive.content }, SheetPages.PARENTS)
    }

    @Test fun cases() {
        val cases = v["cases"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size > 10)
        for (c in cases) {
            val n = c["name"]!!.jsonPrimitive.content
            var s = strings(c, "start")
            var handled = true
            for (a in c["do"]!!.jsonArray.map { it.jsonObject }) {
                when {
                    a.containsKey("push") -> { s = SheetPages.push(s, a["push"]!!.jsonPrimitive.content); handled = true }
                    a.containsKey("back") -> { val r = SheetPages.back(s); s = r.first; handled = r.second }
                    a.containsKey("drop") -> { s = SheetPages.drop(s, a["drop"]!!.jsonPrimitive.content); handled = true }
                    else -> error("unknown action $a in $n")
                }
            }
            assertEquals(n, strings(c, "want"), s)
            assertEquals(n, strings(c, "screens"), SheetPages.screens(s))
            assertEquals(n, c["handled"]!!.jsonPrimitive.boolean, handled)
            assertTrue(n, s.size <= SheetPages.MAX_DEPTH)
        }
    }
}
