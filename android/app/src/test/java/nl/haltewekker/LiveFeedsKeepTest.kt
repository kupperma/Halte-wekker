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

        val src = SourceRules.source("android/app/src/main/java/nl/haltewekker/live/LiveFeeds.kt")
        assertEquals("the feed asks keep before it replaces", emptyList<String>(), SourceRules.problems(src, null,
            listOf("keep\\(")))
    }
}
