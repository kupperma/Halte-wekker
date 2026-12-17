package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.QuietExtras
import nl.haltewekker.friends.RideClock
import nl.haltewekker.ride.ActivityCadence
import nl.haltewekker.ride.TripEnd
import nl.haltewekker.ride.WatchEnd
import nl.haltewekker.school.Planned
import nl.haltewekker.school.Replan
import nl.haltewekker.school.SchoolPlan
import nl.haltewekker.widget.WidgetPace
import nl.haltewekker.work.BackgroundPace
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * (0.23.2, power wave P3, PLAN wave 2) The saving rules both apps share, against docs/power-wave2-vectors.json (iOS checks
 * the same): watches and trips nobody needs (`WatchEnd`, `TripEnd`), the widgets' pace (`WidgetPace`), background wakes
 * (`BackgroundPace`), calendar changes (`Replan`, `SchoolPlan.due`), Battery Saver's fixed list (`QuietExtras`) and music,
 * Friends and the lock screen on the ride's clock (`RideClock`). goGPS (2.1) is in PowerSaveTest.
 */
class PowerWave2Test {
    private fun file(name: String) = listOf("../../docs/$name", "../docs/$name", "docs/$name").map(::File).first { it.exists() }
    private val v: JsonObject by lazy { Json.parseToJsonElement(file("power-wave2-vectors.json").readText()).jsonObject }

    private fun JsonObject.o(k: String) = this[k]!!.jsonObject
    private fun JsonObject.list(k: String) = this[k]!!.jsonArray.map { it.jsonObject }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun JsonObject.d(k: String) = num(this[k])
    private fun JsonObject.b(k: String) = this[k]!!.jsonPrimitive.boolean
    private fun JsonObject.i(k: String) = this[k]!!.jsonPrimitive.int
    private fun JsonObject.s(k: String) = this[k]?.jsonPrimitive?.contentOrNull ?: ""
    private fun JsonObject.nums(k: String) = this[k]!!.jsonArray.map { it.jsonPrimitive.doubleOrNull!! }
    private fun JsonObject.name() = s("name").ifEmpty { toString() }

    // MARK: watchEnd (2.2)

    @Test fun watchEnd() {
        val w = v.o("watchEnd")
        val c = w.o("constants")
        assertEquals(c.d("after")!!, WatchEnd.AFTER, 0.0)
        assertEquals(c.d("awayMetres")!!, WatchEnd.AWAY_METRES, 0.0)
        assertEquals(c.d("calm")!!, WatchEnd.CALM, 0.0)
        assertEquals(c.d("maxAccuracy")!!, WatchEnd.MAX_ACCURACY, 0.0)
        assertEquals(c.d("after")!!, nl.haltewekker.travelcore.Watch.MISSED_AFTER, 0.0)     // the travel core's own 20 minutes
        for (r in w.list("away")) assertEquals(r.name(), r.b("want"),
            WatchEnd.away(r.b("left"), r.d("sinceAnchor"), r.d("nearestStop"), r.d("accuracy")!!, r.d("calmFor"), r.d("deadlineIn")))
    }

    /** The guard: never at a stop of the trip, never at bus speed (calm 0), never before the watched way left. */
    @Test fun watchEndNeverNearAStopOrAtSpeed() {
        for (m in listOf(0.0, 100.0, 399.0, 400.0)) assertFalse("$m", WatchEnd.away(true, 9999.0, m, 0.0, 9999.0, null))
        assertFalse(WatchEnd.away(true, 9999.0, 5000.0, 10.0, 0.0, null))
        assertFalse(WatchEnd.away(false, 9999.0, 5000.0, 10.0, 9999.0, null))
        assertTrue(WatchEnd.away(true, 9999.0, 5000.0, 10.0, 9999.0, null))
    }

    // MARK: tripEnd (2.2)

    @Test fun tripEnd() {
        val t = v.o("tripEnd")
        val c = t.o("constants")
        assertEquals(c.d("giveUpAfter")!!, TripEnd.GIVE_UP_AFTER, 0.0)
        assertEquals(c.d("standFor")!!, TripEnd.STAND_FOR, 0.0)
        assertEquals(c.d("graceBefore")!!, TripEnd.GRACE_BEFORE, 0.0)
        assertEquals(c.d("graceAfter")!!, TripEnd.GRACE_AFTER, 0.0)
        assertEquals(c.d("nearStart")!!, TripEnd.NEAR_START, 0.0)
        assertEquals(c.d("alarmStandFor")!!, TripEnd.ALARM_STAND_FOR, 0.0)
        assertEquals(c.d("offRoadMetres")!!, TripEnd.OFF_ROAD_METRES, 0.0)
        assertEquals(c.d("stopRoom")!!, TripEnd.STOP_ROOM, 0.0)
        for (r in t.list("giveUp")) assertEquals(r.name(), r.b("want"),
            TripEnd.giveUp(r.d("since")!!, r.d("firstKnown"), r.d("standingSince"), r.nums("listed"), r.d("now")!!))
        for (r in t.list("notBoarded")) assertEquals(r.name(), r.b("want"),
            TripEnd.notBoarded(r.d("departure")!!, r.d("standingSince"), r.d("fromStart"), r.nums("listed"), r.d("now")!!))
        for (r in t.list("afterAlarm")) assertEquals(r.name(), r.b("want"),
            TripEnd.afterAlarm(r.b("awake"), r.d("standingFor"), r.d("metresToStop"), r.d("wakeMetres"), r.d("offRoad"), r.d("fromStart")))
    }

    /** The guard: a trip held up on its road never ends after the alarm, however long you stand; near the stop never. */
    @Test fun tripEndNeverOnTheRoadOrNearTheStop() {
        for (st in listOf(1200.0, 3600.0, 36000.0)) {
            assertFalse(TripEnd.afterAlarm(true, st, 50_000.0, 2000.0, 999.0, 9000.0))
            assertFalse(TripEnd.afterAlarm(true, st, 4000.0, 2000.0, 5000.0, 0.0))
        }
        // never from a minute before to 3 minutes after a listed departure, however long you stood
        for (d in -60..180 step 30) assertFalse("$d", TripEnd.giveUp(0.0, null, 0.0, listOf(100_000.0), 100_000.0 + d))
    }

    // MARK: widgetPace (2.4)

    @Test fun widgetPace() {
        val w = v.o("widgetPace")
        val c = w.o("constants")
        assertEquals(c.d("near")!!, WidgetPace.NEAR, 0.0)
        assertEquals(c.d("failed")!!, WidgetPace.FAILED, 0.0)
        assertEquals(c.d("farFrom")!!, WidgetPace.FAR_FROM, 0.0)
        assertEquals(c.d("lead")!!, WidgetPace.LEAD, 0.0)
        assertEquals(c.d("dayMost")!!, WidgetPace.DAY_MOST, 0.0)
        assertEquals(c.d("nightMost")!!, WidgetPace.NIGHT_MOST, 0.0)
        assertEquals(c.i("nightFrom"), WidgetPace.NIGHT_FROM)
        assertEquals(c.i("nightTo"), WidgetPace.NIGHT_TO)
        assertEquals(c.d("stopNear")!!, WidgetPace.STOP_NEAR, 0.0)
        assertEquals(c.d("stopWithin")!!, WidgetPace.STOP_WITHIN, 0.0)
        for (r in w.list("night")) assertEquals(r.name(), r.b("want"), WidgetPace.night(r.i("minute")))
        for (r in w.list("leave")) assertEquals(r.name(), r.d("want")!!, WidgetPace.leave(r.d("leaveIn"), r.i("minute"), r.b("failed")), 0.0)
        for (r in w.list("stop")) assertEquals(r.name(), r.d("want")!!, WidgetPace.stop(r.d("firstIn"), r.i("minute")), 0.0)
    }

    /** Never longer than 2 hours, never sooner than 10 minutes, and 12 minutes within 90 minutes of leaving, as before. */
    @Test fun widgetPaceBounds() {
        for (m in 0 until 1440 step 7) for (l in listOf(null, -60.0, 0.0, 600.0, 5400.0, 5401.0, 9000.0, 40_000.0, 200_000.0)) {
            val r = WidgetPace.leave(l, m, false)
            assertTrue("$m $l $r", r in WidgetPace.NEAR..WidgetPace.NIGHT_MOST)
            if (l != null && l <= WidgetPace.FAR_FROM) assertEquals(WidgetPace.NEAR, r, 0.0)
            if (!WidgetPace.night(m)) assertTrue(r <= WidgetPace.DAY_MOST)
            // a far reload never comes after the leave's last hour starts (when "Leave in 59 min" can start to change)
            if (l != null && l > WidgetPace.FAR_FROM) assertTrue(r <= l - WidgetPace.LEAD)
        }
        assertEquals(WidgetPace.FAILED, WidgetPace.leave(90_000.0, 120, true), 0.0)
    }

    /** (Android only) Next leave's redraw: the next minute within the last hour, else when the last hour starts. */
    @Test fun widgetNextDraw() {
        val now = 60.0 * 16_666          // on a minute
        assertEquals(now + 61, WidgetPace.nextDraw(now, now + 1800), 0.0)
        assertEquals(now + 61, WidgetPace.nextDraw(now, null), 0.0)
        assertEquals(now + 3600, WidgetPace.nextDraw(now, now + 7200), 0.0)
        assertEquals(now + 61, WidgetPace.nextDraw(now, now + 3600), 0.0)
        assertEquals(now + 61, WidgetPace.nextDraw(now, now + 3660), 0.0)
        assertEquals(now + 120, WidgetPace.nextDraw(now, now + 3720), 0.0)
        // the words it draws then: "Leave HH:MM" from an hour off, "Leave in 59 min" when the last hour starts
        assertTrue(WidgetPace.nearMeDue(null, null))
        assertTrue(WidgetPace.nearMeDue(180.0, 0.0))
        assertFalse(WidgetPace.nearMeDue(179.0, 249.0))
        assertTrue(WidgetPace.nearMeDue(60.0, 250.0))
        assertTrue(WidgetPace.nearMeDue(60.0, null))
        assertTrue(WidgetPace.nearMeDue(-5.0, 0.0))
    }

    // MARK: backgroundPace (2.5)

    @Test fun backgroundPace() {
        val b = v.o("backgroundPace")
        val c = b.o("constants")
        assertEquals(c.d("planEvery")!!, BackgroundPace.PLAN_EVERY, 0.0)
        assertEquals(c.d("planQuiet")!!, BackgroundPace.PLAN_QUIET, 0.0)
        assertEquals(c.d("planSoon")!!, BackgroundPace.PLAN_SOON, 0.0)
        assertEquals(c.d("wakeEvery")!!, BackgroundPace.WAKE_EVERY, 0.0)
        assertEquals(c.d("alarmNear")!!, BackgroundPace.ALARM_NEAR, 0.0)
        assertEquals(c.d("nightMost")!!, BackgroundPace.NIGHT_MOST, 0.0)
        assertEquals(c.d("wakeLeast")!!, BackgroundPace.WAKE_LEAST, 0.0)
        // the plan window is SchoolPlan's near window and its far pace: a day entering it is seen in time
        assertEquals(SchoolPlan.SOON + SchoolPlan.FAR_AGAIN, BackgroundPace.PLAN_SOON, 0.0)
        assertEquals(SchoolPlan.FAR_AGAIN, BackgroundPace.PLAN_QUIET, 0.0)
        for (r in b.list("planEvery")) assertEquals(r.name(), r.d("want")!!, BackgroundPace.planEvery(r.d("classIn")), 0.0)
        for (r in b.list("wakeIn")) assertEquals(r.name(), r.d("want")!!, BackgroundPace.wakeIn(r.d("alarmIn"), r.i("minute")), 0.0)
    }

    /** iOS's guard: from 3 hours before the alarm, today's 50 minutes; never a wake asked past 3 hours before it. */
    @Test fun backgroundPaceNeverPastTheAlarmsWindow() {
        for (m in 0 until 1440 step 11) for (a in listOf(60.0, 3600.0, 10_800.0, 10_801.0, 12_000.0, 20_000.0, 90_000.0)) {
            val w = BackgroundPace.wakeIn(a, m)
            if (a <= BackgroundPace.ALARM_NEAR) assertEquals(BackgroundPace.WAKE_EVERY, w, 0.0)
            else assertTrue("$m $a $w", w <= maxOf(BackgroundPace.WAKE_LEAST, a - BackgroundPace.ALARM_NEAR) || w <= BackgroundPace.WAKE_EVERY)
        }
    }

    // MARK: replan (2.6)

    @Test fun replan() {
        val r = v.o("replan")
        val c = r.o("constants")
        assertEquals(c.d("clockJump")!!, Replan.CLOCK_JUMP, 0.0)
        assertEquals(c.d("nearAgain")!!, SchoolPlan.NEAR_AGAIN, 0.0)
        assertEquals(c.d("farAgain")!!, SchoolPlan.FAR_AGAIN, 0.0)
        assertEquals(c.d("soon")!!, SchoolPlan.SOON, 0.0)
        for (f in r.list("forces")) {
            val cause = Replan.Cause.of(f.s("cause"))
            assertNotNull(f.s("cause"), cause)
            assertEquals(f.toString(), f.b("want"), Replan.forces(cause!!, f.d("jump")))
        }
        for (d in r.list("due")) {
            val o = d["old"]?.takeIf { it !is JsonNull }?.jsonObject
            val old = o?.let { Planned(day = "d1", title = "class", classStart = it.d("classStart")!!, beThere = it.d("beThere")!!, checked = it.d("checked")!!) }
            assertEquals(d.name(), d.b("want"), SchoolPlan.due(old, d.d("classStart")!!, d.d("beThere")!!, d.d("now")!!, d.b("force")))
        }
        assertEquals(30.0, Replan.jump(1000.0, 1030.0)!!, 0.0)
        assertEquals(null, Replan.jump(null, 1030.0))
    }

    // MARK: quietExtras (2.7)

    @Test fun quietExtras() {
        val q = v.o("quietExtras")
        val c = q.o("constants")
        assertEquals(c.d("widgetMost")!!, QuietExtras.WIDGET_MOST, 0.0)
        assertEquals(c.d("friendsFactor")!!, QuietExtras.FRIENDS_FACTOR, 0.0)
        // the fixed list, exactly, and nothing that feeds a trip on it
        val list = q.o("list")
        assertEquals(list["quiets"]!!.jsonArray.map { it.jsonPrimitive.content }, QuietExtras.What.entries.map { it.key })
        val never = list["never"]!!.jsonArray.map { it.jsonPrimitive.content }
        assertEquals(never, QuietExtras.NEVER)
        assertTrue(QuietExtras.What.entries.none { it.key in never })
        for (r in q.list("quiet")) assertEquals(r.name(), r.b("want"), QuietExtras.quiet(r.b("saver"), r.b("docked"), r.b("starting"), r.b("riding")))
        for (r in q.list("widgetReload")) assertEquals(r.name(), r.d("want")!!, QuietExtras.widgetReload(r.b("quiet"), r.d("reload")!!), 0.0)
        for (r in q.list("friendsEvery")) assertEquals(r.name(), r.d("want")!!, QuietExtras.friendsEvery(r.b("quiet"), r.d("every")!!), 0.0)
        for (r in q.list("musicLooks")) assertEquals(r.name(), r.b("want"), QuietExtras.musicLooks(r.b("quiet"), r.b("screenOn")))
        for (r in q.list("mapDots")) assertEquals(r.name(), r.b("want"), QuietExtras.mapDots(r.b("quiet"), r.b("mapShown")))
    }

    // MARK: rideClock (2.9)

    @Test fun rideClock() {
        val r = v.o("rideClock")
        val c = r.o("constants")
        assertEquals(c.d("nearExtra")!!, RideClock.NEAR_EXTRA, 0.0)
        assertEquals(c.d("cadenceNear")!!, RideClock.CADENCE_NEAR, 0.0)
        assertEquals(c.d("cadenceNear")!!, ActivityCadence.NEAR_WITHIN, 0.0)
        assertEquals(c.d("travelEvery")!!, RideClock.TRAVEL_EVERY, 0.0)
        assertEquals(c.d("travelEvery")!!, nl.haltewekker.friends.TravelAge.EVERY, 0.0)
        assertEquals(c.d("travelEveryOff")!!, RideClock.TRAVEL_EVERY_OFF, 0.0)
        assertEquals(c.d("freshFor")!!, RideClock.FRESH_FOR, 0.0)
        assertEquals(c.d("freshFor")!!, nl.haltewekker.friends.TravelAge.FRESH_FOR, 0.0)
        assertEquals(c.d("tickMost")!!, RideClock.TICK_MOST, 0.0)
        assertEquals(c.d("musicFront")!!, RideClock.MUSIC_FRONT, 0.0)
        assertEquals(c.d("musicFront")!!, nl.haltewekker.friends.MusicShare.LOOK_EVERY_LASTFM, 0.0)
        assertEquals(c.d("musicBehind")!!, RideClock.MUSIC_BEHIND, 0.0)
        assertEquals(c.d("lockFarOff")!!, RideClock.LOCK_FAR_OFF, 0.0)
        // D2: a friend's card at most 150 s old with the screen off (the ride's tick on top of the put's pace)
        assertTrue(RideClock.TRAVEL_EVERY_OFF + RideClock.TICK_MOST <= RideClock.FRESH_FOR)
        assertTrue(RideClock.MUSIC_BEHIND <= 30.0)
        for (n in r.list("near")) assertEquals(n.name(), n.b("want"), RideClock.near(n.d("metresToStop"), n.d("wakeMetres"), n.d("secondsToStop"), n.b("awake")))
        for (n in r.list("travelEvery")) assertEquals(n.toString(), n.d("want")!!, RideClock.travelEvery(n.b("screenOn"), n.b("near")), 0.0)
        for (n in r.list("musicEvery")) assertEquals(n.toString(), n.d("want")!!, RideClock.musicEvery(n.b("screenOn"), n.b("near")), 0.0)
        for (n in r.list("lockGap")) {
            val ch = ActivityCadence.Change.valueOf(n.s("change").uppercase())
            assertEquals(n.name(), n.d("want"), RideClock.lockGap(ch, n.b("cadenceNear"), n.b("near"), n.b("screenOn")))
        }
    }

    /** The guard: near the stop, nothing slows (the lock screen's gaps are ActivityCadence's own, whatever the screen). */
    @Test fun rideClockNeverSlowerNear() {
        for (ch in ActivityCadence.Change.entries) for (cn in listOf(true, false)) for (scr in listOf(true, false))
            assertEquals(ActivityCadence.gap(ch, cn), RideClock.lockGap(ch, cn, near = true, screenOn = scr))
        for (scr in listOf(true, false)) {
            assertEquals(RideClock.TRAVEL_EVERY, RideClock.travelEvery(scr, near = true), 0.0)
            assertEquals(RideClock.MUSIC_FRONT, RideClock.musicEvery(scr, near = true), 0.0)
        }
        // what it says goes at once, always
        assertEquals(0.0, RideClock.lockGap(ActivityCadence.Change.SAY, false, false, false)!!, 0.0)
    }
}
