package nl.haltewekker.core

import java.text.Normalizer

/*
 * (0.19.5, iOS 0.53.0 `HomeSearchCore.swift`) The home and its search, as the design council asked: which place chips
 * come first, their ETA and spoken labels, when the last way home shows and how loud, when a departure's minutes are
 * green, and the order of what search finds. Plain values; tested in `HomeSearchCoreTest` against
 * docs/home-search-vectors.json (iOS checks the same file).
 */
object HomeSearchCore {

    // MARK: the place chips

    /** A calendar event further than this (minutes) doesn't lead the chips. */
    const val CALENDAR_WINDOW = 180

    /** `kind`: "home", "school" or "custom". */
    data class ChipPlace(val id: String, val kind: String)

    /** The time-of-day habit: on a weekday from 05:00 to 12:00 you go to school, else home; at the weekend home. */
    fun habitKind(minuteOfDay: Int, weekend: Boolean): String =
        if (weekend) "home" else if (minuteOfDay in 300 until 720) "school" else "home"

    /**
     * The chips in order: (a) the next calendar event within 3 h (sooner first), (b) the time-of-day habit, (c) how often
     * you searched it (`recents`, newest first), then your own order. The place you're at (`at`) is left out. With
     * `previous` (this session's order) the order stays: places still there keep their places, new ones go after.
     */
    fun rank(places: List<ChipPlace>, at: String?, calendar: Map<String, Int>, recents: List<String>, minuteOfDay: Int,
             weekend: Boolean, previous: List<String>?): List<String> {
        val shown = places.filter { it.id != at }
        val habit = habitKind(minuteOfDay, weekend)
        fun key(i: Int, p: ChipPlace): Triple<Int, Int, Int> {
            val m = calendar[p.id]
            if (m != null && m in 0..CALENDAR_WINDOW) return Triple(0, m, i)
            if (p.kind == habit) return Triple(1, 0, i)
            val r = recents.indexOf(p.id)
            if (r >= 0) return Triple(2, r, i)
            return Triple(3, 0, i)
        }
        val ranked = shown.mapIndexed { i, p -> key(i, p) to p.id }
            .sortedWith(compareBy({ it.first.first }, { it.first.second }, { it.first.third })).map { it.second }
        if (previous == null) return ranked
        val keep = previous.filter { it in ranked }
        return keep + ranked.filter { it !in keep }
    }

    /** "22 min", "1 h 28"; null without a time. */
    fun eta(minutes: Int?): String? {
        val m = minutes ?: return null
        if (m < 0) return null
        if (m >= 60) return "${m / 60} h ${"%02d".format(m % 60)}"
        return "$m min"
    }

    /** "Home · 1 h 28", or the name alone. */
    fun chipLabel(name: String, minutes: Int?): String = eta(minutes)?.let { "$name · $it" } ?: name

    /** "1 hour 28 minutes", "22 minutes", "less than a minute". */
    fun spokenDuration(minutes: Int): String {
        if (minutes < 1) return "less than a minute"
        val h = minutes / 60; val r = minutes % 60
        val parts = ArrayList<String>()
        if (h > 0) parts.add("$h hour${if (h == 1) "" else "s"}")
        if (r > 0) parts.add("$r minute${if (r == 1) "" else "s"}")
        return parts.joinToString(" ")
    }

    /** "Home, 1 hour 28 minutes, suggested" (a prediction); a chip you picked drops "suggested" (it is selected instead). */
    fun chipSpoken(name: String, minutes: Int?, selected: Boolean): String {
        val parts = arrayListOf(name)
        if (minutes != null && minutes >= 0) parts.add(spokenDuration(minutes))
        if (!selected) parts.add("suggested")
        return parts.joinToString(", ")
    }

    // MARK: the last way home

    enum class LastHome(val key: String) { HIDDEN("hidden"), QUIET("quiet"), URGENT("urgent") }
    /** Shown from 2 h before you have to leave; urgent from 30 min. */
    const val LAST_HOME_SHOW_FROM = 7200.0
    const val LAST_HOME_URGENT_FROM = 1800.0

    /** `leave`: when you have to leave for the last way home tonight (seconds, as `now`). */
    fun lastHome(now: Double, leave: Double?): LastHome {
        if (leave == null) return LastHome.HIDDEN
        val d = leave - now
        if (d < 0 || d > LAST_HOME_SHOW_FROM) return LastHome.HIDDEN
        return if (d <= LAST_HOME_URGENT_FROM) LastHome.URGENT else LastHome.QUIET
    }

    // MARK: departure minutes

    enum class Tone(val key: String) { LIVE("live"), PLAIN("plain") }
    /** Minutes up to this are green (go now); later ones are plain text. */
    const val LIVE_MAX = 10

    fun minutesTone(minutes: Int?): Tone = if (minutes != null && minutes in 0..LIVE_MAX) Tone.LIVE else Tone.PLAIN

    // MARK: what search finds

    const val MIN_QUERY = 2

    data class Saved(val id: String, val name: String)
    /** A stop or place found: `kind` "stop", "address" or "place". */
    data class Hit(val id: String, val name: String, val kind: String)

    /** Lower case, without accents, trimmed. */
    fun norm(s: String): String =
        Normalizer.normalize(s.lowercase(), Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").trim()

    /** The words only: anything not a letter or digit is a space. */
    fun words(s: String): String =
        norm(s).map { if (it.isLetterOrDigit()) it else ' ' }.joinToString("").split(' ').filter { it.isNotEmpty() }.joinToString(" ")

    /** A stop that is a station: "Eindhoven Centraal", "Station Strijp-S", "Breda CS". */
    fun isStation(name: String): Boolean {
        val n = norm(name)
        val w = n.replace(",", " ").split(' ').filter { it.isNotEmpty() }
        return "station" in n || "centraal" in w || w.lastOrNull() == "cs"
    }

    fun wordPrefix(name: String, q: String): Boolean {
        val n = words(name); val k = words(q)
        return n.startsWith(k) || n.contains(" $k")
    }

    /**
     * What's typed, in order: your places first (a word starting with it, then anywhere in the name), then stations,
     * stops, and the rest (addresses, named places), each in the order found. "saved:<id>" or "hit:<id>". Enter takes
     * the first.
     */
    fun order(query: String, saved: List<Saved>, hits: List<Hit>): List<String> {
        val q = norm(query)
        if (q.length < MIN_QUERY) return emptyList()
        val s0 = saved.filter { wordPrefix(it.name, q) }
        val s1 = saved.filter { it !in s0 && norm(it.name).contains(q) }
        val names = (s0 + s1).map { norm(it.name) }.toSet()
        val hs = hits.filter { norm(it.name) !in names }
        val st = hs.filter { it.kind == "stop" && isStation(it.name) }
        val sp = hs.filter { it.kind == "stop" && it !in st }
        val ot = hs.filter { it.kind != "stop" }
        return (s0 + s1).map { "saved:${it.id}" } + (st + sp + ot).map { "hit:${it.id}" }
    }
}
