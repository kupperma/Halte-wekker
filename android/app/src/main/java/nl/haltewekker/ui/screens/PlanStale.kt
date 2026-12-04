package nl.haltewekker.ui.screens

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.travel.TripLoad

/**
 * (0.21.2, iOS 0.54.2 `PlanStale`) Plan's last good answer for each from and to (a few, on the phone), so a planner
 * that doesn't answer leaves the trips you saw a minute ago on screen, marked with their age (`TripLoad.staleUsable`),
 * instead of a bare chart.
 */
object PlanStale {
    @Serializable
    data class Saved(val trips: List<DoorTrip>, val at: Double, val lat: Double? = null, val lon: Double? = null) {
        val stale: TripLoad.Stale get() = TripLoad.Stale(at, lat, lon, trips.map { it.first.departure })
    }

    private const val PREFS = "planLastGood"
    private const val KEY = "lastGood"
    private const val MOST = 4
    private val json = Json { ignoreUnknownKeys = true }
    private val ser = MapSerializer(String.serializer(), Saved.serializer())

    /** The same from (where you are counts as one) and to, and when. */
    fun key(fromHere: Boolean, to: String, at: Double?, arriveBy: Boolean): String =
        (if (fromHere) "here" else "home") + ">" + to + "|" + (at?.let { (if (arriveBy) "arrive " else "leave ") + it.toLong() } ?: "now")

    private fun all(c: Context): Map<String, Saved> = try {
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)?.let { json.decodeFromString(ser, it) } ?: emptyMap()
    } catch (_: Exception) { emptyMap() }

    @Synchronized fun get(c: Context, key: String): Saved? = all(c)[key]

    @Synchronized fun put(c: Context, key: String, trips: List<DoorTrip>, from: GeoPoint?) {
        if (trips.isEmpty()) return
        val now = Iso.now()
        val m = all(c).toMutableMap()
        m[key] = Saved(trips, now, from?.lat, from?.lon)
        m.entries.removeAll { now - it.value.at > TripLoad.STALE_MAX_AGE }
        while (m.size > MOST) m.remove(m.minByOrNull { it.value.at }!!.key)
        try { c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, json.encodeToString(ser, m)).apply() } catch (_: Exception) {}
    }
}
