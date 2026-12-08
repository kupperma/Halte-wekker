package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.school.AlarmSchedule
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.21) iOS `AlarmScheduleTests` (0.54.19): the school wake-up's exact alarms; docs/alarm-schedule-vectors.json. */
class AlarmScheduleTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/alarm-schedule-vectors.json", "../docs/alarm-schedule-vectors.json", "docs/alarm-schedule-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.double
    private fun bool(e: JsonElement?): Boolean = if (e == null || e is JsonNull) false else e.jsonPrimitive.booleanOrNull ?: false
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull

    @Test fun constants() {
        assertEquals(AlarmSchedule.REPEATS, v["repeats"]!!.jsonPrimitive.int)
        assertEquals(AlarmSchedule.REPEAT_GAP, num(v["repeatGap"])!!, 0.0)
    }

    @Test fun ids() {
        val ids = v["ids"]!!.jsonArray
        assertTrue(ids.isNotEmpty())
        for (c in ids) {
            val o = c.jsonObject
            assertEquals(str(o["day"]), str(o["wakeId"]), AlarmSchedule.wakeId(str(o["day"])!!))
        }
        assertNotEquals(AlarmSchedule.wakeId("2026-12-08"), AlarmSchedule.wakeId("2026-12-09"))
        assertEquals(listOf("wake-2026-12-08-0", "wake-2026-12-08-1", "wake-2026-12-08-2"), AlarmSchedule.noteIds("2026-12-08"))
    }

    @Test fun reconcile() {
        val cases = v["reconcile"]!!.jsonArray
        assertTrue(cases.size > 15)
        for (c0 in cases) {
            val c = c0.jsonObject
            val name = str(c["name"])
            val days = c["days"]!!.jsonArray.map { val o = it.jsonObject; AlarmSchedule.Day(str(o["day"])!!, num(o["alarm"]), bool(o["off"])) }
            val pending = c["pending"]!!.jsonArray.map { val o = it.jsonObject; AlarmSchedule.Pending(str(o["id"])!!, num(o["at"]), bool(o["alerting"])) }
            val w = c["want"]!!.jsonObject
            val got = AlarmSchedule.reconcile(days, pending, num(c["now"])!!)
            val rem = w["remove"]!!.jsonArray.map { val o = it.jsonObject
                AlarmSchedule.Removal(str(o["id"])!!, str(o["day"]), AlarmSchedule.Why.entries.first { x -> x.word == str(o["why"]) }) }
            val add = w["add"]!!.jsonArray.map { val o = it.jsonObject; AlarmSchedule.Want(str(o["day"])!!, num(o["at"])!!) }
            assertEquals(name, rem, got.remove)
            assertEquals(name, add, got.add)
            assertEquals(name, w["keep"]!!.jsonArray.map { str(it)!! }, got.keep)
        }
    }

    @Test fun offDayNeverWantsAnAlarm() {
        val now = 1_796_700_000.0
        val days = listOf(AlarmSchedule.Day("2026-12-08", now + 3600, off = true))
        assertTrue(AlarmSchedule.want(days, now).isEmpty())
        assertTrue(AlarmSchedule.reconcile(days, emptyList(), now).add.isEmpty())
    }
}
