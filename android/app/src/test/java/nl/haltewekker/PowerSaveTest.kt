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

    /** The soonest way's start is when you leave: any way near brings the best. */
    @Test fun goGpsLeaveIn() {
        assertEquals(600.0, GoGPS.leaveIn(listOf(2000.0, 1600.0, 3000.0), 1000.0)!!, 0.0)
        assertNull(GoGPS.leaveIn(emptyList(), 1000.0))
        assertEquals(-100.0, GoGPS.leaveIn(listOf(900.0, 5000.0), 1000.0)!!, 0.0)
        assertFalse(GoGPS.coarse(GoGPS.leaveIn(listOf(900.0, 5000.0), 1000.0), true))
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
