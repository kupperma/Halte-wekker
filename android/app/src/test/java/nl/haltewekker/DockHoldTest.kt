package nl.haltewekker

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft
import nl.haltewekker.travelcore.J
import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S1a) Android's `DockHold`, a port of iOS DockHold.swift, against the iOS file docs/dock-hold-vectors.json as it
 * is (VECTORS-PLAN 7.1). The watching's verdict and hold come from here on both platforms (SPEC 4.4).
 */
class DockHoldTest {
    private val v: JsonObject by lazy { kotlinx.serialization.json.Json.parseToJsonElement(TravelFiles.repo("docs/dock-hold-vectors.json").readText()).jsonObject }

    private fun input(i: JsonObject) = DockHold.Input(
        scheduled = J.num(i["scheduled"]) ?: 0.0, live = J.num(i["live"]), cancelled = J.bool(i["cancelled"]) ?: false,
        metres = J.num(i["metres"]), speed = J.num(i["speed"]) ?: 0.0, now = J.num(i["now"]) ?: 0.0,
    )

    @Test fun constants() {
        val c = J.obj(v["constants"])!!
        assertEquals(J.num(c["waitWindow"])!!, DockHold.WAIT_WINDOW, 0.0)
        assertEquals(J.num(c["vehicleSpeed"])!!, DockHold.VEHICLE_SPEED, 0.0)
        assertEquals(J.num(c["boardMetres"])!!, DockHold.BOARD_METRES, 0.0)
        assertEquals(J.num(c["boardBefore"])!!, DockHold.BOARD_BEFORE, 0.0)
        assertEquals(J.num(c["brisk"])!!, DockHold.BRISK, 0.0)
        assertEquals(J.num(c["streets"])!!, DockHold.STREETS, 0.0)
    }

    @Test fun hold() {
        val cs = J.cases(v, "hold")
        assertTrue(cs.size >= 12)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = input(c["in"]!!.jsonObject)
            assertEquals(name, J.str(c["want"]), DockHold.hold(i).key)
            J.str(c["verdict"])?.let { assertEquals(name, it, DockHold.verdict(i).key) }
        }
    }

    @Test fun follows() {
        val cs = J.cases(v, "follows")
        assertTrue(cs.isNotEmpty())
        for (c in cs) assertEquals(J.str(c["name"]), J.bool(c["want"]), DockHold.follows(input(c["old"]!!.jsonObject)))
    }

    /** K10: `DueLeft` alone (200 m and standing still) said "left" 250 m away on the way there; DockHold does not. */
    @Test fun onTheWayIsNotGone() {
        val s = 1_796_749_680.0
        val i = DockHold.Input(scheduled = s, metres = 250.0, speed = 1.3, now = s + 70)
        assertEquals(DueLeft.Verdict.LEFT, DueLeft.verdict(DueLeft.Input(s, null, 250.0, false, s + 70)))
        assertEquals(DueLeft.Verdict.MAY_BE_LATE, DockHold.verdict(i))
        assertEquals(DockHold.Why.WAITING, DockHold.hold(i))
        assertEquals("at vehicle speed it may have left with you on it", DockHold.Why.NONE, DockHold.hold(i.copy(speed = 8.0, now = s + 400)))
    }
}
