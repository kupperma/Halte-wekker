package nl.haltewekker.travel

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.IRail
import nl.haltewekker.data.Net
import nl.haltewekker.data.Ride
import nl.haltewekker.friends.FriendRelay
import nl.haltewekker.friends.NSCodes
import java.util.concurrent.ConcurrentHashMap

/**
 * (iOS 0.42.18 `NSStore.loadCrowd`) How full a train is expected to be, for Fastest trip's "Often full": NS's crowd
 * forecast (relay `/ns/trips`, `crowdForecast` LOW/MEDIUM/HIGH → 1/2/3) between the first train's station and the
 * last train's, kept 5 minutes per half hour; in Belgium iRail's occupancy from the station's board (`/be/liveboard`).
 * By train number. 0: not known. Buses still go by your own answers (`BusyStore`).
 */
object TrainCrowd {
    private val crowd = ConcurrentHashMap<String, Int>()
    private val asked = ConcurrentHashMap<String, Double>()
    @Volatile private var offUntil = 0.0
    /** Bumped when a forecast came in (the screen redraws). */
    val changed = MutableStateFlow(0)

    private fun now() = System.currentTimeMillis() / 1000.0

    /**
     * A train's forecast (1 quiet, 2 busy, 3 very busy; 0 not known): NS's by its number, else iRail's. (Berlin, 0.24.0)
     * A ride in Germany: 0, never a Dutch train's forecast by the same number (S-Bahn numbers are NS numbers too).
     */
    fun of(r: Ride): Int = if (!asks(r)) 0 else crowd[r.num] ?: crowd["be:" + r.num] ?: 0

    /** A train with a number, not in Germany: its forecast may be looked up by that number (Dutch and Belgian as before). */
    fun asks(r: Ride): Boolean = r.isTrain && r.num.isNotEmpty() && !nl.haltewekker.core.Country.onlyGermany(nl.haltewekker.live.LiveNeed.stops(r))

    /** A way's crowd as iOS fills it on the first train: its fullest train. */
    fun of(t: DoorTrip): Int = t.rides.filter { it.isTrain }.maxOfOrNull { of(it) } ?: 0

    /** NS's planner answer: train number → 1…3. */
    fun parseTrips(text: String?): Map<String, Int> {
        val o = try { Json.parseToJsonElement(text ?: return emptyMap()) as? JsonObject } catch (_: Exception) { null } ?: return emptyMap()
        val out = HashMap<String, Int>()
        for (tr in (o["trips"] as? JsonArray).orEmpty()) {
            for (l in ((tr as? JsonObject)?.get("legs") as? JsonArray).orEmpty()) {
                val x = l as? JsonObject ?: continue
                val n = ((x["product"] as? JsonObject)?.get("number") as? JsonPrimitive)?.content ?: ""
                val lv = level((x["crowdForecast"] as? JsonPrimitive)?.content)
                if (n.isNotEmpty() && lv > 0) out[n] = lv
            }
        }
        return out
    }

    fun level(s: String?): Int = when (s?.uppercase()) { "LOW" -> 1; "MEDIUM" -> 2; "HIGH" -> 3; else -> 0 }

    /** The forecasts for these ways' trains (a few requests at most; kept). */
    suspend fun load(c: Context, trips: List<DoorTrip>) {
        val codes = NSCodes.get(c)
        val groups = HashMap<String, Double>()
        val boards = HashSet<String>()
        for (t in trips) {
            val f = t.rides.firstOrNull { it.isTrain } ?: continue
            val a = codes.railCode(f.fromId, f.fromStop, f.fromLat, f.fromLon) ?: continue
            if (a.startsWith("be:")) { boards.add(a); continue }
            val last = t.rides.lastOrNull { it.isTrain } ?: f
            val b = codes.code("", last.toStop) ?: continue
            if (b == a) continue
            val k = "$a>$b"
            if (groups[k]?.let { f.scheduledDeparture < it } != false) groups[k] = f.scheduledDeparture
        }
        var got = false
        for ((k, at) in groups.entries.take(4)) {
            val (a, b) = k.split(">")
            if (trips(a, b, at)) got = true
        }
        for (code in boards.take(2)) if (belgian(code)) got = true
        if (got) changed.value = changed.value + 1
    }

    private suspend fun trips(from: String, to: String, at: Double): Boolean {
        val k = "$from>$to@${(at / 1800).toLong()}"
        val n = now()
        if (asked[k]?.let { n - it < 300 } == true || n < offUntil) return false
        asked[k] = n
        if (asked.size > 100) asked.clear()
        val whenIso = java.time.Instant.ofEpochSecond((maxOf(at, n) - 300).toLong()).toString()
        val a = Net.get(FriendRelay.BASE + "/ns/trips", listOf("from" to from, "to" to to, "dateTime" to whenIso))
        if (a.status != 200) {
            if (a.status != 400 && a.status != -1) offUntil = n + 600
            return false
        }
        val m = parseTrips(a.text)
        crowd.putAll(m)
        return m.isNotEmpty()
    }

    private suspend fun belgian(code: String): Boolean {
        val k = "board:$code"
        val n = now()
        if (asked[k]?.let { n - it < 120 } == true) return false
        asked[k] = n
        val p = nl.haltewekker.core.Country.liveboardParams(code) ?: return false
        val a = Net.get(FriendRelay.BASE + "/be/liveboard", p)
        if (a.status != 200) return false
        var any = false
        for (d in IRail.departures(a.text).orEmpty()) if (d.num.isNotEmpty() && d.crowd > 0) { crowd["be:" + d.num] = d.crowd; any = true }
        return any
    }
}
