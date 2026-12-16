package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.live.TripUpdates
import nl.haltewekker.live.TripUpdatesPace
import nl.haltewekker.logs.LogShareNet
import nl.haltewekker.logs.LogWrite
import nl.haltewekker.match.Fix
import nl.haltewekker.ride.GoGPS
import nl.haltewekker.ride.RideAccuracy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.23.1, power wave P2) The saving rules both apps share, against docs/power-save-vectors.json (iOS checks the same):
 * the watch's rough GPS while you stand (`GoGPS`, iOS's rule), the 2 MB file's pace (`TripUpdatesPace`), when the logs
 * are written (`LogWrite`) and the log share's network (`LogShareNet`); and P2's budgets in docs/power-vectors.json.
 */
class PowerSaveTest {
    private fun file(name: String) = listOf("../../docs/$name", "../docs/$name", "docs/$name").map(::File).first { it.exists() }
    private val v: JsonObject by lazy { Json.parseToJsonElement(file("power-save-vectors.json").readText()).jsonObject }
    private val budgets: JsonObject by lazy { Json.parseToJsonElement(file("power-vectors.json").readText()).jsonObject["budgets"]!!.jsonObject }

    private fun JsonObject.o(k: String) = this[k]!!.jsonObject
    private fun JsonObject.list(k: String) = this[k]!!.jsonArray.map { it.jsonObject }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun JsonObject.d(k: String) = num(this[k])
    private fun JsonObject.b(k: String) = this[k]!!.jsonPrimitive.boolean
    private fun JsonObject.s(k: String) = this[k]?.jsonPrimitive?.contentOrNull ?: ""

    // MARK: GoGPS (1.2)

    @Test fun goGpsConstants() {
        val c = v.o("goGPS").o("constants")
        assertEquals(c.d("farLead")!!, GoGPS.FAR_LEAD, 0.0)
        assertEquals(c.d("movingSpeed")!!, GoGPS.MOVING_SPEED, 0.0)
        assertEquals(c.d("spread")!!, GoGPS.SPREAD, 0.0)
        assertEquals(c.d("window")!!, GoGPS.WINDOW, 0.0)
        assertEquals(c.d("maxAccuracy")!!, GoGPS.MAX_ACCURACY, 0.0)
    }

    private fun fixes(o: JsonObject) = o.list("fixes").map { f ->
        Fix(f.d("t")!!, GeoPoint(f.d("lat")!!, f.d("lon")!!), f.d("accuracy")!!, f.d("speed")!!, -1.0)
    }

    @Test fun goGpsStanding() {
        for (c in v.o("goGPS").list("standing")) assertEquals(c.s("name"), c.b("want"), GoGPS.standing(fixes(c), c.d("now")!!))
    }

    @Test fun goGpsCoarseAndRough() {
        for (c in v.o("goGPS").list("coarse")) assertEquals(c.s("name"), c.b("want"), GoGPS.coarse(c.d("leaveIn"), c.b("standing")))
        for (c in v.o("goGPS").list("rough")) {
            assertEquals(c.s("name"), c.b("want"), GoGPS.rough(c.d("leaveIn"), c.b("standing"), c.b("suspect")))
            // (Android) walking by the step detector is moving: the best at once
            assertFalse(c.s("name"), GoGPS.watchRough(c.d("leaveIn"), c.b("standing"), c.b("suspect"), walking = true))
            assertEquals(c.s("name"), c.b("want"), GoGPS.watchRough(c.d("leaveIn"), c.b("standing"), c.b("suspect"), walking = false))
        }
    }

    /** The watched way's start is when you leave (none: not known, so the best). */
    @Test fun goGpsLeaveIn() {
        assertEquals(600.0, GoGPS.leaveIn(1600.0, 1000.0)!!, 0.0)
        assertNull(GoGPS.leaveIn(null, 1000.0))
        assertNull(GoGPS.leaveIn(Double.NaN, 1000.0))
        assertFalse(GoGPS.coarse(GoGPS.leaveIn(900.0, 1000.0), true))
    }

    private val stop = GeoPoint(52.0, 5.0)
    private fun way(id: String, departure: Double) = nl.haltewekker.data.DoorTrip(
        listOf(nl.haltewekker.data.Ride(tripId = id, line = "305", name = "305", isTrain = false, departure = departure, scheduledDeparture = departure,
            arrival = departure + 900, scheduledArrival = departure + 900, fromStop = "Stop", fromId = "stop:a", toStop = "School",
            live = false, fromLat = stop.lat, fromLon = stop.lon)),
        departure - 300, departure + 1200)

    /**
     * (review fix) A real Take: the taken trip first (leaving in 40 min, its start 5 min before), then the rest of the
     * plan's list, here one that left 5 min ago and one leaving in 4 min. Standing still, the watch goes rough by the taken
     * trip alone (`WatchedRide.watched`, as iOS `GoStore.best`), until 12 minutes before you leave for it. It used to take
     * the soonest of all the starts, so the one that had left kept the best GPS on for the whole watch.
     */
    @Test fun goGpsRoughByTheWatchedWay() {
        val now = 1_000_000.0
        val ways = listOf(way("taken", now + 2400), way("left", now - 300), way("soon", now + 240))
        val here = nl.haltewekker.travel.WatchedRide.Fix(GeoPoint(52.0 + 1500 / 111_195.0, 5.0), 0.0)
        var t = now
        var lastRough: Double? = null
        while (t < now + 2400) {
            val lead = GoGPS.watchLeaveIn(ways, emptyMap(), here, t)
            if (GoGPS.watchRough(lead, standing = true, suspect = false, walking = false)) lastRough = t
            if (t < now + 2100 - GoGPS.FAR_LEAD - 15) assertTrue("rough at ${t - now}", GoGPS.watchRough(lead, true, false, false))
            t += 15
        }
        // rough until 12 minutes before you leave for the taken trip (its start: 5 min before it goes), not after
        assertEquals(now + 2100 - GoGPS.FAR_LEAD, lastRough!!, 15.0)
        // the old key (the soonest of all) would never have been rough
        assertFalse(GoGPS.coarse(ways.minOf { it.start } - now, true))
    }

    /**
     * (review fix, Android only) Rough only while the network's fixes can show a move: the newest fix usable (better than
     * 200 m), and one heard within 30 s of going rough. Rough cell fixes (500 m) after an old good one: the best again.
     */
    @Test fun goGpsTrustsOnlyUsableNetworkFixes() {
        val good = Fix(900.0, GeoPoint(52.0, 5.0), 30.0, 0.0, -1.0)
        val cell = Fix(990.0, GeoPoint(52.0, 5.0), 500.0, -1.0, -1.0)
        assertTrue(GoGPS.trusted(good, roughFor = null, heard = false))
        assertFalse("no fix", GoGPS.trusted(null, null, false))
        assertFalse("the newest a rough cell fix", GoGPS.trusted(cell, null, true))
        assertFalse("unknown accuracy", GoGPS.trusted(good.copy(accuracy = -1.0), null, true))
        assertTrue("rough 20 s, nothing heard yet", GoGPS.trusted(good, 20.0, false))
        assertFalse("rough 30 s, nothing heard: the network gives nothing", GoGPS.trusted(good, GoGPS.HEARD_WITHIN, false))
        assertTrue("rough an hour, a fix came since", GoGPS.trusted(good, 3600.0, true))
        // an old good fix and newer 500 m fixes: standing by the shared rule (they're dropped), but not trusted
        val mine = listOf(good, cell)
        assertTrue(GoGPS.standing(mine, 1000.0))
        assertFalse(GoGPS.watchRough(3600.0, GoGPS.standing(mine, 1000.0) && GoGPS.trusted(mine.last(), 60.0, true), false, false))
        // moving like a bus by the watch's own rule: the best at once
        assertFalse(GoGPS.watchRough(3600.0, true, suspect = false, walking = false, fast = true))
    }

    /**
     * (review fix) Boarding an earlier bus while rough, with only rough cell fixes (500 m, every 20 s once you move): the
     * best GPS is back within the plan's 40 s (a look every 15 s). Before, the old good fix kept it rough for up to 4 min.
     */
    @Test fun goGpsBoardingUnderRoughNetwork() {
        fun run(guard: Boolean): Double? {
            val fixes = ArrayList<Fix>()
            fixes.add(Fix(0.0, GeoPoint(52.0, 5.0), 20.0, 0.0, -1.0))       // the last good GPS fix, then rough
            val roughAt = 5.0
            fixes.add(Fix(8.0, GeoPoint(52.0, 5.0), 150.0, -1.0, -1.0))     // the network's first fix at the stop: usable
            val board = 30.0                                                 // you board, the bus goes 10 m/s
            var look = roughAt
            while (look < 600.0) {
                // the network's fixes after boarding: 500 m, one every 20 s (each moved more than 50 m)
                var n = board + 20
                while (n <= look) { if (fixes.none { it.t == n }) fixes.add(Fix(n, GeoPoint(52.0 + (n - board) * 10 / 111_195.0, 5.0), 500.0, -1.0, -1.0)); n += 20 }
                val mine = fixes.sortedBy { it.t }
                val trusted = !guard || GoGPS.trusted(mine.last(), look - roughAt, mine.any { it.t > roughAt })
                if (!GoGPS.watchRough(3600.0, GoGPS.standing(mine, look) && trusted, false, false)) return look - board
                look += GoGPS.LOOK_EVERY
            }
            return null
        }
        val back = run(guard = true)!!
        assertTrue("the best again $back s after boarding", back in 0.0..40.0)
        assertTrue("without the guard: ${run(false)} s", (run(guard = false) ?: 999.0) > 120.0)
    }

    /** The watch's rough tier has a key of its own (not the ride's rough tier), and its log labels it cheap (100 m). */
    @Test fun goGpsRoughKey() {
        assertNotEquals(RideAccuracy.REDUCED_MS, GoGPS.ROUGH_MS)
        assertEquals(nl.haltewekker.logs.GPSMode.HUNDRED, nl.haltewekker.logs.GpsLabel.mode(GoGPS.ROUGH_MS, gps = true, network = true))
        assertEquals(nl.haltewekker.logs.GPSMode.TEN, nl.haltewekker.logs.GpsLabel.mode(GoGPS.ROUGH_MS, gps = true, network = false))
        assertNull(nl.haltewekker.logs.GpsLabel.mode(GoGPS.ROUGH_MS, gps = false, network = false))
        assertTrue(GoGPS.LOOK_EVERY > nl.haltewekker.ride.WaitWatch.EVERY)
    }

    /** The watch's looks: every 15 s while rough, never slower than the watch's own back-off; as before when not rough. */
    @Test fun goGpsLookWait() {
        assertEquals(15.0, GoGPS.lookWait(nl.haltewekker.ride.WaitWatch.EVERY, rough = true), 0.0)
        assertEquals(30.0, GoGPS.lookWait(30.0, rough = true), 0.0)
        for (w in listOf(6.0, 8.0, 15.0, 30.0)) assertEquals(w, GoGPS.lookWait(w, rough = false), 0.0)
    }

    /**
     * The guard: moving breaks it at once. A walk away from where you stood (a fix 166 m on) or a fix at walking speed
     * ends standing, and so the rough tier, whatever the time to go; and it is never rough within 12 minutes.
     */
    @Test fun goGpsNeverRoughWhenMovingOrNear() {
        val still = listOf(Fix(900.0, GeoPoint(52.0, 5.0), 30.0, 0.0, -1.0))
        assertTrue(GoGPS.rough(3600.0, GoGPS.standing(still, 1000.0), false))
        val walked = still + Fix(995.0, GeoPoint(52.0015, 5.0), 20.0, -1.0, -1.0)
        assertFalse(GoGPS.rough(3600.0, GoGPS.standing(walked, 1000.0), false))
        val pace = still + Fix(995.0, GeoPoint(52.0, 5.0), 30.0, 2.2, -1.0)
        assertFalse(GoGPS.rough(3600.0, GoGPS.standing(pace, 1000.0), false))
        for (lead in listOf(0.0, 60.0, 300.0, 719.0, 720.0)) assertFalse("$lead", GoGPS.rough(lead, true, false))
    }

    /** docs/power-vectors.json `budgets.watchStanding`: a 45-minute watch standing still runs the best GPS only for the last 12 minutes. */
    @Test fun watchStandingBudget() {
        val leave = 2700.0
        val fixes = ArrayList<Fix>()
        var full = 0.0
        var s = 0.0
        while (s < leave) {
            while (fixes.size * 20.0 <= s) fixes.add(Fix(fixes.size * 20.0, GeoPoint(52.0, 5.0), 30.0, 0.0, -1.0))
            if (!GoGPS.rough(leave - s, GoGPS.standing(fixes, s), suspect = false)) full += 5
            s += 5
        }
        assertTrue("full GPS $full", full <= budgets.o("watchStanding").d("maxFullGPS")!!)
        assertEquals(720.0, full, 0.0)         // the last 12 minutes, and nothing before
    }

    // MARK: TripUpdatesPace (1.3)

    @Test fun tripUpdatesPace() {
        val p = v.o("tripUpdatesPace")
        val c = p.o("constants")
        assertEquals(c.d("near")!!, TripUpdatesPace.NEAR, 0.0)
        assertEquals(c.d("far")!!, TripUpdatesPace.FAR, 0.0)
        assertEquals(c.d("nearIn")!!, TripUpdatesPace.NEAR_IN, 0.0)
        for (e in p.list("every")) assertEquals(e.s("name"), e.d("want")!!, TripUpdatesPace.every(e.b("onScreen"), e.d("departIn")), 0.0)
        for (e in p.list("due")) assertEquals(e.s("name"), e.b("want"), TripUpdatesPace.due(e.d("lastAsk"), e.d("now")!!, e.b("onScreen"), e.d("departIn")))
        // the near pace is the ride's own (unchanged) pace: near and on screen, nothing slows
        assertEquals(TripUpdates.EVERY, TripUpdatesPace.NEAR, 0.0)
    }

    /** (second review, iOS `FedRecheck`, D9) The guard on top of the shared pace, against the shared rows. */
    @Test fun tripUpdatesPaceFedRecheck() {
        val g = v.o("tripUpdatesPace").o("fedRecheck")
        val c = g.o("constants")
        assertEquals(c.d("soonIn")!!, TripUpdatesPace.SOON_IN, 0.0)
        assertEquals(c.d("passGrace")!!, nl.haltewekker.travel.DueLeft.PASS_GRACE, 0.0)
        assertEquals(TripUpdatesPace.FAR - nl.haltewekker.travel.DueLeft.PASS_GRACE, TripUpdatesPace.SOON_IN, 0.0)
        for (e in g.list("pace")) assertEquals(e.s("name"), e.d("want")!!, TripUpdatesPace.recheck(e.d("shared")!!, e.d("fedIn")), 0.0)
        for (e in g.list("inputs")) {
            val asked = e["asked"]!!.jsonArray.map { it.jsonObject }.map { a -> a.d("planned")!! to a.d("fed") }
            val got = TripUpdatesPace.inputs(asked, e.d("now")!!)
            assertEquals(e.s("name"), e.d("departIn"), got.departIn)
            assertEquals(e.s("name"), e.d("fedIn"), got.fedIn)
        }
        for (e in g.list("dueFor")) assertEquals(e.s("name"), e.b("want"), TripUpdatesPace.dueFor(e.d("lastAsk"), e.d("now")!!,
            e.b("onScreen"), listOfNotNull(e.d("departIn")), listOfNotNull(e.d("fedIn"))))
        // never slower than the shared pace; NaN is no time
        for (shared in listOf(TripUpdatesPace.NEAR, TripUpdatesPace.FAR))
            for (f in listOf(null, -600.0, 0.0, 120.0, 121.0, 900.0, Double.NaN)) assertTrue(TripUpdatesPace.recheck(shared, f) <= shared)
        assertEquals(TripUpdatesPace.FAR, TripUpdatesPace.recheck(TripUpdatesPace.FAR, Double.NaN), 0.0)
        // a bus with no OVapi time: the shared pace, so the budget below is unchanged
        assertEquals(TripUpdatesPace.FAR, TripUpdatesPace.wait(false, listOf(60.0), emptyList()), 0.0)
    }

    /** (second review) The fetch: the paced dock and watch ask may take the feed up to half a minute early (not after a
     *  failure); the ride's own arrival ask (no slack) exactly as before. */
    @Test fun tripUpdatesFetchDue() {
        assertFalse(TripUpdatesPace.fetchDue(59.0, 0, 0.0)); assertTrue(TripUpdatesPace.fetchDue(60.0, 0, 0.0))
        assertTrue(TripUpdatesPace.fetchDue(58.0, 0, TripUpdatesPace.FETCH_SLACK))
        assertFalse(TripUpdatesPace.fetchDue(29.0, 0, TripUpdatesPace.FETCH_SLACK))
        assertFalse(TripUpdatesPace.fetchDue(59.0, 1, TripUpdatesPace.FETCH_SLACK)); assertTrue(TripUpdatesPace.fetchDue(60.0, 1, TripUpdatesPace.FETCH_SLACK))
        assertFalse(TripUpdatesPace.fetchDue(119.0, 2, TripUpdatesPace.FETCH_SLACK)); assertTrue(TripUpdatesPace.fetchDue(120.0, 2, 0.0))
        assertEquals(600.0, TripUpdatesPace.fetchWait(9), 0.0)
        // the slack is less than the shortest pace: the watch never fetches more than once a minute
        assertTrue(TripUpdatesPace.FETCH_SLACK < TripUpdatesPace.NEAR)
    }

    /**
     * (second review, the hazard D9 names for Android's freshen) A bus whose OVapi time keeps slipping as it comes (always
     * about 90 s off, until it comes), the screen off, a timetable time with no live time of its own. The watch as
     * `RideService.freshen` runs it: each asking way (`DockFreshLoop.fedDue`) reads about once a minute, the 2 MB file is
     * fetched when `TripUpdatesPace.dueFor` says (with the soonest kept OVapi time), and the fetch takes a few seconds. A
     * kept OVapi time is the truth ("left" a minute after it), so with the guard it never says "left" before the bus
     * comes; with the shared pace alone it does.
     */
    @Test fun fedRecheckNeverLeftBeforeTheBusComes() {
        val comes = 400.0
        fun predicted(t: Double) = if (t < -90) 0.0 else minOf(t + 90, comes)
        fun firstWrongLeft(guarded: Boolean, lookEvery: Int, latency: Double): Double? {
            var pacedAt: Double? = null; var readAt: Double? = null
            var fetchedAt = Double.NEGATIVE_INFINITY
            var kept: Double? = null; var fed: Double? = null
            var pending: Pair<Double, Double>? = null
            var t = -700.0
            while (t < comes) {
                pending?.let { (at, got) -> if (t >= at) { kept = got; fed = got; fetchedAt = at; pending = null } }
                if (t.toInt() % lookEvery == 0) {
                    val asking = nl.haltewekker.travel.DockFreshLoop.fedDue(null, false, false, false, 0.0, fed, t)
                    if (asking && (readAt == null || t - readAt!! >= TripUpdates.EVERY)) {
                        readAt = t
                        val fedIns = if (guarded) listOfNotNull(fed?.let { it - t }) else emptyList()
                        val fetch = TripUpdatesPace.dueFor(pacedAt, t, false, listOf((fed ?: 0.0) - t), fedIns)
                        if (fetch) pacedAt = t
                        if (fetch && pending == null && TripUpdatesPace.fetchDue(t - fetchedAt, 0, TripUpdatesPace.FETCH_SLACK)) pending = (t + latency) to predicted(t)
                        else kept?.let { fed = it }
                    }
                }
                if (nl.haltewekker.travel.DueLeft.verdict(nl.haltewekker.travel.DueLeft.Input(0.0, live = fed, now = t)) ==
                    nl.haltewekker.travel.DueLeft.Verdict.LEFT) return t
                t += 1
            }
            return null
        }
        for (every in listOf(1, 5, 6, 10, 15, 30)) for (latency in listOf(0.0, 3.0, 8.0, 20.0))
            assertNull("looks every $every s, fetch $latency s", firstWrongLeft(guarded = true, lookEvery = every, latency = latency))
        // the shared pace alone: "left" while the bus was still to come
        assertNotNull(firstWrongLeft(guarded = false, lookEvery = 10, latency = 3.0))
    }

    /** docs/power-vectors.json `budgets.busWaitFeeds`: one wait for a bus with no live time, screen off and on. */
    @Test fun busWaitFeedsBudget() {
        fun asks(onScreen: Boolean): Int {
            var last: Double? = null; var n = 0
            var t = -600.0
            while (t <= 360.0) {
                if (nl.haltewekker.travel.DueLeft.asks(false, false, false, 0.0, t) && TripUpdatesPace.due(last, t, onScreen, 0.0 - t)) { last = t; n++ }
                t += 1
            }
            return n
        }
        val off = asks(false); val on = asks(true)
        assertTrue("screen off $off", off <= budgets.o("busWaitFeeds").d("maxScreenOff")!!)
        assertTrue("screen on $on", on <= budgets.o("busWaitFeeds").d("maxScreenOn")!!)
        assertEquals(6, off); assertEquals(14, on)
    }

    /**
     * (review fix) Two ways asking the one file (the first way, left, still asked until 6 min after its time; the watched
     * one coming due 70 s later): paced per file (`TripUpdatesPace.dueFor`, as iOS's fetch), never more often than one
     * way alone, screen off: one file every 3 minutes at most.
     */
    @Test fun busWaitFeedsTwoWays() {
        var last: Double? = null
        val fetches = ArrayList<Double>()
        var t = -600.0
        while (t <= 600.0) {
            val asking = listOf(0.0, 70.0).filter { dep -> nl.haltewekker.travel.DueLeft.asks(false, false, false, dep, t) }
            if (TripUpdatesPace.dueFor(last, t, false, asking.map { it - t })) { last = t; fetches += t }
            t += 1
        }
        assertTrue(fetches.size >= 2)
        assertTrue(fetches.zipWithNext().all { (a, b) -> b - a >= TripUpdatesPace.FAR })
        assertTrue("${fetches.size}", fetches.size <= budgets.o("busWaitFeeds").d("maxScreenOff")!!)
        assertFalse("none asking: not due", TripUpdatesPace.dueFor(null, 0.0, true, emptyList()))
        assertTrue(TripUpdatesPace.dueFor(0.0, 60.0, true, listOf(600.0, 120.0)))      // the soonest (2 min): every minute
        assertFalse(TripUpdatesPace.dueFor(0.0, 60.0, true, listOf(600.0, 900.0)))     // both far: every 3 minutes
    }

    // MARK: LogWrite and LogShareNet (1.7)

    @Test fun logWrite() {
        val p = v.o("logWrite")
        val c = p.o("constants")
        assertEquals(c.d("front")!!, LogWrite.FRONT, 0.0)
        assertEquals(c.d("behind")!!, LogWrite.BEHIND, 0.0)
        assertEquals(c.d("running")!!, LogWrite.RUNNING, 0.0)
        for (e in p.list("wait")) assertEquals(e.d("want")!!, LogWrite.wait(e.b("front")), 0.0)
        for (e in p.list("due")) assertEquals(e.s("name"), e.b("want"),
            LogWrite.due(e.b("event"), e.b("running"), e.d("sinceWrite"), e.b("front"), e.b("urgent")))
    }

    @Test fun logShareNet() {
        val p = v.o("logShareNet")
        val c = p.o("constants")
        assertEquals(c.d("waitMost")!!, LogShareNet.WAIT_MOST, 0.0)
        assertEquals(c.d("nearCap")!!.toInt(), LogShareNet.NEAR_CAP)
        assertTrue(LogShareNet.NEAR_CAP < nl.haltewekker.logs.GPSShareRules.MAX_READY)
        for (e in p.list("allowed")) assertEquals(e.s("name"), e.b("want"),
            LogShareNet.allowed(e.b("metered"), e.b("saver"), e.d("waited"), e.d("queued")!!.toInt()))
    }
}
