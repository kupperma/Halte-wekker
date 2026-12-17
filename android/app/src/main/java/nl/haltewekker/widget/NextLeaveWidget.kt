package nl.haltewekker.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import nl.haltewekker.App
import nl.haltewekker.R
import nl.haltewekker.data.Transit
import nl.haltewekker.school.LeaveNow
import nl.haltewekker.school.ManualWeek
import nl.haltewekker.school.SchoolAlarm
import nl.haltewekker.school.Timetable
import nl.haltewekker.ui.MainActivity
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * (0.10.14, iOS 0.42.18 `LeaveWidget.swift`) "Next leave" on the home screen: when to walk out the door for the next
 * ride of your commute (to school in the morning, by the school alarm's be-there time when there's one today; home
 * from 12:00), its line, departure, arrival and live delay; once its leave time has gone, the next one. From your Home
 * and School (the app's own: the widget is part of the app) and the planner (`Transit.plan`), asked again every 12
 * minutes (P3: rarer while the leave is far and at night, `WidgetPace`) and redrawn each minute (P3: not while its words
 * can't change) and just after each leave time, by an inexact AlarmManager broadcast to itself: no
 * WorkManager, no Play services, nothing while no widget is placed. Tap: the app.
 * (travel S6b, SPEC 3.6) While a trip is docked: that trip, by the core's one leave clock (`DockWidget`), instead.
 */
class NextLeaveWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        nl.haltewekker.logs.BatteryLogStore.wake("widget")      // (0.23.0, power P1 M4) counted only
        val p = goAsync()
        NextLeaveStore.scope.launch { try { safeRefresh(context, force = false) } finally { p.finish() } }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_TICK) {
            nl.haltewekker.logs.BatteryLogStore.wake("widget")
            val p = goAsync()
            NextLeaveStore.scope.launch { try { safeRefresh(context, force = false) } finally { p.finish() } }
            return
        }
        super.onReceive(context, intent)
    }

    override fun onDisabled(context: Context) { NextLeaveStore.stop(context) }

    companion object {
        const val ACTION_TICK = "nl.haltewekker.widget.LEAVE_TICK"

        fun updateAll(context: Context) { NextLeaveStore.scope.launch { safeRefresh(context, force = true) } }

        /** (travel S6b) Drawn again from what it keeps (the docked entry changed, `DockWidget`): no new ask. */
        fun redraw(context: Context) { NextLeaveStore.scope.launch { safeRefresh(context, force = false) } }

        /** (0.21.7) A throw while building shows "Open Haltewekker", never the launcher's "Can't load widget". */
        suspend fun safeRefresh(context: Context, force: Boolean) =
            WidgetSafe.guard(context, "NextLeave", { AppWidgetManager.getInstance(context).getAppWidgetIds(ComponentName(context, NextLeaveWidget::class.java)) }) { NextLeaveStore.refresh(context, force) }
    }
}

object NextLeaveStore {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val json = Json { ignoreUnknownKeys = true }
    private val ser = ListSerializer(LeaveCore.Option.serializer())
    private fun prefs(c: Context) = c.getSharedPreferences("widgets", Context.MODE_PRIVATE)
    private val hm = SimpleDateFormat("HH:mm", Locale.UK)
    private fun hhmm(t: Double) = hm.format(Date((t * 1000).toLong()))
    private fun now() = System.currentTimeMillis() / 1000.0

    private fun ids(c: Context): IntArray = AppWidgetManager.getInstance(c).getAppWidgetIds(ComponentName(c, NextLeaveWidget::class.java))

    private fun tick(c: Context) = PendingIntent.getBroadcast(c, 5900,
        Intent(c, NextLeaveWidget::class.java).setAction(NextLeaveWidget.ACTION_TICK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun stop(c: Context) {
        c.getSystemService(AlarmManager::class.java)?.cancel(tick(c))
        prefs(c).edit().remove("leave.opts").remove("leave.key").remove("leave.reload").apply()
    }

    /**
     * (0.23.1, power P2 and-net-L6) Next leave's kept options for `key` ("from>to") while its own reload hasn't come
     * (null: none, another way, or due): What to wear's widget draws from them instead of asking the planner itself.
     */
    fun kept(c: Context, key: String, now: Double): List<LeaveCore.Option>? {
        val p = prefs(c)
        if (p.getString("leave.key", null) != key || now >= p.getFloat("leave.reload", 0f).toDouble() - 5) return null
        return p.getString("leave.opts", null)?.let { try { json.decodeFromString(ser, it) } catch (_: Exception) { null } }?.takeIf { it.isNotEmpty() }
    }

    /** Draws every Next leave widget now: from the kept answer while it's still good, else asked again. */
    suspend fun refresh(c: Context, force: Boolean) {
        val ids = ids(c)
        if (ids.isEmpty()) return
        val m = AppWidgetManager.getInstance(c)
        val app = c.applicationContext as App
        val prof = app.store.profile.value
        val home = prof.home; val school = prof.school
        val now = now()
        // (travel S6b, SPEC 3.6, INV-27) a docked trip: the core's one leave clock for it (`DockWidget`), not a plan of its own
        DockWidget.read(c, now)?.let { e ->
            ids.forEach { m.updateAppWidget(it, docked(c, e, now)) }
            val next = minOf((Math.floor(now / 60) + 1) * 60 + 1, e.departure + 1)
            val am = c.getSystemService(AlarmManager::class.java) ?: return
            try { am.setWindow(AlarmManager.RTC, (next * 1000).toLong(), 30_000L, tick(c)) } catch (_: Exception) {}
            return
        }
        if (home == null || school == null) {
            ids.forEach { m.updateAppWidget(it, empty(c, "Next leave", "Set your Home and School in the app.")) }
            return
        }
        val z = Instant.ofEpochMilli((now * 1000).toLong()).atZone(Timetable.amsterdam)
        val out = LeaveCore.toSchool(z.hour * 60 + z.minute, LeaveCore.SWITCH_HOUR * 60)
        val from = if (out) home else school
        val to = if (out) school else home
        val key = "${from.planId}>${to.planId}"
        // to school: by today's be-there time, when the school alarm has one
        SchoolAlarm.load(c)
        val today = ManualWeek.dayKey(now, Timetable.amsterdam)
        val beThere = if (out) SchoolAlarm.week.value.firstOrNull { it.day == today && it.beThere > now }?.beThere else null
        val p = prefs(c)
        var opts = if (p.getString("leave.key", null) == key) p.getString("leave.opts", null)?.let { try { json.decodeFromString(ser, it) } catch (_: Exception) { null } } else null
        val reload = p.getFloat("leave.reload", 0f).toDouble()
        var fresh = false
        if (force || opts == null || now >= reload - 5) {
            val trips = try { Transit.plan(from.planId, to.planId, now, count = 6, maxTransfers = 4, detailed = false) } catch (_: Exception) { emptyList() }
            if (trips.isNotEmpty()) {
                fresh = true
                opts = trips.map { t ->
                    val f = t.first
                    LeaveCore.Option(f.line, f.isTrain, f.fromStop, f.departure, f.scheduledDeparture, t.end, f.live, f.cancelled,
                        max(0, ((f.departure - t.start) / 60).roundToInt()), f.tripId, f.fromId)
                }.distinctBy { it.tripId + it.departure }.sortedBy { it.departure }
            }
        }
        val list = opts ?: emptyList()
        val b = LeaveNow.buffer(c)
        val pick = LeaveCore.pick(list, now, b, beThere)
        // (0.23.2, power P3 2.4, and-net-L5) asked again in 12 minutes while the picked leave is at most 90 minutes off,
        // else an hour before it (at most an hour by day, 2 hours at night; 10 minutes after a failed ask: `WidgetPace`);
        // (2.7) at most every 30 minutes with Battery Saver on and nothing docked or riding (`QuietExtras`)
        val nextReload = if (fresh || reload <= now) {
            val pace = WidgetPace.leave(pick?.let { LeaveCore.leaveAt(it, b) - now }, z.hour * 60 + z.minute, failed = !fresh)
            now + nl.haltewekker.core.QuietExtras.widgetReload(nl.haltewekker.ride.QuietNow.quiet(c, now), pace)
        } else reload
        // ask again at 12:00 when it turns round
        val turn = z.toLocalDate().atTime(LeaveCore.SWITCH_HOUR, 0).atZone(Timetable.amsterdam).toEpochSecond().toDouble()
        val until = if (turn > now && turn < nextReload) turn else nextReload
        p.edit().putString("leave.key", key).putString("leave.opts", json.encodeToString(ser, list)).putFloat("leave.reload", until.toFloat()).apply()
        val title = if (out) "To ${school.name}" else "Home"
        // (0.10.24) what to wear for it: the forecast where you set off and where you're going
        val wear = pick?.let { o ->
            val a = nl.haltewekker.weather.WearForecast.series(c, from.point).hours
            val d = nl.haltewekker.weather.WearForecast.series(c, to.point).hours
            nl.haltewekker.weather.WearForecast.line(a, d, LeaveCore.leaveAt(o, b), o.arrival)
        }
        val v = if (pick == null) empty(c, title, if (list.isEmpty()) "No answer from the planner just now." else "No ride found just now.")
            else views(c, title, pick, LeaveCore.after(pick, list), now, b, stale = !fresh && now >= reload - 5, wear = wear)
        ids.forEach { m.updateAppWidget(it, v) }
        // the next moment it changes: the next minute ("Leave in 5 min"), just after a leave time, or the refresh.
        // (0.23.2, power P3 2.4, and-ui-L1) While the pick's leave is an hour or more off its words can't change by the
        // minute ("Leave 08:12"): drawn again when it turns 60 minutes off (`WidgetPace.nextDraw`), and at midnight (the
        // way round can turn then)
        val change = LeaveCore.changes(list, now, b, until).drop(1).firstOrNull() ?: until
        val midnight = z.toLocalDate().plusDays(1).atStartOfDay(Timetable.amsterdam).toEpochSecond().toDouble()
        val next = minOf(WidgetPace.nextDraw(now, pick?.let { LeaveCore.leaveAt(it, b) }), change, until, midnight + 1)
        val am = c.getSystemService(AlarmManager::class.java) ?: return
        try { am.setWindow(AlarmManager.RTC, (next * 1000).toLong(), 30_000L, tick(c)) } catch (_: Exception) {}
    }

    private fun open(c: Context): PendingIntent = PendingIntent.getActivity(c, 5901,
        Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private fun empty(c: Context, title: String, note: String): RemoteViews {
        val v = RemoteViews(c.packageName, R.layout.widget_leave)
        v.setViewVisibility(R.id.leave_wear, View.GONE)
        v.setTextViewText(R.id.leave_title, title)
        v.setViewVisibility(R.id.leave_time, View.GONE)
        v.setViewVisibility(R.id.leave_words, View.GONE)
        v.setTextViewText(R.id.leave_ride, note)
        v.setTextViewText(R.id.leave_arrive, "")
        v.setOnClickPendingIntent(R.id.leave_root, open(c))
        return v
    }

    /**
     * (travel S6b, SPEC 3.6, 4.12, INV-27) The docked trip: its leave time and words by the core's one leave clock (the
     * frame's `leaveAt`, said as the dock says it, `TripDock.leaveWords`), its line, departure (live or not) and arrival.
     */
    private fun docked(c: Context, e: DockWidget.Entry, now: Double): RemoteViews {
        val v = RemoteViews(c.packageName, R.layout.widget_leave)
        v.setViewVisibility(R.id.leave_wear, View.GONE)
        v.setTextViewText(R.id.leave_title, e.title)
        v.setViewVisibility(R.id.leave_time, View.VISIBLE)
        v.setViewVisibility(R.id.leave_words, View.VISIBLE)
        v.setTextViewText(R.id.leave_time, hhmm(e.leaveAt))
        v.setTextViewText(R.id.leave_words, nl.haltewekker.travel.TripDock.leaveWords(e.leaveAt, now, hhmm(e.leaveAt)))
        val d = e.delay
        val delay = if (!e.live || d == null) "" else if (d > 0) "+$d min" else if (d < 0) "${-d} min early" else "On time"
        v.setTextViewText(R.id.leave_ride, "${e.what} · ${hhmm(e.departure)}" + if (delay.isNotEmpty()) " $delay" else "")
        v.setTextColor(R.id.leave_ride, c.getColor(if ((d ?: 0) >= 3) R.color.widget_warning else R.color.widget_text))
        v.setTextViewText(R.id.leave_arrive, "arrive ${hhmm(e.arrival)}")
        v.setOnClickPendingIntent(R.id.leave_root, open(c))
        return v
    }

    private fun views(c: Context, title: String, o: LeaveCore.Option, then: LeaveCore.Option?, now: Double, b: Int, stale: Boolean,
                      wear: nl.haltewekker.weather.WearForecast.Line? = null): RemoteViews {
        val v = RemoteViews(c.packageName, R.layout.widget_leave)
        v.setTextViewText(R.id.leave_title, title + if (stale) " · not refreshed" else "")
        v.setViewVisibility(R.id.leave_time, View.VISIBLE)
        v.setViewVisibility(R.id.leave_words, View.VISIBLE)
        v.setTextViewText(R.id.leave_time, hhmm(LeaveCore.leaveAt(o, b)))
        v.setTextViewText(R.id.leave_words, LeaveCore.leaveText(o, now, b, ::hhmm))
        val what = if (o.train) o.line else "Bus ${o.line}"
        val delay = LeaveCore.delayText(o)
        v.setTextViewText(R.id.leave_ride, "$what · ${hhmm(o.departure)}" + if (delay.isNotEmpty()) " $delay" else "")
        v.setTextColor(R.id.leave_ride, c.getColor(if (o.cancelled || o.delay >= 3) R.color.widget_warning else R.color.widget_text))
        v.setTextViewText(R.id.leave_arrive, "arrive ${hhmm(o.arrival)}" + (then?.let { " · then ${hhmm(it.departure)}" } ?: ""))
        v.setOnClickPendingIntent(R.id.leave_root, open(c))
        // (0.10.24, design Wear2Widgets) "Winter coat, scarf, gloves · 1°, feels −3°"; tap: What to wear
        if (wear != null && wear.items.isNotEmpty()) {
            v.setViewVisibility(R.id.leave_wear, View.VISIBLE)
            v.setTextViewText(R.id.leave_wear, "${wear.sentence} · ${nl.haltewekker.weather.WearTrip.deg(wear.start.temp)}, feels ${nl.haltewekker.weather.WearTrip.deg(wear.start.feels)}")
            v.setOnClickPendingIntent(R.id.leave_wear, WearWidgetStore.open(c, 5912))
        } else v.setViewVisibility(R.id.leave_wear, View.GONE)
        return v
    }
}
