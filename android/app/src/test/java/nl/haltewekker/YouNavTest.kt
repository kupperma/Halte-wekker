package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.YouNav
import nl.haltewekker.profile.SettingsIndex
import nl.haltewekker.profile.SettingsTopic
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.18.0) iOS `YouNavTests` (0.51.0): the You tab's pages; docs/you-nav-vectors.json. */
class YouNavTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/you-nav-vectors.json", "../docs/you-nav-vectors.json", "docs/you-nav-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun strings(o: JsonObject, k: String): List<String> = o[k]!!.jsonArray.map { it.jsonPrimitive.content }

    @Test fun constants() {
        assertEquals(v["maxDepth"]!!.jsonPrimitive.int, YouNav.MAX_DEPTH)
        assertEquals(v["sections"]!!.jsonArray.map { s -> s.jsonArray.map { it.jsonPrimitive.content } }, YouNav.SECTIONS)
        assertEquals(v["headers"]!!.jsonArray.map { if (it is JsonNull) null else it.jsonPrimitive.content }, YouNav.HEADERS)
        assertEquals(v["ownPage"]!!.jsonObject.mapValues { it.value.jsonPrimitive.content }, YouNav.OWN_PAGE)
        val rows = v["rows"]!!.jsonObject.mapValues { r -> r.value.jsonArray.map { it.jsonPrimitive.content } }
        assertEquals(rows.keys, YouNav.ROWS.keys)
        for ((k, w) in rows) assertEquals(k, w, YouNav.ROWS[k]!!.toList())
    }

    @Test fun everyTopicAndRowIsOnTheTop() {
        val all = YouNav.SECTIONS.flatten()
        assertEquals(all.size, all.toSet().size)
        for (t in SettingsTopic.entries) assertTrue(t.name, YouNav.topic(t.name.lowercase()) in all)
        for (k in YouNav.ROWS.keys) assertTrue(k, k in all)
        assertEquals(YouNav.HEADERS.size, YouNav.SECTIONS.size)
    }

    @Test fun movedSettingsStillFound() {
        for ((id, page) in YouNav.OWN_PAGE) {
            val e = SettingsIndex.all.firstOrNull { it.id == id }
            assertNotNull(id, e)
            assertEquals(page, YouNav.hit(id, e!!.topic.name.lowercase()))
        }
    }

    @Test fun hits() {
        for (h in v["hits"]!!.jsonArray.map { it.jsonObject }) {
            val id = h["id"]!!.jsonPrimitive.content
            assertEquals(id, h["want"]!!.jsonPrimitive.content, YouNav.hit(id, h["topic"]!!.jsonPrimitive.content))
            assertEquals(id, h["moved"]!!.jsonPrimitive.boolean, YouNav.movedToYou(id))
        }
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
                    a.containsKey("open") -> { s = YouNav.open(a["open"]!!.jsonPrimitive.content); handled = true }
                    a.containsKey("push") -> { s = YouNav.push(s, a["push"]!!.jsonPrimitive.content); handled = true }
                    a.containsKey("back") -> { val r = YouNav.back(s); s = r.first; handled = r.second }
                    else -> error("unknown action $a in $n")
                }
            }
            assertEquals(n, strings(c, "want"), s)
            assertEquals(n, c["handled"]!!.jsonPrimitive.boolean, handled)
            assertTrue(n, s.size <= YouNav.MAX_DEPTH)
        }
    }
}
