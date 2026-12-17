package nl.haltewekker

import nl.haltewekker.auto.AutoRules
import nl.haltewekker.auto.RegionSlim
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.Fix
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** (power P3 2.3, and-gps-L7) The look after leaving on network location once you're on foot (`RegionSlim`). Made-up places. */
class RegionSlimTest {
    private val now = 10_000.0
    private val at = GeoPoint(52.0, 5.0)
    /** `metres` north of [at], `ago` seconds ago. */
    private fun fix(ago: Double, metres: Double, accuracy: Double = 10.0, speed: Double = -1.0) =
        Fix(now - ago, GeoPoint(at.lat + metres / 111_195.0, at.lon), accuracy, speed, -1.0)

    @Test fun afootByStepsOrSlowFixes() {
        assertEquals(true, RegionSlim.afoot(emptyList(), now, walking = true))
        assertNull(RegionSlim.afoot(emptyList(), now, walking = false))
        assertNull(RegionSlim.afoot(listOf(fix(5.0, 0.0)), now, walking = false))                // one fix: not known
        assertNull(RegionSlim.afoot(listOf(fix(8.0, 0.0), fix(2.0, 5.0)), now, walking = false))  // under 10 s apart
        // 40 s, 50 m: 1.25 m/s, on foot
        assertEquals(true, RegionSlim.afoot(listOf(fix(45.0, 0.0), fix(5.0, 50.0)), now, walking = false))
        // 40 s, 200 m: 5 m/s, not on foot
        assertEquals(false, RegionSlim.afoot(listOf(fix(45.0, 0.0), fix(5.0, 200.0)), now, walking = false))
        // slow track but the newest fix's own speed is a bike's or a bus's
        assertEquals(false, RegionSlim.afoot(listOf(fix(45.0, 0.0), fix(5.0, 50.0, speed = 6.0)), now, walking = false))
        // poor fixes and old fixes are not looked at
        assertNull(RegionSlim.afoot(listOf(fix(45.0, 0.0, accuracy = 300.0), fix(5.0, 50.0, accuracy = 300.0)), now, walking = false))
        assertNull(RegionSlim.afoot(listOf(fix(200.0, 0.0), fix(120.0, 50.0)), now, walking = false))
        assertNull(RegionSlim.afoot(listOf(fix(45.0, 0.0, accuracy = Double.NaN), fix(5.0, 50.0)), now, walking = false))
    }

    @Test fun slimAfterThreeLooksOnFoot() {
        var s = RegionSlim.State()
        s = RegionSlim.step(s, afoot = true, suspect = false, vehicleLike = false, found = false); assertFalse(s.slim)
        s = RegionSlim.step(s, afoot = true, suspect = false, vehicleLike = false, found = false); assertFalse(s.slim)
        s = RegionSlim.step(s, afoot = true, suspect = false, vehicleLike = false, found = false); assertTrue(s.slim)
        // still on foot: still slim
        s = RegionSlim.step(s, afoot = true, suspect = false, vehicleLike = false, found = false); assertTrue(s.slim)
        assertEquals(AutoRules.LOOKS, RegionSlim.looks(s))
    }

    /** android-safety-1, android-correct-4: slim only while each look still says on foot; a look that can't tell, or sees
     *  you faster than walking, brings the best back at once (with the extra looks), as iOS keys on Motion. */
    @Test fun notKnownOrNotAfootWhileSlimBringsTheBest() {
        val slim = RegionSlim.State(3, slim = true)
        for (afoot in listOf<Boolean?>(null, false)) {
            val s = RegionSlim.step(slim, afoot = afoot, suspect = false, vehicleLike = false, found = false)
            assertFalse("$afoot", s.slim); assertTrue(s.woke); assertEquals(0, s.run)
            assertEquals(AutoRules.LOOKS + RegionSlim.EXTRA_LOOKS, RegionSlim.looks(s))
        }
        // a fast fix on the look brings the best too, slim or not, and never goes slim
        val f = RegionSlim.step(slim, afoot = true, suspect = false, vehicleLike = false, found = false, fast = true)
        assertFalse(f.slim); assertTrue(f.woke)
        assertFalse(RegionSlim.step(RegionSlim.State(2), afoot = true, suspect = false, vehicleLike = false, found = false, fast = true).slim)
        // a new region exit while slim (`wake`): the best and the extra looks
        assertEquals(RegionSlim.State(0, false, true), RegionSlim.wake(slim))
    }

    /** A fix at 2.5 m/s or more (its own speed), or two good fixes that must have gone that fast: the best again. */
    @Test fun fastFixes() {
        assertFalse(RegionSlim.fast(emptyList(), now))
        assertTrue(RegionSlim.fast(listOf(fix(5.0, 0.0, speed = 2.5)), now))
        assertFalse(RegionSlim.fast(listOf(fix(5.0, 0.0, speed = 2.4)), now))
        assertFalse(RegionSlim.fast(listOf(fix(70.0, 0.0, speed = 9.0)), now))                 // older than a minute
        assertFalse(RegionSlim.fast(listOf(fix(5.0, 0.0, accuracy = 300.0, speed = 9.0)), now)) // a poor fix's speed
        // no speeds: 20 s and 150 m apart with 10 m fixes, at least 6.5 m/s
        assertTrue(RegionSlim.fast(listOf(fix(25.0, 0.0), fix(5.0, 150.0)), now))
        // walking: 20 s and 30 m
        assertFalse(RegionSlim.fast(listOf(fix(25.0, 0.0), fix(5.0, 30.0)), now))
        // rough fixes far apart prove nothing
        assertFalse(RegionSlim.fast(listOf(fix(25.0, 0.0, accuracy = 150.0), fix(5.0, 250.0, accuracy = 150.0)), now))
    }

    /** android-safety-1: leaving home on foot, standing at the stop on the slow tier, then a bus: its first GPS fix with a
     *  speed brings the best back (each slow fix has its own speed), the look gets two more looks, and a look after it
     *  never goes slim again while the fixes are fast. */
    @Test fun slowTierSeesTheBusOnItsFirstFix() {
        var s = RegionSlim.State()
        repeat(3) { s = RegionSlim.step(s, afoot = true, suspect = false, vehicleLike = false, found = false) }
        assertTrue(s.slim)
        // standing at the stop: slow fixes every 10 s, speed 0
        val standing = (0 until 6).map { fix(5.0 + it * 10, 0.0, speed = 0.0) }
        assertEquals(true, RegionSlim.afoot(standing, now, walking = false))
        assertFalse(RegionSlim.fast(standing, now))
        // the bus pulls away: the next slow fix says 6 m/s
        val bus = standing + fix(0.0, 30.0, speed = 6.0)
        assertTrue(RegionSlim.fast(bus, now))
        s = RegionSlim.wake(s)
        assertFalse(s.slim)
        assertEquals(AutoRules.LOOKS + RegionSlim.EXTRA_LOOKS, RegionSlim.looks(s))
        s = RegionSlim.step(s, afoot = RegionSlim.afoot(bus, now, false), suspect = false, vehicleLike = false, found = false, fast = true)
        assertFalse(s.slim); assertEquals(0, s.run)
        assertEquals(RegionSlim.GPS_MS, 10_000L)
    }

    @Test fun notKnownOrNotAfootStartsTheCountAgain() {
        var s = RegionSlim.State()
        s = RegionSlim.step(s, true, false, false, false)
        s = RegionSlim.step(s, true, false, false, false)
        s = RegionSlim.step(s, null, false, false, false); assertEquals(0, s.run); assertFalse(s.slim)
        s = RegionSlim.step(s, true, false, false, false)
        s = RegionSlim.step(s, false, false, false, false); assertEquals(0, s.run); assertFalse(s.slim)
    }

    @Test fun aBusOrAFindBringsTheBestBackWithTwoMoreLooks() {
        val slim = RegionSlim.State(3, slim = true)
        for ((suspect, vehicleLike, found) in listOf(Triple(true, false, false), Triple(false, true, false), Triple(false, false, true))) {
            val s = RegionSlim.step(slim, afoot = true, suspect = suspect, vehicleLike = vehicleLike, found = found)
            assertFalse(s.slim); assertTrue(s.woke); assertEquals(0, s.run)
            assertEquals(AutoRules.LOOKS + RegionSlim.EXTRA_LOOKS, RegionSlim.looks(s))
        }
        // never slim on a look that sees a bus, even after three on foot
        var s = RegionSlim.State(2)
        s = RegionSlim.step(s, afoot = true, suspect = true, vehicleLike = false, found = false)
        assertFalse(s.slim); assertFalse(s.woke)
        assertEquals(AutoRules.LOOKS, RegionSlim.looks(s))
        // a fix at a bus's speed while slim
        val w = RegionSlim.wake(slim)
        assertFalse(w.slim); assertTrue(w.woke)
        assertEquals(RegionSlim.State(1), RegionSlim.wake(RegionSlim.State(1)))      // not slim: nothing changes
        // woke once, slim again later: the extra looks stay
        var again = w
        repeat(3) { again = RegionSlim.step(again, true, false, false, false) }
        assertTrue(again.slim); assertTrue(again.woke)
        assertEquals(AutoRules.LOOKS + RegionSlim.EXTRA_LOOKS, RegionSlim.looks(again))
    }

    @Test fun logLinesNameNoPlace() {
        for (l in listOf(RegionSlim.line(true), RegionSlim.line(false))) {
            assertTrue(l.startsWith("gps · "))
            assertFalse(Regex("""\d+\.\d{3,}""").containsMatchIn(l))
        }
    }
}
