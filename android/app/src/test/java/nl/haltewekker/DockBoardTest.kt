package nl.haltewekker

import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.travel.DockBoard
import nl.haltewekker.travel.DockFresh
import nl.haltewekker.travel.DockLooks
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travelcore.DockFrame
import nl.haltewekker.travelcore.FedFrame
import nl.haltewekker.travelcore.Feed
import nl.haltewekker.travelcore.NsBoard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S8b, dock-5, SPEC 4.12) A docked train is asked about on NS's board from 30 min before it leaves, at most once
 * a minute (`DockBoard`); its row goes to the core's look as an `ns` time with the board's own fetch time
 * (`TC.Feeds.nsMerge`, scenario s8b-dock5-board), cancelled counts, and the dock shows its live platform.
 */
class DockBoardTest {
    private val dep = 1_797_000_000.0

    @Test fun asksEvery60sFrom30min() {
        assertFalse("31 min before: not yet", DockBoard.due(null, true, dep, dep - 1860))
        assertTrue("30 min before: the first ask", DockBoard.due(null, true, dep, dep - 1800))
        assertFalse("30 s after the last ask: not again", DockBoard.due(dep - 1800, true, dep, dep - 1770))
        assertTrue("60 s after it: again", DockBoard.due(dep - 1800, true, dep, dep - 1740))
        assertFalse("a bus: never", DockBoard.due(null, false, dep, dep - 600))
        assertFalse("once it has left: no more", DockBoard.due(dep - 120, true, dep, dep))

        val svc = SourceRules.source("android/app/src/main/java/nl/haltewekker/ride/RideService.kt")
        assertEquals("the service asks by DockBoard's gate and keeps what the board said", emptyList<String>(),
            SourceRules.problems(svc, "private fun freshen\\(", listOf("DockBoard\\.due\\(boardAsked\\[k\\]", "DockBoard\\.ask\\(",
                "it\\.copy\\(ns = h\\.board, nsPlatform = h\\.platform\\)")))
    }

    /** (S8b review) The dock's ask and the train notices share one fetch of NS's board (55 s), each with its fetch time. */
    @Test fun oneBoardFetchForBoth() {
        assertTrue("just fetched: shared", nl.haltewekker.data.NsBoardText.fresh(dep, dep + 54))
        assertFalse("55 s on: fetched again", nl.haltewekker.data.NsBoardText.fresh(dep, dep + 55))
        assertFalse("nothing fetched", nl.haltewekker.data.NsBoardText.fresh(null, dep))
        assertFalse("a clock gone back: fetched again", nl.haltewekker.data.NsBoardText.fresh(dep, dep - 5))
        val dock = SourceRules.source("android/app/src/main/java/nl/haltewekker/travel/DockBoard.kt")
        assertEquals("the dock's ask: the shared board, stamped with its fetch time", emptyList<String>(),
            SourceRules.problems(dock, "suspend fun ask\\(", listOf("NsBoardText\\.get\\(code, now\\)", "heard\\(it, scheduled, fetchedAt\\)"),
                listOf("/ns/departures")))
        val notices = SourceRules.source("android/app/src/main/java/nl/haltewekker/ride/TrainNoticeStore.kt")
        assertEquals("the train notices: the shared board", emptyList<String>(),
            SourceRules.problems(notices, "suspend fun board\\(", listOf("NsBoardText\\.get\\(code, t\\)"), listOf("/ns/departures")))
    }

    private val body = """{"payload":{"departures":[
        {"product":{"number":"9901"},"plannedDateTime":"2000-01-01T00:10:00+0000","actualDateTime":"2000-01-01T00:13:00+0000",
         "plannedTrack":"4","actualTrack":"5","cancelled":false},
        {"product":{"number":"9903"},"plannedDateTime":"2000-01-01T00:40:00+0000","plannedTrack":"4","cancelled":true}]}}"""

    /** The board's row: NS's live time, the live platform, cancelled; matched by train number. */
    @Test fun readsTheRow() {
        val rows = DockBoard.rows(body)!!
        assertEquals(2, rows.size)
        val r = DockBoard.match(rows, "9901", rows[0].planned!!)!!
        assertEquals(180.0, r.actual!! - r.planned!!, 0.0)
        assertEquals("5", r.platform)
        val h = DockBoard.heard(r, r.planned!!, 100.0)
        assertEquals("stamped with the board's own fetch time", 100.0, h.board.asOf, 0.0)
        assertEquals("5", h.platform)
        val c = DockBoard.match(rows, "9903", rows[1].planned!!)!!
        assertTrue(c.cancelled); assertNull(c.actual); assertEquals("4", c.platform)
        assertNull("not on the board", DockBoard.match(rows, "9999", rows[0].planned!!))
        assertNull(DockBoard.rows("not json"))
    }

    private fun trip(train: Boolean = true) = DoorTrip(listOf(Ride(tripId = "t1", line = "IC", name = "Intercity", num = "9901", fromId = "st", fromStop = "Station",
        toStop = "Far", departure = dep, scheduledDeparture = dep, arrival = dep + 1800, scheduledArrival = dep + 1800,
        isTrain = train, platform = "4")), dep - 300, dep + 2100)

    /** The dock's look gets NS's time as an ns time (its own asOf), cancelled counts, and the live platform shows. */
    @Test fun dockLookTakesTheBoard() {
        val t = trip()
        val l = DockFresh.Live(ns = NsBoard(planned = dep, actual = dep + 180, asOf = dep - 1700), nsPlatform = "5")
        val ns = DockLooks.times(t, l).single { it.source == Feed.NS }
        assertEquals(dep + 180, ns.at!!, 0.0)
        assertEquals(dep - 1700, ns.asOf!!, 0.0)
        assertEquals("5", DockLooks.platform(t, l))
        assertEquals("4", DockLooks.platform(t, null))
        assertFalse(DockLooks.cancelled(t, l))
        assertTrue(DockLooks.cancelled(t, l.copy(ns = l.ns!!.copy(cancelled = true))))
    }

    /** (travel S8b, INV-34) The dock's door end is the core's `frame.fed.destAt` for the docked trip only, else the plan's. */
    @Test fun fedEndOnTheDock() {
        val t = trip()
        val fed = FedFrame(destAt = (t.end + 240).toLong(), source = "live", lateS = 240)
        val mine = DockFrame("watching", tripKey = TripKeys.of(t))
        assertEquals(t.end + 240, DockLooks.end(t, mine, fed), 0.0)
        assertEquals("the core's dock is another trip", t.end, DockLooks.end(t, mine.copy(tripKey = "other"), fed), 0.0)
        assertEquals("no fed frame", t.end, DockLooks.end(t, mine, null), 0.0)
        val ui = SourceRules.source("android/app/src/main/java/nl/haltewekker/ui/TripDockUi.kt")
        assertEquals("the dock bar shows it, a start gets the trip as taken", emptyList<String>(), SourceRules.problems(ui, "fun TripDockBar\\(",
            listOf("val t = taken\\.copy\\(end = rememberDockEnd\\(d\\)\\)"), listOf("onStart\\(t\\)", "DockPickList\\(t,")))
    }
}
