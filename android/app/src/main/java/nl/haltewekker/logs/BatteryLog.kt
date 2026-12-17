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
    MAP_STOPS("mapStops", "map stops"), GEOCODE("geocode", "search"), OVAPI("ovapi", "OVapi positions"),
    // (0.23.0, power P1) the whole country's trip times (about 2 MB), its own row now, no longer under "OVapi positions"
    TRIP_UPDATES("tripUpdates", "OVapi bus times (whole country)"),
    // (0.23.3, power P4) the same bus times through the relay, only for the lines you watch (a few KB)
    TRIP_LINES("tripLines", "OVapi bus times (your lines)"), NS_VEHICLES("nsVehicles", "NS positions"),
    RELAY("relay", "NS and alerts"), SPOTIFY("spotify", "Spotify"), WEATHER("weather", "weather"), DIRECTIONS("directions", "walking routes"),
    // (0.23.0) what was "other": Friends, the live link, music, calendar links, shared logs
    FRIENDS("friends", "Friends"), LIVE_LINK("liveLink", "live link"), MUSIC("music", "music"), CALENDAR("calendar", "calendar links"),
    LOGS("logs", "shared logs"), OTHER("other", "other");

    companion object {
        fun byKey(k: String) = entries.firstOrNull { it.key == k }

        /** The kind of a request by its address: the host for the feeds and services, else the path (docs/power-vectors.json). */
        fun of(path: String, host: String? = null): CostKind {
            val h = (host ?: "").lowercase()
            val p = path.lowercase()
            if (h.contains("spotify")) return SPOTIFY
            if (h.contains("open-meteo")) return WEATHER
            if (h.contains("itunes.apple.com") || p.startsWith("/music/")) return MUSIC
            if (p.endsWith("tripupdates.pb")) return TRIP_UPDATES
            if (p.startsWith("/ov/")) return TRIP_LINES
            if (h.contains("ovapi") || p.endsWith("vehiclepositions.pb")) return OVAPI
            if (p.contains("/ns/vehicles")) return NS_VEHICLES
            if (p.startsWith("/f/") || p == "/add") return FRIENDS
            if (p == "/live/v1/road") return RELAY
            if (p.startsWith("/live/")) return LIVE_LINK
            if (p.startsWith("/logs/")) return LOGS
            if (p.contains("/map/trips")) return MAP_TRIPS
            if (p.contains("/map/stops")) return MAP_STOPS
            if (p.contains("/plan")) return PLAN
            if (p.contains("stoptimes")) return STOPTIMES
            if (p.contains("geocode")) return GEOCODE
            if (p.contains("/v5/trip") || p.endsWith("/trip")) return TRIP
            if (h.contains("osrm") || p.contains("/route/v1/foot")) return DIRECTIONS
            if (p.startsWith("/ns/") || p.contains("/ns/") || p.startsWith("/watch") || p.startsWith("/push") || p.startsWith("/be/") ||
                p.startsWith("/rail/")) return RELAY
            if (p.endsWith(".ics")) return CALENDAR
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
    // (0.23.0, power P1, docs/power-vectors.json) the honest battery: outside rides, and the spans an unseen charge spoiled
    var offDrop: Double = 0.0,
    var offUnplugged: Double = 0.0,
    var skipped: Int = 0,
    val wakes: MutableMap<String, Int> = HashMap(),                  // background wakes by reason (`PowerReport.wakeReasons`)
    var starts: Int = 0,                                             // the app's process started (App.onCreate)
    var circleSets: Int = 0,                                         // the home circles set again (Regions.update)
    var circles: Int = 0,                                            // …how many circles those were
    var circleFires: Int = 0,                                        // a home circle told of leaving or reaching it (on screen or not)
    val os: MutableMap<String, Double> = HashMap(),                  // the phone's own meters, new that day (`PowerReport.osKeys`)
    val apps: MutableList<String> = ArrayList(),                     // the app versions that counted that day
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
    // (0.23.0, power P1) the ride notification's posts by cause, the battery's charge counter (µAh) at both ends, the
    // phone's own meters, the app version it ran on
    val updates: MutableMap<String, Int> = HashMap(),
    var chargeStart: Int? = null,
    var chargeEnd: Int? = null,
    val os: MutableMap<String, Double> = HashMap(),
    var app: String? = null,
) {
    val bytes: Int get() = if (measured > 0) wire else body
    /** mAh used by the charge counter (null: not known, or charging meanwhile). */
    val mAh: Int? get() {
        val a = chargeStart; val b = chargeEnd
        if (!unplugged || a == null || b == null || a <= 0 || b <= 0 || b > a) return null
        return ((a - b) / 1000.0).roundToInt()
    }
    /** Percent lost (null: not known, or charging meanwhile). */
    val drop: Double? get() {
        val a = batteryStart; val b = batteryEnd
        if (!unplugged || a == null || b == null || a < 0 || b < 0) return null
        return max(0.0, (a - b) * 100)
    }
}

/**
 * (0.23.0, power P1, docs/power-vectors.json `watch`) One watch, from its start to its end: what it cost (a watch before a
 * trip, the look after leaving a place). Like a ride's, from the same counts.
 */
@Serializable
data class WatchCost(
    val kind: String,
    val start: Double,
    var end: Double? = null,
    val batteryStart: Double? = null,
    var batteryEnd: Double? = null,
    var unplugged: Boolean = true,
    val gps: MutableMap<String, Double> = HashMap(),                 // mode → seconds
    val net: MutableMap<String, NetCount> = HashMap(),               // CostKind → requests
    var bursts: Int = 0,
    var cpu: Double = 0.0,
    var app: String? = null,
) {
    /** The GPS chip's seconds (best and 10 m). */
    val fullGPS: Double get() = (gps[GPSMode.BEST.key] ?: 0.0) + (gps[GPSMode.TEN.key] ?: 0.0)
    /** Cheap location's seconds (100 m: Wi-Fi and masts). */
    val cheap: Double get() = gps[GPSMode.HUNDRED.key] ?: 0.0
    val requests: Int get() = net.values.sumOf { it.requests }
    val bytes: Int get() = net.values.sumOf { it.shown }
    val mobile: Int get() = net.values.sumOf { it.mobile }
    val big: NetCount? get() = net[CostKind.TRIP_UPDATES.key]?.takeIf { it.requests > 0 }
    val drop: Double? get() {
        val a = batteryStart; val b = batteryEnd
        if (!unplugged || a == null || b == null || a < 0 || b < 0) return null
        return max(0.0, (a - b) * 100)
    }
}

/** (0.23.0) A battery reading kept between two runs of the app: its level (0…1), whether unplugged, when. */
@Serializable
data class BatteryMark(val level: Double, val unplugged: Boolean, val at: Double)

/** The log: today's and the last 13 days' counts, the last 30 rides, the ride on now. Thread-safe. */
class BatteryLog(private val load: () -> String?, private val store: (String) -> Unit, private val zone: ZoneId = ZoneId.systemDefault(),
                 /** (0.23.0) the app version that counts ("0.23.0 (111)"), kept with each day, ride and watch. */
                 val app: String = "") {
    @Serializable
    data class Saved(val days: MutableList<BatteryDay> = ArrayList(), val rides: MutableList<RideCost> = ArrayList(), var ride: RideCost? = null,
                     // (0.23.0, power P1) the last 30 watches and the one on now; the last day whose day line went; the
                     // phone's own meters as last read
                     val watches: MutableList<WatchCost> = ArrayList(), var watch: WatchCost? = null, var dayLines: String? = null,
                     var osLast: Map<String, Double>? = null,
                     // (0.23.0) when the phone's meters were last read; the last battery reading and the last ride's end,
                     // so a span between two runs of the app counts too
                     var osAt: Double? = null, var battery: BatteryMark? = null, var rideEndAt: Double? = null)

    companion object {
        const val KEEP_DAYS = 14
        const val KEEP_RIDES = 30
        const val KEEP_WATCHES = 30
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
    /** (0.23.0) The best GPS mode on now across the channels, and since when: a watch counts its GPS once per moment. */
    private var watchGps: Pair<String, Double>? = null
    /** (0.23.0) Flushes one at a time, each storing what it read (a later one never stored before an earlier one). */
    private val storing = Any()
    /** An event changed the counts since the last write. */
    @Volatile var dirty = false
        private set
    /** (0.23.1, power P2 `LogWrite`; review fix) Running time (GPS, on screen or behind, CPU) went on since the last write. */
    private var ran = false
    /** (review fix) The last write in this run (`LogWrite.due`'s `sinceWrite`). */
    private var lastWrite: Double? = null

    init {
        // (a ride doesn't outlive the app: as the trip itself. (0.23.0) The battery since a ride that was on can't be
        // told apart from the ride's: that span isn't counted)
        if (saved.ride != null) saved.battery = null
        saved.ride = null; saved.watch = null
    }

    private val dayFormat = DateTimeFormatter.ofPattern("yyyy-MM-dd", Locale.ROOT)
    fun dayKey(t: Double): String = Instant.ofEpochMilli((t * 1000).toLong()).atZone(zone).toLocalDate().format(dayFormat)

    // MARK: counting

    /** GPS on `channel` ("trip", "home") now runs in `mode` for `reason` (null: off). */
    fun gps(channel: String, mode: GPSMode?, reason: GPSReason?, at: Double) = change {
        watchAccrue(at)
        closeOpen("gps:$channel", at)
        if (mode != null && reason != null) open["gps:$channel"] = (mode.key + "|" + reason.key) to at
        watchMode(at)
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
            else { d.bursts += 1; d.burstSeconds += TAIL; saved.watch?.let { it.bursts += 1 } }
        }
        lastNet = at
        saved.ride?.let { it.body += max(0, body) }
        saved.watch?.let { w -> w.net.getOrPut(kind.key) { NetCount() }.let { n -> n.requests += 1; n.body += max(0, body) } }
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
        saved.watch?.let { w -> w.net.getOrPut(kind.key) { NetCount() }.let { n -> n.wire += b; n.measured += 1; if (mobile) n.mobile += b } }
    }

    /** The process's CPU time so far: what's new since the last reading is counted (a lower one starts over). */
    fun cpu(total: Double, at: Double) = change { addCPU(total, at) }

    /** (0.23.0) `cause`: why it went (`PowerReport.updateCauses`: say, meaningful, look), counted with the ride. */
    fun activityUpdate(at: Double, cause: String? = null) = change {
        withDay(at) { it.activityUpdates += 1 }
        saved.ride?.let { r -> r.activityUpdates += 1; if (cause != null) r.updates[cause] = (r.updates[cause] ?: 0) + 1 }
    }

    /**
     * (0.23.0) A background wake for `reason` (`PowerReport.wakeReasons`); one while the app is on screen isn't counted.
     * (0.23.1, power P2) Nor one while a ride, a watch or a look already keeps the app running (`WakeCount`).
     */
    fun wake(reason: String, front: Boolean, at: Double, running: Boolean = false) {
        if (!WakeCount.counts(front, running)) return
        change { withDay(at) { d -> d.wakes[reason] = (d.wakes[reason] ?: 0) + 1 } }
    }

    /** (0.23.0) The app's process started. */
    fun start(at: Double) = change { withDay(at) { it.starts += 1 } }

    /** (0.23.0) The home circles were set again: `n` of them (none set: not counted). */
    fun circles(n: Int, at: Double) { if (n > 0) change { withDay(at) { d -> d.circleSets += 1; d.circles += n } } }

    /** (0.23.0) A home circle told of leaving or reaching it (counted whether the app is on screen or not). */
    fun circleFired(at: Double) = change { withDay(at) { it.circleFires += 1 } }

    /**
     * (0.23.0) The phone's own meters now (cumulative): what's new since the last reading (`PowerReport.osDelta`) counts
     * to the ride on and to a day: the day before when the reading before was then and that day has counts (the first
     * reading of a day, also in a new run of the app), else the day of `at`.
     */
    fun os(reading: Map<String, Double>, at: Double) = change {
        val delta = PowerReport.osDelta(saved.osLast, reading)
        val last = saved.osAt
        saved.osLast = HashMap(reading)
        saved.osAt = at
        if (delta.isNotEmpty()) {
            val y = dayStart(at) - 1
            val to = if (last != null && dayKey(last) == dayKey(y) && saved.days.any { it.day == dayKey(y) }) y else at
            withDay(to) { d -> for ((k, v) in delta) d.os[k] = (d.os[k] ?: 0.0) + v }
            saved.ride?.let { r -> for ((k, v) in delta) r.os[k] = (r.os[k] ?: 0.0) + v }
        }
    }

    fun check(at: Double) = change { withDay(at) { it.checks += 1 }; saved.ride?.let { it.checks += 1 } }

    /**
     * The battery level now (0…1; below 0: not known) and whether it's unplugged. (0.23.0, docs/power-vectors.json
     * `battery`) A span between two unplugged readings counts; one that ends higher than it began had a charge nobody
     * saw, and is skipped; one with no ride in it counts outside rides too. (Android) The last reading is kept with the
     * log, so a span between two runs of the app counts as well.
     */
    fun battery(level: Double, unplugged: Boolean, at: Double) {
        if (!level.isFinite() || level < 0) return
        change {
            val l = saved.battery
            if (l != null && l.unplugged && unplugged && at > l.at) {
                if (level > l.level + 1e-9) withDay(at) { it.skipped += 1 }
                else {
                    val drop = max(0.0, l.level - level) * 100
                    val span = at - l.at
                    val ended = saved.rideEndAt
                    val off = saved.ride == null && (ended == null || ended <= l.at)
                    withDay(at) { d -> d.drop += drop; d.unplugged += span; if (off) { d.offDrop += drop; d.offUnplugged += span } }
                }
            }
            saved.battery = BatteryMark(level, unplugged, at)
            if (!unplugged) { saved.ride?.unplugged = false; saved.watch?.unplugged = false }
        }
    }

    /** A ride started (one already on ends first, there; a watch on ends there too: that watch, else null). */
    fun rideStart(at: Double, battery: Double? = null, unplugged: Boolean = true, charge: Int? = null): WatchCost? {
        var ended: WatchCost? = null
        change {
            settleLocked(at)
            if (saved.watch != null) ended = watchEndLocked(at, battery, unplugged)
            if (saved.ride != null) endLocked(at, battery, unplugged, null)
            saved.ride = RideCost(at, batteryStart = battery?.takeIf { it >= 0 }, unplugged = unplugged, chargeStart = charge?.takeIf { it > 0 },
                app = app.ifEmpty { null })
        }
        return ended
    }

    /** The ride ended: its costs, kept with the last 30 (null: no ride was on). `charge`: the charge counter (µAh). */
    fun rideEnd(at: Double, battery: Double? = null, unplugged: Boolean = true, legs: Int? = null, charge: Int? = null): RideCost? {
        var out: RideCost? = null
        change { settleLocked(at); saved.ride?.let { it.chargeEnd = charge?.takeIf { c -> c > 0 } }; out = endLocked(at, battery, unplugged, legs) }
        return out
    }

    /** (0.23.0) A watch began (`PowerReport.watchKinds`); one on ends first, there. */
    fun watchStart(kind: String, at: Double, battery: Double? = null, unplugged: Boolean = true): WatchCost? {
        var ended: WatchCost? = null
        change {
            settleLocked(at)
            if (saved.watch != null) ended = watchEndLocked(at, battery, unplugged)
            saved.watch = WatchCost(kind, at, batteryStart = battery?.takeIf { it >= 0 }, unplugged = unplugged, app = app.ifEmpty { null })
            watchMode(at)
        }
        return ended
    }

    /** (0.23.0) The watch on ended (only one of `kind`, when given): its costs, kept with the last 30 (null: none on). */
    fun watchEnd(at: Double, battery: Double? = null, unplugged: Boolean = true, kind: String? = null): WatchCost? {
        var out: WatchCost? = null
        change { if (saved.watch != null && (kind == null || saved.watch?.kind == kind)) { settleLocked(at); out = watchEndLocked(at, battery, unplugged) } }
        return out
    }

    /** A watch runs now. */
    val watching: Boolean get() = synchronized(lock) { saved.watch != null }

    /** (0.23.0) The day lines due, and the last day they're for (to mark written with `dayLinesKept` once they're kept). */
    data class DayLines(val lines: List<String>, val through: String?)

    /**
     * (0.23.0, docs/power-vectors.json `dayDue`) The day lines due at `at` (the first flush of a new day): one for each
     * finished day after the last one written, at most 3. Not marked written yet.
     */
    fun dayLinesPending(at: Double, longRides: Boolean): DayLines = synchronized(lock) {
        val today = dayKey(at)
        val due = PowerReport.dayDue(saved.days.map { it.day }, saved.dayLines, today)
        if (due.isEmpty()) return DayLines(emptyList(), null)
        settleLocked(at)
        val t = LocalDate.parse(today)
        val lines = due.mapNotNull { k -> saved.days.lastOrNull { it.day == k }?.let { PowerReport.dayLine(it, java.time.temporal.ChronoUnit.DAYS.between(LocalDate.parse(k), t).toInt(), longRides) } }
        DayLines(lines, due.last())
    }

    /** (0.23.0) The day lines through `day` are kept (in the field log, on the phone): marked written. */
    fun dayLinesKept(day: String) = change { if (saved.dayLines.let { it == null || it < day }) saved.dayLines = day }

    /** (0.23.0) The day lines due at `at`, marked written at once (`dayLinesPending`, then `dayLinesKept`). */
    fun dayLinesDue(at: Double, longRides: Boolean): List<String> {
        val d = dayLinesPending(at, longRides)
        d.through?.let { dayLinesKept(it) }
        return d.lines
    }

    /** The start of the day of `t` (seconds). */
    fun dayStart(t: Double): Double = Instant.ofEpochMilli((t * 1000).toLong()).atZone(zone).toLocalDate().atStartOfDay(zone).toEpochSecond().toDouble()

    /** Everything so far, the running intervals counted up to `at` (a deep copy). */
    fun snapshot(at: Double): Saved = synchronized(lock) {
        settleLocked(at)
        json.decodeFromString(Saved.serializer(), json.encodeToString(Saved.serializer(), saved))
    }

    fun clear() = synchronized(lock) { saved = Saved(); lastNet = null; dirty = true }

    /**
     * Written now (the running intervals counted up to `at` first). (0.23.0) One flush at a time, from any thread: each
     * stores what it read before the next one reads, so an older copy never lands over a newer one.
     *
     * (0.23.1, power P2 measure-L11 / ios-net-L16; review fix: as iOS) Only when the shared rule says so (`LogWrite.due`,
     * docs/power-save-vectors.json `logWrite`): `urgent` (going behind the screen, a ride's or a watch's end, a worker's
     * end, the service's end, a clear: every flush but the one planned after a change) at once when anything changed;
     * else an event's change [LogWrite.wait] after the last write (30 s in front, 2 minutes behind) and running time alone
     * at most every 5 minutes. Back: the seconds until a held event is due (to try again then), else null.
     */
    fun flush(at: Double, front: Boolean = true, urgent: Boolean = true): Double? {
        synchronized(storing) {
            val text = synchronized(lock) {
                settleLocked(at)
                val since = lastWrite?.let { at - it }
                if (!LogWrite.due(dirty, ran, since, front, urgent))
                    return if (dirty) maxOf(1.0, LogWrite.wait(front) - maxOf(0.0, since ?: 0.0)) else null
                dirty = false; ran = false; lastWrite = at
                json.encodeToString(Saved.serializer(), saved)
            }
            try { store(text) } catch (_: Exception) {}
            return null
        }
    }

    // MARK: inside the lock

    private inline fun change(body: () -> Unit) = synchronized(lock) { body(); dirty = true }

    /**
     * The running intervals counted up to `at`. (0.23.1, power P2 measure-L11) Marked only when some time or CPU really
     * went on: a flush with nothing new writes nothing; running time alone is not an event (`LogWrite`).
     */
    private fun settleLocked(at: Double) {
        var moved = watchAccrue(at)
        for ((k, v) in open.entries.toList()) {
            if (at > v.second) { add(k, v.first, v.second, at); open[k] = v.first to at; moved = true }
        }
        cpuReader?.invoke()?.let { if (addCPU(it, at)) moved = true }
        if (moved) ran = true
    }

    /** CPU time counted; true when any went on. */
    private fun addCPU(total: Double, at: Double): Boolean {
        if (!total.isFinite() || total < 0) return false
        val l = lastCPU
        var went = false
        if (l != null && total >= l) {
            val d = total - l
            if (d > 0) {
                withDay(at) { it.cpu += d }
                saved.ride?.let { it.cpu += d }
                saved.watch?.let { it.cpu += d }
                went = true
            }
        }
        lastCPU = total
        return went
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

    /** (0.23.0) The best GPS mode open now on any channel (best, then 10 m, then 100 m); null: none. */
    private fun bestOpen(): String? = open.filterKeys { it.startsWith("gps:") }.values.map { it.first.substringBefore("|") }
        .maxByOrNull { k -> GPSMode.entries.firstOrNull { it.key == k }?.weight ?: 0.0 }

    /**
     * (0.23.0, docs/power-vectors.json `watchLog`) The watch's GPS up to `at`: once per moment, in the best mode on then
     * on any channel (the GPS chip runs once, however many ask for it).
     */
    /** (0.23.0) The best mode on now, from `at` (never back before what's counted already). */
    private fun watchMode(at: Double) { watchGps = bestOpen()?.let { it to max(at, watchGps?.second ?: at) } }

    /** The watch's GPS time counted up to `at`; true when any went on. */
    private fun watchAccrue(at: Double): Boolean {
        val g = watchGps ?: return false
        val w = saved.watch
        var went = false
        if (w != null && at > g.second) { val from = max(g.second, w.start); if (at > from) { w.gps[g.first] = (w.gps[g.first] ?: 0.0) + (at - from); went = true } }
        if (at > g.second) watchGps = g.first to at
        return went
    }

    private fun withDay(at: Double, body: (BatteryDay) -> Unit) {
        val k = dayKey(at)
        saved.days.lastOrNull { it.day == k }?.let { if (app.isNotEmpty() && app !in it.apps) it.apps.add(app); body(it); return }
        val d = BatteryDay(k)
        if (app.isNotEmpty()) d.apps.add(app)
        body(d)
        saved.days.add(d)
        saved.days.sortBy { it.day }
        while (saved.days.size > KEEP_DAYS) saved.days.removeAt(0)
    }

    private fun watchEndLocked(at: Double, battery: Double?, unplugged: Boolean): WatchCost? {
        val w = saved.watch ?: return null
        w.end = at
        if (battery != null && battery >= 0) w.batteryEnd = battery
        if (!unplugged) w.unplugged = false
        saved.watch = null
        saved.watches.add(w)
        while (saved.watches.size > KEEP_WATCHES) saved.watches.removeAt(0)
        return w
    }

    private fun endLocked(at: Double, battery: Double?, unplugged: Boolean, legs: Int?): RideCost? {
        val r = saved.ride ?: return null
        saved.rideEndAt = at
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
            " · ${r.checks} checks · ${r.activityUpdates} notification updates · CPU ${duration(r.cpu)}" + reducedShare(r) +
            PowerReport.rideTail(r)

    /** " · GPS reduced 75%"; "" with GPS off. */
    fun reducedShare(r: RideCost): String {
        val (best, reduced) = split(r)
        if (best + reduced < 30) return ""
        return " · GPS reduced ${(reduced / (best + reduced) * 100).roundToInt()}%"
    }

    /** Everything as text, for "Copy as text" (0.23.0: with `longRides`, each day's day line, and the watches). */
    fun text(s: BatteryLog.Saved, today: Double, key: (Double) -> String, zone: ZoneId = ZoneId.systemDefault(), longRides: Boolean? = null): String {
        val out = ArrayList<String>()
        val m = mobile(s.days, today, key)
        out.add("Battery & data · mobile today ${mb(m.today)} · this week ${mb(m.week)}" + if (m.measured) "" else " (not measured)")
        for (d in s.days.reversed()) {
            out.add("${d.day} · GPS ${duration(d.gpsTotal)} · ${mb(d.bytes)} in ${d.requests} requests (${d.bursts} wakes) · mobile ${mb(d.mobile)}" +
                " · CPU ${duration(d.cpu)} · on screen ${duration(d.foreground)} · behind ${duration(d.background)}" +
                " · ${d.checks} checks · ${d.activityUpdates} updates" + (perHour(d)?.let { " · $it unplugged" } ?: ""))
            val k = kinds(d).map { "${it.kind.label} ${mb(it.bytes)}/${it.requests}" }
            if (k.isNotEmpty()) out.add("  " + k.joinToString(" · "))
            if (longRides != null) {
                val ago = try { java.time.temporal.ChronoUnit.DAYS.between(LocalDate.parse(d.day), LocalDate.parse(key(today))).toInt() } catch (_: Exception) { 0 }
                out.add("  " + PowerReport.dayLine(d, ago, longRides))
            }
        }
        for (w in s.watches.reversed()) out.add(PowerReport.watchLine(w))
        for (r in s.rides.reversed()) out.add(rideLine(r, zone) + reducedShare(r) + PowerReport.rideTail(r))
        return out.joinToString("\n")
    }
}
