package nl.haltewekker

import kotlinx.coroutines.runBlocking
import nl.haltewekker.data.NetAnswer
import nl.haltewekker.data.Ride
import nl.haltewekker.live.RealPositions
import nl.haltewekker.live.TripLines
import nl.haltewekker.live.TripRoutes
import nl.haltewekker.live.TripUpdates
import nl.haltewekker.live.TripUpdatesFeed
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

/**
 * (0.23.3, power P4 review fix) The feed's host (`TripUpdatesFeed`) with made-up feeds and a made-up clock: a relay answer
 * is read for a bus only while it answers that bus exactly as OVapi's whole feed would; else the whole feed in the same
 * ask. The case it guards: OVapi files the bus under another route id than Transitous names (the relay's answer for the
 * line then never has it), and the ride's arrival (an alarm input) must still come, from the whole feed. Made-up ids and
 * times only.
 */
class TripUpdatesFeedTest {
    private var now = 1_893_492_000.0
    private val asked = mutableListOf<String>()
    private var relay: (String) -> NetAnswer = { NetAnswer(404, ByteArray(0), null) }
    private var whole: () -> NetAnswer = { NetAnswer(-1, null, null) }

    @Before fun setUp() = runBlocking {
        TripUpdatesFeed.forget()
        TripRoutes.clear()
        TripUpdatesFeed.clock = { now }
        TripUpdatesFeed.ask = { u, p, _ ->
            if (u.endsWith(TripLines.PATH)) {
                val lines = p.single { it.first == TripLines.PARAM }.second
                asked += "relay $lines"
                relay(lines)
            } else {
                assertEquals(TripUpdates.FEED_URL, u)
                assertEquals(emptyList<Pair<String, String>>(), p)
                asked += "whole"
                whole()
            }
        }
    }

    @After fun tearDown() = runBlocking {
        TripUpdatesFeed.ask = { u, p, l -> nl.haltewekker.data.Net.get(u, p, limit = l) }
        TripUpdatesFeed.clock = { nl.haltewekker.core.Iso.now() }
        TripUpdatesFeed.forget()
        TripRoutes.clear()
    }

    // a tiny protobuf writer (as TripLinesTest's)
    private fun vint(n: Long): ByteArray { val o = java.io.ByteArrayOutputStream(); var x = n; do { var b = (x and 0x7f).toInt(); x = x ushr 7; if (x != 0L) b = b or 0x80; o.write(b) } while (x != 0L); return o.toByteArray() }
    private fun fld(f: Int, b: ByteArray) = vint((f * 8 + 2).toLong()) + vint(b.size.toLong()) + b
    private fun n(f: Int, x: Long) = vint((f * 8).toLong()) + vint(x)
    private fun s(f: Int, t: String) = fld(f, t.toByteArray())
    private fun header(ts: Long) = fld(1, s(1, "2.0") + n(2, 0) + n(3, ts))
    private fun stu(stop: String, t: Long) = fld(2, n(1, 1) + fld(2, n(1, 60) + n(2, t)) + fld(3, n(1, 60) + n(2, t)) + s(4, stop))
    private fun ent(trip: String, route: String?, stop: String, t: Long) =
        fld(2, s(1, "e-$trip") + fld(3, fld(1, s(1, trip) + s(3, "20300101") + (route?.let { s(5, it) } ?: ByteArray(0))) + stu(stop, t)))
    private fun ok(b: ByteArray) = NetAnswer(200, b, null)

    private fun trip(k: String) = "20300101_10:00_nl-OpenOV_$k"
    private fun arrival(k: String, stop: String) = runBlocking { TripUpdatesFeed.arrival(trip(k), "nl-OpenOV_$stop", now + 100, "1") }

    /** The finding's case: Transitous names the bus's line 7001, OVapi files it under 7009. The relay's answer for 7001
     *  is good but has no bus of 7001 at all: the whole feed in the same ask, and the arrival is read from it. For the
     *  hour after, that line's asks go straight to the whole feed (unsure). */
    @Test fun busUnderAnotherRouteIdTakesTheWholeFeed() {
        val ts = now.toLong()
        TripRoutes.note(trip("900001"), "nl-OpenOV_7001")
        relay = { ok(header(ts)) }
        whole = { ok(header(ts) + ent("900001", "7009", "500002", ts + 180) + ent("900002", "7002", "500003", ts + 90)) }
        assertEquals(ts + 180.0, arrival("900001", "500002")!!, 0.0)
        assertEquals(listOf("relay 7001", "whole"), asked)
        now += 61
        whole = { ok(header(now.toLong()) + ent("900001", "7009", "500002", ts + 240)) }
        assertEquals(ts + 240.0, arrival("900001", "500002")!!, 0.0)
        assertEquals("unsure: no relay ask for an hour", listOf("relay 7001", "whole", "whole"), asked)
        now += TripLines.UNSURE_FOR
        relay = { ok(header(now.toLong()) + ent("900001", "7001", "500002", ts + 300)) }
        assertEquals(ts + 300.0, arrival("900001", "500002")!!, 0.0)
        assertEquals("an hour later the relay again", "relay 7001", asked.last())
    }

    /** The relay's answer has the bus: it is the feed (no whole feed), read exactly as the whole feed. */
    @Test fun relayAnswerWithTheBusIsUsed() {
        val ts = now.toLong()
        TripRoutes.note(trip("900001"), "nl-OpenOV_7001")
        relay = { ok(header(ts) + ent("900001", "7001", "500002", ts + 180)) }
        assertEquals(ts + 180.0, arrival("900001", "500002")!!, 0.0)
        assertEquals(listOf("relay 7001"), asked)
    }

    /** Other buses of the line are in the answer, this one isn't: it is not in the whole feed either (the relay files by the
     *  same route id), so the answer stands and the arrival is null, as the whole feed would give. */
    @Test fun lineSeenBusMissingIsBelieved() {
        val ts = now.toLong()
        TripRoutes.note(trip("900001"), "nl-OpenOV_7001")
        relay = { ok(header(ts) + ent("900003", "7001", "500009", ts + 60)) }
        assertNull(arrival("900001", "500002"))
        assertEquals(listOf("relay 7001"), asked)
    }

    /** Neither the bus nor any bus of its line in the answer, nor in the whole feed: the relay's "not in it" is believed
     *  for ABSENT_FOR, then the whole feed is checked again. */
    @Test fun absentLineBelievedAWhile() {
        val ts = now.toLong()
        TripRoutes.note(trip("900005"), "nl-OpenOV_7005")
        relay = { ok(header(now.toLong())) }
        whole = { ok(header(now.toLong()) + ent("900002", "7002", "500003", ts + 90)) }
        assertNull(arrival("900005", "500005"))
        assertEquals(listOf("relay 7005", "whole"), asked)
        now += 61
        assertNull(arrival("900005", "500005"))
        assertEquals(listOf("relay 7005", "whole", "relay 7005"), asked)
        now += TripLines.ABSENT_FOR
        assertNull(arrival("900005", "500005"))
        assertEquals(listOf("relay 7005", "whole", "relay 7005", "relay 7005", "whole"), asked)
    }

    /** A kept relay answer that doesn't answer a newly asked bus is not read for it: fetched at once (no pace wait), and a
     *  kept whole feed answers every bus. */
    @Test fun keptAnswerNotReadForAnotherBus() {
        val ts = now.toLong()
        TripRoutes.note(trip("900001"), "nl-OpenOV_7001")
        TripRoutes.note(trip("900006"), "nl-OpenOV_7001")
        relay = { ok(header(ts) + ent("900001", "7001", "500002", ts + 180)) }
        assertEquals(ts + 180.0, arrival("900001", "500002")!!, 0.0)
        now += 5
        assertNull("its line is seen in the kept answer: believed", arrival("900006", "500006"))
        assertEquals(listOf("relay 7001"), asked)
        TripRoutes.note(trip("900007"), "nl-OpenOV_7007")
        relay = { l -> ok(header(ts) + ent("900001", "7001", "500002", ts + 180) + if ("7007" in l) ent("900007", "7007", "500007", ts + 200) else ByteArray(0)) }
        assertEquals(ts + 200.0, arrival("900007", "500007")!!, 0.0)
        assertEquals("another line: asked at once with both lines", listOf("relay 7001", "relay 7001,7007"), asked)
    }

    /** The dock's asks of one pass go to the feed together: one relay ask for all their lines. */
    @Test fun dockAsksTogether() {
        val ts = now.toLong()
        TripRoutes.note(trip("900001"), "nl-OpenOV_7001")
        TripRoutes.note(trip("900002"), "nl-OpenOV_7002")
        relay = { ok(header(ts) + ent("900001", "7001", "500001", ts + 120) + ent("900002", "7002", "500002", ts + 150)) }
        fun ride(k: String, stop: String) = Ride(tripId = trip(k), line = "1", name = "1", isTrain = false, departure = now + 60,
            scheduledDeparture = now + 60, arrival = now + 600, scheduledArrival = now + 600, fromStop = "A", fromId = "nl-OpenOV_$stop",
            toStop = "B", live = false)
        val got = runBlocking { TripUpdatesFeed.departures(listOf(ride("900001", "500001"), ride("900002", "500002")), fetch = true) }
        assertEquals(listOf(ts + 120.0, ts + 150.0), got.map { it?.at })
        assertEquals(listOf("relay 7001,7002"), asked)
    }

    /** Today's relay (404): the whole feed now and for PAUSE_GONE; the ride's arrival comes as before. */
    @Test fun oldRelayPausesAndTheWholeFeedServes() {
        val ts = now.toLong()
        TripRoutes.note(trip("900001"), "nl-OpenOV_7001")
        relay = { NetAnswer(404, "not found".toByteArray(), null) }
        whole = { ok(header(now.toLong()) + ent("900001", "7001", "500002", ts + 180)) }
        assertEquals(ts + 180.0, arrival("900001", "500002")!!, 0.0)
        now += 61
        assertEquals(ts + 180.0, arrival("900001", "500002")!!, 0.0)
        assertEquals(listOf("relay 7001", "whole", "whole"), asked)
    }

    /** The net log (never the ride's) says where the bus times came from when that changes, with counts and reasons only;
     *  a relay that keeps failing writes one line, not one for each pause. */
    @Test fun netLogLines() {
        val ts = now.toLong()
        TripRoutes.note(trip("900001"), "nl-OpenOV_7001")
        val mark = "test mark " + java.util.UUID.randomUUID()
        nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.MATCH, mark)
        fun since() = nl.haltewekker.logs.FieldLog.entries.takeWhile { it.text != mark }.filter { it.text.startsWith("bus times") }
        relay = { NetAnswer(-1, null, null) }
        whole = { ok(header(now.toLong()) + ent("900001", "7001", "500002", ts + 180)) }
        for (i in 0 until 25) { arrival("900001", "500002"); now += 61 }      // about 25 minutes: two pauses run out
        assertEquals(listOf("bus times · the whole feed (the relay didn't answer)"), since().map { it.text })
        assertEquals(setOf(nl.haltewekker.logs.FieldEntry.Kind.NET), since().map { it.kind }.toSet())
        now += TripLines.PAUSE_FAIL
        relay = { ok(header(now.toLong()) + ent("900001", "7001", "500002", ts + 180)) }
        arrival("900001", "500002")
        assertEquals("bus times · from the relay, 1 line", since().first().text)
    }

    /** A line not learnt for an asked bus: the whole feed, never the relay. */
    @Test fun lineNotKnownWholeFeed() {
        val ts = now.toLong()
        whole = { ok(header(ts) + ent("900001", "7001", "500002", ts + 180)) }
        assertEquals(ts + 180.0, arrival("900001", "500002")!!, 0.0)
        assertEquals(listOf("whole"), asked)
        assertEquals(null, RealPositions.key("not-ovapi"))
    }
}
