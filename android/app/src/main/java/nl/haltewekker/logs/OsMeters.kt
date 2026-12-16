package nl.haltewekker.logs

import android.content.Context
import android.os.health.HealthStats
import android.os.health.PackageHealthStats
import android.os.health.SystemHealthManager
import android.os.health.UidHealthStats

/**
 * (0.23.0, power P1 M7) The phone's own meters for this app, as Android keeps them (`SystemHealthManager
 * .takeMyUidSnapshot`: only this app's own numbers, no permission needed): its GPS time, mobile radio time, CPU, audio,
 * time in the background and as a foreground service, wake locks, wake-up alarms, jobs and mobile bytes. They run since
 * the phone last reset its battery stats (mostly a charge), so the log keeps what's new between two readings
 * (`PowerReport.osDelta`). It only reads: it changes nothing. Read off the main thread (`BatteryLogStore`).
 */
object OsMeters {
    /**
     * The keys of `PowerReport.osKeys` from the raw readings (`raw`: milliseconds for a time, else a count or bytes): in
     * seconds, counts and bytes. A key not given, or not a number of 0 or more, is left out.
     */
    fun reading(raw: Map<String, Double>): Map<String, Double> {
        val out = HashMap<String, Double>()
        for (k in PowerReport.osKeys) {
            val v = raw[k.key]?.takeIf { it.isFinite() && it >= 0 } ?: continue
            out[k.key] = if (k.unit == PowerReport.OsUnit.SECONDS) v / 1000 else v
        }
        return out
    }

    /** The meters now (empty when the phone gives none). Never throws. */
    fun read(c: Context): Map<String, Double> = try {
        val s = c.getSystemService(SystemHealthManager::class.java)?.takeMyUidSnapshot()
        if (s == null) emptyMap() else reading(raw(s))
    } catch (_: Throwable) { emptyMap() }

    /**
     * One meter from Android's own keys (their sum), and what to divide that by for milliseconds (a time) or nothing to
     * divide (a count, bytes). Android keeps each time in milliseconds except the mobile radio's: its own writer
     * (`HealthStatsBatteryStatsWriter`) passes that one on in microseconds.
     */
    internal class Source(val key: String, val per: Double, vararg val ids: Int)

    internal val sources = listOf(
        Source("gps", 1.0, UidHealthStats.TIMER_GPS_SENSOR),
        Source("radio", 1000.0, UidHealthStats.TIMER_MOBILE_RADIO_ACTIVE),
        Source("cpu", 1.0, UidHealthStats.MEASUREMENT_USER_CPU_TIME_MS, UidHealthStats.MEASUREMENT_SYSTEM_CPU_TIME_MS),
        Source("audio", 1.0, UidHealthStats.TIMER_AUDIO),
        Source("background", 1.0, UidHealthStats.TIMER_PROCESS_STATE_BACKGROUND_MS),
        Source("fgService", 1.0, UidHealthStats.TIMER_PROCESS_STATE_FOREGROUND_SERVICE_MS),
        Source("cellular", 1.0, UidHealthStats.MEASUREMENT_MOBILE_RX_BYTES, UidHealthStats.MEASUREMENT_MOBILE_TX_BYTES),
    )

    /** The raw readings (`reading`'s input: milliseconds for a time) from `one`, Android's value of one key (null: not given). */
    internal fun rawOf(one: (Int) -> Double?): Map<String, Double> {
        val out = HashMap<String, Double>()
        for (src in sources) {
            val vs = src.ids.toList().mapNotNull { one(it) }
            if (vs.isNotEmpty()) out[src.key] = vs.sum() / src.per
        }
        return out
    }

    private fun raw(s: HealthStats): Map<String, Double> {
        val out = HashMap(rawOf { key ->
            try {
                when {
                    s.hasTimer(key) -> s.getTimerTime(key).toDouble()
                    s.hasMeasurement(key) -> s.getMeasurement(key).toDouble()
                    else -> null
                }
            } catch (_: Throwable) { null }
        })
        try {
            if (s.hasTimers(UidHealthStats.TIMERS_WAKELOCKS_PARTIAL))
                out["wakelock"] = s.getTimers(UidHealthStats.TIMERS_WAKELOCKS_PARTIAL).values.sumOf { it.time }.toDouble()
        } catch (_: Throwable) {}
        try {
            if (s.hasTimers(UidHealthStats.TIMERS_JOBS)) out["jobs"] = s.getTimers(UidHealthStats.TIMERS_JOBS).values.sumOf { it.count }.toDouble()
        } catch (_: Throwable) {}
        try {
            if (s.hasStats(UidHealthStats.STATS_PACKAGES)) {
                var n = 0L
                var any = false
                for (p in s.getStats(UidHealthStats.STATS_PACKAGES).values) {
                    if (!p.hasMeasurements(PackageHealthStats.MEASUREMENTS_WAKEUP_ALARMS_COUNT)) continue
                    any = true
                    n += p.getMeasurements(PackageHealthStats.MEASUREMENTS_WAKEUP_ALARMS_COUNT).values.sum()
                }
                if (any) out["alarms"] = n.toDouble()
            }
        } catch (_: Throwable) {}
        return out
    }
}
