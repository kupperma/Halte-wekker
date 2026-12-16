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
import kotlinx.coroutines.launch
import nl.haltewekker.App
import nl.haltewekker.R
import nl.haltewekker.data.Transit
import nl.haltewekker.school.LeaveNow
import nl.haltewekker.school.Timetable
import nl.haltewekker.ui.MainActivity
import nl.haltewekker.ui.screens.WearInk
import nl.haltewekker.weather.WearDay
import nl.haltewekker.weather.WearForecast
import nl.haltewekker.weather.WearTrip
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * (0.10.24, iOS 0.43.3 `WearWidget.swift`, design Wear2Widgets small) "What to wear" on the home screen: the leave
 * time of your next ride, the temperature when you leave, its feels, and up to four things to take (the same list as
 * the app's sentence). (0.19.x) Now first: the ride, the docked trip or a planned one leaving within 2 h, as What to
 * wear finds it; else from your Home and School and the planner, with its own Open-Meteo answer at both ends; after
 * 19:00 tomorrow morning's ride. Asked again every 30 minutes by an inexact AlarmManager broadcast to itself (no
 * WorkManager, no Play services, nothing while no widget is placed). Tap: What to wear. (Android has no lock-screen
 * widgets: the round and wide ones are iOS only.)
 */
class WearWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        nl.haltewekker.logs.BatteryLogStore.wake("widget")      // (0.23.0, power P1 M4) counted only
        val p = goAsync()
        NextLeaveStore.scope.launch { try { safeRefresh(context) } finally { p.finish() } }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_TICK) {
            nl.haltewekker.logs.BatteryLogStore.wake("widget")
            val p = goAsync()
            NextLeaveStore.scope.launch { try { safeRefresh(context) } finally { p.finish() } }
            return
        }
        super.onReceive(context, intent)
    }

    override fun onDisabled(context: Context) {
        context.getSystemService(AlarmManager::class.java)?.cancel(WearWidgetStore.tick(context))
    }

    companion object {
        const val ACTION_TICK = "nl.haltewekker.widget.WEAR_TICK"
        /** (0.19.x) A ride or a docked trip came or went: Now (or not) on the widget at once. */
        fun updateAll(context: Context) { NextLeaveStore.scope.launch { safeRefresh(context) } }

        /** (0.21.7) A throw while building shows "Open Haltewekker", never the launcher's "Can't load widget". */
        suspend fun safeRefresh(context: Context) =
            WidgetSafe.guard(context, "Wear", { AppWidgetManager.getInstance(context).getAppWidgetIds(ComponentName(context, WearWidget::class.java)) }) { WearWidgetStore.refresh(context) }
    }
}

object WearWidgetStore {
    private val hm = SimpleDateFormat("HH:mm", Locale.UK)
    private val dayName = SimpleDateFormat("EEE", Locale.UK)

    fun tick(c: Context): PendingIntent = PendingIntent.getBroadcast(c, 5910,
        Intent(c, WearWidget::class.java).setAction(WearWidget.ACTION_TICK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    /** Opens What to wear in the app. */
    fun open(c: Context, code: Int = 5911): PendingIntent = PendingIntent.getActivity(c, code,
        Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra(MainActivity.EXTRA_SCREEN, MainActivity.SCREEN_WEAR), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private val keepJson = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }
    private val keepSer = kotlinx.serialization.builtins.ListSerializer(LeaveCore.Option.serializer())
    private fun keepPrefs(c: Context) = c.getSharedPreferences("wear", Context.MODE_PRIVATE)

    /** (0.23.1, power P2 and-ui-L3) The evening's plan for tomorrow morning, kept [PowerKeep.TOMORROW_PLAN] (null: none or older). */
    private fun tomorrowKept(c: Context, key: String, now: Double): List<LeaveCore.Option>? {
        val p = keepPrefs(c)
        if (p.getString("plan.key", null) != key) return null
        val at = p.getString("plan.at", null)?.toDoubleOrNull()
        if (!nl.haltewekker.core.PowerKeep.fresh(at?.let { now - it }, nl.haltewekker.core.PowerKeep.TOMORROW_PLAN)) return null
        return p.getString("plan.opts", null)?.let { try { keepJson.decodeFromString(keepSer, it) } catch (_: Exception) { null } }?.takeIf { it.isNotEmpty() }
    }

    private fun keepTomorrow(c: Context, key: String, opts: List<LeaveCore.Option>, now: Double) {
        try { keepPrefs(c).edit().putString("plan.key", key).putString("plan.opts", keepJson.encodeToString(keepSer, opts)).putString("plan.at", now.toString()).apply() } catch (_: Exception) {}
    }

    suspend fun refresh(c: Context) {
        val m = AppWidgetManager.getInstance(c)
        val ids = m.getAppWidgetIds(ComponentName(c, WearWidget::class.java))
        if (ids.isEmpty()) return
        val prof = (c.applicationContext as App).store.profile.value
        val home = prof.home; val school = prof.school
        val now = System.currentTimeMillis() / 1000.0
        val v = RemoteViews(c.packageName, R.layout.widget_wear)
        v.setOnClickPendingIntent(R.id.wear_root, open(c))
        if (home == null || school == null) {
            v.setTextViewText(R.id.wear_lead, "What to wear")
            v.setTextViewText(R.id.wear_temp, "")
            v.setViewVisibility(R.id.wear_temp, View.GONE)    // (0.21.7) else the empty 44 sp line hides the note at 2×1
            v.setTextViewText(R.id.wear_feels, "Set your Home and School in the app.")
            ids.forEach { m.updateAppWidget(it, v) }
            return
        }
        val z = Instant.ofEpochMilli((now * 1000).toLong()).atZone(Timetable.amsterdam)
        val minute = z.hour * 60 + z.minute
        // (0.19.x) Now first: the ride, the docked trip or a planned one leaving within 2 h (`WearStore.current`, as the
        // What to wear screen); else the commute leg of now, after 19:00 tomorrow morning's ride (as before)
        val cur = try { nl.haltewekker.weather.WearStore.current(c, now) } catch (_: Exception) { null }
        val tomorrow = cur == null && minute >= WearDay.EVENING
        val out = cur?.let { !it.toHome } ?: (tomorrow || LeaveCore.toSchool(minute, LeaveCore.SWITCH_HOUR * 60))
        val fromPoint = cur?.trip?.first?.from ?: (if (out) home else school).point
        val toPoint = cur?.trip?.last?.to ?: (if (out) school else home).point
        var leave: Double? = null
        var arrive: Double? = null
        val at: Double
        if (cur != null) {
            at = max(now, cur.trip.start)
            leave = cur.trip.start; arrive = cur.trip.end
        } else {
            val from = if (out) home else school
            val to = if (out) school else home
            at = if (tomorrow) z.toLocalDate().plusDays(1).atTime(7, 0).atZone(Timetable.amsterdam).toEpochSecond().toDouble() else now
            val b = LeaveNow.buffer(c)
            // (0.23.1, power P2 and-net-L6 / and-ui-L3) now: Next leave's kept options for this way while they're good;
            // tomorrow morning's: the evening's plan kept 2.5 hours (it barely changes); else asked, as before
            val key = "${from.planId}>${to.planId}"
            val dayKey = if (tomorrow) "$key@${z.toLocalDate().plusDays(1)}" else null
            val opts = (if (dayKey != null) tomorrowKept(c, dayKey, now) else NextLeaveStore.kept(c, key, now)) ?: run {
                val trips = try { Transit.plan(from.planId, to.planId, at, count = 4, maxTransfers = 4, detailed = false) } catch (_: Exception) { emptyList() }
                trips.map { t ->
                    val f = t.first
                    LeaveCore.Option(f.line, f.isTrain, f.fromStop, f.departure, f.scheduledDeparture, t.end, f.live, f.cancelled,
                        max(0, ((f.departure - t.start) / 60).roundToInt()), f.tripId, f.fromId)
                }.sortedBy { it.departure }.also { if (dayKey != null && it.isNotEmpty()) keepTomorrow(c, dayKey, it, now) }
            }
            val pick = LeaveCore.pick(opts, at, b, null)
            leave = pick?.let { LeaveCore.leaveAt(it, b) }
            arrive = pick?.arrival
        }
        val a = WearForecast.series(c, fromPoint).hours
        val d = WearForecast.series(c, toPoint).hours
        val line = WearForecast.line(a, d, if (cur != null) at else (leave ?: at), arrive ?: ((leave ?: at) + 3600))
        val lead = when {
            cur != null && cur.trip.start >= now -> "Now · ${hm.format(Date((cur.trip.start * 1000).toLong()))}"
            cur != null -> "Now"
            leave == null -> if (tomorrow) "Tomorrow" else "Now"
            tomorrow -> "${dayName.format(Date((leave * 1000).toLong()))} ${hm.format(Date((leave * 1000).toLong()))}"
            else -> "Leave ${hm.format(Date((leave * 1000).toLong()))}"
        }
        v.setTextViewText(R.id.wear_lead, lead)
        if (line == null) {
            v.setTextViewText(R.id.wear_temp, "")
            v.setViewVisibility(R.id.wear_temp, View.GONE)
            v.setTextViewText(R.id.wear_feels, "No forecast just now")
        } else {
            v.setViewVisibility(R.id.wear_temp, View.VISIBLE)
            v.setTextViewText(R.id.wear_temp, WearTrip.deg(line.start.temp))
            v.setTextViewText(R.id.wear_feels, "feels ${WearTrip.deg(line.start.feels)}")
            v.setTextColor(R.id.wear_feels, c.getColor(if (line.tone == WearTrip.Tone.COLD) R.color.widget_cold else R.color.widget_text))
            v.setImageViewResource(R.id.wear_sky, WearInk.icon(nl.haltewekker.weather.WearStore.skyIcon(line.start)))
            val slots = listOf(R.id.wear_i0, R.id.wear_i1, R.id.wear_i2, R.id.wear_i3)
            slots.forEachIndexed { i, id ->
                val it = line.items.getOrNull(i)
                if (it == null) v.setViewVisibility(id, View.GONE) else {
                    v.setViewVisibility(id, View.VISIBLE)
                    v.setImageViewResource(id, WearInk.item(it))
                }
            }
            v.setContentDescription(R.id.wear_root, "$lead. ${WearTrip.deg(line.start.temp)}, feels ${WearTrip.deg(line.start.feels)}. Wear: ${line.sentence}")
        }
        ids.forEach { m.updateAppWidget(it, v) }
        // ask again in half an hour, or just after the leave time
        var next = now + 30 * 60
        val l0 = leave
        if (l0 != null && l0 > now && l0 + 60 < next) next = l0 + 60
        val am = c.getSystemService(AlarmManager::class.java) ?: return
        try { am.setWindow(AlarmManager.RTC, (next * 1000).toLong(), 60_000L, tick(c)) } catch (_: Exception) {}
    }
}
