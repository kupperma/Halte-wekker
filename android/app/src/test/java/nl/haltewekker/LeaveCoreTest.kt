package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.contentOrNull
import nl.haltewekker.widget.LeaveCore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

/** (0.10.14) iOS `LeaveCoreTests` (0.42.18): the Next leave widget and the Leave now notification, against docs/leave-busy-vectors.json. */
class LeaveCoreTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/leave-busy-vectors.json", "../docs/leave-busy-vectors.json", "docs/leave-busy-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject["leave"]!!.jsonObject
    }
    private val now = 1_800_000_000.0
    private fun at(m: Double) = now + m * 60
    private val utc = DateFormatter()
    private fun hm(t: Double) = utc.f.format(Instant.ofEpochMilli((t * 1000).toLong()))
    private class DateFormatter { val f: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm").withZone(ZoneOffset.UTC) }

    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    private fun option(o: JsonObject) = LeaveCore.Option(
        line = o["line"]?.jsonPrimitive?.contentOrNull ?: "",
        train = o["train"]?.jsonPrimitive?.booleanOrNull ?: false,
        from = o["from"]?.jsonPrimitive?.contentOrNull ?: "",
        departure = at(num(o["dep"]) ?: 0.0),
        scheduled = at(num(o["sched"]) ?: num(o["dep"]) ?: 0.0),
        arrival = at(num(o["arr"]) ?: 0.0),
        live = o["live"]?.jsonPrimitive?.booleanOrNull ?: false,
        cancelled = o["cancelled"]?.jsonPrimitive?.booleanOrNull ?: false,
        walk = (num(o["walk"]) ?: 0.0).toInt(),
    )

    @Test fun pickVectors() {
        val cases = list("pick")
        assertTrue(cases.isNotEmpty())
        for (c in cases) {
            val name = c["name"]!!.jsonPrimitive.content
            val opts = c["options"]!!.jsonArray.map { option(it.jsonObject) }
            val b = num(c["buffer"])!!.toInt()
            val got = LeaveCore.pick(opts, now, b, num(c["beThere"])?.let(::at))
            val k = num(c["expect"])
            if (k == null) assertNull(name, got) else {
                assertEquals(name, opts[k.toInt()], got)
                assertEquals(name, at(num(c["leaveAt"])!!), LeaveCore.leaveAt(got!!, b), 0.001)
            }
        }
    }

    @Test fun pushVectors() {
        for (c in list("push")) {
            val got = LeaveCore.pushAt(at(num(c["dep"])!!), num(c["walk"])!!.toInt(), num(c["buffer"])!!.toInt())
            assertEquals(at(num(c["expect"])!!), got, 0.001)
        }
    }

    @Test fun toSchoolVectors() {
        for (c in list("toSchool")) {
            assertEquals(c["expect"]!!.jsonPrimitive.boolean, LeaveCore.toSchool(num(c["minute"])!!.toInt(), num(c["switchAt"])!!.toInt()))
        }
    }

    @Test fun leaveTextVectors() {
        for (c in list("leaveText")) {
            val o = LeaveCore.Option("305", false, "", at(num(c["dep"])!!), at(num(c["dep"])!!), at(60.0), false, false, num(c["walk"])!!.toInt())
            assertEquals(c["expect"]!!.jsonPrimitive.content, LeaveCore.leaveText(o, now, num(c["buffer"])!!.toInt(), ::hm))
        }
    }

    @Test fun delayTextVectors() {
        for (c in list("delayText")) {
            val o = LeaveCore.Option("305", false, "", at(num(c["dep"])!!), at(num(c["sched"])!!), at(60.0),
                c["live"]!!.jsonPrimitive.boolean, c["cancelled"]!!.jsonPrimitive.boolean, 5)
            assertEquals(c["expect"]!!.jsonPrimitive.content, LeaveCore.delayText(o))
        }
    }

    @Test fun wordsVectors() {
        for (c in list("pushWords")) {
            val (t, b) = LeaveCore.pushWords(option(c["option"]!!.jsonObject), ::hm)
            assertEquals(c["title"]!!.jsonPrimitive.content, t)
            assertEquals(c["body"]!!.jsonPrimitive.content, b)
        }
        for (c in list("cancelledWords")) {
            val n = c["next"]?.takeIf { it !is JsonNull }?.let { option(it.jsonObject) }
            val (t, b) = LeaveCore.cancelledWords(option(c["option"]!!.jsonObject), n, num(c["buffer"])!!.toInt(), ::hm)
            assertEquals(c["title"]!!.jsonPrimitive.content, t)
            assertEquals(c["body"]!!.jsonPrimitive.content, b)
        }
    }

    @Test fun movedAMinuteOrMore() {
        assertTrue(LeaveCore.moved(null, now))
        assertFalse(LeaveCore.moved(now, now + 59))
        assertTrue(LeaveCore.moved(now, now + 60))
        assertTrue(LeaveCore.moved(now, now - 90))
    }

    @Test fun afterAndChanges() {
        val a = LeaveCore.Option("305", false, "", at(10.0), at(10.0), at(40.0), false, false, 5)
        val b = LeaveCore.Option("305", false, "", at(25.0), at(25.0), at(55.0), false, false, 5)
        val x = LeaveCore.Option("306", false, "", at(18.0), at(18.0), at(48.0), true, true, 5)
        assertEquals(b, LeaveCore.after(a, listOf(b, x, a)))
        assertNull(LeaveCore.after(b, listOf(a, b)))
        assertEquals(listOf(now, at(5.0), at(20.0)), LeaveCore.changes(listOf(a, b, x), now, 1, at(60.0)))
    }

    @Test fun bufferClamped() {
        assertEquals(0, LeaveCore.buffer(-1))
        assertEquals(3, LeaveCore.buffer(3))
        assertEquals(LeaveCore.MAX_BUFFER, LeaveCore.buffer(99))
    }
}
