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
        assertEquals(c.d("firstStopRoom")!!, GoGPS.FIRST_STOP_ROOM, 0.0)       // (P3 2.1)
    }

    /** (0.23.2, power P3 2.1) The first stop waits as at a change (`GoGPS.firstStop`, `ChangeWait.low`). */
    @Test fun goGpsFirstStop() {
        for (c in v.o("goGPS").list("firstStop")) assertEquals(c.s("name"), c.b("want"),
            GoGPS.firstStop(c.d("standingFor"), c.d("departIn"), c.b("moving"), c.b("inVehicle"), c.d("metresToStop"), c.d("wakeMetres")))
    }

    /** (P3 2.1) The guard: never rough at the first stop while moving, in a vehicle, within 3 minutes of its time or near the
     *  leg's stop, whatever else holds. */
    @Test fun goGpsFirstStopNeverWhenMovingOrNear() {
        for (dep in listOf(-600.0, -1.0, 0.0, 60.0, 179.0, 180.0)) assertFalse("$dep", GoGPS.firstStop(3600.0, dep, false, false, 50_000.0, 2000.0))
        assertFalse(GoGPS.firstStop(3600.0, 3600.0, true, false, 50_000.0, 2000.0))
        assertFalse(GoGPS.firstStop(3600.0, 3600.0, false, true, 50_000.0, 2000.0))
        assertFalse(GoGPS.firstStop(3600.0, 3600.0, false, false, 3999.0, 2000.0))
        assertTrue(GoGPS.firstStop(3600.0, 3600.0, false, false, 50_000.0, 2000.0))
    }

    /** android-safety-3 (Android only): the first stop's rough wait runs only with a network provider whose fixes can show a
     *  move (a fix heard within 40 s, better than 200 m); a wait that ends only because the network went quiet holds the
     *  best GPS 5 minutes, doubling (as the watch's, D12); without a network provider, the best as before. */
    @Test fun goGpsFirstStopOnlyOnANetworkThatCanTell() {
        val t0 = 100_000.0
        val good = Fix(t0, GeoPoint(52.0, 5.0), 30.0, -1.0, -1.0)
        // heard 10 s ago: trusted, rough
        assertTrue(GoGPS.trusted(good, 10.0, network = true))
        var st = GoGPS.firstStopStep(false, GoGPS.Hold(), wait = true, network = true, trusted = true, now = t0)
        assertTrue(st.rough); assertFalse(st.untrusted)
        // no network provider: never rough (the GPS chip's silence can't be read here as on the watch)
        assertFalse(GoGPS.firstStopStep(false, GoGPS.Hold(), wait = true, network = false, trusted = true, now = t0).rough)
        // the network goes quiet (nothing heard for 41 s): the best, held 5 minutes
        assertFalse(GoGPS.trusted(good, 41.0, network = true))
        st = GoGPS.firstStopStep(true, st.hold, wait = true, network = true, trusted = false, now = t0 + 60)
        assertFalse(st.rough); assertTrue(st.untrusted)
        assertEquals(t0 + 60 + GoGPS.HOLD, st.hold.until!!, 0.0)
        // heard again, but held: still the best until the hold ends
        assertFalse(GoGPS.firstStopStep(false, st.hold, wait = true, network = true, trusted = true, now = t0 + 200).rough)
        assertTrue(GoGPS.firstStopStep(false, st.hold, wait = true, network = true, trusted = true, now = t0 + 60 + GoGPS.HOLD).rough)
        // a second quiet stretch holds 10 minutes
        val again = GoGPS.firstStopStep(true, st.hold, wait = true, network = true, trusted = false, now = t0 + 1000)
        assertEquals(t0 + 1000 + 2 * GoGPS.HOLD, again.hold.until!!, 0.0)
        // not waiting (moving, near the time, near the stop): the best, and no hold counted
        val no = GoGPS.firstStopStep(true, GoGPS.Hold(), wait = false, network = true, trusted = false, now = t0)
        assertFalse(no.rough); assertFalse(no.untrusted); assertEquals(0, no.hold.fails)
        // a rough cell fix (200 m or worse) is not trusted: the distance it gives can't be read
        assertFalse(GoGPS.trusted(Fix(t0, GeoPoint(52.0, 5.0), 600.0, -1.0, -1.0), 5.0, network = true))
    }

    /** docs/power-vectors.json `budgets.firstStopWait` (P3): a 15-minute first-stop wait standing still. */
    @Test fun firstStopWaitBudget() {
        var full = 0.0
        for (s in 0 until 900) if (!GoGPS.firstStop(s.toDouble(), 900.0 - s, false, false, 9000.0, 2000.0)) full += 1
        assertTrue("full GPS $full", full <= budgets.o("firstStopWait").d("maxFullGPS")!!)
        assertEquals(360.0, full, 0.0)         // the first 3 minutes (standing not yet known) and the last 3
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
     * trip alone (`WatchedRide.watched`, as iOS `GoStore.best`), until 3 minutes (P3; P2: 12) before you leave for it. It used to take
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
        // rough until 3 minutes (P3) before you leave for the taken trip (its start: 5 min before it goes), not after
        assertEquals(now + 2100 - GoGPS.FAR_LEAD, lastRough!!, 15.0)
        // the old key (the soonest of all) would never have been rough
        assertFalse(GoGPS.coarse(ways.minOf { it.start } - now, true))
    }

    /**
     * (review fix, Android only) Rough only while the network's fixes can show a move: the newest fix usable (better than
     * 200 m), and (second review) on the network's rough tier heard within 40 s by the phone's clock. Rough cell fixes
     * (500 m) after an old good one: the best again.
     */
    @Test fun goGpsTrustsOnlyUsableNetworkFixes() {
        val good = Fix(900.0, GeoPoint(52.0, 5.0), 30.0, 0.0, -1.0)
        val cell = Fix(990.0, GeoPoint(52.0, 5.0), 500.0, -1.0, -1.0)
        assertTrue(GoGPS.trusted(good, sinceHeard = 2.0, network = true))
        assertFalse("no fix", GoGPS.trusted(null, 0.0, true))
        assertFalse("the newest a rough cell fix", GoGPS.trusted(cell, 0.0, true))
        assertFalse("unknown accuracy", GoGPS.trusted(good.copy(accuracy = -1.0), 0.0, true))
        assertTrue("heard 40 s ago", GoGPS.trusted(good, GoGPS.QUIET_MOST, true))
        assertFalse("the network quiet 41 s", GoGPS.trusted(good, GoGPS.QUIET_MOST + 1, true))
        assertFalse("nothing heard", GoGPS.trusted(good, null, true))
        assertFalse("NaN is not heard", GoGPS.trusted(good, Double.NaN, true))
        // without a network provider the rough tier is the GPS chip itself (once a minute, 50 m): its silence is standing
        assertTrue("GPS rough, quiet an hour", GoGPS.trusted(good, 3600.0, false))
        assertFalse("GPS rough, a rough fix", GoGPS.trusted(cell, 0.0, false))
        assertEquals(40.0, GoGPS.QUIET_MOST, 0.0)
        assertEquals(0f, GoGPS.NETWORK_FILTER, 0f)
        // an old good fix and newer 500 m fixes: standing by the shared rule (they're dropped), but not trusted
        val mine = listOf(good, cell)
        assertTrue(GoGPS.standing(mine, 1000.0))
        assertFalse(GoGPS.watchRough(3600.0, GoGPS.standing(mine, 1000.0) && GoGPS.trusted(mine.last(), 10.0, true), false, false))
        // moving like a bus by the watch's own rule: the best at once
        assertFalse(GoGPS.watchRough(3600.0, true, suspect = false, walking = false, fast = true))
    }

    /**
     * A small watch for the tests below, as `RideService.watchLook` runs it: looks at `GoGPS.lookWait` (every 6 s on the
     * best GPS, `WaitWatch.EVERY`), the rough tier by `GoGPS.step` with `GoGPS.trusted` on the phone's clock. The GPS
     * gives a fix every 3 s on the best tier (`gps(t)`, null: none); on the rough tier only the network (`net(t)`, asked
     * every 20 s, null: none). Returns the looks' rough tier, by time.
     */
    private fun watchRun(until: Double, leave: Double, gps: (Double) -> Fix?, net: (Double) -> Fix?): List<Pair<Double, Boolean>> {
        val fixes = ArrayList<Fix>()
        var heard: Double? = null
        var rough = false
        var hold = GoGPS.Hold()
        val out = ArrayList<Pair<Double, Boolean>>()
        var t = 0.0
        var nextLook = 0.0
        var nextGps = 0.0
        var nextNet = 0.0
        while (t < until) {
            if (!rough && t >= nextGps) { gps(t)?.let { fixes.add(it); heard = t }; nextGps = t + 3 }
            if (rough && t >= nextNet) { net(t)?.let { fixes.add(it); heard = t }; nextNet = t + 20 }
            if (t >= nextLook) {
                fixes.removeAll { t - it.t > 240 }
                val last = fixes.lastOrNull()
                val trusted = GoGPS.trusted(last, heard?.let { t - it }, network = true)
                val st = GoGPS.step(rough, hold, leave - t, GoGPS.standing(fixes, t), nl.haltewekker.ride.VehicleSpeed.suspect(fixes, t),
                    walking = false, fast = false, trusted = trusted, now = t)
                if (!rough && st.rough) nextNet = t + 8           // the network's first fix some seconds after it is asked
                rough = st.rough; hold = st.hold
                out.add(t to rough)
                nextLook = t + GoGPS.lookWait(nl.haltewekker.ride.WaitWatch.EVERY, rough, heard?.let { GoGPS.QUIET_MOST - (t - it) })
            }
            t += 1
        }
        return out
    }

    /** The rough stretches of a run: (start, end) by the looks. */
    private fun stretches(run: List<Pair<Double, Boolean>>): List<Pair<Double, Double>> {
        val out = ArrayList<Pair<Double, Double>>()
        var from: Double? = null
        for ((t, r) in run) {
            if (r && from == null) from = t
            if (!r && from != null) { out.add(from to t); from = null }
        }
        from?.let { out.add(it to run.last().first) }
        return out
    }

    private fun Fix.at(t: Double, metres: Double = 0.0) = Fix(t, GeoPoint(52.0 + metres / 111_195.0, 5.0), accuracy, speed, -1.0)

    /**
     * (review fix) Boarding an earlier bus while rough, with only rough cell fixes (500 m, every 20 s once you move): the
     * best GPS is back within the plan's 40 s. Before, the old good fix kept it rough for up to 4 min.
     */
    @Test fun goGpsBoardingUnderRoughNetwork() {
        val board = 300.0
        val wifi = Fix(0.0, GeoPoint(52.0, 5.0), 40.0, -1.0, -1.0)
        val gpsFix = Fix(0.0, GeoPoint(52.0, 5.0), 10.0, 0.0, -1.0)
        val run = watchRun(900.0, 3600.0, gps = { t -> gpsFix.at(t, if (t < board) 0.0 else (t - board) * 10) },
            net = { t -> if (t < board) wifi.at(t) else Fix(t, GeoPoint(52.0 + (t - board) * 10 / 111_195.0, 5.0), 500.0, -1.0, -1.0) })
        assertTrue("rough while standing", run.any { (t, r) -> r && t < board })
        val back = run.first { (t, r) -> t >= board && !r }.first - board
        assertTrue("the best again $back s after boarding", back in 0.0..40.0)
    }

    /**
     * (second review) The network goes quiet after one fix on the rough tier (no Wi-Fi scan, a stub provider, no known
     * masts) and you board: the best GPS is back within 40 s of the last fix it heard, never minutes later, and five
     * minutes of silence never stay rough.
     */
    @Test fun goGpsQuietNetworkNeverStaysRough() {
        val gpsFix = Fix(0.0, GeoPoint(52.0, 5.0), 10.0, 0.0, -1.0)
        val wifi = Fix(0.0, GeoPoint(52.0, 5.0), 40.0, -1.0, -1.0)
        var lastNet: Double? = null
        val run = watchRun(900.0, 3600.0, gps = { t -> gpsFix.at(t) },
            net = { t -> if (lastNet == null) { lastNet = t; wifi.at(t) } else null })
        val parts = stretches(run)
        val backAt = parts.first().second
        // boarding right after the network's last fix: the best GPS within 40 s of it (the look comes when it turns 40 s)
        assertTrue("back ${backAt - lastNet!!} s after the network's last fix", backAt - lastNet!! <= GoGPS.QUIET_MOST + 1)
        // a quiet network never stays rough: each later try ends within 40 s of the last GPS fix, then held
        assertTrue("$parts", parts.all { (a, b) -> b - a <= GoGPS.QUIET_MOST + 10 })
        assertTrue("$parts", parts.size in 2..3)
        assertTrue(parts.zipWithNext().all { (a, b) -> b.first - a.second >= GoGPS.HOLD })
    }

    /**
     * (second review) Where the network gives only cell fixes (500 m) and the GPS good ones (20 m), the watch went rough
     * at a GPS fix and back at the network's first fix, about every 21 s all watch long. Now rough that ended untrusted
     * holds the best GPS (5 minutes, doubling, at most 30): a few switches in a 3-hour watch.
     */
    @Test fun goGpsCellOnlyNetworkSwitchesAFewTimes() {
        val gpsFix = Fix(0.0, GeoPoint(52.0, 5.0), 20.0, 0.0, -1.0)
        val cell = Fix(0.0, GeoPoint(52.0, 5.0), 500.0, -1.0, -1.0)
        val run = watchRun(3 * 3600.0, 4 * 3600.0, gps = { t -> gpsFix.at(t) }, net = { t -> cell.at(t) })
        val tries = stretches(run).size
        assertTrue("$tries tries", tries in 2..9)
        assertTrue(stretches(run).all { (a, b) -> b - a <= 30 })
        assertEquals(GoGPS.HOLD, GoGPS.holdFor(1), 0.0)
        assertEquals(2 * GoGPS.HOLD, GoGPS.holdFor(2), 0.0)
        assertEquals(GoGPS.HOLD_MOST, GoGPS.holdFor(10), 0.0)
        assertEquals(0.0, GoGPS.holdFor(0), 0.0)
        // a good network (Wi-Fi, 40 m, every 20 s): rough all along, never held
        val wifi = Fix(0.0, GeoPoint(52.0, 5.0), 40.0, -1.0, -1.0)
        val good = watchRun(3600.0, 4 * 3600.0, gps = { t -> gpsFix.at(t) }, net = { t -> wifi.at(t) })
        assertEquals(1, stretches(good).size)
        assertTrue(good.all { it.second })
    }

    /** (second review) The hold: only rough that ended because it was no longer trusted; never more rough than before. */
    @Test fun goGpsHoldOnlyForUntrusted() {
        val h0 = GoGPS.Hold()
        // moved (not standing): the best, no hold
        val moved = GoGPS.step(true, h0, 3600.0, standing = false, suspect = false, walking = false, fast = false, trusted = true, now = 100.0)
        assertFalse(moved.rough); assertEquals(h0, moved.hold); assertFalse(moved.untrusted)
        // 2 minutes before you leave (P3: within 3): the best, no hold
        assertEquals(h0, GoGPS.step(true, h0, 120.0, true, false, false, false, false, 100.0).hold)
        // untrusted while rough: held for 5 minutes
        val held = GoGPS.step(true, h0, 3600.0, true, false, false, false, false, 100.0)
        assertFalse(held.rough); assertTrue(held.untrusted); assertEquals(1, held.hold.fails)
        assertFalse(GoGPS.step(false, held.hold, 3600.0, true, false, false, false, true, 100.0 + GoGPS.HOLD - 1).rough)
        assertTrue(GoGPS.step(false, held.hold, 3600.0, true, false, false, false, true, 100.0 + GoGPS.HOLD).rough)
        // never rough where the rule without the hold says not
        for (st in listOf(true, false)) for (tr in listOf(true, false)) for (lead in listOf(300.0, 3600.0))
            if (!GoGPS.watchRough(lead, st && tr, false, false)) assertFalse(GoGPS.step(true, h0, lead, st, false, false, false, tr, 0.0).rough)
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
        // (second review) on the network's rough tier, never later than its silence turns 40 s
        assertEquals(15.0, GoGPS.lookWait(6.0, true, quietLeft = 30.0), 0.0)
        assertEquals(10.5, GoGPS.lookWait(6.0, true, quietLeft = 10.0), 0.0)
        assertEquals(1.0, GoGPS.lookWait(6.0, true, quietLeft = -5.0), 0.0)
        assertEquals(6.0, GoGPS.lookWait(6.0, false, quietLeft = -5.0), 0.0)
    }

    /**
     * The guard: moving breaks it at once. A walk away from where you stood (a fix 166 m on) or a fix at walking speed
     * ends standing, and so the rough tier, whatever the time to go; and it is never rough within 3 minutes (P3; P2: 12).
     */
    @Test fun goGpsNeverRoughWhenMovingOrNear() {
        val still = listOf(Fix(900.0, GeoPoint(52.0, 5.0), 30.0, 0.0, -1.0))
        assertTrue(GoGPS.rough(3600.0, GoGPS.standing(still, 1000.0), false))
        val walked = still + Fix(995.0, GeoPoint(52.0015, 5.0), 20.0, -1.0, -1.0)
        assertFalse(GoGPS.rough(3600.0, GoGPS.standing(walked, 1000.0), false))
        val pace = still + Fix(995.0, GeoPoint(52.0, 5.0), 30.0, 2.2, -1.0)
        assertFalse(GoGPS.rough(3600.0, GoGPS.standing(pace, 1000.0), false))
        for (lead in listOf(-60.0, 0.0, 60.0, 179.0, 180.0)) assertFalse("$lead", GoGPS.rough(lead, true, false))
    }

    /** docs/power-vectors.json `budgets.watchStanding`: a 45-minute watch standing still runs the best GPS only for the last 3 minutes (P3; P2: 12). */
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
        assertEquals(180.0, full, 0.0)         // (P3) the last 3 minutes, and nothing before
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
