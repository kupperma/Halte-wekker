package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.DockSong
import nl.haltewekker.core.HomeFollow
import nl.haltewekker.core.NearCardPick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.19.2) iOS `HomeAroundTests` (0.52.2): follow-me at start, the stops first, the dock's song; docs/home-around-vectors.json. */
class HomeAroundTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/home-around-vectors.json", "../docs/home-around-vectors.json", "docs/home-around-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun name(c: JsonObject) = c["name"]!!.jsonPrimitive.content

    @Test fun follow() {
        val f = v["follow"]!!.jsonObject
        assertEquals(f["longGap"]!!.jsonPrimitive.double, HomeFollow.LONG_GAP, 0.0)
        assertEquals(f["settle"]!!.jsonPrimitive.double, HomeFollow.SETTLE, 0.0)
        assertEquals(f["reachCap"]!!.jsonPrimitive.double, HomeFollow.REACH_CAP, 0.0)
        val start = f["start"]!!.jsonArray.map { it.jsonObject }
        assertTrue(start.size > 8)
        for (c in start) {
            val got = HomeFollow.atStart(c["allowed"]!!.jsonPrimitive.boolean, c["cold"]!!.jsonPrimitive.boolean, num(c["awayFor"]),
                c["wasFollowing"]!!.jsonPrimitive.boolean, c["riding"]!!.jsonPrimitive.boolean)
            assertEquals(name(c), c["want"]!!.jsonPrimitive.boolean, got)
        }
        for (c in f["settling"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(name(c), c["want"]!!.jsonPrimitive.boolean, HomeFollow.settling(num(c["since"])!!, c["reached"]!!.jsonPrimitive.boolean))
        }
    }

    @Test fun pick() {
        val p = v["pick"]!!.jsonObject
        assertEquals(p["soonWindow"]!!.jsonPrimitive.double, NearCardPick.SOON_WINDOW, 0.0)
        assertEquals(p["staleMetres"]!!.jsonPrimitive.double, NearCardPick.STALE_METRES, 0.0)
        val cases = p["cases"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size > 5)
        for (c in cases) {
            val stops = c["stops"]!!.jsonArray.map { it.jsonObject }.map { NearCardPick.Stop(it["id"]!!.jsonPrimitive.content, num(it["first"])) }
            val want = c["want"]!!.jsonArray.map { it.jsonPrimitive.content }
            assertEquals(name(c), want, NearCardPick.order(stops, c["max"]!!.jsonPrimitive.int))
        }
        for (c in p["stale"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(name(c), c["want"]!!.jsonPrimitive.boolean, NearCardPick.stale(num(c["nearest"])))
        }
    }

    private fun seen(e: JsonElement?): DockSong.Seen? {
        if (e == null || e is JsonNull) return null
        val o = e.jsonObject
        return DockSong.Seen(o["title"]!!.jsonPrimitive.content, o["artist"]!!.jsonPrimitive.content, o["playing"]!!.jsonPrimitive.boolean, num(o["age"]))
    }

    @Test fun dockSong() {
        val s = v["dockSong"]!!.jsonObject
        assertEquals(s["maxAge"]!!.jsonPrimitive.double, DockSong.MAX_AGE, 0.0)
        val cases = s["cases"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cases.size > 6)
        for (c in cases) {
            val got = DockSong.pick(seen(c["player"]), seen(c["shared"]))
            val w = c["want"]
            if (w == null || w is JsonNull) { assertNull(name(c), got); continue }
            val o = w.jsonObject
            assertEquals(name(c), o["title"]!!.jsonPrimitive.content, got?.title)
            assertEquals(name(c), o["artist"]!!.jsonPrimitive.content, got?.artist)
            assertEquals(name(c), o["from"]!!.jsonPrimitive.content, got?.from)
            assertEquals(name(c), o["line"]!!.jsonPrimitive.content, got?.line)
        }
    }
}
