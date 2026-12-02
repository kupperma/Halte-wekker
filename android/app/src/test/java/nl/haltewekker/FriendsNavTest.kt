package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.FriendsList
import nl.haltewekker.core.FriendsNav
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.17.0) iOS `FriendsNavTests` (0.50.0): the Friends tab's pages and its one list; docs/friends-nav-vectors.json. */
class FriendsNavTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/friends-nav-vectors.json", "../docs/friends-nav-vectors.json", "docs/friends-nav-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun strings(o: JsonObject, k: String): List<String> = o[k]!!.jsonArray.map { it.jsonPrimitive.content }
    private fun state(o: JsonObject): FriendsNav.State {
        val part = o["part"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
        return FriendsNav.State(strings(o, "pages"), part)
    }

    @Test fun constants() {
        assertEquals(v["maxDepth"]!!.jsonPrimitive.int, FriendsNav.MAX_DEPTH)
        assertEquals(strings(v, "friendParts"), FriendsNav.FRIEND_PARTS)
        assertEquals(strings(v, "groupParts"), FriendsNav.GROUP_PARTS)
    }

    @Test fun cases() {
        val cases = v["cases"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size > 20)
        for (c in cases) {
            val n = c["name"]!!.jsonPrimitive.content
            var s = state(c["start"]!!.jsonObject)
            var handled = true
            for (a in c["do"]!!.jsonArray.map { it.jsonObject }) {
                val act = when {
                    a.containsKey("push") -> FriendsNav.Action.Push(a["push"]!!.jsonPrimitive.content)
                    a.containsKey("back") -> FriendsNav.Action.Back
                    a.containsKey("part") -> FriendsNav.Action.Part(a["part"]!!.jsonPrimitive.content)
                    a.containsKey("top") -> FriendsNav.Action.Top
                    a.containsKey("gone") -> FriendsNav.Action.Gone(a["gone"]!!.jsonPrimitive.content)
                    a.containsKey("path") -> FriendsNav.Action.Path(strings(a, "path"))
                    else -> error("unknown action $a in $n")
                }
                val r = FriendsNav.reduce(s, act)
                s = r.first; handled = r.second
            }
            assertEquals(n, state(c["want"]!!.jsonObject), s)
            assertEquals(n, c["handled"]!!.jsonPrimitive.boolean, handled)
            assertTrue(n, s.pages.size <= FriendsNav.MAX_DEPTH)
        }
    }

    @Test fun list() {
        val cases = v["list"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size > 5)
        for (c in cases) {
            val n = c["name"]!!.jsonPrimitive.content
            val rows = c["rows"]!!.jsonArray.map { it.jsonObject }.map { r ->
                FriendsList.Row(r["key"]!!.jsonPrimitive.content, r["moving"]?.jsonPrimitive?.doubleOrNull,
                    r["campus"]?.jsonPrimitive?.booleanOrNull ?: false, r["last"]?.jsonPrimitive?.doubleOrNull)
            }
            val s = FriendsList.sections(rows)
            assertEquals(n, strings(c, "now"), s.now)
            assertEquals(n, strings(c, "rest"), s.rest)
        }
    }
}
