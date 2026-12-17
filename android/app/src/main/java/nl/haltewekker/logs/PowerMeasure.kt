package nl.haltewekker.logs

import nl.haltewekker.ride.RideAccuracy
import nl.haltewekker.ride.RideGPS
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

// (0.23.0, power wave P1 "measure first", iOS 0.56.0 `PowerMeasure.swift`) What the battery and data log's new rows and
// shared lines say: what it asked for per kind, background wakes by reason, each watch's cost, lock-screen updates by
// cause, the phone's own meters, the day line and the ride line's new tail. The same words and numbers on both apps,
// checked against docs/power-vectors.json (`PowerMeasureTest`). It changes nothing about GPS, requests, timers, widgets,
// the ride notification or the alarm: it only reads the counts. Counts, kinds, sizes and durations only: no places, no
// coordinates, no ids, no clock times in the shared lines.

object PowerReport {
    data class Label(val key: String, val label: String)

    /** Why the app woke with no screen on (docs/power-vectors.json `wakeReasons`, in this order for ties). */
    val wakeReasons = listOf(
        Label("refresh", "background refresh"), Label("calendar", "calendar changes"), Label("friends", "Friends checks"),
        Label("widget", "widget reloads"), Label("alarm", "alarms"), Label("regionExit", "left a place"),
        Label("regionEnter", "reached a place"), Label("backstop", "ride backstop"), Label("boot", "restart or update"),
        Label("clock", "clock changes"), Label("launch", "started in the background"),
    )

    /** The watches the log keeps a cost for. */
    val watchKinds = listOf(Label(BEFORE_TRIP, "before a trip"), Label(LINE_WATCH, "line watch"), Label(AUTO_LOOK, "auto-start look"))
    const val BEFORE_TRIP = "beforeTrip"
    const val LINE_WATCH = "lineWatch"
    const val AUTO_LOOK = "autoLook"

    /** Why a lock-screen update went (Android: the ride notification; `ActivityCadence.Change`). */
    val updateCauses = listOf(Label("say", "status"), Label("meaningful", "times and stops"), Label("look", "distance only"), Label("stale", "kept fresh"))

    enum class OsUnit { SECONDS, COUNT, BYTES }
    data class OsKey(val key: String, val label: String, val unit: OsUnit)

    /** The phone's own meters, in this order. */
    val osKeys = listOf(
        OsKey("gps", "GPS", OsUnit.SECONDS), OsKey("radio", "mobile radio", OsUnit.SECONDS), OsKey("cpu", "CPU", OsUnit.SECONDS),
        OsKey("audio", "audio", OsUnit.SECONDS), OsKey("background", "behind the screen", OsUnit.SECONDS),
        OsKey("fgService", "foreground service", OsUnit.SECONDS), OsKey("wakelock", "kept awake", OsUnit.SECONDS),
        OsKey("alarms", "wake-up alarms", OsUnit.COUNT), OsKey("jobs", "jobs", OsUnit.COUNT), OsKey("cellular", "mobile data", OsUnit.BYTES),
    )

    private fun d1(x: Double) = String.format(Locale.ROOT, "%.1f", x)

    /** "84 KB" under a MB, else as `BatteryReport.mb`. */
    fun size(bytes: Int): String = if (bytes < 1_048_576) "${(max(0, bytes) / 1024.0).roundToInt()} KB" else BatteryReport.mb(bytes)

    // MARK: what it asked for (M1)

    data class Asked(val kind: CostKind, val requests: Int, val bytes: Int, val value: String, val detail: String)

    /**
     * Today's kinds, the most bytes first: their size and count, the size of each, how many an hour today (since
     * midnight, at least 1 h) and a day this week (the days kept of the last 7, from the oldest of them).
     */
    fun asked(today: Map<String, NetCount>, week: List<Pair<Int, Map<String, NetCount>>>, hoursToday: Double): List<Asked> {
        val days = week.filter { it.first in 0..6 }
        val span = (days.maxOfOrNull { it.first } ?: 0) + 1
        return today.mapNotNull { (k, v) -> CostKind.byKey(k)?.takeIf { v.requests > 0 }?.let { it to v } }
            .sortedWith(compareByDescending<Pair<CostKind, NetCount>> { it.second.shown }.thenBy { it.first.key })
            .map { (kind, n) ->
                val wk = days.mapNotNull { it.second[kind.key] }
                val perDay = wk.sumOf { it.requests }.toDouble() / span
                val bytesDay = (wk.sumOf { it.shown.toLong() } / span).toInt()
                Asked(kind, n.requests, n.shown, "${BatteryReport.mb(n.shown)} · ${n.requests}×",
                    "${size(n.shown / n.requests)} each · ${d1(n.requests / max(1.0, hoursToday))} an hour · ${d1(perDay)} a day this week (${size(bytesDay)})")
            }
    }

    /**
     * The day line's part of what it asked for: the kinds with requests, the most bytes first (then by key), at most
     * `ASKED_DAY` of them ("asked: OVapi bus times (whole country) 12× 24 MB, plans 28× 2.3 MB, Friends 40× 96 KB"); ""
     * with none.
     */
    fun askedDay(net: Map<String, NetCount>): String {
        val l = net.mapNotNull { (k, v) -> CostKind.byKey(k)?.takeIf { v.requests > 0 }?.let { it to v } }
            .sortedWith(compareByDescending<Pair<CostKind, NetCount>> { it.second.shown }.thenBy { it.first.key })
            .take(ASKED_DAY)
        if (l.isEmpty()) return ""
        return "asked: " + l.joinToString(", ") { (k, n) -> "${k.label} ${n.requests}× ${size(n.shown)}" }
    }
    const val ASKED_DAY = 5

    // MARK: background wakes (M4)

    private fun wakeList(w: Map<String, Int>): List<Pair<Label, Int>> = wakeReasons.mapNotNull { r -> w[r.key]?.takeIf { it > 0 }?.let { r to it } }
        .sortedByDescending { it.second }       // (stable: ties keep the list's order)

    fun wakeTotal(w: Map<String, Int>) = wakeList(w).sumOf { it.second }

    /** "14: widget reloads 8 · background refresh 4 · left a place 2"; "none". */
    fun wakesPage(w: Map<String, Int>): String {
        val l = wakeList(w)
        if (l.isEmpty()) return "none"
        return "${l.sumOf { it.second }}: " + l.joinToString(" · ") { "${it.first.label} ${it.second}" }
    }

    /** "wakes 14 (widget reloads 8, background refresh 4, left a place 2)"; "wakes 0". */
    fun wakesDay(w: Map<String, Int>): String {
        val l = wakeList(w)
        if (l.isEmpty()) return "wakes 0"
        return "wakes ${l.sumOf { it.second }} (" + l.joinToString(", ") { "${it.first.label} ${it.second}" } + ")"
    }

    // MARK: watches (M2)

    fun watchLabel(kind: String) = watchKinds.firstOrNull { it.key == kind }?.label ?: kind

    private fun dropWords(unplugged: Boolean, drop: Double?): String {
        if (!unplugged) return "charging"
        val d = drop ?: return "battery ?"
        return if (d < 1) "−<1%" else "−${d.roundToInt()}%"
    }

    private fun span(w: WatchCost) = max(0.0, (w.end ?: w.start) - w.start)

    /** "Before a trip · 34 min · full GPS 20 min · cheap 14 min · 12 requests · 20 MB" */
    fun watchRow(w: WatchCost): String = watchLabel(w.kind).replaceFirstChar { it.uppercase() } + " · ${BatteryReport.duration(span(w))}" +
        " · full GPS ${BatteryReport.duration(w.fullGPS)} · cheap ${BatteryReport.duration(w.cheap)} · ${w.requests} requests · ${size(w.bytes)}"

    /** "big file 10× (20 MB) · mobile 59 KB · CPU 40 s · −2%" */
    fun watchDetail(w: WatchCost): String {
        val parts = ArrayList<String>()
        w.big?.let { parts.add("big file ${it.requests}× (${size(it.shown)})") }
        if (w.mobile > 0) parts.add("mobile ${size(w.mobile)}")
        parts.add("CPU ${BatteryReport.duration(w.cpu)}")
        parts.add(dropWords(w.unplugged, w.drop))
        return parts.joinToString(" · ")
    }

    /** The field log's line at a watch's end ("watch cost · before a trip · 34 min · …"): no clock times. */
    fun watchLine(w: WatchCost): String = "watch cost · ${watchLabel(w.kind)} · ${BatteryReport.duration(span(w))}" +
        " · full GPS ${BatteryReport.duration(w.fullGPS)} · cheap ${BatteryReport.duration(w.cheap)} · ${w.requests} requests (${w.bursts} radio wakes)" +
        " · ${size(w.bytes)}" + (if (w.mobile > 0) " · mobile ${size(w.mobile)}" else "") + (w.big?.let { " · big file ${it.requests}× ${size(it.shown)}" } ?: "") +
        " · CPU ${BatteryReport.duration(w.cpu)} · ${dropWords(w.unplugged, w.drop)} · version ${w.app?.ifEmpty { null } ?: "?"}"

    // MARK: lock-screen updates by cause (M6)

    private fun causes(c: Map<String, Int>) = updateCauses.mapNotNull { u -> c[u.key]?.takeIf { it > 0 }?.let { "${u.label} $it" } }

    private fun rate(start: Double, end: Double?, total: Int): String? {
        val s = (end ?: start) - start
        return if (s >= 60) d1(total / (s / 60)) + "/min" else null
    }

    /** "30 lock-screen updates · 1.2/min · status 4, times and stops 20, distance only 6" (the ride list). */
    fun updatesPage(start: Double, end: Double?, total: Int, c: Map<String, Int>): String {
        val parts = arrayListOf("$total lock-screen update" + if (total == 1) "" else "s")
        rate(start, end, total)?.let { parts.add(it) }
        causes(c).takeIf { it.isNotEmpty() }?.let { parts.add(it.joinToString(", ")) }
        return parts.joinToString(" · ")
    }

    fun updatesPage(r: RideCost) = updatesPage(r.start, r.end, r.activityUpdates, r.updates)

    /** " · updates 1.2/min (status 4, times and stops 20, distance only 6)" (the ride's cost line); "" with no causes. */
    fun updatesLine(start: Double, end: Double?, total: Int, c: Map<String, Int>): String {
        val l = causes(c)
        if (l.isEmpty()) return ""
        return " · updates" + (rate(start, end, total)?.let { " $it" } ?: "") + " (" + l.joinToString(", ") + ")"
    }

    // MARK: the phone's own meters (M7)

    /**
     * (Android) What's new since the reading before, per key. The first reading is the base (nothing new). Android counts
     * since it last reset its counts (when the phone is unplugged after a charge), and leaves a meter out until it is used
     * after that: a key not in the reading before counts its whole reading, and a reading with any key lower than before
     * comes after such a reset, so then each key counts its whole reading.
     */
    fun osDelta(before: Map<String, Double>?, now: Map<String, Double>): Map<String, Double> {
        val b = before ?: return emptyMap()
        val ok = now.filterValues { it.isFinite() && it >= 0 }
        val reset = ok.any { (k, v) -> b[k]?.let { p -> p.isFinite() && v < p } == true }
        val out = HashMap<String, Double>()
        for ((k, v) in ok) {
            val p = b[k]?.takeIf { it.isFinite() && !reset } ?: 0.0
            if (v > p) out[k] = v - p
        }
        return out
    }

    /** "phone: GPS 1 h 10, mobile radio 30 min, CPU 7 min"; "" with none. */
    fun osLine(os: Map<String, Double>): String {
        val parts = osKeys.mapNotNull { k ->
            val v = os[k.key]?.takeIf { it.isFinite() && it >= 0 } ?: return@mapNotNull null
            "${k.label} " + when (k.unit) {
                OsUnit.SECONDS -> BatteryReport.duration(v)
                OsUnit.COUNT -> "${v.roundToInt()}"
                OsUnit.BYTES -> BatteryReport.mb(v.toInt())
            }
        }
        return if (parts.isEmpty()) "" else "phone: " + parts.joinToString(", ")
    }

    // MARK: the ride's cost line (M6, M7, M8)

    /** What the ride's cost line ends with now: its updates by cause, the charge counter's mAh, the phone's meters, the version. */
    fun rideTail(r: RideCost): String = updatesLine(r.start, r.end, r.activityUpdates, r.updates) + (r.mAh?.let { " · $it mAh" } ?: "") +
        osLine(r.os).let { if (it.isEmpty()) "" else " · $it" } + " · version ${r.app?.ifEmpty { null } ?: "?"}"

    // MARK: the day line (M5)

    /** The finished days (before `today`) after `through`, at most the 3 latest; with none written yet, only the latest. */
    fun dayDue(days: List<String>, through: String?, today: String): List<String> {
        val done = days.filter { it < today }.distinct().sorted()
        if (through == null) return done.takeLast(1)
        return done.filter { it > through }.takeLast(3)
    }

    fun agoWords(ago: Int) = when (ago) { 0 -> "today"; 1 -> "yesterday"; else -> "$ago days ago" }

    private fun dayDrop(d: Double) = if (d < 1) "−<1%" else "−${d.roundToInt()}%"

    /** The battery lost an hour outside rides ("1.0 %/h"), once 10 minutes of it were seen. */
    fun offPerHour(d: BatteryDay): String? = if (d.offUnplugged < 600) null else String.format(Locale.ROOT, "%.1f %%/h", d.offDrop / (d.offUnplugged / 3600))

    /** The `day ·` line of a finished day (docs/power-vectors.json `day`), for the field log and the opt-in share. */
    fun dayLine(d: BatteryDay, ago: Int, longRides: Boolean): String {
        val dur = BatteryReport::duration
        val full = d.gpsSeconds(GPSMode.BEST) + d.gpsSeconds(GPSMode.TEN)
        val out = StringBuilder("day · ${agoWords(ago)} · GPS full ${dur(full)} · cheap ${dur(d.gpsSeconds(GPSMode.HUNDRED))}")
        if (d.gpsTotal > 0) {
            val why = GPSReason.entries.filter { d.gpsSeconds(it) > 0 }.joinToString(", ") { "${it.label} ${dur(d.gpsSeconds(it))}" }
            if (why.isNotEmpty()) out.append(" · why: $why")
        }
        out.append(" · ${BatteryReport.mb(d.bytes)} in ${d.requests} requests (${d.bursts} radio wakes) · mobile ${BatteryReport.mb(d.mobile)}")
        d.net[CostKind.TRIP_UPDATES.key]?.takeIf { it.requests > 0 }?.let { out.append(" · big file ${it.requests}× ${BatteryReport.mb(it.shown)}") }
        askedDay(d.net).takeIf { it.isNotEmpty() }?.let { out.append(" · $it") }
        out.append(" · CPU ${dur(d.cpu)} · on screen ${dur(d.foreground)} · behind ${dur(d.background)}")
        out.append(" · ${d.checks} checks · ${d.activityUpdates} lock-screen updates")
        out.append(if (d.unplugged >= 60) " · battery ${dayDrop(d.drop)} over ${dur(d.unplugged)} unplugged" else " · battery not seen")
        offPerHour(d)?.let { out.append(" · outside rides $it") }
        if (d.skipped > 0) out.append(" · charges skipped ${d.skipped}")
        out.append(" · ${wakesDay(d.wakes)}")
        if (d.starts > 0) out.append(" · app starts ${d.starts}")
        if (d.circleSets > 0) out.append(" · home circles set ${d.circleSets}× (${d.circles} circles)")
        if (d.circleFires > 0) out.append(" · home circles fired ${d.circleFires}×")
        osLine(d.os).takeIf { it.isNotEmpty() }?.let { out.append(" · $it") }
        out.append(" · long rides saver ${if (longRides) "on" else "off"}")
        out.append(" · version ${d.apps.ifEmpty { null }?.joinToString(", ") ?: "?"}")
        return out.toString()
    }
}

/**
 * (0.23.0, power P1 M3) What the ride service's GPS really runs, for the log (it changes nothing about the GPS): an ask
 * of `ms` with these providers on. The rough tier (`RideAccuracy.REDUCED_MS`) is the network provider and the passive
 * one (100 m), or the GPS chip once a minute without a network provider (10 m); the far tier (a fix every 25 s) is 10 m;
 * GPS off but the network on is 100 m; else the best. Null: nothing can run.
 */
object GpsLabel {
    fun mode(ms: Long, gps: Boolean, network: Boolean): GPSMode? {
        // (0.23.1, power P2) the watch's rough tier (`GoGPS.ROUGH_MS`) runs as the ride's: the network provider, or the chip once a minute
        if (ms == RideAccuracy.REDUCED_MS || ms == nl.haltewekker.ride.GoGPS.ROUGH_MS) return if (network) GPSMode.HUNDRED else if (gps) GPSMode.TEN else null
        // (0.23.2, power P3 2.3) the look after leaving, on foot: the GPS chip every 10 s, as the far tier's 10 m
        if (ms == nl.haltewekker.auto.RegionSlim.GPS_MS) return if (gps) GPSMode.TEN else if (network) GPSMode.HUNDRED else null
        if (!gps) return if (network) GPSMode.HUNDRED else null
        return if (ms >= RideGPS.intervalMs(true)) GPSMode.TEN else GPSMode.BEST
    }

    /** A ride (waiting at a change on the rough tier: a change), else the watch before a trip, else the look after leaving a place. */
    fun reason(ride: Boolean, changeLow: Boolean, watching: Boolean): GPSReason =
        if (ride) (if (changeLow) GPSReason.CHANGE else GPSReason.RIDE) else if (watching) GPSReason.FASTEST else GPSReason.REGION
}

/**
 * (0.23.0, power P1 M5) "Behind the screen" is time the app really runs with the screen away: a ride, a watch before a
 * trip, the look after leaving a place (each a foreground service). True: in front; false: running behind; null: not
 * running, not counted.
 */
object BehindRule {
    fun scene(front: Boolean, running: Boolean): Boolean? = if (front) true else if (running) false else null
}

/**
 * (0.23.1, power P2, iOS 0.56.0 `BatteryLog.wake`) A background wake counts only when it woke the app: not with the app
 * on screen, and not while a ride, a watch before a trip or the look after leaving a place already keeps it running
 * (RideService in the foreground: a home circle or an alarm then woke nothing). So both apps' wake totals mean the same.
 */
object WakeCount {
    fun counts(front: Boolean, running: Boolean): Boolean = !front && !running
}
