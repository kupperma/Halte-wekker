package nl.haltewekker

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
}
