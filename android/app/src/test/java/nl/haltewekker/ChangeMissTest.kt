package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.ChangeGuide
import nl.haltewekker.ride.MissCall
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (night fix, change-4) iOS `ChangeMissTests`: a missed connection with no ride instead is missed when it leaves before
 *  you're there, never "Tight change · Run"; docs/change-miss-vectors.json. */
class ChangeMissTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/change-miss-vectors.json", "../docs/change-miss-vectors.json", "docs/change-miss-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private val t0: Double get() = num(v["t0"]) ?: 1_800_000_000.0
    private fun at(m: Double) = t0 + m * 60
    private val hhmm: (Double) -> String = { "+${((it - t0) / 60).toInt()}" }
    private fun ride(o: JsonObject) = ChangeGuide.Ride(str(o["tripId"]) ?: "", str(o["line"]) ?: "", o["isTrain"]?.jsonPrimitive?.boolean ?: false,
        at(num(o["dep"]) ?: 0.0), null, (num(o["walk"]) ?: 0.0).toInt())

    @Test fun vectors() {
        val list = v["guide"]!!.jsonArray.map { it.jsonObject }
        assertTrue(list.size >= 5)
        for (c in list) {
            val name = str(c["name"]) ?: ""
            val i = c["in"]!!.jsonObject
            val w = c["want"]!!.jsonObject
            val later = i["later"]!!.jsonArray.map { ride(it.jsonObject) }
            val g = ChangeGuide.guide(at(num(i["arrive"])!!), null, false, null, ride(i["next"]!!.jsonObject), later, null, at(num(i["now"])!!),
                hhmm, fresh = i["fresh"]?.jsonPrimitive?.boolean ?: true)
            assertEquals(name, w["missed"]!!.jsonPrimitive.boolean, g.missed)
            assertEquals(name, w["tight"]!!.jsonPrimitive.boolean, g.tight)
            assertEquals(name, str(w["target"]), g.target.tripId)
            assertEquals(name, num(w["minutes"])!!.toInt(), g.minutes)
            assertEquals(name, str(w["countdown"]), g.countdown)
            assertEquals(name, str(w["note"]), g.note)
            assertEquals(name, str(w["missText"]), g.missText)
            assertNotEquals(name, "Run", g.note)
        }
    }

    @Test fun canRun() {
        assertTrue(ChangeGuide.canRun(at(11.0), at(10.0)))
        assertTrue(ChangeGuide.canRun(at(10.0), at(10.0)))
        assertFalse(ChangeGuide.canRun(at(9.5), at(10.0)))
    }

    @Test fun tightWordsNeverRunForOneGoneBeforeYouArrive() {
        assertEquals("It leaves before you’re there", ChangeGuide.countdownWords(MissCall.Call.TIGHT, -1).first)
        assertNull(ChangeGuide.countdownWords(MissCall.Call.TIGHT, -1).second)
        assertEquals("Run", ChangeGuide.countdownWords(MissCall.Call.TIGHT, 0).second)
    }
}
