package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.DockSheet
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.19.5) iOS `DockSheetTests` (0.52.3): the trip dock opened in place; docs/dock-sheet-vectors.json. */
class DockSheetTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/dock-sheet-vectors.json", "../docs/dock-sheet-vectors.json", "docs/dock-sheet-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun state(o: JsonObject) = DockSheet.State(DockSheet.Detent.of(o["detent"]!!.jsonPrimitive.content), DockSheet.Detent.of(o["restore"]!!.jsonPrimitive.content))

    @Test fun heightsAndMap() {
        val f = v["fraction"]!!.jsonObject
        val m = v["map"]!!.jsonObject
        for (d in DockSheet.Detent.entries) {
            val e = f[d.raw]!!
            assertEquals(d.raw, if (e is JsonNull) null else e.jsonPrimitive.double, DockSheet.fraction(d))
            val w = m[d.raw]!!.jsonObject
            fun b(k: String) = w[k]!!.jsonPrimitive.boolean
            assertEquals(d.raw, DockSheet.Shows(b("stop"), b("walk"), b("vehicle"), b("frame")), DockSheet.map(d))
        }
        for (c in v["noPosition"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(c["want"]!!.jsonPrimitive.boolean, DockSheet.noPosition(c["vehicleDrawn"]!!.jsonPrimitive.boolean, c["tripKnown"]!!.jsonPrimitive.boolean))
        }
    }

    @Test fun cases() {
        val cases = v["cases"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size > 10)
        for (c in cases) {
            val n = c["name"]!!.jsonPrimitive.content
            var s = state(c["start"]!!.jsonObject)
            for (a in c["do"]!!.jsonArray.map { it.jsonObject }) {
                s = when {
                    a.containsKey("open") -> DockSheet.open(s)
                    a.containsKey("tap") -> DockSheet.tap(s)
                    a.containsKey("reset") -> DockSheet.reset()
                    a.containsKey("drag") -> { val t = a["drag"]!!.jsonPrimitive.double; DockSheet.drag(s, t, a["predicted"]?.jsonPrimitive?.double ?: t) }
                    else -> error("unknown action in $n")
                }
            }
            assertEquals(n, state(c["want"]!!.jsonObject), s)
        }
    }
}
