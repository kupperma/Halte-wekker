package nl.haltewekker.weather

import android.content.Context
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import nl.haltewekker.App
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.school.ManualWeek
import nl.haltewekker.school.SchoolAlarm
import nl.haltewekker.school.Timetable
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale
import kotlin.math.max
import kotlin.math.min

/** (0.10.24, iOS 0.43.3 `WearShown`) What the What to wear screen shows for one ride; `WearScreen` draws it as it is. */
data class WearShown(
    val segment: String, val segmentTime: String, val lead: String, val soon: String?,
    val banner: Banner? = null, val waiting: Boolean = false,
    val items: List<WearTrip.Item> = emptyList(), val temp: String = "", val feels: String = "", val tone: WearTrip.Tone = WearTrip.Tone.MILD,
    val sky: String = "", val skyIcon: String = "cloud", val asOf: String? = null,
    val reason: WearTrip.Reason? = null, val change: Pair<String, String>? = null,
    val tripTitle: String, val tripTime: String, val rows: List<Row>,
    val homeIcon: String = "house", val homeTitle: String = "", val homeLine: String = "",
    val chartTitle: String = "", val chart: Chart? = null,
) {
    data class Row(val time: String, val kind: WearTrip.Kind, val title: String, val detail: String, val feels: String? = null,
                   val tone: WearTrip.Tone = WearTrip.Tone.MILD, val line: String = "", val train: Boolean = false)
    data class Chart(val start: Int, val end: Int, val points: List<WearTrip.Hour>, val bands: List<IntRange>, val rain: List<IntRange>, val labels: List<WearTrip.Label>)
    sealed interface Banner {
        data object Loading : Banner
        data class Offline(val sub: String) : Banner
        data class NoRide(val sub: String) : Banner
    }
}

/**
 * (0.10.24, iOS 0.43.3 `WearStore`) The What to wear screen's rides and their weather: Out and Back for today (the Home
 * card's trip, today's school trip), moving to tomorrow after the last ride; with no ride, your usual school day (the
 * last trips seen, at their usual time). The weather is Open-Meteo's at each step of the trip (where you set off,
 * each change, where you're going) at the hour you're there, one small request per place (`WearForecast`).
 */
object WearStore {
    private val _shown = MutableStateFlow<List<WearShown>>(emptyList())
    val shown: StateFlow<List<WearShown>> = _shown
    val selected = MutableStateFlow(0)
    private val _loading = MutableStateFlow(false)
    val loading: StateFlow<Boolean> = _loading
    /** The Home card's line for its ride: (trip id, the outfit). */
    private val _entry = MutableStateFlow<Pair<String, WearForecast.Line>?>(null)
    val entry: StateFlow<Pair<String, WearForecast.Line>?> = _entry

    private data class Card(val trip: DoorTrip, val toHome: Boolean, val dest: String)
    /** `id`: the trip it was found as (a Now trip is cut to the part still ahead, which has another id). */
    private data class RidePlan(val trip: DoorTrip, val dest: String, val toHome: Boolean, val usual: Boolean, val day: Int,
                                val id: String = trip.id, val now: Boolean = false)

    /** (0.19.x) The current trip for Now, cut to the part still ahead: (trip, to home, where to, its id). */
    data class Current(val trip: DoorTrip, val toHome: Boolean, val dest: String, val id: String, val started: Boolean)

    private var card: Card? = null
    private var last: Pair<String, Double>? = null
    private val lock = Mutex()
    private val json = Json { ignoreUnknownKeys = true }
    private val hm = SimpleDateFormat("HH:mm", Locale.ROOT)
    private fun hhmm(t: Double) = hm.format(Date((t * 1000).toLong()))
    private fun now() = System.currentTimeMillis() / 1000.0

    private fun midnight(t: Double): Double =
        Instant.ofEpochSecond(t.toLong()).atZone(Timetable.amsterdam).toLocalDate().atStartOfDay(Timetable.amsterdam).toEpochSecond().toDouble()
    private fun minutes(t: Double, m0: Double): Int = Math.floor((t - m0) / 60).toInt()

    /** The Home card's trip: remembered as your usual way there (or back), and its outfit worked out. */
    suspend fun offer(c: Context, t: DoorTrip, toHome: Boolean, dest: String) {
        if (card?.trip?.id == t.id && _entry.value?.first == t.id) return
        card = Card(t, toHome, dest)
        c.getSharedPreferences("wear", Context.MODE_PRIVATE).edit()
            .putString(if (toHome) "usualBack" else "usualOut", json.encodeToString(DoorTrip.serializer(), t)).apply()
        refresh(c, force = false)
    }

    private fun usual(c: Context, key: String): DoorTrip? =
        c.getSharedPreferences("wear", Context.MODE_PRIVATE).getString(key, null)?.let { try { json.decodeFromString(DoorTrip.serializer(), it) } catch (_: Exception) { null } }

    private fun shifted(t: DoorTrip, at: Double): DoorTrip {
        val d = at - t.start
        return DoorTrip(t.rides.map { it.copy(departure = it.departure + d, scheduledDeparture = it.scheduledDeparture + d, arrival = it.arrival + d,
            scheduledArrival = it.scheduledArrival + d, live = false, cancelled = false) }, t.start + d, t.end + d)
    }

    private fun rides(c: Context, now: Double): Triple<RidePlan?, RidePlan?, Pair<Int, Boolean>> {
        val prof = (c.applicationContext as App).store.profile.value
        val school = prof.school?.name ?: "School"
        val m0 = midnight(now)
        val today = ManualWeek.dayKey(now, Timetable.amsterdam)
        var out: RidePlan? = null
        var back: RidePlan? = null
        card?.let { k -> if (midnight(k.trip.start) == m0) { val p = RidePlan(k.trip, k.dest, k.toHome, false, 0); if (k.toHome) back = p else out = p } }
        SchoolAlarm.load(c)
        val week = SchoolAlarm.week.value
        if (out == null) week.firstOrNull { it.day == today }?.trip?.let { out = RidePlan(it, school, false, false, 0) }
        val pick = WearTrip.pick(minutes(now, m0), out?.let { minutes(it.trip.start, m0) }, back?.let { minutes(it.trip.start, m0) })
        if (pick.first == 0) {
            if (out == null && back == null) usual(c, "usualOut")?.let { u ->
                val at = week.firstOrNull { it.day == today }?.leave ?: (m0 + WearDay.DEFAULT_LEAVE * 60)
                out = RidePlan(shifted(u, at), school, false, true, 0)
            }
            return Triple(out, back, pick)
        }
        val t0 = m0 + 86400 + 3600 * 2   // (a time on tomorrow, past any clock change)
        val tomorrow = ManualWeek.dayKey(t0, Timetable.amsterdam)
        val p = week.firstOrNull { it.day == tomorrow }
        val o = p?.trip?.let { RidePlan(it, school, false, false, 1) }
            ?: usual(c, "usualOut")?.let { u -> RidePlan(shifted(u, p?.leave ?: (midnight(t0) + WearDay.DEFAULT_LEAVE * 60)), school, false, p?.leave == null, 1) }
        return Triple(o, null, 1 to false)
    }

    private fun place(t: DoorTrip, i: Int, toHome: Boolean, home: GeoPoint?, school: GeoPoint?): GeoPoint? {
        if (i >= t.rides.size) return t.last.to ?: if (toHome) home else school
        return t.rides[i].from ?: if (i == 0) (if (toHome) school else home) else (if (toHome) home else school)
    }

    private fun near(a: GeoPoint?, b: GeoPoint?): Boolean = a != null && b != null && nl.haltewekker.core.Geo.metres(a, b) < 400

    /**
     * (0.19.x) The trip you're on or about to take, found the way the dock finds it (`WearNow.current`): the ride that's
     * running, else the docked trip (watched; one Picked for later counts as planned), else a planned trip today (the
     * Home card's, today's school trip) leaving within about 2 h. Cut to the part still ahead (`WearNow.trim`).
     */
    fun current(c: Context, now: Double = now()): Current? {
        val prof = (c.applicationContext as App).store.profile.value
        val homeName = prof.home?.name ?: "Home"
        val m0 = midnight(now)
        fun m(x: Double) = minutes(x, m0)
        nl.haltewekker.ride.RideStore.load(c)
        val found = HashMap<String, Triple<DoorTrip, Boolean, String>>()
        val cands = mutableListOf<WearNow.Candidate>()
        fun add(src: WearNow.Source, t: DoorTrip, toHome: Boolean, dest: String) {
            if (t.rides.isEmpty()) return
            val key = src.name + ":" + t.id
            found[key] = Triple(t, toHome, if (toHome) "Home" else dest)
            cands += WearNow.Candidate(key, src, m(t.start), m(t.end), toHome)
        }
        nl.haltewekker.ride.RideStore.state.value?.takeIf { !it.finished }?.let { r ->
            val toHome = r.destination.equals("Home", true) || r.destination == homeName || near(r.trip.last.to, prof.home?.point)
            add(WearNow.Source.RIDE, r.trip, toHome, r.destination)
        }
        nl.haltewekker.ui.TripDockStore.docked.value?.let { d ->
            val toHome = d.place == prof.home || d.to.equals("Home", true) || d.to == homeName || near(d.place.point, prof.home?.point)
            add(if (d.planned) WearNow.Source.PLANNED else WearNow.Source.DOCK, d.trip, toHome, d.to)
        }
        val (out, back, pick) = rides(c, now)
        if (pick.first == 0) listOfNotNull(out, back).filter { !it.usual }.forEach { add(WearNow.Source.PLANNED, it.trip, it.toHome, it.dest) }
        val pickd = WearNow.current(cands, m(now)) ?: return null
        val (t, toHome, dest) = found[pickd.id] ?: return null
        val cut = WearNow.trim(t.rides.map { m(it.departure) to m(it.arrival) }, m(t.start), m(now))
        if (cut.from >= t.rides.size) return null
        val ahead = t.rides.drop(cut.from).mapIndexed { i, r -> if (i == 0 && !cut.walk) r.copy(walkBefore = 0) else r }
        val start = if (cut.walk) t.start else ahead.first().departure
        return Current(DoorTrip(ahead, start, t.end), toHome, dest, t.id, t.start < now)
    }

    suspend fun refresh(c: Context, force: Boolean) = lock.withLock {
        val now = now()
        val (out, back, pick) = rides(c, now)
        val cur = current(c, now)
        val m0 = midnight(now)
        fun ref(p: RidePlan?) = p?.let { WearNow.Ref(it.id, it.toHome, minutes(it.trip.start, m0)) }
        val curRef = cur?.let { WearNow.Ref(it.id, it.toHome, minutes(it.trip.start, m0)) }
        // the options there are: Now | Out | Back (one that is the Now trip drops out)
        val opts = WearNow.options(curRef, ref(out), ref(back))
        val nowPlan = cur?.let { RidePlan(it.trip, it.dest, it.toHome, false, 0, id = it.id, now = true) }
        val plans = opts.mapNotNull { when (it) { WearNow.Option.NOW -> nowPlan; WearNow.Option.OUT -> out; WearNow.Option.BACK -> back } }
        val key = (listOf(cur?.id ?: "-", cur?.trip?.id ?: "-") + plans.map { it.id } + pick.first.toString()).joinToString("|")
        val opening = if (nowPlan != null) 0 else if (pick.second) plans.indexOfFirst { it === back }.coerceAtLeast(0) else 0
        val l = last
        if (!force && l != null && l.first == key && now - l.second < 20 * 60 && _shown.value.isNotEmpty()) return@withLock
        val prof = (c.applicationContext as App).store.profile.value
        val home = prof.home?.point; val school = prof.school?.point
        fun other(i: Int): RidePlan? = plans.getOrNull(i)?.takeIf { !it.now }?.let { p -> plans.firstOrNull { !it.now && it !== p } }
        if (_shown.value.isEmpty() || l?.first != key) {
            _shown.value = plans.map { build(it, null, emptyMap(), now, waiting = true, offline = null, noForecast = false, home = home, school = school) }
            selected.value = opening
        }
        _loading.value = true
        try {
            val points = LinkedHashMap<String, GeoPoint>()
            for (p in plans) for (i in 0..p.trip.rides.size) place(p.trip, i, p.toHome, home, school)?.let { points[WearForecast.key(it)] = it }
            home?.let { points[WearForecast.key(it)] = it }
            val weather: Map<String, WearForecast.Series> = coroutineScope {
                points.map { (k, g) -> async { k to WearForecast.series(c, g) } }.associate { it.await() }
            }
            val none = weather.values.all { it.hours.isEmpty() }
            val kept = weather.values.mapNotNull { it.kept }.minOrNull()
            val built = plans.mapIndexed { i, p ->
                build(p, other(i), weather, now, waiting = none, offline = kept, noForecast = none, home = home, school = school)
            }
            _shown.value = built
            if (l?.first != key) selected.value = opening
            last = key to now
            card?.let { k ->
                val i = plans.indexOfFirst { it.id == k.trip.id }
                val s = built.getOrNull(i)
                if (s != null && !s.waiting) {
                    val g0 = place(k.trip, 0, k.toHome, home, school); val g1 = place(k.trip, k.trip.rides.size, k.toHome, home, school)
                    val from = g0?.let { weather[WearForecast.key(it)]?.hours } ?: emptyList()
                    val to = g1?.let { weather[WearForecast.key(it)]?.hours } ?: emptyList()
                    WearForecast.line(from, to, k.trip.start, k.trip.end)?.let { ln -> _entry.value = k.trip.id to ln.copy(items = s.items) }
                }
            }
        } finally { _loading.value = false }
    }

    private fun build(p: RidePlan, other: RidePlan?, weather: Map<String, WearForecast.Series>, now: Double, waiting: Boolean, offline: Double?,
                      noForecast: Boolean, home: GeoPoint?, school: GeoPoint?): WearShown {
        val t = p.trip
        val m0 = midnight(t.start)
        fun m(x: Double) = minutes(x, m0)
        val legs = t.rides.map { WearTrip.Leg(it.line, it.isTrain, it.fromStop, it.toStop, m(it.departure), m(it.arrival), it.walkBefore) }
        val steps = WearTrip.steps(m(t.start), m(t.end), legs, p.dest)
        val leave = m(t.start)
        val lead = if (p.now) WearNow.lead(p.toHome, p.dest, leave, m(t.end), minutes(now, m0))
            else WearTrip.lead(p.day, leave, p.toHome, if (p.toHome) (other?.dest ?: "") else "", p.usual)
        val span0 = max(0, m(t.end) - leave)
        val tripTime = if (span0 >= 60) "${span0 / 60} h ${String.format(Locale.ROOT, "%02d", span0 % 60)} min" else "$span0 min"
        val tripTitle = if (p.usual) "Usual trip to ${p.dest}" else if (p.toHome) "Your trip home" else "Your trip to ${p.dest}"
        val rows0 = steps.map { WearShown.Row(WearTrip.clock(it.at), it.kind, it.title, it.detail, line = it.line, train = it.train) }
        val segment = if (p.now) WearNow.Option.NOW.word else if (p.toHome) WearNow.Option.BACK.word else WearNow.Option.OUT.word
        var s = WearShown(segment, WearTrip.clock(leave), lead, WearTrip.soon(p.day, leave, minutes(now, m0)),
            banner = if (p.usual) WearShown.Banner.NoRide("Showing your usual school day.") else null, tripTitle = tripTitle, tripTime = tripTime, rows = rows0)
        fun series(g: GeoPoint?) = g?.let { weather[WearForecast.key(it)] }
        fun wxAt(ser: WearForecast.Series, at: Double): WearTrip.Wx? {
            val h = WearForecast.at(ser.hours, at) ?: return null
            val wets = ser.hours.map { minutes(it.time, m0) to WearForecast.wet(it) }
            return WearForecast.wx(h, WearTrip.wetUntil(wets, minutes(at, m0)))
        }
        val os = series(place(t, 0, p.toHome, home, school))
        val h0 = os?.let { wxAt(it, t.start) }
        if (waiting || os == null || h0 == null) {
            return s.copy(waiting = true, banner = if (noForecast) WearShown.Banner.Offline("No forecast yet. Try again when you're online.") else s.banner ?: WearShown.Banner.Loading)
        }
        val wx = steps.map { st ->
            if (!st.outdoor) null else series(place(t, st.place, p.toHome, home, school))?.let { ser ->
                val mid = m0 + st.at * 60 + st.minutes * 30
                WearForecast.at(ser.hours, mid)?.let { h ->
                    val wets = ser.hours.map { minutes(it.time, m0) to WearForecast.wet(it) }
                    WearForecast.wx(h, WearTrip.wetUntil(wets, st.at))
                }
            }
        }
        val ds = series(place(t, t.rides.size, p.toHome, home, school))
        val homeMin = if (p.toHome) m(t.end) else other?.let { minutes(it.trip.end, m0) }
        val (sa, sb) = WearTrip.span(leave, homeMin)
        val outEnd = m(t.end)
        val backStart = if (p.toHome) null else other?.let { minutes(it.trip.start, m0) }
        fun serAt(minute: Int): WearForecast.Series? = when {
            p.toHome -> if (minute < outEnd) os else ds ?: os
            minute < outEnd -> os
            backStart != null && minute >= backStart + 30 -> os
            else -> ds ?: os
        }
        val points = mutableListOf<WearTrip.Hour>()
        val rain = mutableListOf<IntRange>()
        var mm = sa
        while (true) {
            serAt(mm)?.let { ser -> WearForecast.at(ser.hours, m0 + mm * 60.0)?.let { h ->
                points += WearTrip.Hour(mm, h.feels)
                if (WearForecast.wet(h)) {
                    val a = max(sa, mm); val b = min(sb, (mm / 60 + 1) * 60)
                    val lr = rain.lastOrNull()
                    if (lr != null && lr.last >= a) rain[rain.size - 1] = lr.first..max(lr.last, b) else if (b > a) rain += a..b
                }
            } }
            if (mm >= sb) break
            mm = min(sb, (mm / 60 + 1) * 60)
        }
        val outdoor = wx.filterNotNull()
        val backWet = if (!p.toHome && other != null && ds != null) WearForecast.at(ds.hours, other.trip.start)?.let { WearForecast.wet(it) } ?: false else false
        val o = WearTrip.outfit(outdoor, h0, points, backWet)
        val coldest = outdoor.minOfOrNull { it.feels } ?: h0.feels
        val outWet = outdoor.any { it.wet }
        var homeTitle = ""; var homeLine = ""; var homeIcon = "house"
        if (p.toHome) {
            homeIcon = "calendar"
            val week = SchoolAlarm.week.value
            val t0 = m0 + 86400 + 7200
            val at = week.firstOrNull { it.day == ManualWeek.dayKey(t0, Timetable.amsterdam) }?.leave ?: (midnight(t0) + WearDay.DEFAULT_LEAVE * 60)
            homeTitle = "Tomorrow · leave ${hhmm(at)}"
            val hs = series(home)
            val h = hs?.let { WearForecast.at(it.hours, at) }
            homeLine = if (h != null && at - h.time < 3600) {
                val w = WearForecast.wx(h)
                WearTrip.nextLine(w, WearTrip.outfit(listOf(w), w, emptyList(), false).items, o.items)
            } else "The forecast for tomorrow comes later today."
        } else if (other != null && ds != null) {
            WearForecast.at(ds.hours, other.trip.start)?.let { h ->
                homeTitle = "Coming home · ${hhmm(other.trip.start)}"
                homeLine = WearTrip.backLine(WearForecast.wx(h), o.items, coldest, outWet)
            }
        } else if (ds != null) {
            WearForecast.at(ds.hours, m0 + sb * 60.0)?.let { h ->
                homeTitle = "Later at ${p.dest} · ${WearTrip.clock(sb)}"
                homeLine = WearTrip.backLine(WearForecast.wx(h), o.items, coldest, outWet)
            }
        }
        val bands = mutableListOf(leave..max(leave, outEnd))
        if (other != null && !p.toHome) {
            val a = minutes(other.trip.start, m0); val b = minutes(other.trip.end, m0)
            if (a < sb) bands += a..min(sb, max(a, b))
        }
        val rows = steps.mapIndexed { i, st ->
            val w = wx.getOrNull(i)
            WearShown.Row(WearTrip.clock(st.at), st.kind, st.title, WearTrip.detail(st, w), w?.let { WearTrip.deg(it.feels) },
                w?.let { WearTrip.tone(it) } ?: WearTrip.Tone.MILD, st.line, st.train)
        }
        val wetLater = !h0.wet && outdoor.any { it.wet }
        s = s.copy(items = o.items, temp = WearTrip.deg(h0.temp), feels = WearTrip.deg(h0.feels),
            tone = WearTrip.tone(h0).let { if (it == WearTrip.Tone.RAIN) WearTrip.Tone.MILD else it },
            sky = WearTrip.sky(h0, wetLater), skyIcon = skyIcon(h0), reason = WearTrip.reason(steps, wx),
            change = o.change?.let { WearTrip.changeTitle(it) to WearTrip.changeDetail(it) }, rows = rows,
            homeIcon = homeIcon, homeTitle = homeTitle, homeLine = homeLine,
            chartTitle = if (!p.toHome && homeMin == null) "Feels-like, until ${WearTrip.clock(sb)}" else "Feels-like, until home ${WearTrip.clock(sb)}",
            chart = WearShown.Chart(sa, sb, points, bands, rain, WearTrip.labels(sa, sb)))
        if (offline != null) {
            val age = max(0, ((now - offline) / 60).toInt())
            val ageText = if (age >= 60) "${age / 60} h ${String.format(Locale.ROOT, "%02d", age % 60)} min old" else "$age min old"
            s = s.copy(banner = WearShown.Banner.Offline("Forecast from ${hhmm(offline)}, $ageText"), asOf = "as of ${hhmm(offline)}")
        }
        return s
    }

    fun skyIcon(w: WearTrip.Wx): String = when (w.code) {
        0 -> if (w.day) "sun" else "moon"
        1, 2 -> if (w.day) "cloud_sun" else "cloud"
        in 51..67, in 80..82, in 95..99 -> "rain"
        in 71..77, 85, 86 -> "snow"
        else -> "cloud"
    }
}
