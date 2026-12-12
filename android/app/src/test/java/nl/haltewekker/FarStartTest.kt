package nl.haltewekker

import nl.haltewekker.travelcore.Start
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.AskIn
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.HandIn
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import nl.haltewekker.travelcore.UserIn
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

    /**
     * (S2b review) A distance that is not a number reaches the core as unknown (null) from Android's host: a start, as
     * `FarStart.asks` did before S2b. The core itself counts any distance past 1000 m, infinite too, as far (SPEC rule 8,
     * as iOS's `byHand` reads it since its S2b fix pass).
     */
    @Test fun handInputNotANumber() {
        val inf = HandStart.hand("T1-0001", "1", false, Double.POSITIVE_INFINITY, near = false, sure = false)
        assertEquals(null, inf.metresToStop)
        assertEquals(Start.Hand.START, Start.byHand(inf.metresToStop, false))
        assertEquals(null, HandStart.hand("T1-0001", "1", false, Double.NaN, near = false, sure = false).metresToStop)
        assertEquals(19480.0, HandStart.hand("T1-0001", "1", false, 19480.0, near = false, sure = false).metresToStop!!, 0.0)
        assertEquals(Start.Hand.FAR_START, Start.byHand(1e7, false))
        assertEquals(Start.Hand.FAR_START, Start.byHand(Double.POSITIVE_INFINITY, false))
        assertEquals(Start.Hand.START, Start.byHand(Double.POSITIVE_INFINITY, true))
        val train = HandStart.hand("", "IC", true, 400.0, near = true, sure = false)
        assertEquals("trip", train.key)
        assertEquals("train", train.kind)
        // the whole step: an infinite distance from the host starts, never "Start anyway"
        val out = TC.step(State(), Event.User(UserIn(0.0, hand = inf))).effects
        assertTrue(out.any { it is Effect.StartRide && it.vehicleKey == "T1-0001" && it.why == Start.BY_HAND })
        assertFalse(out.any { it is Effect.Ask })
    }

    /**
     * (S2b review) A user event with both a pick and a by-hand start (no host sends that) runs the pick only, on both
     * platforms (iOS `TCEngine` took this order in its S2b fix pass): never a far-start ask beside the answer.
     */
    @Test fun pickBeforeHand() {
        val h = HandIn("T1-0001", "1", "bus", 19480.0, near = false, sure = false)
        val out = TC.step(State(), Event.User(UserIn(0.0, pick = "T2-0002", hand = h))).effects
        assertFalse(out.any { it is Effect.Ask && it.ask.why == Start.FAR_WHY })
        assertFalse(out.any { it is Effect.StartRide && it.vehicleKey == "T1-0001" })
    }
}
