package nl.haltewekker.school

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import nl.haltewekker.App
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.data.Transit
import nl.haltewekker.logs.FieldLog
import nl.haltewekker.ride.ChangeGuide
import nl.haltewekker.ride.Notifications
import nl.haltewekker.ride.TrainNotice
import nl.haltewekker.ride.TrainNoticeStore
import nl.haltewekker.travel.ChangeFloor
import nl.haltewekker.travel.HabitStore
import nl.haltewekker.travel.Habits
import nl.haltewekker.ui.Fmt
import kotlin.math.max

/**
 * (0.21.13, iOS 0.54.11) The morning trip check (`MorningCheck`'s rules), built on the school alarm's trip and its
 * "Leave now": armed with that trip when "Leave now" is (`LeaveNow.arm`), it wakes itself once 25 minutes before you
 * leave ("Leave now"'s own receiver and kind of wake-up), and looks at each ride's live departure from its stop (as
 * "Leave now" does) and, for a train, what NS says (cancelled, shorter, ends early: `TrainNotice`); a change is too
 * tight by the change rules' own room (`ChangeGuide.need`, `ChangeFloor.floor`). One plain notification on the "School
 * alarm news" channel (the normal sound, never loud) when something is wrong, under "Leave now"'s own switch and skip
 * rule (a day off, already on your way, a ride running); nothing when all is fine.
 */
object MorningCheckStore {
    const val ACTION = "nl.haltewekker.school.MORNING_CHECK"
    private const val KEY = "morning.check"
    private const val TAG = "morning-check"
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    @Serializable
    data class Armed(val day: String, val leave: Double, val trip: DoorTrip, val done: Boolean = false)

    private fun store(c: Context) = (c.applicationContext as App).store

    fun load(c: Context): Armed? = store(c).getString(KEY)?.let { try { json.decodeFromString(Armed.serializer(), it) } catch (_: Exception) { null } }
    private fun save(c: Context, a: Armed?) = store(c).putString(KEY, a?.let { json.encodeToString(Armed.serializer(), it) })

    private fun pi(c: Context): PendingIntent = PendingIntent.getBroadcast(c, 4991, Intent(c, LeaveReceiver::class.java).setAction(ACTION),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    /** The school alarm's trip for `day`, leaving at `leave` ("Leave now"'s time). A day already checked stays checked. */
    fun arm(c: Context, day: String, trip: DoorTrip, leave: Double) {
        val old = load(c)
        val done = old != null && old.day == day && old.done
        val a = Armed(day, leave, trip, done)
        save(c, a)
        if (!done) schedule(c, a)
    }

    /** After a restart: set again. */
    fun rearm(c: Context) { load(c)?.takeIf { !it.done }?.let { schedule(c, it) } }

    private fun schedule(c: Context, a: Armed) {
        val at = a.leave - 25 * 60
        if (at <= Iso.now() - MorningCheck.WINDOW_START) return
        val am = c.getSystemService(AlarmManager::class.java) ?: return
        val ms = (max(at, Iso.now() + 5) * 1000).toLong()
        try {
            if (WakeAlarm.exactAllowed(c)) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, pi(c))
            else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, pi(c))
        } catch (_: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, pi(c))
        }
    }

    /** Woken, or a plan: look, if it's time (once a day). Never throws. */
    suspend fun tick(c: Context) {
        val a = load(c) ?: return
        val now = Iso.now()
        if (!MorningCheck.due(now, a.leave, a.done)) return
        if (!LeaveNow.on(c) || SchoolAlarm.leaveNowSkips(c, a.day, a.leave)) return
        save(c, a.copy(done = true))                     // once, whatever the answer
        FieldLog.init(c)
        val rides = try { live(c, a.trip) } catch (_: Exception) { return }
        if (rides.none { it.dep != null || it.cancelled }) { FieldLog.ride("morning check · ${a.day}: no live times"); return }
        val bad = a.trip.rides.zip(rides).filter { (_, m) -> m.cancelled || m.cut == "yes" }.map { it.first.tripId }.toSet()
        val instead = if (bad.isEmpty()) null else try { another(c, bad) } catch (_: Exception) { null }
        val w = MorningCheck.decide(rides, instead) { Fmt.time(it) }
        if (w == null) { FieldLog.ride("morning check · ${a.day}: all fine"); return }
        if (SchoolAlarm.leaveNowSkips(c, a.day, a.leave)) return
        Notifications.school(c, "$TAG-${a.day}", w.title, MorningCheck.body(w))
        FieldLog.ride("morning check · ${a.day}: ${w.title}")
    }

    /** The trip's rides with their live state now. */
    private suspend fun live(c: Context, t: DoorTrip): List<MorningCheck.Ride> {
        HabitStore.load(c)
        val told = LeaveNow.load(c)?.toldCancelled ?: false
        return t.rides.mapIndexed { i, r ->
            var m = MorningCheck.Ride(if (r.isTrain) nl.haltewekker.data.LineLabel.trainLabel(r.line) else r.line, r.isTrain, r.fromStop, r.toStop,
                r.scheduledDeparture, null, r.scheduledArrival)
            if (i > 0) m = m.copy(need = need(t, i))
            val board = if (r.fromId.isEmpty()) emptyList() else try { Transit.board(listOf(r.fromId), 40) } catch (_: Exception) { emptyList() }
            board.firstOrNull { it.tripId == r.tripId }?.let { d -> m = m.copy(dep = if (d.live) d.time else null, cancelled = d.cancelled) }
            if (r.isTrain) TrainNoticeStore.code(c, r)?.let { code ->
                TrainNoticeStore.board(code)
                val notes = TrainNoticeStore.notices(TrainNoticeStore.rows.value, code, r.num, r.scheduledDeparture)
                if (notes.any { it.kind == TrainNotice.Kind.CANCELLED }) m = m.copy(cancelled = true)
                m = m.copy(shorter = notes.any { it.kind == TrainNotice.Kind.SHORTER })
                TrainNotice.early(notes)?.station?.let { st ->
                    val cut = TrainNotice.cut(st, r.toStop, TrainNoticeStore.stopsOf(r.tripId), r.fromStop)
                    if (cut != TrainNotice.Cut.NO) m = m.copy(endsAt = st, cut = cut.key)
                }
            }
            // the first ride's cancellation "Leave now" has already told, with the next one
            if (i == 0 && told) m = m.copy(cancelled = false)
            m
        }
    }

    /** The room the change onto ride `i` needs, by the change rules: the walk or your own change time, and from a bus to a
     *  train 5 minutes unless your own days of it say less. */
    private fun need(t: DoorTrip, i: Int): Double {
        val a: Ride = t.rides[i - 1]; val b: Ride = t.rides[i]
        val (made, days) = HabitStore.changeTally(t, i)
        val floor = ChangeFloor.floor(a.isTrain, b.isTrain, made, days)
        return max(ChangeGuide.need(b.walkBefore, Habits.changeMinutes(HabitStore.book.value)), floor)
    }

    /** Another way to school now, without the cancelled or cut-short rides: its first ride. */
    private suspend fun another(c: Context, bad: Set<String>): MorningCheck.Instead? {
        val p = store(c).profile.value
        val home = p.home ?: return null
        val school = p.school ?: return null
        val now = Iso.now()
        val trips = Transit.plan(home.planId, school.planId, now, count = 6, maxTransfers = 4)
        val best = trips.filter { t -> t.rides.first().departure >= now + t.rides.first().walkBefore * 60 && t.rides.none { it.tripId in bad || it.cancelled } }
            .minByOrNull { it.end } ?: return null
        val f = best.rides.first()
        return MorningCheck.Instead(if (f.isTrain) nl.haltewekker.data.LineLabel.trainLabel(f.line) else f.line, f.isTrain, f.departure)
    }
}
