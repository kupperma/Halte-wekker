package nl.haltewekker.ride

import java.text.Normalizer

/**
 * (0.19.1, iOS 0.52.1 `TrainNotice`) What NS says about one train on its departure board, read into notices: it ends
 * early somewhere ("Rijdt niet verder dan Tilburg door een defecte trein", "Ends at Tilburg due to a broken down train"),
 * it's cancelled, shorter or busy, or a plain warning or info line; and whether an early end cuts your ride short (it
 * ends before the stop you get off at). Pure; both apps against docs/train-notice-vectors.json.
 * (Field, 2 December: the 09:13 IC from Eindhoven to Den Haag ended at Tilburg and the app said nothing.)
 */
object TrainNotice {
    data class Message(val text: String, val style: String)

    enum class Kind(val key: String) { CANCELLED("cancelled"), ENDS_EARLY("endsEarly"), SHORTER("shorter"), BUSY("busy"), WARNING("warning"), INFO("info") }

    data class Notice(val kind: Kind, val station: String? = null, val reason: String? = null, val text: String = "")

    /** Does an early end cut your ride short: yes, no, or may (its stops aren't known, or the station isn't on them). */
    enum class Cut(val key: String) { NO("no"), YES("yes"), MAY("may") }

    private val endsLead = listOf(
        "rijdt niet verder dan ", "rijdt alleen tot ", "rijdt slechts tot ", "rijdt tot ", "eindigt in ", "eindigt te ",
        "does not run further than ", "doesn't run further than ", "does not run beyond ", "will not run beyond ",
        "terminates at ", "terminates in ", "ends at ", "ends in ", "only runs to ", "runs only to ",
    )
    private val reasonLead = listOf(" door ", " vanwege ", " wegens ", " due to ", " because of ", " owing to ")

    /** "Rijdt niet verder dan Tilburg door een defecte trein" → ("Tilburg", "defecte trein"). Null: not an early end. */
    fun endsAt(text: String): Pair<String, String?>? {
        val lower = text.lowercase()
        for (lead in endsLead) {
            val i = lower.indexOf(lead)
            if (i < 0) continue
            val before = lower.substring(0, i).trim()
            if (before.isNotEmpty() && !before.endsWith(":") && !before.endsWith(".") && !before.endsWith("trein") && !before.endsWith("train")) continue
            val rest = text.substring(i + lead.length)
            val restLower = rest.lowercase()
            var cut = rest.length
            var reason: String? = null
            for (rl in reasonLead) {
                val r = restLower.indexOf(rl)
                if (r in 0 until cut) { cut = r; reason = rest.substring(r + rl.length) }
            }
            for (stop in listOf(",", ";", " (", ". ")) {
                var from = 0
                while (true) {
                    val s = rest.indexOf(stop, from)
                    if (s < 0 || s >= cut) break
                    // ("Rotterdam C. door…": a short word's dot is part of the name)
                    val word = rest.substring(0, s).split(" ").last()
                    if (stop == ". " && word.length <= 2) { from = s + stop.length; continue }
                    cut = s; reason = null
                    break
                }
            }
            var station = rest.substring(0, cut).trim()
            if (station.endsWith(".") && station.split(" ").last().length > 2) station = station.dropLast(1)
            if (station.isEmpty() || station.length > 40) continue
            return station to reason?.let(::cleanReason)?.ifEmpty { null }
        }
        return null
    }

    private fun cleanReason(s: String): String {
        var r = s.trim()
        while (r.isNotEmpty() && r.last() in ".,;!") r = r.dropLast(1)
        for (a in listOf("een ", "a ", "an ", "the ", "de ", "het ")) if (r.lowercase().startsWith(a)) { r = r.substring(a.length); break }
        return r.trim()
    }

    /** The notices of one departure: cancelled first, then where it ends, shorter, busy, then the rest as NS said them. */
    fun notices(messages: List<Message>, cancelled: Boolean): List<Notice> {
        val out = mutableListOf<Notice>()
        if (cancelled) out.add(Notice(Kind.CANCELLED))
        for (m in messages) {
            val t = m.text.trim()
            if (t.isEmpty()) continue
            val l = t.lowercase()
            val e = endsAt(t)
            out.add(when {
                e != null -> Notice(Kind.ENDS_EARLY, e.first, e.second, t)
                "kortere trein" in l || "shorter train" in l -> Notice(Kind.SHORTER, text = t)
                "extra druk" in l || "erg druk" in l || "extra busy" in l || "very busy" in l || "very crowded" in l -> Notice(Kind.BUSY, text = t)
                l == "rijdt niet" || l == "valt uit" || l == "cancelled" || l == "canceled" || l.startsWith("rijdt niet door") || l.startsWith("valt uit ") ->
                    Notice(Kind.CANCELLED, text = t)
                else -> Notice(if (m.style.uppercase() == "INFO") Kind.INFO else Kind.WARNING, text = t)
            })
        }
        val order = listOf(Kind.CANCELLED, Kind.ENDS_EARLY, Kind.SHORTER, Kind.BUSY, Kind.WARNING, Kind.INFO)
        val seen = HashSet<String>()
        val kept = mutableListOf<Notice>()
        for (k in order) for (n in out) if (n.kind == k) {
            val key = if (k == Kind.WARNING || k == Kind.INFO) "${k.key}|${n.text}" else k.key
            if (seen.add(key)) kept.add(n)
        }
        return kept
    }

    /** A station's name as NS and the planner both may write it: "Eindhoven Centraal", "Rotterdam C.", "'s-Hertogenbosch". */
    fun norm(s: String): String {
        var t = Normalizer.normalize(s, Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").lowercase()
        for (ch in listOf("'", "’", ".", ",", "-", "(", ")", "/")) t = t.replace(ch, " ")
        val words = t.split(" ").filter { it.isNotEmpty() }.toMutableList()
        if (words.firstOrNull() == "station") words.removeAt(0)
        while (words.size > 1 && words.last() in setOf("centraal", "cs", "c", "hbf", "centrum")) words.removeAt(words.size - 1)
        var out = words.joinToString(" ")
        if (out == "s hertogenbosch" || out == "hertogenbosch") out = "den bosch"
        if (out == "s gravenhage") out = "den haag"
        return out
    }

    fun same(a: String, b: String): Boolean { val x = norm(a); return x.isNotEmpty() && x == norm(b) }

    /** It ends at `endsAt`; you get off at `exit`. `stops`: its stops in order (null or empty: not known); `from`: where you get on. */
    fun cut(endsAt: String, exit: String, stops: List<String>?, from: String?): Cut {
        if (same(endsAt, exit)) return Cut.NO
        if (stops.isNullOrEmpty()) return Cut.MAY
        val start = from?.let { f -> stops.indexOfFirst { same(it, f) } }?.takeIf { it >= 0 } ?: 0
        val after = stops.drop(start)
        val e = after.indexOfFirst { same(it, exit) }
        val x = after.indexOfFirst { same(it, endsAt) }
        if (e < 0 || x < 0) return Cut.MAY
        return if (x < e) Cut.YES else Cut.NO
    }

    fun early(list: List<Notice>): Notice? = list.firstOrNull { it.kind == Kind.ENDS_EARLY }

    private val reasons = listOf(
        "defecte trein" to "broken-down train", "defect materieel" to "broken-down train",
        "seinstoring" to "signal failure", "wisselstoring" to "points failure", "stroomstoring" to "power failure",
        "storing" to "a fault", "aanrijding met een persoon" to "a person hit by a train", "aanrijding" to "a collision",
        "werkzaamheden" to "engineering works", "spoorwerkzaamheden" to "engineering works", "defect spoor" to "track damage",
        "weersomstandigheden" to "the weather", "personeelstekort" to "staff shortage", "koperdiefstal" to "cable theft",
        "inzet van hulpdiensten" to "emergency services at work", "een eerdere verstoring" to "an earlier disruption",
        "eerdere verstoring" to "an earlier disruption", "brand" to "a fire", "persoon op het spoor" to "a person on the track",
    )

    /** NS's reason in your language, when it's one it knows ("defecte trein" → "broken-down train"); else as NS said it. */
    fun reasonWords(r: String, dutch: Boolean): String {
        val l = r.lowercase().replace("broken down", "broken-down")
        for ((nl, en) in reasons) if (l == nl || l == en.lowercase()) return if (dutch) nl else en
        return r
    }

    /** One line for the screen: "Ends at Tilburg (broken-down train) — you need another train to Breda". `exit` null: a board's row. */
    fun line(n: Notice, exit: String?, cut: Cut, dutch: Boolean): String = when (n.kind) {
        Kind.CANCELLED -> if (dutch) "Rijdt niet" else "Cancelled"
        Kind.ENDS_EARLY -> {
            val st = n.station ?: ""
            val why = n.reason?.let { " (${reasonWords(it, dutch)})" } ?: ""
            val head = if (dutch) "Rijdt niet verder dan $st$why" else "Ends at $st$why"
            if (exit.isNullOrEmpty()) head else when (cut) {
                Cut.YES -> head + if (dutch) " — je hebt een andere trein naar $exit nodig" else " — you need another train to $exit"
                Cut.MAY -> head + if (dutch) " — komt mogelijk niet in $exit" else " — it may not get you to $exit"
                Cut.NO -> head
            }
        }
        Kind.SHORTER -> if (dutch) "Kortere trein, extra druk en mogelijk vol" else "Shorter train, extra busy and may be full"
        Kind.BUSY -> if (dutch) "Extra druk" else "Extra busy"
        Kind.WARNING, Kind.INFO -> n.text
    }

    /** The warning colour: cancelled, a cut ride, shorter, busy, or NS's own warning (not its info, nor an end past your stop). */
    fun warns(n: Notice, cut: Cut): Boolean = when (n.kind) {
        Kind.INFO -> false
        Kind.ENDS_EARLY -> cut != Cut.NO
        else -> true
    }

    fun dutch(languages: List<String>): Boolean = languages.firstOrNull()?.lowercase()?.startsWith("nl") ?: false

    /** The notification when a docked or active trip's train is cut short (once per train per day). */
    fun alert(n: Notice, train: String, exit: String, cut: Cut, dutch: Boolean): Pair<String, String> {
        val st = n.station ?: ""
        val why = n.reason?.let { " (${reasonWords(it, dutch)})" } ?: ""
        if (dutch) return "$train rijdt niet verder dan $st" to
            (if (cut == Cut.YES) "Hij komt niet in $exit$why. Zoek een andere weg in Haltewekker." else "Hij komt mogelijk niet in $exit$why. Kijk in Haltewekker.")
        return "$train ends at $st" to
            (if (cut == Cut.YES) "It won’t get you to $exit$why. Find another way in Haltewekker." else "It may not get you to $exit$why. Check Haltewekker.")
    }

    fun toldKey(num: String, day: String) = "$day|$num"
}
