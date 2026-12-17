package nl.haltewekker

import nl.haltewekker.live.LiveFeeds
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S8b, live-16, SPEC 4.11) An empty answer from the positions feed (no body, or zero fixes) does not clear the
 * fixes the last good answer gave while they are under 120 s old (`TC.Feeds.keepFixes`); it counts as a failure.
 */
class LiveFeedsKeepTest {
    private val t = 1_797_000_000.0

    @Test fun emptyBodyKeepsFixes() {
        assertTrue("no body, 12 fixes 30 s old: kept", LiveFeeds.keep(12, t - 30, null, t))
        assertTrue("zero fixes: kept", LiveFeeds.keep(12, t - 30, 0, t))
        assertFalse("fixes 120 s old: cleared", LiveFeeds.keep(12, t - 120, 0, t))
        assertFalse("a real answer replaces", LiveFeeds.keep(12, t - 30, 3, t))
        assertFalse("nothing to keep", LiveFeeds.keep(0, t - 30, null, t))
        assertFalse("no time for the old fixes", LiveFeeds.keep(12, null, null, t))
    }

    /** (0.23.3, power P4, D8) A 304 to the relay's ETag is NS's same answer again: the fixes as parseTrains gives them now. */
    @Test fun notModifiedIsTheSameAnswerAgain() {
        val body = String(Fx.resource("ns-vehicles-sample.json"))
        val first = nl.haltewekker.live.RealPositions.parseTrains(body, t - 40)!!
        assertEquals(nl.haltewekker.live.RealPositions.parseTrains(body, t)!!, LiveFeeds.again(first, t))
    }

    /** (S8b review) Each feed asks keep before it replaces its fixes: the bus feed and the train feed, each in its own body. */
    @Test fun eachFeedAsksKeep() {
        val src = SourceRules.source("android/app/src/main/java/nl/haltewekker/live/LiveFeeds.kt")
        assertEquals("buses", emptyList<String>(), SourceRules.problems(src, "suspend fun busFixes\\(",
            listOf("if \\(keep\\(buses\\.fixes\\.size, busState\\.okAt, parsed\\?\\.fixes\\?\\.size, now\\)\\) busState\\.failures\\+\\+",
                "else \\{ buses = parsed \\?: RealPositions\\.Feed\\(\\)"),
            listOf("buses = RealPositions\\.parse\\(")))
        assertEquals("trains", emptyList<String>(), SourceRules.problems(src, "suspend fun trainFixes\\(",
            listOf("if \\(parsed != null && !keep\\(trains\\.size, trainsAt\\.takeIf \\{ it > 0 \\}, parsed\\.size, now\\)\\) \\{\\s*trains = parsed"),
            listOf("trains = RealPositions\\.parseTrains\\(")))
    }
}
