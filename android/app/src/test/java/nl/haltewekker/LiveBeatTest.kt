package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.friends.LiveBeat
import nl.haltewekker.friends.LiveLeg
import nl.haltewekker.friends.LiveMusic
import nl.haltewekker.friends.LiveState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import java.io.File

/**
 * (0.10.19, iOS 0.42.23) Live links stay fresh while you stand still (`LiveBeat`): the tick without a fix and what goes
 * out, against docs/live-heartbeat-vectors.json (the vectors iOS checks too), and what counts as a change at once.
 */
class LiveBeatTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/live-heartbeat-vectors.json", "../docs/live-heartbeat-vectors.json", "docs/live-heartbeat-vectors.json")
            .map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.s(k: String) = (this[k] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: ""
    private fun JsonObject.d(k: String) = (this[k] as? JsonPrimitive)?.takeIf { !it.isString }?.content?.toDoubleOrNull()
    private fun JsonObject.b(k: String) = (this[k] as? JsonPrimitive)?.content?.toBooleanStrictOrNull() ?: false
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun constants() {
        assertEquals(v.d("every")!!, LiveBeat.EVERY, 0.0)
        assertEquals(v.d("minGap")!!, LiveBeat.MIN_GAP, 0.0)
        assertEquals(v.d("tickEvery")!!, LiveBeat.TICK_EVERY, 0.0)
    }

    @Test fun tick() {
        for (c in cases("tick")) {
            assertEquals(c.s("name"), c.b("want"), LiveBeat.tick(c.b("running"), c.b("sharing"), c.d("lastTick"), c.d("now")!!))
        }
    }

    @Test fun decide() {
        for (c in cases("decide")) {
            val got = LiveBeat.decide(c.b("sharing"), c.d("lastSent"), c.s("lastKey"), c.s("key"), c.s("lastBody"), c.s("body"), c.d("now")!!)
            assertEquals(c.s("name"), c.s("want"), got.word)
        }
    }

    private val waiting = LiveState(name = "Sam", state = "waiting", mode = "train", line = "IC", from = "Station A", to = "Station B",
        dep = 1_800_000_600.0, late = 2, t = 1_800_000_000.0, leg = 0,
        legs = listOf(LiveLeg(mode = "train", line = "IC", from = "Station A", to = "Station B", depPlatform = "3")))

    @Test fun keyChangesAtOnce() {
        val a = waiting
        assertNotEquals("a new platform", LiveBeat.key(a), LiveBeat.key(a.copy(legs = listOf(a.legs!![0].copy(depPlatform = "5")))))
        assertNotEquals("a new delay", LiveBeat.key(a), LiveBeat.key(a.copy(late = 6)))
        assertNotEquals("a new departure time", LiveBeat.key(a), LiveBeat.key(a.copy(dep = a.dep!! + 240)))
        assertNotEquals("boarded", LiveBeat.key(a), LiveBeat.key(a.copy(state = "riding")))
        assertEquals("time alone isn't a change", LiveBeat.key(a), LiveBeat.key(a.copy(t = a.t + 45)))
        // (2026-12-06) Listening now: a new song (or none) goes at once (LiveRules.key holds its title); seen again: no
        val song = a.copy(music = LiveMusic("Song A", "Test", "Apple Music", at = "2026-12-06T21:30:00Z"))
        assertNotEquals("a song started", LiveBeat.key(a), LiveBeat.key(song))
        assertNotEquals("a new song", LiveBeat.key(song), LiveBeat.key(song.copy(music = song.music!!.copy(title = "Song B"))))
        assertEquals("the same song seen again", LiveBeat.key(song), LiveBeat.key(song.copy(music = song.music!!.copy(at = "2026-12-06T21:30:30Z"))))
    }

    @Test fun bodyLeavesOutWhenWritten() {
        val a = waiting
        assertEquals(LiveBeat.body(a), LiveBeat.body(a.copy(t = a.t + 45)))
        assertEquals(32, LiveBeat.body(a).length)
        assertNotEquals(LiveBeat.body(a), LiveBeat.body(a.copy(pos = LiveState.Position(51.56, 5.08, a.t))))
        assertNotEquals(LiveBeat.body(a), LiveBeat.body(a.copy(eta = a.t + 1800)))
    }
}
