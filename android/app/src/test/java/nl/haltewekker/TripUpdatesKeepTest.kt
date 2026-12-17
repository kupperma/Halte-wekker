package nl.haltewekker

import nl.haltewekker.live.TripUpdatesKeep
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S5, live-3, SPEC 4.11) One failed OVapi trip-updates fetch no longer drops the whole feed: the last good one
 * is kept with its own time (`TripUpdatesKeep`), live while that time is within OVapi's limit, read at most 900 s. The
 * iOS twin is `TripUpdatesKeepTests`.
 */
class TripUpdatesKeepTest {
    private val t0 = 1_797_000_000.0
    private val feed = byteArrayOf(1, 2, 3)

    /** VECTORS-PLAN 5.1 row 39: the feed ok at t0, fails at t0+60: kept with asOf t0; live until t0+300; gone after t0+900. */
    @Test fun failureKeepsLastGood() {
        val good = TripUpdatesKeep.keep(TripUpdatesKeep.Kept(), feed, t0)
        assertArrayEquals(feed, good.data); assertEquals(t0, good.asOf); assertTrue(good.fresh)
        val failed = TripUpdatesKeep.keep(good, null, t0 + 60)
        assertArrayEquals("a failed fetch keeps the last good feed", feed, failed.data)
        assertEquals("with its own time: it ages, it is not made new", t0, failed.asOf)
        assertFalse(failed.fresh)
        assertArrayEquals(feed, TripUpdatesKeep.usable(failed, t0 + 60))
        assertTrue("live up to OVapi's 300 s", TripUpdatesKeep.live(t0, t0 + 300))
        assertFalse(TripUpdatesKeep.live(t0, t0 + 301))
        val twice = TripUpdatesKeep.keep(failed, null, t0 + 180)
        assertEquals("a second failure keeps the same time", t0, twice.asOf)
        assertArrayEquals(feed, TripUpdatesKeep.usable(twice, t0 + 900))
        assertNull("older than 900 s: gone", TripUpdatesKeep.usable(twice, t0 + 901))

        // the feed keeps it through a failed fetch, the dock takes a kept time only while it is live, and the ride's
        // arrival (an alarm input, SPEC 2.1) reads only a feed its last fetch gave. ((0.23.1, power P2) the dock's ask
        // says whether it may fetch, `fetch`: its pace; the read and its liveness rule are the same)
        val src = SourceRules.source("android/app/src/main/java/nl/haltewekker/live/TripUpdatesFeed.kt")
        assertEquals(emptyList<String>(), SourceRules.problems(src, "private suspend fun fetchIfDue\\(",
            listOf("kept = TripUpdatesKeep\\.keep\\(kept, good, at\\)"), listOf("body = null")))
        // ((0.23.3, power P4 review fix) the dock's asks go together, `departures`; a relay answer is read only while it
        // answers the asked buses, `covered`; the clock is the phone's, `clock()`, replaced only by TripUpdatesFeedTest)
        assertEquals(emptyList<String>(), SourceRules.problems(src, "suspend fun departures\\(",
            listOf("TripUpdatesKeep\\.usable\\(k, clock\\(\\)\\)", "Fed\\(it, asOf\\)")))
        assertEquals(emptyList<String>(), SourceRules.problems(src, "suspend fun arrival\\(",
            listOf("if \\(k\\.fresh && covered\\) k\\.data else null"), listOf("usable")))
        assertEquals(emptyList<String>(), SourceRules.problems(src, "internal var clock",
            listOf("Iso\\.now\\(\\)"), emptyList()))
        val svc = SourceRules.source("android/app/src/main/java/nl/haltewekker/ride/RideService.kt")
        assertEquals("the dock takes a kept time only while it is live", emptyList<String>(), SourceRules.problems(svc, null,
            listOf("got\\.getOrNull\\(i\\)\\?\\.takeIf \\{ nl\\.haltewekker\\.live\\.TripUpdatesKeep\\.live\\(it\\.asOf, Iso\\.now\\(\\)\\) \\}")))
    }

    /** A good fetch after a failure replaces the kept feed and its time. */
    @Test fun goodAfterFailureReplaces() {
        val failed = TripUpdatesKeep.keep(TripUpdatesKeep.keep(TripUpdatesKeep.Kept(), feed, t0), null, t0 + 60)
        val newer = byteArrayOf(9)
        val back = TripUpdatesKeep.keep(failed, newer, t0 + 120)
        assertArrayEquals(newer, back.data); assertEquals(t0 + 120, back.asOf); assertTrue(back.fresh)
    }

    /** Nothing kept before the first good fetch: a failure keeps nothing. */
    @Test fun nothingBeforeTheFirstGood() {
        val failed = TripUpdatesKeep.keep(TripUpdatesKeep.Kept(), null, t0)
        assertNull(failed.data)
        assertNull(TripUpdatesKeep.usable(failed, t0))
    }
}
