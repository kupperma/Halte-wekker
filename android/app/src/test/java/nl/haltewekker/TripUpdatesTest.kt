package nl.haltewekker

import nl.haltewekker.live.TripUpdates
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * (travel S8b, live-2, SPEC 4.11) A stop with no update of its own takes the delay of the nearest earlier stop
 * (GTFS-RT delay propagation, `TC.Feeds.propagate`, shared cases in `tc-feed-vectors.json`). For the dock's departure
 * only: the ride's arrival (`ovLive`, an alarm input, SPEC 2.1) still reads only the stop's own update.
 */
class TripUpdatesTest {
    private val s = 1_797_000_000.0

    private fun stop(key: String, delay: Int?, at: Double) =
        TripUpdates.Stop(stopId = key, departure = delay?.let { TripUpdates.Event(it, at + it) })

    /** An update at stop 3 (+240 s) and none at stop 5: stop 5's departure for the dock is its timetable time plus 240 s. */
    @Test fun propagatesDelay() {
        val trip = TripUpdates.Trip(listOf(stop("s1", 60, s - 600), stop("s3", 240, s - 300)))
        val p = TripUpdates.predicted(trip, "s5", s)!!
        assertEquals("the nearest earlier update's delay", s + 240, p.at!!, 0.0)
        assertEquals("earlier", p.how)
        assertNull("main's own-stop rule is kept as it was (docs/due-left-vectors.json)", TripUpdates.departure(trip, "s5", s))
        assertNull("the ride's arrival still reads only its own stop (SPEC 2.1)", TripUpdates.arrival(trip, "s5", s))
        assertEquals("a stop's own update still wins", s - 300 + 240, TripUpdates.predicted(trip, "s3", s - 300)!!.at!!, 0.0)
        assertEquals(s - 300 + 240, TripUpdates.departure(trip, "s3", s - 300)!!, 0.0)
        assertNull("a cancelled trip has none", TripUpdates.predicted(trip.copy(cancelled = true), "s5", s)!!.at)
        val later = TripUpdates.Trip(listOf(stop("s7", 300, s + 600)))
        assertNull("only an earlier stop's delay is taken", TripUpdates.predicted(later, "s5", s)!!.at)
        val same = TripUpdates.Trip(listOf(stop("s4", 240, s)))
        assertNull("another stop at the same timetable time is not an earlier one", TripUpdates.predicted(same, "s5", s)!!.at)

        val src = SourceRules.source("android/app/src/main/java/nl/haltewekker/live/TripUpdatesFeed.kt")
        assertEquals("the dock's departure is the propagated one", emptyList<String>(),
            SourceRules.problems(src, "suspend fun departure\\(", listOf("TripUpdates\\.predicted\\("), listOf("TripUpdates\\.departure\\(")))
    }
}
