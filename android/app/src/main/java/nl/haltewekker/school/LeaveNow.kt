package nl.haltewekker.school

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import nl.haltewekker.App
import nl.haltewekker.data.BoardDeparture
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Transit
import nl.haltewekker.logs.FieldLog
import nl.haltewekker.ride.Notifications
import nl.haltewekker.ui.Fmt
import nl.haltewekker.widget.LeaveCore
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * (0.10.14, iOS 0.42.18 `LeaveNow`) one "Leave now" notification for the ride the school alarm planned: at its live
 * departure, less your walk (`WalkPlan`, your own speed once learned), less a small buffer (Settings › School alarm). It wakes itself a few minutes before
 * (AlarmManager, inexact when exact alarms aren't allowed) to look at the live times again: later when the bus runs
 * late; cancelled, it says so and names the next one from that stop. Not when you're already on your way (the school
 * alarm's own rule, `OnTheWay`), on a day whose alarm you turned off, or while a ride runs. The "School alarm news"
 * channel: the normal sound, never loud. The rules and words are `LeaveCore`'s.
 */
object LeaveNow {
    const val ACTION = "nl.haltewekker.school.LEAVE"
    const val KEY_ON = "leave.on"
    const val KEY_BUFFER = "leave.buffer"
    const val KEY_PENDING = "leave.pending"
    const val TAG = "leave-now"
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    @Serializable
    data class Pending(val day: String, val option: LeaveCore.Option, val fireAt: Double, val checked: Double = 0.0, val toldCancelled: Boolean = false)

    private fun store(c: Context) = (c.applicationContext as App).store
    private fun now() = System.currentTimeMillis() / 1000.0

    fun on(c: Context): Boolean = store(c).prefs.getBoolean(KEY_ON, true)
    fun setOn(c: Context, v: Boolean) { store(c).prefs.edit().putBoolean(KEY_ON, v).apply(); if (!v) cancel(c) }
    fun buffer(c: Context): Int = LeaveCore.buffer(store(c).prefs.getInt(KEY_BUFFER, LeaveCore.DEFAULT_BUFFER))
    fun setBuffer(c: Context, v: Int) { store(c).prefs.edit().putInt(KEY_BUFFER, LeaveCore.buffer(v)).apply() }

    fun load(c: Context): Pending? = store(c).getString(KEY_PENDING)?.let { try { json.decodeFromString(Pending.serializer(), it) } catch (_: Exception) { null } }
    private fun save(c: Context, p: Pending?) = store(c).putString(KEY_PENDING, p?.let { json.encodeToString(Pending.serializer(), it) })

    private fun pi(c: Context): PendingIntent = PendingIntent.getBroadcast(c, 4990, Intent(c, LeaveReceiver::class.java).setAction(ACTION),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private fun wakeAt(c: Context, at: Double) {
        val am = c.getSystemService(AlarmManager::class.java) ?: return
        val ms = (at * 1000).toLong()
        try {
            if (WakeAlarm.exactAllowed(c)) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, pi(c))
            else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, pi(c))
        } catch (_: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, pi(c))
        }
    }

    fun cancel(c: Context, why: String? = null) {
        val p = load(c) ?: return
        c.getSystemService(AlarmManager::class.java)?.cancel(pi(c))
        save(c, null)
        if (why != null) { FieldLog.init(c); FieldLog.ride("leave now · ${p.day}: not told, $why") }
    }

    /** It looks again 4 minutes before (when there's room for that), else at the time itself. */
    private fun schedule(c: Context, p: Pending) {
        val check = if (p.fireAt - now() > 6 * 60) p.fireAt - 4 * 60 else p.fireAt
        wakeAt(c, check)
    }

    /** After a restart: set again. */
    fun rearm(c: Context) { load(c)?.takeIf { it.fireAt > now() }?.let { schedule(c, it) } }

    /** The day's ride as the school plan picked it: set (or moved) for it. */
    fun arm(c: Context, day: String, trip: DoorTrip) {
        if (!on(c)) { cancel(c); return }
        val f = trip.first
        // your own walk once 5 walks are learned, with 2 min spare (iOS `WalkPlan.mine`), else the planner's
        nl.haltewekker.travel.HabitStore.load(c)
        val leave = nl.haltewekker.travel.WalkWords.leave(trip, nl.haltewekker.travel.HabitStore.book.value)
        val walk = max(0, ((f.departure - leave) / 60).roundToInt())
        val o = LeaveCore.Option(f.line, f.isTrain, f.fromStop, f.departure, f.scheduledDeparture, trip.end, f.live, f.cancelled, walk, f.tripId, f.fromId)
        val at = LeaveCore.pushAt(o.departure, o.walk, buffer(c))
        MorningCheckStore.arm(c, day, trip, at)            // (0.21.13) the whole trip, looked at once before
        val now = now()
        if (at <= now + 30 || f.cancelled) return
        if (SchoolAlarm.leaveNowSkips(c, day, at)) { cancel(c, "already on the way or the day is off"); return }
        val old = load(c)
        if (old != null && old.day == day && old.option.tripId == o.tripId && !LeaveCore.moved(old.fireAt, at)) return
        val p = Pending(day, o, at, now)
        save(c, p)
        schedule(c, p)
    }

    /** Woken: the skip rule, the live times, then told now or set again. */
    suspend fun fire(c: Context) {
        var p = load(c) ?: return
        val now = now()
        if (p.fireAt < now - 300) { save(c, null); return }
        if (!on(c)) { cancel(c); return }
        if (SchoolAlarm.leaveNowSkips(c, p.day, p.fireAt)) { cancel(c, "already on the way or the day is off"); return }
        val o = p.option
        val board = if (o.fromId.isEmpty()) emptyList() else try { Transit.board(listOf(o.fromId), 30) } catch (_: Exception) { emptyList() }
        val d = board.firstOrNull { it.tripId == o.tripId }
        if (d != null && d.cancelled) { cancelled(c, p, d, board); return }
        if (d != null) {
            val n = o.copy(departure = d.time, live = d.live, arrival = o.arrival + (d.time - o.departure))
            val at = LeaveCore.pushAt(n.departure, n.walk, buffer(c))
            if (LeaveCore.moved(p.fireAt, at)) { FieldLog.init(c); FieldLog.ride("leave now · ${p.day}: moved ${Fmt.time(p.fireAt)} → ${Fmt.time(at)}") }
            p = p.copy(option = n, fireAt = at)
        }
        p = p.copy(checked = now)
        if (p.fireAt <= now + 60) {
            val (t, b) = LeaveCore.pushWords(p.option, Fmt::time)
            Notifications.school(c, TAG, t, b)
            save(c, null)
        } else {
            save(c, p)
            schedule(c, p)
        }
    }

    /** Its bus or train is cancelled: said now, with the next one from that stop (the same line, or the same way). */
    private fun cancelled(c: Context, p0: Pending, d: BoardDeparture, board: List<BoardDeparture>) {
        val o = p0.option
        val now = now()
        val walkBy = now + (o.walk + buffer(c)) * 60
        val next = board.filter { !it.cancelled && it.tripId != o.tripId && it.time >= walkBy && (it.line == d.line || (d.headsign.isNotEmpty() && it.headsign == d.headsign)) }
            .minByOrNull { it.time }
        val n = next?.let { x -> o.copy(line = x.line, train = x.train, departure = x.time, scheduled = x.scheduled, arrival = x.time + (o.arrival - o.departure),
            live = x.live, cancelled = false, tripId = x.tripId) }
        if (!p0.toldCancelled) {
            val (t, b) = LeaveCore.cancelledWords(o.copy(cancelled = true, live = true), n, buffer(c), Fmt::time)
            Notifications.school(c, "$TAG-x", t, b)
            FieldLog.init(c); FieldLog.ride("leave now · ${p0.day}: $t")
        }
        if (n == null) { save(c, null); return }
        val p = p0.copy(option = n, fireAt = LeaveCore.pushAt(n.departure, n.walk, buffer(c)), checked = now, toldCancelled = true)
        save(c, p)
        if (p.fireAt > now + 30) schedule(c, p)
    }
}

/** "Leave now"'s own wake-up (a few minutes before, and at the time). */
class LeaveReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // (0.21.13) also the morning trip check's wake-up (`MorningCheckStore`)
        val morning = intent.action == MorningCheckStore.ACTION
        if (intent.action != LeaveNow.ACTION && !morning) return
        val r = goAsync()
        scope.launch {
            try { if (morning) MorningCheckStore.tick(context.applicationContext) else LeaveNow.fire(context.applicationContext) }
            finally { nl.haltewekker.logs.BatteryLogStore.wake("alarm"); nl.haltewekker.logs.BatteryLogStore.flushNow(); r.finish() }     // (0.23.0, power P1 M4) counted after, only
        }
    }

    companion object { private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO) }
}
