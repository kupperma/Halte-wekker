package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.RingRule
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.10.25, iOS 0.43.4 `RingRuleTests`) How the trip alarm rings, against docs/ring-vectors.json (the vectors iOS checks
 * too), and the safety rules on their own: never out loud by default, never less than a buzz.
 */
class RingRuleTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/ring-vectors.json", "../docs/ring-vectors.json", "docs/ring-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.b(k: String) = this[k]?.jsonPrimitive?.boolean ?: false
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun cases(k: String): List<JsonObject> = v[k]!!.jsonArray.map { it.jsonObject }

    private fun input(c: JsonObject) = RingRule.Input(c.b("inUse"), c.b("quietWhenInUse"), c.b("headphonesOnly"), c.b("headphonesIn"),
        c.b("loudThisRide"), c.b("outLoudLater"), c.b("demo"))
    private fun kind(k: RingRule.Kind) = when (k) { RingRule.Kind.ALARM -> "alarm"; RingRule.Kind.HEADPHONES_QUIET -> "headphonesQuiet"; RingRule.Kind.PHONE_IN_USE -> "phoneInUse" }
    private fun sound(s: RingRule.Sound) = when (s) {
        RingRule.Sound.LOOP -> "loop"; RingRule.Sound.VIBRATE -> "vibrate"; RingRule.Sound.VIBRATE_LOUD_AFTER -> "vibrateLoudAfter"; RingRule.Sound.CHIME_ONCE -> "chimeOnce"
    }
    private fun mode(c: JsonObject): RingRule.Backup = when (c.s("mode")) {
        "off" -> RingRule.Backup.Off
        "after" -> RingRule.Backup.After(c["minutes"]!!.jsonPrimitive.int)
        else -> RingRule.Backup.AtArrival
    }

    @Test fun constants() {
        assertEquals(v.dn("inUseFullAfter"), RingRule.IN_USE_FULL_AFTER)
        assertEquals(v.dn("backupAfterArrival"), RingRule.BACKUP_AFTER_ARRIVAL)
        assertEquals(v.dn("backupMoveBy"), RingRule.BACKUP_MOVE_BY)
        assertEquals(v.s("buzzOnlyText"), RingRule.BUZZ_ONLY_TEXT)
        assertEquals(v.s("loudThisRideTitle"), RingRule.LOUD_THIS_RIDE_TITLE)
    }

    @Test fun decideAndFull() {
        val cs = cases("decide")
        assertEquals(128, cs.size)
        for (c in cs) {
            val i = input(c["input"]!!.jsonObject)
            val d = RingRule.decide(i)
            assertEquals("$i", c.s("kind"), kind(d.kind))
            assertEquals("$i", c.s("sound"), sound(d.sound))
            assertEquals("$i", c.dn("fullAfter"), d.fullAfter)
            val f = RingRule.full(i)
            assertEquals("$i", c.s("fullKind"), kind(f.kind))
            assertEquals("$i", c.s("fullSound"), sound(f.sound))
            assertNull("$i", f.fullAfter)
        }
    }

    @Test fun fullDue() {
        for (c in cases("fullDue")) {
            val d = RingRule.decide(RingRule.Input(c.b("inUse"), true, true, false, false, false))
            assertEquals("$c", c.b("expect"), RingRule.fullDue(d, c.dn("rangFor")!!, c.b("stillRinging")))
        }
    }

    @Test fun buzzOnly() {
        for (c in cases("buzzOnly")) assertEquals("$c", c.b("expect"),
            RingRule.buzzOnly(c.b("wakeUpArmed"), c.b("headphonesOnly"), c.b("headphonesIn"), c.b("loudThisRide"), c.b("outLoudLater")))
    }

    @Test fun backupSound() {
        for (c in cases("backupSound")) assertEquals("$c", c.b("expect"),
            RingRule.backupSound(c.b("headphonesOnly"), c.b("headphonesIn"), c.b("loudThisRide"), c.b("outLoudLater")))
    }

    @Test fun backupStored() {
        for (c in cases("backupStored")) {
            val stored: Int? = c["stored"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.int
            assertEquals("$c", mode(c), RingRule.backup(stored))
        }
    }

    @Test fun backupAt() {
        for (c in cases("backupAt")) assertEquals(c.s("name"), c.dn("expect"),
            RingRule.backupAt(mode(c), c.dn("arrival"), 0.0, c.dn("now")!!, c.b("wakeUp")))
    }

    @Test fun backupMoves() {
        for (c in cases("backupMoves")) assertEquals("$c", c.b("expect"), RingRule.backupMoves(c.dn("was"), c.dn("to")))
    }

    @Test fun neverOutLoudByDefaultNeverLessThanABuzz() {
        assertEquals(RingRule.Sound.VIBRATE, RingRule.decide(RingRule.Input(false, true, true, false, false, false)).sound)
        for (bits in 0 until 128) {
            fun bit(k: Int) = bits and (1 shl k) != 0
            val i = RingRule.Input(bit(0), bit(1), bit(2), bit(3), bit(4), bit(5), bit(6))
            val d = RingRule.decide(i)
            if (d.sound == RingRule.Sound.CHIME_ONCE) {
                assertEquals(30.0, d.fullAfter!!, 0.0)
                assertNotEquals(RingRule.Sound.CHIME_ONCE, RingRule.full(i).sound)
            }
            if (d.sound == RingRule.Sound.LOOP && i.headphonesOnly && !i.headphonesIn) assertTrue("$i", i.loudThisRide)
        }
    }

    @Suppress("unused") private fun JsonElement.isNull() = this is JsonNull
}
