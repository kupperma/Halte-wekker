package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.NavCore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.13.0) iOS `NavCoreTests` (0.46.0): the three tabs and back; docs/nav-vectors.json. */
class NavCoreTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/nav-vectors.json", "../docs/nav-vectors.json", "docs/nav-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun str(o: JsonObject, k: String): String? = o[k]?.let { if (it is JsonNull) null else it.jsonPrimitive.contentOrNull }

    private fun state(o: JsonObject) = NavCore.State(
        tab = NavCore.Tab.of(str(o, "tab") ?: "trips"),
        stacks = NavCore.Tab.values().associateWith { t -> o[t.key]?.jsonArray?.map { it.jsonPrimitive.content } ?: emptyList() },
        sheet = str(o, "sheet"))

    private fun action(o: JsonObject): NavCore.Action = when {
        o.containsKey("select") -> NavCore.Action.Select(NavCore.Tab.of(str(o, "select")!!))
        o.containsKey("push") -> NavCore.Action.Push(str(o, "push")!!)
        o.containsKey("open") -> NavCore.Action.Open(NavCore.Tab.of(str(o, "open")!!), str(o, "page"))
        o.containsKey("sheet") -> NavCore.Action.Sheet(str(o, "sheet")!!)
        o.containsKey("close") -> NavCore.Action.Close
        o.containsKey("back") -> NavCore.Action.Back
        else -> error("unknown action $o")
    }

    @Test fun vectors() {
        assertEquals(v["maxDepth"]!!.jsonPrimitive.int, NavCore.MAX_DEPTH)
        val cs = v["cases"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cs.size >= 20)
        for (c in cs) {
            val name = str(c, "name")
            var s = state(c["start"]!!.jsonObject)
            var handled = true
            for (a in c["do"]!!.jsonArray) {
                val r = NavCore.reduce(s, action(a.jsonObject))
                s = r.state; handled = r.handled
            }
            val want = state(c["want"]!!.jsonObject)
            assertEquals(name, want.tab, s.tab)
            assertEquals(name, want.sheet, s.sheet)
            for (t in NavCore.Tab.values()) assertEquals("$name ${t.key}", want.stack(t), s.stack(t))
            assertEquals(name, c["handled"]!!.jsonPrimitive.boolean, handled)
        }
    }
}
