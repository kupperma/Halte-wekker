package nl.haltewekker

import nl.haltewekker.travelcore.Start
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.AskIn
import nl.haltewekker.ride.HandStart
import nl.haltewekker.travel.FarStart
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** (0.21.3, iOS 0.54.3 `FarStartTests`) "I'm on it" far from the stop with no vehicle asks "Start anyway" first. */
class FarStartTest {
    @Test fun asks() {
        assertTrue(FarStart.asks(19480.0, vehicleKnown = false, sure = false))
        assertTrue(FarStart.asks(1001.0, vehicleKnown = false, sure = false))
        assertFalse(FarStart.asks(1000.0, vehicleKnown = false, sure = false))
        assertFalse(FarStart.asks(19480.0, vehicleKnown = true, sure = false))
        assertFalse(FarStart.asks(19480.0, vehicleKnown = false, sure = true))
        assertFalse(FarStart.asks(null, vehicleKnown = false, sure = false))
        assertFalse(FarStart.asks(Double.NaN, vehicleKnown = false, sure = false))
    }

    @Test fun words() {
        assertEquals("19 km", FarStart.km(19480.0))
        assertEquals("9.5 km", FarStart.km(9480.0))
        assertEquals("1.2 km", FarStart.km(1240.0))
        assertEquals("You’re 12 km from the stop", FarStart.title(12400.0))
        assertEquals("Start anyway", FarStart.YES)
    }

    /** (travel S2b rule 8) The core's far start is the same 1 km as the old rule (kept as the fallback when the core fails). */
    @Test fun sameFarAsTheCore() {
        assertEquals(FarStart.FAR, Start.FAR, 0.0)
        assertEquals("far start", Start.FAR_WHY)
        assertEquals("by hand", Start.BY_HAND)
    }

    /**
     * (travel S2b rule 8, dock-12) What the core said to "I'm on it": its by-hand start (for this key) starts, its far-start
     * ask asks "Start anyway" first; a core that failed (no effect) leaves the old rule (SPEC 2.5: never stricter or looser).
     */
    @Test fun handStartDecides() {
        val start = listOf<Effect>(Effect.StartRide("T1-0001", Start.BY_HAND, false))
        val ask = listOf<Effect>(Effect.Ask(AskIn(listOf("T1-0001"), false, Start.FAR_WHY)))
        assertTrue(HandStart.decide(start, "T1-0001", 19480.0, near = false, sure = false))
        assertFalse(HandStart.decide(ask, "T1-0001", 400.0, near = true, sure = true))
        // another key's start is not this one's: the old rule
        assertFalse(HandStart.decide(listOf(Effect.StartRide("T2-0002", Start.BY_HAND, false)), "T1-0001", 19480.0, near = false, sure = false))
        // the core failed: the old rule
        assertFalse(HandStart.decide(emptyList(), "T1-0001", 19480.0, near = false, sure = false))
        assertTrue(HandStart.decide(emptyList(), "T1-0001", 19480.0, near = false, sure = true))
        assertTrue(HandStart.decide(emptyList(), "T1-0001", 600.0, near = false, sure = false))
        assertTrue(HandStart.decide(emptyList(), "T1-0001", 19480.0, near = true, sure = false))
        assertEquals("trip", HandStart.key(""))
        assertEquals("T1-0001", HandStart.key("T1-0001"))
    }
}
