package nl.haltewekker.work

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.CalendarContract
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import nl.haltewekker.App
import nl.haltewekker.auto.Regions
import nl.haltewekker.core.Iso
import nl.haltewekker.ride.Notifications
import nl.haltewekker.school.Calendars
import nl.haltewekker.school.Replan
import nl.haltewekker.school.SchoolAlarm
import nl.haltewekker.school.ScheduleSource
import java.util.concurrent.TimeUnit

/**
 * The background work (iOS BGTask), all with WorkManager and inside Android's battery rules: the school week planned
 * about every hour while the school alarm is on (P3: every 6 hours while no class is within 42 hours and no calendar link is set, `pace`)
 * (with a network; near days get live times, far ones are only looked at
 * every few hours, `SchoolPlan.due`), once more about 75 minutes before the next alarm (the morning's live times), and
 * when the calendar changes (a content trigger, a burst of changes settled first). Nothing runs with the alarm off.
 */
object Works {
    private const val PERIODIC = "school-plan"
    private const val EARLY = "school-early"
    private const val CALENDAR = "school-calendar"
    private const val NOW = "school-now"

    private val online = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

    /** The background work set as the school alarm and its calendar want (true: done; false: WorkManager not there). */
    fun update(c: Context): Boolean {
        val wm = try { WorkManager.getInstance(c) } catch (_: Exception) { return false }
        SchoolAlarm.load(c)
        val on = SchoolAlarm.config.value.on
        if (!on) {
            wm.cancelUniqueWork(PERIODIC); wm.cancelUniqueWork(EARLY); wm.cancelUniqueWork(CALENDAR)
            return true
        }
        wm.enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.KEEP, planRequest(every(c)))
        if (watchesCalendar(c)) watchCalendar(c, ExistingWorkPolicy.KEEP)
        else wm.cancelUniqueWork(CALENDAR)
        return true
    }

    private fun watchesCalendar(c: Context): Boolean =
        (c.applicationContext as App).store.profile.value.schedule == ScheduleSource.CALENDARS && Calendars.granted(c)

    /** (0.23.3, power wave P4, PLAN 3.2) What [update] depends on, for a start's key (`ColdStart.workKey`): a change sets
     *  the work up again at the next start, as every start did before. */
    fun inputs(c: Context): String {
        SchoolAlarm.load(c)
        return "school=${SchoolAlarm.config.value.on},calendar=${watchesCalendar(c)}"
    }

    /** (0.23.2, power P3 2.5, and-net-L2) The school-plan job's pace now (s): what [pace] set last, else hourly. */
    private fun every(c: Context): Long =
        c.getSharedPreferences("works", Context.MODE_PRIVATE).getLong("plan.every", BackgroundPace.PLAN_EVERY.toLong())

    private fun planRequest(every: Long) = PeriodicWorkRequestBuilder<PlanWorker>(every, TimeUnit.SECONDS,
        if (every > BackgroundPace.PLAN_EVERY) 60L * 60 else 20L * 60, TimeUnit.SECONDS).setConstraints(online).build()

    /**
     * (0.23.2, power P3 2.5, and-net-L2) After each plan: the school-plan job hourly while the next class is at most 42
     * hours off or a calendar link is set (review fix: it is the link's only background read), else every 6 hours (`BackgroundPace.planEvery`: a day entering the near window, `SchoolPlan.SOON`, is
     * still planned on time; far days are looked at every 6 hours anyway, `SchoolPlan.FAR_AGAIN`). Changed only when the
     * pace changes (`UPDATE` keeps the job's last run). The alarm itself, [early], the calendar trigger and a restart are
     * as before.
     */
    fun pace(c: Context, classIn: Double?) {
        if (!SchoolAlarm.config.value.on) return
        // (review fix) hourly while a calendar link is set: this job is the only background read of it
        val linked = try { nl.haltewekker.school.CalLinkStore.has(c) } catch (_: Exception) { true }
        val want = BackgroundPace.planEvery(classIn, linked).toLong()
        val p = c.getSharedPreferences("works", Context.MODE_PRIVATE)
        if (p.getLong("plan.every", BackgroundPace.PLAN_EVERY.toLong()) == want) return
        val wm = try { WorkManager.getInstance(c) } catch (_: Exception) { return }
        p.edit().putLong("plan.every", want).apply()
        wm.enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.UPDATE, planRequest(want))
        nl.haltewekker.logs.FieldLog.init(c)
        nl.haltewekker.logs.FieldLog.ride("school plan · every ${if (want > BackgroundPace.PLAN_EVERY) "6 hours (no class within 42 h, no calendar link)" else "hour"}")
    }

    /** Waits for a change to the phone's calendars (a sync), then plans: re-armed after each run. */
    fun watchCalendar(c: Context, policy: ExistingWorkPolicy) {
        val k = Constraints.Builder()
            .addContentUriTrigger(CalendarContract.CONTENT_URI, true)
            .setTriggerContentUpdateDelay(5, TimeUnit.SECONDS)
            .setTriggerContentMaxDelay(2, TimeUnit.MINUTES)
            .build()
        WorkManager.getInstance(c).enqueueUniqueWork(CALENDAR, policy,
            OneTimeWorkRequestBuilder<CalendarWorker>().setConstraints(k).build())
    }

    /** Once more shortly before the alarm, for the morning's live times (null: none). */
    fun early(c: Context, alarmAt: Double?) {
        val wm = try { WorkManager.getInstance(c) } catch (_: Exception) { return }
        val delay = alarmAt?.let { it - 75 * 60 - Iso.now() }
        if (delay == null || delay < 0) { wm.cancelUniqueWork(EARLY); return }
        wm.enqueueUniqueWork(EARLY, ExistingWorkPolicy.REPLACE, OneTimeWorkRequestBuilder<PlanWorker>()
            .setInitialDelay(delay.toLong(), TimeUnit.SECONDS).setConstraints(online).setInputData(workDataOf("force" to true)).build())
    }

    /** Plan as soon as there's a network (after a restart, a restore). (0.23.2, power P3 2.6) `force` false (a small clock
     *  change): the days that changed only (`SchoolPlan.due`), at once. */
    fun soon(c: Context, force: Boolean = true) {
        val wm = try { WorkManager.getInstance(c) } catch (_: Exception) { return }
        wm.enqueueUniqueWork(NOW, ExistingWorkPolicy.REPLACE, OneTimeWorkRequestBuilder<PlanWorker>().setConstraints(online)
            .setInputData(workDataOf("force" to force, "immediate" to true)).build())
    }

    /** (0.23.2, power P3 2.6) The wall clock against the phone's own running clock (wall − elapsed, s). */
    private fun clockOffset(): Double = System.currentTimeMillis() / 1000.0 - android.os.SystemClock.elapsedRealtime() / 1000.0

    /** Kept after a restart, each clock change and each plan, so the next clock change can tell how far it moved. */
    fun keepClock(c: Context) {
        c.getSharedPreferences("works", Context.MODE_PRIVATE).edit().putLong("clock.offset", (clockOffset() * 1000).toLong()).apply()
    }

    /** How far the wall clock moved since [keepClock] (s); null: none kept (a clock change then plans every day again). */
    fun clockJump(c: Context): Double? {
        val p = c.getSharedPreferences("works", Context.MODE_PRIVATE)
        val kept = if (p.contains("clock.offset")) p.getLong("clock.offset", 0L) / 1000.0 else null
        return nl.haltewekker.school.Replan.jump(kept, clockOffset())
    }
}

class PlanWorker(c: Context, p: WorkerParameters) : CoroutineWorker(c, p) {
    override suspend fun doWork(): Result {
        nl.haltewekker.logs.BatteryLogStore.wake("refresh")      // (0.23.0, power P1 M4) counted only
        try {
            Notifications.sweep(applicationContext)
            Works.keepClock(applicationContext)
            // (0.21.5) the calendar links first (at most every 30 minutes). (0.23.2, power P3 2.6, and-net-L1) a changed one
            // plans at once, the days that changed only (`Replan.forces(LINK)`: a moved or cancelled first class is a
            // changed day, `SchoolPlan.due`); forced: 75 minutes before the alarm and after a restart (`Works.early`, `soon`)
            val links = nl.haltewekker.school.CalLinkStore.refresh(applicationContext)
            val force = inputData.getBoolean("force", false) || (links && nl.haltewekker.school.Replan.forces(nl.haltewekker.school.Replan.Cause.LINK, null))
            SchoolAlarm.refresh(applicationContext, force = force, immediate = links || inputData.getBoolean("immediate", false))
            return Result.success()
        } finally { nl.haltewekker.logs.BatteryLogStore.flushNow() }
    }
}

class CalendarWorker(c: Context, p: WorkerParameters) : CoroutineWorker(c, p) {
    override suspend fun doWork(): Result {
        nl.haltewekker.logs.BatteryLogStore.wake("calendar")     // (0.23.0, power P1 M4) counted only
        try {
            // (0.23.2, power P3 2.6, and-net-L17) a calendar change plans at once, the days that changed only: a moved
            // first class or be-there time is planned again, a cancelled one's alarm goes first (`SchoolPlan.plan`)
            try {
                SchoolAlarm.refresh(applicationContext, force = nl.haltewekker.school.Replan.forces(nl.haltewekker.school.Replan.Cause.CALENDAR, null), immediate = true)
            } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) {
                // (0.23.3, power P4 review fix) a plan that threw still watches the calendar again: a light start
                // (`App.setUpOnce`) no longer sets the watch again at every start, so it would stay off up to a day
                rearm()
                throw e
            }
            rearm()
            return Result.success()
        } finally { nl.haltewekker.logs.BatteryLogStore.flushNow() }
    }

    /** The calendar watched again for its next change (one run per change; while the school alarm is on). */
    private fun rearm() {
        if (SchoolAlarm.config.value.on) Works.watchCalendar(applicationContext, ExistingWorkPolicy.APPEND_OR_REPLACE)
    }
}

/** After a restart (Android forgets alarms and proximity alerts then), an update, or a clock change: set them again. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> {
                // (0.23.2, power P3 2.6, miss-L2) every day planned again after a restart, an update, a time zone change
                // or a clock change of more than 10 minutes (`Replan.forces`); a small one (the phone's own time sync)
                // plans the days that changed only. The alarms are set again as before, whatever the cause
                val cause = when (intent.action) {
                    Intent.ACTION_BOOT_COMPLETED -> Replan.Cause.BOOT
                    Intent.ACTION_MY_PACKAGE_REPLACED -> Replan.Cause.UPDATE
                    Intent.ACTION_TIMEZONE_CHANGED -> Replan.Cause.TIMEZONE
                    else -> Replan.Cause.CLOCK
                }
                val jump = if (cause == Replan.Cause.CLOCK) Works.clockJump(context) else null
                Works.keepClock(context)
                SchoolAlarm.rearm(context)
                Regions.update(context)
                Works.update(context)
                if (SchoolAlarm.config.value.on) Works.soon(context, force = Replan.forces(cause, jump))
                // (0.23.0, power P1 M4) counted after, only: a restart or an update, or a clock or time zone change
                val restart = intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
                nl.haltewekker.logs.BatteryLogStore.wake(if (restart) "boot" else "clock", soon = true)
            }
        }
    }
}
