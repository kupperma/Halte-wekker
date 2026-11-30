package nl.haltewekker.weather

import java.util.Locale
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * (0.10.23, iOS 0.43.2 `WearTrip.swift`) What to wear, the "Answer first" screen (design D1): which ride, one line of
 * what to wear built from the same item list as its icons, the temperature when you leave, one reason from the real
 * trip (its walks and waits outside), the trip step by step with the outdoor parts marked, the way back in one line and
 * the hours from leaving until home. A layer change only when the feels moves 3° or more and holds for at least an
 * hour, until you are home. Pure, tested against docs/wear-trip-vectors.json. Times are minutes after the ride day's
 * midnight; temperatures °C.
 */
object WearTrip {
    enum class Item(val key: String, val word: String, val layer: Int?) {
        WINTER_COAT("winterCoat", "Winter coat", 0), COAT("coat", "Coat", 0), SWEATER("sweater", "Sweater", 1),
        TSHIRT("tshirt", "T-shirt", 2), SCARF("scarf", "Scarf", null), GLOVES("gloves", "Gloves", null),
        UMBRELLA("umbrella", "Umbrella", null), WATER("water", "Water", null), SUNGLASSES("sunglasses", "Sunglasses", null);

        /** The word inside a sentence ("scarf"; "T-shirt" keeps its capital). */
        val inner: String get() = if (this == TSHIRT) word else word.lowercase(Locale.ROOT)

        companion object { fun of(key: String): Item? = entries.firstOrNull { it.key == key } }
    }

    enum class Tone(val key: String) { COLD("cold"), RAIN("rain"), HEAT("heat"), MILD("mild") }
    enum class Kind(val key: String) { WALK("walk"), WAIT("wait"), RIDE("ride") }

    data class Leg(val line: String, val train: Boolean, val from: String, val to: String, val dep: Int, val arr: Int, val walkBefore: Int)

    /** One part of the trip. `place`: whose weather (0 where you set off, k the k-th leg's stop, legs.size where you go). */
    data class Step(
        val kind: Kind, val at: Int, val minutes: Int, val title: String, val detail: String,
        val line: String = "", val train: Boolean = false, val place: Int = 0, val target: String = "",
    ) {
        val outdoor: Boolean get() = kind != Kind.RIDE
    }

    data class Wx(
        val temp: Double, val feels: Double, val wet: Boolean = false, val rain: Double = 0.0, val wind: Double = 0.0,
        val code: Int = 3, val uv: Double = 0.0, val day: Boolean = true, val rainUntil: Int? = null,
    ) {
        val sunny: Boolean get() = code <= 1 && day
    }

    data class Hour(val minute: Int, val feels: Double)
    data class Change(val at: Int, val warmer: Boolean, val items: List<Item>, val bound: Int)
    data class Reason(val icon: String, val text: String, val tone: Tone)
    data class Label(val minute: Int, val text: String)
    data class Outfit(val items: List<Item>, val change: Change?)

    // MARK: numbers

    /** "−3°" (a real minus), "0°", "12°" (halves round away from zero, as Swift's `rounded()`). */
    fun deg(v: Double): String {
        val r = round(v)
        return if (r < 0) "−${-r}°" else "$r°"
    }

    private fun round(v: Double): Int = if (v < 0) -floor(-v + 0.5).toInt() else floor(v + 0.5).toInt()

    fun clock(m: Int): String = WearDay.clock(m)

    fun layer(feels: Double): Int = when {
        feels < 10 -> 0
        feels < 17 -> 1
        else -> 2
    }

    fun tone(w: Wx): Tone = when {
        w.wet -> Tone.RAIN
        w.feels >= 25 -> Tone.HEAT
        w.feels < 5 -> Tone.COLD
        else -> Tone.MILD
    }

    // MARK: the trip, step by step

    fun steps(start: Int, end: Int, legs: List<Leg>, dest: String): List<Step> {
        val f = legs.firstOrNull() ?: return emptyList()
        val last = legs.last()
        val out = mutableListOf<Step>()
        val w0 = if (f.walkBefore > 0) f.walkBefore else max(0, f.dep - start)
        if (w0 > 0) out += Step(Kind.WALK, start, w0, if (f.train) "Walk to the train" else "Walk to the bus", "$w0 min to ${f.from}", place = 0, target = f.from)
        legs.forEachIndexed { i, l ->
            out += Step(Kind.RIDE, l.dep, max(0, l.arr - l.dep), "to ${l.to}", "inside", l.line, l.train, i, l.to)
            if (i + 1 < legs.size) {
                val n = legs[i + 1]
                val gap = n.dep - l.arr
                if (gap >= 1) out += Step(Kind.WAIT, l.arr, gap, "Wait at ${n.from}", "$gap min ${if (n.train) "on the platform" else "at the stop"}", place = i + 1, target = n.from)
            }
        }
        val wEnd = end - last.arr
        if (wEnd >= 1) {
            val to = dest.ifEmpty { last.to }
            val home = to.lowercase(Locale.ROOT) == "home"
            out += Step(Kind.WALK, last.arr, wEnd, if (home) "Walk home" else "Walk to $to", if (home) "$wEnd min home" else "$wEnd min to $to",
                place = legs.size, target = if (home) "home" else to)
        }
        return out
    }

    fun detail(s: Step, w: Wx?): String {
        if (!s.outdoor || w == null) return s.detail
        val n = note(w) ?: return s.detail
        return s.detail + " · " + n
    }

    fun note(w: Wx): String? = when {
        w.wet -> if (w.rain >= 0.05) "rain, " + String.format(Locale.ROOT, "%.1f", w.rain) + " mm/h" else "rain likely"
        w.wind >= 25 -> "wind ${round(w.wind)} km/h"
        w.feels >= 25 && w.sunny -> "full sun"
        else -> null
    }

    // MARK: what to wear

    fun outfit(outdoor: List<Wx>, start: Wx, hours: List<Hour>, backWet: Boolean): Outfit {
        val feels = if (outdoor.isEmpty()) listOf(start.feels) else outdoor.map { it.feels }
        val coldest = feels.min()
        val warmest = feels.max()
        val main = when {
            coldest < -3 -> Item.WINTER_COAT
            coldest < 10 -> Item.COAT
            coldest < 17 -> Item.SWEATER
            else -> Item.TSHIRT
        }
        val items = mutableListOf(main)
        if (coldest < 2) items += Item.SCARF
        if (coldest < -3) items += Item.GLOVES
        val c = change(hours, coldest, items)
        if (c != null && c.warmer && main.layer == 0 && layer(c.bound.toDouble()) == 1) items += Item.SWEATER
        val wet = (if (outdoor.isEmpty()) start.wet else outdoor.any { it.wet }) || backWet
        if (wet) items += Item.UMBRELLA
        if (warmest >= 25) items += Item.WATER
        val all = outdoor.ifEmpty { listOf(start) }
        if (all.any { it.sunny && it.uv >= 3 }) items += Item.SUNGLASSES
        return Outfit(items.take(4), c)
    }

    fun change(hours: List<Hour>, from: Double, items: List<Item>): Change? {
        val main = items.firstOrNull()?.layer ?: return null
        val lastMinute = hours.lastOrNull()?.minute ?: return null
        for (i in hours.indices) {
            val f = hours[i].feels
            val c = layer(f)
            if (c == main || abs(f - from) < WearDay.HYSTERESIS || lastMinute - hours[i].minute < 60) continue
            val rest = hours.subList(i, hours.size).map { it.feels }
            val warmer = c > main
            val holds = if (warmer) rest.all { layer(it) >= c } else rest.all { layer(it) <= c }
            if (!holds) continue
            val list = if (warmer) items.filter { (it.layer ?: 0) < c && it != Item.UMBRELLA && it != Item.WATER && it != Item.SUNGLASSES }
                else if (c == 0) listOf(Item.COAT) else listOf(Item.SWEATER)
            if (list.isEmpty()) return null
            val bound = if (warmer) floor(rest.min()).toInt() else ceil(rest.max()).toInt()
            return Change(hours[i].minute, warmer, list, bound)
        }
        return null
    }

    fun sentence(items: List<Item>): String = items.mapIndexed { i, it -> if (i == 0) it.word else it.inner }.joinToString(", ")

    fun list(items: List<Item>): String {
        val w = items.mapIndexed { i, it -> if (i == 0) it.word else it.inner }
        if (w.size <= 1) return w.firstOrNull() ?: ""
        return w.dropLast(1).joinToString(", ") + " and " + w.last()
    }

    fun changeTitle(c: Change): String = "${list(c.items)} ${if (c.warmer) "off" else "on"} after ${clock(c.at)}"
    fun changeDetail(c: Change): String = "Feels ${c.bound}° or ${if (c.warmer) "more" else "less"} from then until you are home"

    // MARK: the reason

    fun reason(steps: List<Step>, wx: List<Wx?>): Reason? {
        val outside = steps.mapIndexedNotNull { i, s -> if (s.outdoor) wx.getOrNull(i)?.let { s to it } else null }
        if (outside.isEmpty()) return null
        outside.firstOrNull { it.second.wet }?.let { (s, w) ->
            val until = w.rainUntil?.let { "–" + clock(it) } ?: ""
            val part = if (s.kind == Kind.WAIT) "wait at ${s.target}" else walkTo(s.target)
            return Reason("rain", "Rain ${clock(s.at)}$until on your $part", Tone.RAIN)
        }
        var hot = outside[0]
        for (p in outside.drop(1)) if (p.second.feels > hot.second.feels || (p.second.feels == hot.second.feels && p.first.minutes > hot.first.minutes)) hot = p
        if (hot.second.feels >= 25) {
            val (s, w) = hot
            return Reason(if (w.sunny) "sun" else "thermo", "${phrase(s)}${if (w.sunny) " in full sun" else ""}, feels ${deg(w.feels)}", Tone.HEAT)
        }
        var cold = outside[0]
        for (p in outside.drop(1)) if (p.second.feels < cold.second.feels || (p.second.feels == cold.second.feels && p.first.minutes > cold.first.minutes)) cold = p
        val (s, w) = cold
        val windy = w.wind >= 20
        return Reason(if (windy) "wind" else "thermo", "${phrase(s)}${if (windy) " in wind" else ""}, feels ${deg(w.feels)}", tone(w))
    }

    fun phrase(s: Step): String = if (s.kind == Kind.WAIT) "${s.minutes} min wait at ${s.target}" else "${s.minutes} min " + walkTo(s.target)

    fun walkTo(target: String): String = if (target == "home") "walk home" else "walk to $target"

    fun wetUntil(hours: List<Pair<Int, Boolean>>, at: Int): Int? {
        var i = hours.indexOfFirst { it.first <= at && at < it.first + 60 }
        if (i < 0 || !hours[i].second) return null
        while (i + 1 < hours.size && hours[i + 1].second && hours[i + 1].first == hours[i].first + 60) i++
        return hours[i].first + 60
    }

    // MARK: the hours

    fun span(leave: Int, home: Int?): Pair<Int, Int> {
        val guess = if (leave < 12 * 60) 19 * 60 else leave + 180
        return leave to min(24 * 60 - 1, max(home ?: guess, leave + 60))
    }

    fun labels(start: Int, end: Int): List<Label> {
        fun hourText(m: Int) = if (m % 60 == 0) String.format(Locale.ROOT, "%02d", (m / 60) % 24) else clock(m)
        val out = mutableListOf<Label>()
        if (end - start <= 240) {
            out += Label(start, hourText(start))
            var h = (start / 60 + 1) * 60
            while (h < end) { if (h - start >= 15 && end - h >= 15) out += Label(h, hourText(h)); h += 60 }
            out += Label(end, hourText(end))
            return out
        }
        var h = (start / 60 + 1) * 60
        while (h < end) { if ((h / 60) % 2 == 0 && h - start >= 30 && end - h >= 30) out += Label(h, hourText(h)); h += 60 }
        return out
    }

    // MARK: the words around it

    fun sky(w: Wx, wetLater: Boolean): String {
        val rainy = w.code in 51..67 || w.code in 80..82 || w.code >= 95
        val snowy = w.code in 71..77 || w.code == 85 || w.code == 86
        var s = when (w.code) {
            0 -> if (w.day) "Sunny" else "Clear"
            1, 2 -> "Partly cloudy"
            45, 48 -> "Fog"
            in 51..57 -> "Drizzle"
            in 61..67, in 80..82 -> "Rain"
            in 71..77, 85, 86 -> "Snow"
            in 95..99 -> "Thunderstorms"
            else -> "Cloudy"
        }
        if (w.wet) { if (!rainy && !snowy) s += ", rain likely" } else s += ", dry" + if (wetLater) " when you leave" else ""
        if (w.day && w.uv >= 3) s += " · UV ${round(w.uv)}"
        return s
    }

    fun lead(day: Int, leave: Int, back: Boolean, place: String, usual: Boolean): String {
        val d = if (day >= 1) "Tomorrow" else "Today"
        if (usual) return "$d · usual school day, leave ${clock(leave)}"
        if (back) return "$d · leave ${if (place.isEmpty()) "" else "$place "}${clock(leave)}"
        return "${WearDay.title(day, leave)} · leave ${clock(leave)}"
    }

    fun soon(day: Int, leave: Int, now: Int): String? {
        if (day != 0) return null
        val d = leave - now
        return when {
            d in 1..59 -> "in $d min"
            d > -5 && d < 1 -> "now"
            else -> null
        }
    }

    fun pick(now: Int, out: Int?, back: Int?): Pair<Int, Boolean> {
        if (back != null && now > back + 5) return 1 to false
        if (out != null && now > out + 5) return if (back != null) 0 to true else 1 to false
        if (out == null && now >= WearDay.EVENING) return 1 to false
        return 0 to false
    }

    private fun words(w: Wx) = deg(w.temp) + ", " + if (w.wet) "rain" else if (w.sunny) "sunny, dry" else "dry"

    fun backLine(w: Wx, items: List<Item>, outFeels: Double, outWet: Boolean): String = words(w) + " · " + backAdvice(w, items, outFeels, outWet)

    fun backAdvice(w: Wx, items: List<Item>, outFeels: Double, outWet: Boolean): String {
        if (outWet && !w.wet && Item.UMBRELLA in items) return "umbrella stays in your bag"
        if (w.wet) return "umbrella for the way back"
        val main = items.firstOrNull()?.layer ?: 0
        val back = layer(w.feels)
        if (back > main) return if (back == 1) (if (Item.SWEATER in items) "the sweater is enough" else "a sweater is enough") else "a T-shirt is enough"
        if (back < main) return "colder than this morning"
        if (w.feels - outFeels >= WearDay.HYSTERESIS && main == 0) return "coat open is fine"
        if (outFeels - w.feels >= WearDay.HYSTERESIS) return "colder than this morning"
        return "same as this morning"
    }

    fun nextLine(w: Wx, items: List<Item>, before: List<Item>): String {
        val same = items.isNotEmpty() && items.first() == before.firstOrNull()
        return words(w) + " · " + if (same) "${items[0].word} again" else sentence(items)
    }

    fun entryLine(w: Wx, wetLater: Boolean): String {
        val s = sky(w, wetLater)
        return "${deg(w.temp)}, feels ${deg(w.feels)} · " + s.substring(0, 1).lowercase(Locale.ROOT) + s.substring(1)
    }
}
