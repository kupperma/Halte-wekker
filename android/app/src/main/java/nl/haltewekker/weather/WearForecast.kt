package nl.haltewekker.weather

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.Net
import nl.haltewekker.school.Timetable
import java.time.Instant
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/**
 * (0.10.24, iOS 0.43.3 `WearForecast.swift` / `Weather`) Open-Meteo's hours at a place for What to wear: two decimals
 * (about a kilometre), one small request per place, kept half an hour in memory and the last answer kept on the phone
 * (for no internet, up to 12 hours). Used by the screen and both widgets.
 */
object WearForecast {
    @Serializable
    data class Hour(val time: Double, val temp: Double, val feels: Double, val chance: Int, val rain: Double, val code: Int, val wind: Double, val uv: Double)

    /** One place's hours, and when they were asked when they're an older kept answer. */
    data class Series(val hours: List<Hour>, val kept: Double? = null)

    /** What a widget or the Home card shows: the items (the sentence is built from them) and the temperature. */
    data class Line(val items: List<WearTrip.Item>, val start: WearTrip.Wx, val wetLater: Boolean) {
        val sentence: String get() = WearTrip.sentence(items)
        val words: String get() = WearTrip.entryLine(start, wetLater)
        val tone: WearTrip.Tone get() = WearTrip.tone(start).let { if (it == WearTrip.Tone.RAIN) WearTrip.Tone.MILD else it }
    }

    private val json = Json { ignoreUnknownKeys = true }
    private val ser = ListSerializer(Hour.serializer())
    private val memo = ConcurrentHashMap<String, Pair<List<Hour>, Double>>()

    fun key(p: GeoPoint): String = String.format(Locale.ROOT, "%.2f,%.2f", p.lat, p.lon)

    fun parse(text: String): List<Hour> {
        val h = try { (json.parseToJsonElement(text) as? JsonObject)?.get("hourly") as? JsonObject } catch (_: Exception) { null } ?: return emptyList()
        fun nums(k: String): List<Double> = try { h[k]?.jsonArray?.map { it.jsonPrimitive.doubleOrNull ?: 0.0 } ?: emptyList() } catch (_: Exception) { emptyList() }
        val times = nums("time"); val t = nums("temperature_2m"); val f = nums("apparent_temperature"); val p = nums("precipitation_probability")
        val r = nums("precipitation"); val w = nums("weather_code"); val v = nums("wind_speed_10m"); val uv = nums("uv_index")
        val n = listOf(times.size, t.size, f.size, p.size, r.size, w.size, v.size).min()
        return (0 until n).map { i -> Hour(times[i], t[i], f[i], p[i].toInt(), r[i], w[i].toInt(), v[i], uv.getOrElse(i) { 0.0 }) }
    }

    /**
     * The hours at a place: in memory or kept on the phone for an hour ((0.23.1, power P2 and-net-L6) the kept answer
     * first: Open-Meteo's hours change little within one), else asked, else the kept answer (12 hours at most).
     */
    suspend fun series(c: Context, p: GeoPoint): Series {
        val k = key(p)
        val now = System.currentTimeMillis() / 1000.0
        memo[k]?.let { if (nl.haltewekker.core.PowerKeep.fresh(now - it.second, nl.haltewekker.core.PowerKeep.FORECAST)) return Series(it.first) }
        c.getSharedPreferences("wear", Context.MODE_PRIVATE).let { pr ->
            val at = pr.getFloat("fc.$k.at", 0f).toDouble()
            if (at > 0 && nl.haltewekker.core.PowerKeep.fresh(now - at, nl.haltewekker.core.PowerKeep.FORECAST)) {
                pr.getString("fc.$k", null)?.let { try { json.decodeFromString(ser, it) } catch (_: Exception) { null } }
                    ?.takeIf { it.isNotEmpty() }?.let { memo[k] = it to at; return Series(it) }
            }
        }
        val a = Net.get("https://api.open-meteo.com/v1/forecast", listOf("latitude" to String.format(Locale.ROOT, "%.2f", p.lat),
            "longitude" to String.format(Locale.ROOT, "%.2f", p.lon),
            "hourly" to "temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code,wind_speed_10m,uv_index",
            "forecast_days" to "2", "timeformat" to "unixtime", "timezone" to "auto"))
        val prefs = c.getSharedPreferences("wear", Context.MODE_PRIVATE)
        val h = if (a.ok) parse(a.text) else emptyList()
        if (h.isNotEmpty()) {
            memo[k] = h to now
            prefs.edit().putString("fc.$k", json.encodeToString(ser, h)).putFloat("fc.$k.at", now.toFloat()).apply()
            return Series(h)
        }
        val at = prefs.getFloat("fc.$k.at", 0f).toDouble()
        val kept = prefs.getString("fc.$k", null)?.let { try { json.decodeFromString(ser, it) } catch (_: Exception) { null } }
        if (kept != null && now - at < 12 * 3600) return Series(kept, at)
        return Series(emptyList())
    }

    fun at(hours: List<Hour>, t: Double): Hour? = hours.lastOrNull { it.time <= t } ?: hours.firstOrNull()

    /** As iOS's `WeatherHour.wet`: rain likely or some expected. */
    fun wet(h: Hour): Boolean {
        if (h.rain >= 0.2 || h.chance >= 45) return true
        val rainy = h.code in 51..67 || h.code in 71..86 || h.code >= 95
        return rainy && h.chance >= 20
    }

    fun wx(h: Hour, rainUntil: Int? = null): WearTrip.Wx {
        val hr = Instant.ofEpochSecond(h.time.toLong()).atZone(Timetable.amsterdam).hour
        return WearTrip.Wx(h.temp, h.feels, wet(h), h.rain, h.wind, h.code, h.uv, hr in 7..18, rainUntil)
    }

    /** The outfit for a ride: where you set off when you leave, where you're going when you get there. */
    fun line(from: List<Hour>, to: List<Hour>, leave: Double, arrive: Double): Line? {
        val a = at(from, leave) ?: return null
        val start = wx(a)
        val outdoor = listOfNotNull(start, at(to.ifEmpty { from }, arrive)?.let { wx(it) })
        val o = WearTrip.outfit(outdoor, start, emptyList(), false)
        return Line(o.items, start, !start.wet && outdoor.any { it.wet })
    }
}
