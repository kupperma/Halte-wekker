package nl.haltewekker.ui.ds

/**
 * (0.11.0, iOS 0.44.0, overhaul phase 1) What the DS components say to TalkBack (VoiceOver says the same: iOS
 * `DSWords`), from one set of words: docs/ds-label-vectors.json holds the cases both platforms check. Plain Kotlin.
 */
object DSWords {
    /** A line chip's mode, as the token file names it. */
    enum class Mode(val key: String) {
        BUS("bus"), INTERCITY("intercity"), SPRINTER("sprinter"), TRAM("tram"), FERRY("ferry");
        val title: String get() = key.replaceFirstChar { it.uppercase() }
        val isTrain: Boolean get() = this == INTERCITY || this == SPRINTER
        companion object { fun of(key: String): Mode? = entries.firstOrNull { it.key == key } }
    }

    /** (0.19.3) What a chip shows: its line, or (empty, "?") its mode: "Train", "Bus", "Tram", "Ferry". Never "?". */
    fun chipText(line: String, mode: Mode): String {
        val t = line.trim()
        if (t.isNotEmpty() && t.any { it != '?' }) return t
        return if (mode.isTrain) "Train" else mode.title
    }

    /** One part of a trip: a walk, or a ride on a line. */
    data class Leg(val line: String, val mode: Mode, val walk: Boolean) {
        companion object {
            fun ride(line: String, mode: Mode) = Leg(line, mode, false)
            val walking = Leg("", Mode.BUS, true)
        }
    }

    private fun hasDigit(s: String) = s.any { it.isDigit() }

    /** A chip: "Bus 306", "Intercity" (its line "IC" says nothing more), "Sprinter 3500, planned", "Intercity, cancelled". */
    fun chip(line: String, mode: Mode, state: String = "live"): String {
        val l = line.trim()
        val base = if (l.isEmpty() || (mode.isTrain && !hasDigit(l))) mode.title else "${mode.title} $l"
        return when (state) {
            "cancelled" -> "$base, cancelled"
            "planned" -> "$base, planned"
            else -> base
        }
    }

    /** A line inside a sentence: "bus 306", "IC", "sprinter", "intercity 3500". */
    fun lineWord(line: String, mode: Mode): String {
        val l = line.trim()
        if (l.isEmpty()) return mode.key
        if (mode.isTrain && !hasDigit(l)) return if (mode == Mode.SPRINTER) "sprinter" else l
        return "${mode.key} $l"
    }

    /** "a", "a and b", "a, b and c". */
    fun list(items: List<String>): String {
        val i = items.filter { it.isNotEmpty() }
        if (i.size <= 1) return i.firstOrNull() ?: ""
        return i.dropLast(1).joinToString(", ") + " and " + i.last()
    }

    /** A trip card or row, in one go: "Leave 07:12, there 08:58, bus 306 then IC, change at Den Bosch 6 min". */
    fun trip(leave: String, arrive: String, legs: List<Leg>, change: String? = null, changeMinutes: Int? = null, tag: String? = null): String {
        val parts = mutableListOf("Leave $leave", "there $arrive")
        val rides = legs.filter { !it.walk }.map { lineWord(it.line, it.mode) }
        if (rides.isNotEmpty()) parts += rides.joinToString(" then ")
        change?.trim()?.takeIf { it.isNotEmpty() }?.let { c -> parts += changeMinutes?.let { "change at $c $it min" } ?: "change at $c" }
        tag?.trim()?.takeIf { it.isNotEmpty() }?.let { parts += it.lowercase() }
        return parts.joinToString(", ")
    }

    /** A stop row: "Bolkenplein, 5 min walk, 306 and 305, leave 07:12". */
    fun stop(name: String, walk: String? = null, lines: List<String> = emptyList(), leave: String? = null, tag: String? = null): String {
        val parts = mutableListOf(name.trim())
        walk?.trim()?.takeIf { it.isNotEmpty() }?.let { parts += it }
        list(lines.map { it.trim() }).takeIf { it.isNotEmpty() }?.let { parts += it }
        leave?.trim()?.takeIf { it.isNotEmpty() }?.let { parts += "leave $it" }
        tag?.trim()?.takeIf { it.isNotEmpty() }?.let { parts += it.lowercase() }
        return parts.joinToString(", ")
    }

    /** The dock: "Your trip: 07:12 to 08:58. Leave in 9 min · watching for the 306". */
    fun dock(title: String, status: String): String {
        val t = title.trim().replace(" → ", " to ")
        val s = status.trim()
        return if (s.isEmpty()) "Your trip: $t" else "Your trip: $t. $s"
    }

    /** A banner, read once when it shows: info as is, a warning or danger said first. */
    fun banner(kind: String, text: String): String = when (kind) {
        "warning" -> "Warning: ${text.trim()}"
        "danger" -> "Important: ${text.trim()}"
        else -> text.trim()
    }

    /** An error with the age of what's still shown: "No connection. Times from 07:01". */
    fun error(text: String, age: String? = null): String {
        val a = age?.trim()?.takeIf { it.isNotEmpty() } ?: return text.trim()
        return "${text.trim()}. Times from $a"
    }

    /** A hold-to button's label: "Stop the alarm" → "Hold to stop the alarm". */
    fun hold(title: String): String {
        val t = title.trim()
        if (t.lowercase().startsWith("hold")) return t
        return "Hold to " + t.replaceFirstChar { it.lowercase() }
    }

    /** One option of a segmented control: "Leave now, 1 of 4". */
    fun segment(option: String, index: Int, count: Int): String = "${option.trim()}, ${index + 1} of $count"

    /** How long a toast stays: its seconds, twice that (at least 10) with TalkBack or VoiceOver on. */
    fun toastSeconds(seconds: Double, screenReader: Boolean): Double = if (screenReader) maxOf(10.0, seconds * 2) else seconds
}
