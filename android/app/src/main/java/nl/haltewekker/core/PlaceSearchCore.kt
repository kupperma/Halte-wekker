package nl.haltewekker.core

import java.text.Normalizer
import kotlin.math.cos
import kotlin.math.sqrt

/**
 * (0.21.4, iOS `PlaceSearchCore` 0.54.4) The place search's own rules, pure (docs/place-search-vectors.json): which
 * searches to send (a school's short name also as its full name: "KW1C Veghel" → "Koning Willem I College Veghel"), a
 * result's town (the place, "Veghel", not the municipality, "Meierijstad"), results with the same name kept apart unless
 * they're within 75 m, a town or street in the search narrowing the results, nearest first and one per town first, and
 * the line under each result. Field case (4 Dec 2026): a student at KW1C in Veghel only saw the 's-Hertogenbosch campus.
 */
object PlaceSearchCore {
    /**
     * `kind`: "stop", "address" or "place". `town`: the place ("Veghel"); `area`: the municipality, for matching only.
     * `country`: "NL", "BE"… ("" when not known: counted as the Netherlands).
     */
    data class Candidate(val id: String, val name: String, val town: String, val area: String = "", val street: String = "",
                         val lat: Double, val lon: Double, val kind: String, val country: String = "")

    data class Area(val name: String, val level: Double, val isDefault: Boolean)

    const val LIMIT = 8
    const val SAME_SPOT = 75.0

    fun fold(s: String): String {
        val t = s.replace('’', '\'').replace('‘', '\'')
        // (Berlin, 0.24.0) ß (and ẞ, lower-cased to it) as "ss": "Friedrichstrasse" finds Friedrichstraße; no Dutch name has
        // one. docs/germany-vectors.json `fold`
        return Normalizer.normalize(t, Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").lowercase().trim().replace("ß", "ss")
    }

    private val roman = mapOf("i" to "1", "ii" to "2", "iii" to "3", "iv" to "4")

    /** Lower case, no accents, split at anything that isn't a letter or digit; "I" as a number is "1". */
    fun words(s: String): List<String> =
        fold(s).map { if (it.isLetterOrDigit()) it else ' ' }.joinToString("").split(' ').filter { it.isNotEmpty() }.map { roman[it] ?: it }

    /** The search as typed, and with a known short name written out (each group: the full name, then other names). At most 3. */
    fun queries(q: String, aliases: List<List<String>>): List<String> {
        val t = q.trim()
        val out = if (t.isEmpty()) mutableListOf() else mutableListOf(t)
        val qw = words(t)
        for (g in aliases) {
            val full = g.firstOrNull() ?: continue
            val fw = words(full)
            for (al in g.drop(1)) {
                val aw = words(al)
                if (aw.isEmpty() || aw == fw || aw.size > qw.size) continue
                for (s in 0..(qw.size - aw.size)) {
                    if (qw.subList(s, s + aw.size) != aw) continue
                    val e = (qw.subList(0, s) + listOf(full) + qw.subList(s + aw.size, qw.size)).joinToString(" ")
                    if (e !in out && out.size < 3) out.add(e)
                    break
                }
            }
        }
        return out
    }

    /** A result's town: its place (admin level 10, else the nearest from 7 up), else the default area; and the default area. */
    fun town(areas: List<Area>): Pair<String, String> {
        var best: Area? = null
        for (a in areas) if (a.level in 7.0..10.0 && (best == null || a.level > best.level)) best = a
        val dflt = areas.firstOrNull { it.isDefault }
        return ((best ?: dflt ?: areas.firstOrNull())?.name ?: "") to (dflt?.name ?: "")
    }

    fun metres(aLat: Double, aLon: Double, bLat: Double, bLon: Double): Double {
        val r = Math.PI / 180
        val x = (bLon - aLon) * r * cos((aLat + bLat) / 2 * r)
        val y = (bLat - aLat) * r
        return sqrt(x * x + y * y) * 6_371_000
    }

    /** Each place once: the same id, or the same name within 75 m (street and town kept from either). Same name further apart: both. */
    fun dedupe(list: List<Candidate>): List<Candidate> {
        val out = ArrayList<Candidate>()
        for (c in list) {
            val n = fold(c.name)
            val i = out.indexOfFirst { o -> (c.id.isNotEmpty() && o.id == c.id) || (fold(o.name) == n && metres(o.lat, o.lon, c.lat, c.lon) < SAME_SPOT) }
            if (i >= 0) {
                var o = out[i]
                if (o.street.isEmpty() && c.street.isNotEmpty()) o = o.copy(street = c.street)
                if (o.town.isEmpty() && c.town.isNotEmpty()) o = o.copy(town = c.town)
                out[i] = o
                continue
            }
            out.add(c)
        }
        return out
    }

    private fun has(w: String, hay: List<String>) = hay.any { it.startsWith(w) }

    /** 0: every word in the name; 1: some in the name, the rest in town or street; 2: all in town or street; 3: a word it hasn't got. */
    fun tier(qset: List<String>, c: Candidate): Int {
        val n = words(c.name)
        val p = words(listOf(c.town, c.area, c.street).joinToString(" "))
        var inName = 0
        for (w in qset) {
            if (has(w, n)) inName++ else if (!has(w, p)) return 3
        }
        if (inName == qset.size) return 0
        return if (inName > 0) 1 else 2
    }

    /**
     * The results to show: each place once; when some have every word of the search (name, town or street), only those;
     * the best match first, then nearest to `near` (else those in the Netherlands first, then as answered), one per name and town before a second in the same
     * town (so every campus shows); at most `limit`.
     */
    /** (0.21.9) A result outside the Netherlands (only told apart when there's no spot to sort by). */
    fun abroad(c: Candidate): Boolean = c.country.isNotEmpty() && c.country != "NL"

    fun rank(q: String, list: List<Candidate>, near: GeoPoint?, aliases: List<List<String>>, limit: Int = LIMIT): List<Candidate> {
        val d = dedupe(list)
        val qsets = queries(q, aliases).map(::words).filter { it.isNotEmpty() }
        if (qsets.isEmpty()) return d.take(limit)
        val tiers = d.map { c -> qsets.minOf { tier(it, c) } }
        var keep = d.indices.filter { tiers[it] < 3 }
        if (keep.isEmpty()) keep = d.indices.toList()
        // (0.21.9) no spot (no location, no home yet: the setup's school step): the Netherlands first, then as answered
        // (a field case: "Sint Lucas" listed six Belgian hospitals and stops before Sint Lucas Eindhoven)
        fun key(i: Int): Double = near?.let { metres(it.lat, it.lon, d[i].lat, d[i].lon) } ?: ((if (abroad(d[i])) 1e9 else 0.0) + i)
        val cmp = compareBy<Int>({ key(it) }, { it })
        val out = ArrayList<Int>()
        for (t in keep.map { tiers[it] }.toSortedSet()) {
            val groups = LinkedHashMap<String, MutableList<Int>>()
            for (i in keep) if (tiers[i] == t) groups.getOrPut(fold(d[i].name) + "|" + fold(d[i].town)) { ArrayList() }.add(i)
            val members = groups.values.map { it.sortedWith(cmp) }
            val order = members.sortedWith(compareBy<List<Int>>({ key(it[0]) }, { it[0] }))
            var r = 0
            while (true) {
                var any = false
                for (m in order) if (r < m.size) { out.add(m[r]); any = true }
                if (!any) break
                r++
            }
        }
        return out.take(limit).map { d[it] }
    }

    /** The best tier any of `list` has for the search (3: none has every word). */
    fun bestTier(q: String, list: List<Candidate>, aliases: List<List<String>>): Int {
        val qsets = queries(q, aliases).map(::words).filter { it.isNotEmpty() }
        var best = 3
        for (c in list) for (s in qsets) best = minOf(best, tier(s, c))
        return best
    }

    /** Places before stops when one matches the search better than every stop ("KW1C Veghel"); else stops first, as always. */
    fun placesFirst(q: String, stops: List<Candidate>, places: List<Candidate>, aliases: List<List<String>>): Boolean {
        val p = bestTier(q, places, aliases)
        return p < 3 && p < bestTier(q, stops, aliases)
    }

    /** The line under a result: "Veghel · Muntelaar", "Stop · Veghel" (the street left out when the name has it). */
    fun sub(c: Candidate): String {
        val parts = ArrayList<String>()
        if (c.kind == "stop") parts.add("Stop")
        if (c.town.isNotEmpty()) parts.add(c.town)
        if (c.street.isNotEmpty() && !fold(c.name).contains(fold(c.street))) parts.add(c.street)
        return parts.joinToString(" · ")
    }

    /** The places among `list` that still need a street (from a reverse search), the first `max`. */
    fun needStreet(list: List<Candidate>, max: Int = 6): List<Int> = list.indices.filter { list[it].kind == "place" && list[it].street.isEmpty() }.take(max)

    /** The street of the nearest result with one within `within` m of a spot (a reverse search's answer), else null. */
    fun streetNear(list: List<Candidate>, lat: Double, lon: Double, within: Double = 150.0): String? =
        list.filter { it.street.isNotEmpty() }.map { metres(lat, lon, it.lat, it.lon) to it.street }
            .filter { it.first <= within }.minByOrNull { it.first }?.second
}
