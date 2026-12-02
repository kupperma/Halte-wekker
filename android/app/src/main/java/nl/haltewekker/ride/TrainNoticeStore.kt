package nl.haltewekker.ride

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import nl.haltewekker.data.Net
import nl.haltewekker.data.Ride
import nl.haltewekker.data.Transit
import java.util.concurrent.ConcurrentHashMap

/**
 * (0.19.1, iOS 0.52.1) What NS says about the trains on screen and of your trip (`TrainNotice`): each station's board
 * from the relay (`/ns/departures`, at most once per 55 s), the rows that carry a notice, and a train's stops when it
 * ends early (whether it ends before your stop). The ride and the docked trip's watching look too (`look`): a train cut
 * short is told once, at normal priority, once per train per day.
 */
object TrainNoticeStore {
    data class Row(val num: String, val planned: Double?, val direction: String, val notices: List<TrainNotice.Notice>)
    data class Line(val num: String, val kind: TrainNotice.Kind, val text: String, val warn: Boolean, val cut: TrainNotice.Cut, val notice: TrainNotice.Notice)

    private val _rows = MutableStateFlow<Map<String, List<Row>>>(emptyMap())
    val rows: StateFlow<Map<String, List<Row>>> = _rows
    private val _stops = MutableStateFlow<Map<String, List<String>>>(emptyMap())
    val stops: StateFlow<Map<String, List<String>>> = _stops
    private val boardAt = ConcurrentHashMap<String, Double>()
    private val stopsAsked = ConcurrentHashMap<String, Double>()
    private var lastLook = 0.0

    private fun now() = System.currentTimeMillis() / 1000.0

    fun code(c: Context, r: Ride): String? =
        if (!r.isTrain) null else try { nl.haltewekker.friends.NSCodes.get(c).railCode(r.fromId, r.fromStop, r.fromLat, r.fromLon) } catch (_: Exception) { null }

    /** A station's board (NS only; a Belgian one has no notices), kept 55 s. */
    suspend fun board(code: String) {
        if (code.startsWith("be:")) return
        val t = now()
        if (t - (boardAt[code] ?: 0.0) < 55) return
        boardAt[code] = t
        val a = try { Net.get(nl.haltewekker.friends.FriendRelay.BASE + "/ns/departures", listOf("station" to code)) } catch (_: Exception) { null } ?: return
        if (a.status != 200) return
        val list = PlatformWatch.parse(a.text) ?: return
        val rows = list.mapNotNull { d ->
            val n = TrainNotice.notices(d.messages, cancelled = false)
            if (n.isEmpty()) null else Row(d.num, d.planned, d.direction, n)
        }
        if (_rows.value[code] != rows) _rows.value = _rows.value + (code to rows)
    }

    /** A train trip's stops' names, once (for `TrainNotice.cut`). */
    suspend fun stopsOf(tripId: String): List<String>? {
        _stops.value[tripId]?.let { return it }
        if (tripId.isEmpty() || now() - (stopsAsked[tripId] ?: 0.0) < 120) return null
        stopsAsked[tripId] = now()
        val s = try { Transit.trip(tripId)?.stops?.map { it.name } } catch (_: Exception) { null }
        if (s.isNullOrEmpty()) return null
        _stops.value = _stops.value + (tripId to s)
        return s
    }

    fun notices(rows: Map<String, List<Row>>, code: String, num: String, planned: Double): List<TrainNotice.Notice> {
        val list = rows[code] ?: return emptyList()
        val row = if (num.isNotEmpty()) list.firstOrNull { it.num == num } else list.firstOrNull { r -> r.planned?.let { kotlin.math.abs(it - planned) < 60 } ?: false }
        return row?.notices ?: emptyList()
    }

    private fun dutch() = TrainNotice.dutch(listOf(java.util.Locale.getDefault().toLanguageTag()))

    /** The lines for a ride. `exit`: where you get off it (null: not your ride). */
    fun lines(rows: Map<String, List<Row>>, stops: Map<String, List<String>>, code: String, r: Ride, exit: String?): List<Line> {
        val nl = dutch()
        return notices(rows, code, r.num, r.scheduledDeparture).filter { it.kind != TrainNotice.Kind.CANCELLED }.map { n ->
            val cut = if (n.kind != TrainNotice.Kind.ENDS_EARLY || n.station == null) TrainNotice.Cut.NO
                else if (exit.isNullOrEmpty()) TrainNotice.Cut.MAY
                else TrainNotice.cut(n.station, exit, stops[r.tripId], r.fromStop)
            Line(r.num, n.kind, TrainNotice.line(n, exit, cut, nl), TrainNotice.warns(n, cut), cut, n)
        }
    }

    /** A board's row (no train number, no exit): by its planned time and where it goes. */
    fun boardLines(rows: Map<String, List<Row>>, code: String, planned: Double, headsign: String): List<Line> {
        val row = rows[code]?.firstOrNull { r ->
            val p = r.planned ?: return@firstOrNull false
            kotlin.math.abs(p - planned) < 60 && (headsign.isEmpty() || r.direction.isEmpty() || TrainNotice.same(r.direction, headsign))
        } ?: return emptyList()
        val nl = dutch()
        return row.notices.filter { it.kind != TrainNotice.Kind.CANCELLED }.map { n ->
            val cut = if (n.kind == TrainNotice.Kind.ENDS_EARLY) TrainNotice.Cut.MAY else TrainNotice.Cut.NO
            Line(row.num, n.kind, TrainNotice.line(n, null, cut, nl), TrainNotice.warns(n, cut), cut, n)
        }
    }

    /**
     * The ride's or the docked trip's look (at most once a minute): the boards of its trains still to come (within 3
     * hours, up to 10 minutes after their time), and a train that ends before your stop told once per train per day.
     */
    suspend fun look(c: Context, rides: List<Ride>) {
        val t = now()
        if (t - lastLook < 55) return
        lastLook = t
        for (r in rides) {
            if (!r.isTrain || r.departure - t > 3 * 3600 || t - r.departure > 600) continue
            val code = code(c, r) ?: continue
            board(code)
            val n = TrainNotice.early(notices(_rows.value, code, r.num, r.scheduledDeparture)) ?: continue
            val st = n.station ?: continue
            val exit = r.toStop
            val cut = TrainNotice.cut(st, exit, stopsOf(r.tripId), r.fromStop)
            if (cut == TrainNotice.Cut.NO) continue
            tellCut(c, r, n, cut)
        }
    }

    private fun tellCut(c: Context, r: Ride, n: TrainNotice.Notice, cut: TrainNotice.Cut) {
        val day = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.ROOT).format(java.util.Date((r.scheduledDeparture * 1000).toLong()))
        val key = TrainNotice.toldKey(r.num.ifEmpty { r.tripId }, day)
        val prefs = c.getSharedPreferences("train_notice", Context.MODE_PRIVATE)
        val told = (prefs.getString("told", "") ?: "").split("\n").filter { it.isNotEmpty() }
        if (key in told) return
        prefs.edit().putString("told", (told + key).takeLast(40).joinToString("\n")).apply()
        val what = r.name.ifEmpty { "train" }
        val (title, body) = TrainNotice.alert(n, "${Notifications.time(r.scheduledDeparture)} $what", r.toStop, cut, dutch())
        Notifications.trainNotice(c, "cut-$key", title, body)
        nl.haltewekker.logs.FieldLog.ride("notice · ${r.num} ends at ${n.station}, ${cut.key} before ${r.toStop}: told")
    }
}
