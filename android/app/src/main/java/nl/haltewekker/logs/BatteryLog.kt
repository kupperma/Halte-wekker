package nl.haltewekker.logs

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

// (iOS 0.20.7 `BatteryLog`) The battery and data log: what the app itself costs, counted cheaply as it happens (a few
// adds under a lock, no strings, no I/O per event) and written at most every 30 s. Android gives an app no energy
// figure of its own either, so this is the app's own count: GPS minutes, requests and bytes, radio wakes, CPU time,
// time in front and behind (while a ride runs), ride notification updates, matcher checks, and the battery level
// around each ride. No coordinates, no place or stop names, no queries: kinds, counts, bytes, seconds and percent.
// Pure (the store and the hooks are `BatteryLogStore`); tested with iOS's own cases (`BatteryLogTest`).

/** GPS accuracy as the log counts it (iOS `GPSMode`). */
enum class GPSMode(val key: String, val label: String, val weight: Double) {
    BEST("best", "best", 1.0), TEN("tenMetres", "10 m", 0.8), HUNDRED("hundredMetres", "100 m", 0.2);
}

/** Why GPS was on (iOS `GPSReason`). */
enum class GPSReason(val key: String, val label: String) {
    RIDE("ride", "rides"), CHANGE("change", "changes"), FASTEST("fastest", "Fastest trip"), REGION("regionLook", "station look"),
    LINE("lineWatch", "line watch"), HOME("home", "home screen"), WALK("walk", "walking with arrows");
}

/** What a request was for (iOS `CostKind`). */
enum class CostKind(val key: String, val label: String) {
    PLAN("plan", "plans"), TRIP("trip", "trips"), STOPTIMES("stoptimes", "boards"), MAP_TRIPS("mapTrips", "map trips"),
    MAP_STOPS("mapStops", "map stops"), GEOCODE("geocode", "search"), OVAPI("ovapi", "OVapi positions"), NS_VEHICLES("nsVehicles", "NS positions"),
    RELAY("relay", "NS and alerts"), SPOTIFY("spotify", "Spotify"), WEATHER("weather", "weather"), DIRECTIONS("directions", "walking routes"),
    OTHER("other", "other");

    companion object {
        fun byKey(k: String) = entries.firstOrNull { it.key == k }

        /** The kind of a request by its address: the host for the feeds and services, else the path. */
        fun of(path: String, host: String? = null): CostKind {
            val h = (host ?: "").lowercase()
            val p = path.lowercase()
            if (h.contains("spotify")) return SPOTIFY
            if (h.contains("open-meteo")) return WEATHER
            if (h.contains("ovapi") || p.endsWith("vehiclepositions.pb")) return OVAPI
            if (p.contains("/ns/vehicles")) return NS_VEHICLES
            if (p.contains("/map/trips")) return MAP_TRIPS
            if (p.contains("/map/stops")) return MAP_STOPS
            if (p.contains("/plan")) return PLAN
            if (p.contains("stoptimes")) return STOPTIMES
            if (p.contains("geocode")) return GEOCODE
            if (p.contains("/v5/trip") || p.endsWith("/trip")) return TRIP
            if (h.contains("osrm") || p.contains("/route/v1/foot")) return DIRECTIONS
            if (p.startsWith("/ns/") || p.contains("/ns/") || p.startsWith("/watch") || p.startsWith("/push") || p.startsWith("/be/")) return RELAY
            return OTHER
        }

        /** By a whole URL. */
        fun ofUrl(url: String): CostKind = try { java.net.URI(url).let { of(it.path ?: "", it.host) } } catch (_: Exception) { OTHER }
    }
}

/** Requests of one kind: how many, the bytes of their bodies, and (when measured) the real bytes, and over mobile. */
@Serializable
data class NetCount(var requests: Int = 0, var body: Int = 0, var wire: Int = 0, var mobile: Int = 0, var measured: Int = 0) {
    /** The bytes to show: the measured ones when there are any, else the body size. */
    val shown: Int get() = if (measured > 0) wire else body
}

/** One day's counts. */
@Serializable
data class BatteryDay(
    val day: String,
    val gps: MutableMap<String, Double> = HashMap(),                 // "mode|reason" → seconds
    val net: MutableMap<String, NetCount> = HashMap(),               // CostKind → requests
    var bursts: Int = 0,                                             // radio wakes: a request more than 12 s after the one before
    var burstSeconds: Double = 0.0,
    var cpu: Double = 0.0,
    var foreground: Double = 0.0,
    var background: Double = 0.0,
    var activityUpdates: Int = 0,                                    // the ride notification's updates (iOS: Live Activity)
    var checks: Int = 0,
    var drop: Double = 0.0,
    var unplugged: Double = 0.0,
    var mobileBody: Int = 0,                                         // (Android) bodies that came over a mobile network
) {
    fun gpsSeconds(m: GPSMode) = gps.filterKeys { it.startsWith(m.key + "|") }.values.sum()
    fun gpsSeconds(r: GPSReason) = gps.filterKeys { it.endsWith("|" + r.key) }.values.sum()
    val gpsTotal: Double get() = gps.values.sum()
    val requests: Int get() = net.values.sumOf { it.requests }
    val bytes: Int get() = net.values.sumOf { it.shown }
    val measured: Boolean get() = net.values.any { it.measured > 0 }
    /** Over a mobile network: the measured bytes, else (Android) the bodies that came over one. */
    val mobile: Int get() = if (measured) net.values.sumOf { it.mobile } else mobileBody
}

/** One ride, from its start to its end: what it cost. */
@Serializable
data class RideCost(
    val start: Double,
    var end: Double? = null,
    var legs: Int = 1,
    val batteryStart: Double? = null,
    var batteryEnd: Double? = null,
    var unplugged: Boolean = true,
    val gps: MutableMap<String, Double> = HashMap(),                 // mode → seconds
    var body: Int = 0,
    var wire: Int = 0,
    var mobile: Int = 0,
    var measured: Int = 0,
    var checks: Int = 0,
    var activityUpdates: Int = 0,
    var cpu: Double = 0.0,
) {
    val bytes: Int get() = if (measured > 0) wire else body
    /** Percent lost (null: not known, or charging meanwhile). */
    val drop: Double? get() {
        val a = batteryStart; val b = batteryEnd
        if (!unplugged || a == null || b == null || a < 0 || b < 0) return null
        return max(0.0, (a - b) * 100)
    }
}

/** The log: today's and the last 13 days' counts, the last 30 rides, the ride on now. Thread-safe. */
class BatteryLog(private val load: () -> String?, private val store: (String) -> Unit, private val zone: ZoneId = ZoneId.systemDefault()) {
    @Serializable
    data class Saved(val days: MutableList<BatteryDay> = ArrayList(), val rides: MutableList<RideCost> = ArrayList(), var ride: RideCost? = null)

    companion object {
        const val KEEP_DAYS = 14
        const val KEEP_RIDES = 30
        const val BURST_GAP = 12.0
        const val TAIL = 10.0
        private val json = Json { ignoreUnknownKeys = true; encodeDefaults = false }
    }

    /** CPU time of the process so far (seconds), read at each settle (set by the app; null in tests). */
    var cpuReader: (() -> Double?)? = null

    private val lock = Any()
    private var saved: Saved = try { load()?.let { json.decodeFromString(Saved.serializer(), it) } } catch (_: Exception) { null } ?: Saved()
    private val open = HashMap<String, Pair<String, Double>>()      // channel → (bucket, since)
    private var lastNet: Double? = null
    private var lastCPU: Double? = null
    private var lastBattery: Triple<Double, Boolean, Double>? = null
    @Volatile var dirty = false
        private set

    init { saved.ride = null }                                       // (a ride doesn't outlive the app: as the trip itself)

    private val dayFormat = DateTimeFormatter.ofPattern("yyyy-MM-dd", Locale.ROOT)
    fun dayKey(t: Double): String = Instant.ofEpochMilli((t * 1000).toLong()).atZone(zone).toLocalDate().format(dayFormat)

    // MARK: counting

    /** GPS on `channel` ("trip", "home") now runs in `mode` for `reason` (null: off). */
    fun gps(channel: String, mode: GPSMode?, reason: GPSReason?, at: Double) = change {
        closeOpen("gps:$channel", at)
        if (mode != null && reason != null) open["gps:$channel"] = (mode.key + "|" + reason.key) to at
    }

    /** The app is now in front (`true`), running behind (`false`), or neither (null: not counted). */
    fun scene(foreground: Boolean?, at: Double) = change {
        closeOpen("scene", at)
        if (foreground != null) open["scene"] = (if (foreground) "fg" else "bg") to at
    }

    /** A request was answered (or failed after sending): `body` bytes came back; `mobile`: over a mobile network. */
    fun request(kind: CostKind, body: Int, at: Double, mobile: Boolean = false) = change {
        withDay(at) { d ->
            val n = d.net.getOrPut(kind.key) { NetCount() }
            n.requests += 1
            n.body += max(0, body)
            if (mobile) d.mobileBody += max(0, body)
            val l = lastNet
            if (l != null && at - l >= 0 && at - l <= BURST_GAP) d.burstSeconds += at - l
            else { d.bursts += 1; d.burstSeconds += TAIL }
        }
        lastNet = at
        saved.ride?.let { it.body += max(0, body) }
    }

    /** A request's real bytes, both ways; `mobile`: over a mobile network. */
    fun wire(kind: CostKind, bytes: Int, mobile: Boolean, at: Double) = change {
        val b = max(0, bytes)
        withDay(at) { d ->
            val n = d.net.getOrPut(kind.key) { NetCount() }
            n.wire += b; n.measured += 1
            if (mobile) n.mobile += b
        }
        saved.ride?.let { it.wire += b; it.measured += 1; if (mobile) it.mobile += b }
    }

    /** The process's CPU time so far: what's new since the last reading is counted (a lower one starts over). */
    fun cpu(total: Double, at: Double) = change { addCPU(total, at) }

    fun activityUpdate(at: Double) = change { withDay(at) { it.activityUpdates += 1 }; saved.ride?.let { it.activityUpdates += 1 } }

    fun check(at: Double) = change { withDay(at) { it.checks += 1 }; saved.ride?.let { it.checks += 1 } }

    /** The battery level now (0…1; below 0: not known) and whether it's unplugged. */
    fun battery(level: Double, unplugged: Boolean, at: Double) {
        if (!level.isFinite() || level < 0) return
        change {
            val l = lastBattery
            if (l != null && l.second && unplugged && at > l.third) {
                val drop = max(0.0, l.first - level) * 100
                val span = at - l.third
                withDay(at) { d -> d.drop += drop; d.unplugged += span }
            }
            lastBattery = Triple(level, unplugged, at)
            if (!unplugged) saved.ride?.unplugged = false
        }
    }

    /** A ride started (one already on ends first, there). */
    fun rideStart(at: Double, battery: Double? = null, unplugged: Boolean = true) = change {
        settleLocked(at)
        if (saved.ride != null) endLocked(at, battery, unplugged, null)
        saved.ride = RideCost(at, batteryStart = battery?.takeIf { it >= 0 }, unplugged = unplugged)
    }

    /** The ride ended: its costs, kept with the last 30 (null: no ride was on). */
    fun rideEnd(at: Double, battery: Double? = null, unplugged: Boolean = true, legs: Int? = null): RideCost? {
        var out: RideCost? = null
        change { settleLocked(at); out = endLocked(at, battery, unplugged, legs) }
        return out
    }

    /** Everything so far, the running intervals counted up to `at` (a deep copy). */
    fun snapshot(at: Double): Saved = synchronized(lock) {
        settleLocked(at)
        json.decodeFromString(Saved.serializer(), json.encodeToString(Saved.serializer(), saved))
    }

    fun clear() = synchronized(lock) { saved = Saved(); lastNet = null; dirty = true }

    /** Written now (the running intervals counted up to `at` first). */
    fun flush(at: Double) {
        val text = synchronized(lock) {
            settleLocked(at)
            if (!dirty) return
            dirty = false
            json.encodeToString(Saved.serializer(), saved)
        }
        try { store(text) } catch (_: Exception) {}
    }

    // MARK: inside the lock

    private inline fun change(body: () -> Unit) = synchronized(lock) { body(); dirty = true }

    private fun settleLocked(at: Double) {
        for ((k, v) in open.entries.toList()) {
            if (at > v.second) { add(k, v.first, v.second, at); open[k] = v.first to at }
        }
        cpuReader?.invoke()?.let { addCPU(it, at) }
        dirty = true
    }

    private fun addCPU(total: Double, at: Double) {
        if (!total.isFinite() || total < 0) return
        val l = lastCPU
        if (l != null && total >= l) {
            val d = total - l
            withDay(at) { it.cpu += d }
            saved.ride?.let { it.cpu += d }
        }
        lastCPU = total
    }

    private fun closeOpen(k: String, at: Double) {
        open[k]?.let { v -> if (at > v.second) add(k, v.first, v.second, at) }
        open.remove(k)
    }

    private fun nextMidnight(t: Double): Double {
        val d: LocalDate = Instant.ofEpochMilli((t * 1000).toLong()).atZone(zone).toLocalDate().plusDays(1)
        return d.atStartOfDay(zone).toEpochSecond().toDouble()
    }

    /** An interval's seconds, each day's part to that day. */
    private fun add(channel: String, bucket: String, from: Double, to: Double) {
        var a = from
        while (a < to) {
            val next = nextMidnight(a)
            val b = min(to, if (next > a) next else to)
            val s = b - a
            if (channel == "scene") {
                withDay(a) { d -> if (bucket == "fg") d.foreground += s else d.background += s }
            } else {
                withDay(a) { d -> d.gps[bucket] = (d.gps[bucket] ?: 0.0) + s }
                val mode = bucket.substringBefore("|")
                saved.ride?.let { r -> if (a >= r.start) r.gps[mode] = (r.gps[mode] ?: 0.0) + s }
            }
            a = b
        }
    }

    private fun withDay(at: Double, body: (BatteryDay) -> Unit) {
        val k = dayKey(at)
        saved.days.lastOrNull { it.day == k }?.let { body(it); return }
        val d = BatteryDay(k)
        body(d)
        saved.days.add(d)
        saved.days.sortBy { it.day }
        while (saved.days.size > KEEP_DAYS) saved.days.removeAt(0)
    }

    private fun endLocked(at: Double, battery: Double?, unplugged: Boolean, legs: Int?): RideCost? {
        val r = saved.ride ?: return null
        r.end = at
        if (battery != null && battery >= 0) r.batteryEnd = battery
        if (!unplugged) r.unplugged = false
        if (legs != null) r.legs = max(1, legs)
        saved.ride = null
        saved.rides.add(r)
        while (saved.rides.size > KEEP_RIDES) saved.rides.removeAt(0)
        return r
    }
}

/** What the Battery & data page and the field log say, from the log's counts (iOS `BatteryReport`). */
object BatteryReport {
    data class Bar(val title: String, val value: String, val detail: String, val fraction: Double)
    data class Kind(val kind: CostKind, val bytes: Int, val requests: Int)
    data class Mobile(val today: Int, val week: Int, val measured: Boolean)

    const val BURST_WEIGHT = 0.15
    const val CPU_WEIGHT = 1.0
    const val BACKGROUND_WEIGHT = 0.05

    fun mb(bytes: Int): String {
        val m = max(0, bytes) / 1_048_576.0
        return if (m >= 10) String.format(Locale.ROOT, "%.0f MB", m) else String.format(Locale.ROOT, "%.1f MB", m)
    }

    /** "6 min", "1 h 05", "40 s" */
    fun duration(s: Double): String {
        if (!s.isFinite() || s <= 0) return "0 min"
        if (s < 60) return "${s.roundToInt()} s"
        val m = (s / 60).roundToInt()
        return if (m >= 60) "${m / 60} h ${String.format(Locale.ROOT, "%02d", m % 60)}" else "$m min"
    }

    fun bars(d: BatteryDay, update: String = "ride notification updates"): List<Bar> {
        val gpsW = GPSMode.entries.sumOf { d.gpsSeconds(it) / 60 * it.weight }
        val netW = d.bursts * BURST_WEIGHT
        val cpuW = d.cpu / 60 * CPU_WEIGHT
        val bgW = d.background / 60 * BACKGROUND_WEIGHT
        val top = maxOf(gpsW, netW, cpuW, bgW)
        fun f(w: Double) = if (top > 0) min(1.0, max(0.0, w / top)) else 0.0
        val modes = GPSMode.entries.filter { d.gpsSeconds(it) > 0 }.map { "${it.label} ${duration(d.gpsSeconds(it))}" }
        val why = GPSReason.entries.filter { d.gpsSeconds(it) > 0 }.map { "${it.label} ${duration(d.gpsSeconds(it))}" }
        val gpsDetail = (if (modes.isEmpty()) "off all day" else modes.joinToString(" · ")) + (if (why.isEmpty()) "" else "\nwhy: " + why.joinToString(" · "))
        val kinds = kinds(d).take(4).joinToString(" · ") { "${it.kind.label} ${mb(it.bytes)}" }
        return listOf(
            Bar("GPS", duration(d.gpsTotal), gpsDetail, f(gpsW)),
            Bar("Network", mb(d.bytes), "${d.requests} requests · ${d.bursts} radio wakes" + (if (kinds.isEmpty()) "" else "\n$kinds") +
                (if (d.measured) "" else "\n(body sizes: real bytes not measured)"), f(netW)),
            Bar("CPU", duration(d.cpu), "${d.checks} matcher checks · ${d.activityUpdates} $update", f(cpuW)),
            Bar("Background", duration(d.background), "on screen ${duration(d.foreground)}", f(bgW)),
        )
    }

    /** The kinds of requests, the most bytes first. */
    fun kinds(d: BatteryDay): List<Kind> = d.net.mapNotNull { (k, v) -> CostKind.byKey(k)?.let { Kind(it, v.shown, v.requests) } }
        .filter { it.requests > 0 }
        .sortedWith(compareByDescending<Kind> { it.bytes }.thenBy { it.kind.key })

    /** Mobile data today and in the last 7 days (today included). */
    fun mobile(days: List<BatteryDay>, today: Double, key: (Double) -> String): Mobile {
        val t = key(today)
        val week = (0 until 7).map { key(today - it * 86_400.0) }.toSet()
        return Mobile(days.filter { it.day == t }.sumOf { it.mobile }, days.filter { it.day in week }.sumOf { it.mobile },
            days.any { it.day in week && it.measured })
    }

    /** "−4%", "−<1%", "charging", "battery ?" */
    fun drop(r: RideCost): String {
        if (!r.unplugged) return "charging"
        val d = r.drop ?: return "battery ?"
        return if (d < 1) "−<1%" else "−${d.roundToInt()}%"
    }

    /** The battery lost per hour while unplugged today ("1.9 %/h"), once 10 minutes of it were seen. */
    fun perHour(d: BatteryDay): String? = if (d.unplugged < 600) null else String.format(Locale.ROOT, "%.1f %%/h", d.drop / (d.unplugged / 3600))

    /** "GPS best 6 min / 10 m 18 min" */
    fun gps(r: RideCost): String {
        val parts = GPSMode.entries.mapNotNull { m -> r.gps[m.key]?.takeIf { it >= 30 }?.let { "${m.label} ${duration(it)}" } }
        return if (parts.isEmpty()) "GPS off" else "GPS " + parts.joinToString(" / ")
    }

    private fun split(r: RideCost): Pair<Double, Double> {
        val best = r.gps[GPSMode.BEST.key] ?: 0.0
        return best to (r.gps[GPSMode.TEN.key] ?: 0.0) + (r.gps[GPSMode.HUNDRED.key] ?: 0.0)
    }

    /** (0.42.12) "GPS best 6 min · reduced 18 min (75%)"; null: GPS off (or on under 30 s). */
    fun gpsSplit(r: RideCost): String? {
        val (best, reduced) = split(r)
        if (best + reduced < 30) return null
        return "GPS best ${duration(best)} · reduced ${duration(reduced)} (${(reduced / (best + reduced) * 100).roundToInt()}%)"
    }

    private fun hhmm(t: Double, zone: ZoneId) = Instant.ofEpochMilli((t * 1000).toLong()).atZone(zone).format(DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT))

    /** "Ride 18:51–19:15 · 24 min · −4% · GPS best 6 min / 10 m 18 min · 2.1 MB" */
    fun rideLine(r: RideCost, zone: ZoneId = ZoneId.systemDefault()): String {
        val end = r.end ?: r.start
        val minutes = (max(0.0, end - r.start) / 60).roundToInt()
        val legs = if (r.legs > 1) " (${r.legs} legs)" else ""
        return "Ride ${hhmm(r.start, zone)}–${hhmm(end, zone)} · $minutes min$legs · ${drop(r)} · ${gps(r)} · ${mb(r.bytes)}" + if (r.measured > 0) "" else " (body size)"
    }

    /** The field log's line at a ride's end. */
    fun fieldLine(r: RideCost, zone: ZoneId = ZoneId.systemDefault()): String =
        "cost · " + rideLine(r, zone).removePrefix("Ride ") + (if (r.mobile > 0) " · mobile ${mb(r.mobile)}" else "") +
            " · ${r.checks} checks · ${r.activityUpdates} notification updates · CPU ${duration(r.cpu)}" + reducedShare(r)

    /** " · GPS reduced 75%"; "" with GPS off. */
    fun reducedShare(r: RideCost): String {
        val (best, reduced) = split(r)
        if (best + reduced < 30) return ""
        return " · GPS reduced ${(reduced / (best + reduced) * 100).roundToInt()}%"
    }

    /** Everything as text, for "Copy as text". */
    fun text(s: BatteryLog.Saved, today: Double, key: (Double) -> String, zone: ZoneId = ZoneId.systemDefault()): String {
        val out = ArrayList<String>()
        val m = mobile(s.days, today, key)
        out.add("Battery & data · mobile today ${mb(m.today)} · this week ${mb(m.week)}" + if (m.measured) "" else " (not measured)")
        for (d in s.days.reversed()) {
            out.add("${d.day} · GPS ${duration(d.gpsTotal)} · ${mb(d.bytes)} in ${d.requests} requests (${d.bursts} wakes) · mobile ${mb(d.mobile)}" +
                " · CPU ${duration(d.cpu)} · on screen ${duration(d.foreground)} · behind ${duration(d.background)}" +
                " · ${d.checks} checks · ${d.activityUpdates} updates" + (perHour(d)?.let { " · $it unplugged" } ?: ""))
            val k = kinds(d).map { "${it.kind.label} ${mb(it.bytes)}/${it.requests}" }
            if (k.isNotEmpty()) out.add("  " + k.joinToString(" · "))
        }
        for (r in s.rides.reversed()) out.add(rideLine(r, zone) + reducedShare(r))
        return out.joinToString("\n")
    }
}
