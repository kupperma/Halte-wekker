package nl.haltewekker.school

import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset

/**
 * (0.21.5, iOS 0.54.5 `Ics`) A calendar link's iCal (ICS) text read, plain and tested against docs/ics-vectors.json:
 * the VEVENTs (their title, room, start, end, all-day, cancelled), with TZID times (an IANA name, the Windows names
 * Outlook writes, or the calendar's X-WR-TIMEZONE, else Amsterdam), and repeats expanded (`IcsExpand`). No network,
 * no Android: the store fetches and keeps the text (`CalLinkStore`).
 */
object Ics {
    /** One VEVENT as written. Times are epoch seconds; an all-day one keeps its dates. */
    data class Event(
        val uid: String,
        val title: String,
        val location: String?,
        /** The start as written, in `zone` (all-day: midnight of its date). */
        val start: LocalDateTime,
        val zone: ZoneId,
        /** Seconds from start to end (all-day: whole days × 86400). */
        val duration: Long,
        val allDay: Boolean,
        val cancelled: Boolean,
        val rrule: Map<String, String>?,
        /** EXDATEs as local times in `zone` (all-day: midnight). */
        val exdates: Set<LocalDateTime>,
        /** RECURRENCE-ID: this one replaces the repeat of its master that started then (in `zone`). */
        val recurrenceId: LocalDateTime?,
    )

    data class Calendar(val name: String?, val events: List<Event>, val isCalendar: Boolean)

    const val MAX_BYTES = 5 * 1024 * 1024

    /** Outlook and Exchange write Windows zone names; the ones a Dutch student meets, and a few more. */
    private val windowsZones = mapOf(
        "w. europe standard time" to "Europe/Amsterdam", "romance standard time" to "Europe/Paris",
        "central europe standard time" to "Europe/Budapest", "central european standard time" to "Europe/Warsaw",
        "gmt standard time" to "Europe/London", "greenwich standard time" to "Atlantic/Reykjavik",
        "e. europe standard time" to "Europe/Chisinau", "fle standard time" to "Europe/Helsinki",
        "utc" to "UTC", "coordinated universal time" to "UTC",
        "eastern standard time" to "America/New_York", "central standard time" to "America/Chicago",
        "mountain standard time" to "America/Denver", "pacific standard time" to "America/Los_Angeles",
    )

    /** A TZID (or X-WR-TIMEZONE) as a zone: as written, its last two parts ("/mozilla.org/…/Europe/Amsterdam"), a Windows name. */
    fun zone(id: String?, fallback: ZoneId): ZoneId {
        val raw = id?.trim()?.trim('"')?.trimStart('/')?.takeIf { it.isNotEmpty() } ?: return fallback
        fun tryZone(s: String): ZoneId? = try { ZoneId.of(s) } catch (_: Exception) { null }
        tryZone(raw)?.let { return it }
        val parts = raw.split('/')
        if (parts.size > 2) tryZone(parts.takeLast(2).joinToString("/"))?.let { return it }
        windowsZones[raw.lowercase()]?.let { tryZone(it) }?.let { return it }
        return fallback
    }

    /** Lines unfolded (a line that starts with a space or a tab goes on the one before), CRLF or LF. */
    fun unfold(text: String): List<String> {
        val out = ArrayList<String>()
        for (raw in text.replace("\r\n", "\n").replace('\r', '\n').split('\n')) {
            if ((raw.startsWith(" ") || raw.startsWith("\t")) && out.isNotEmpty()) out[out.size - 1] = out.last() + raw.substring(1)
            else if (raw.isNotEmpty()) out.add(raw)
        }
        return out
    }

    /** A content line: its name (upper case), its parameters (names upper case) and its value. */
    data class Line(val name: String, val params: Map<String, String>, val value: String)

    fun line(s: String): Line? {
        // the value starts at the first ':' outside quotes
        var inQ = false
        var colon = -1
        for (i in s.indices) {
            val ch = s[i]
            if (ch == '"') inQ = !inQ
            else if (ch == ':' && !inQ) { colon = i; break }
        }
        if (colon <= 0) return null
        val head = s.substring(0, colon)
        val parts = ArrayList<String>()
        val cur = StringBuilder()
        inQ = false
        for (ch in head) {
            if (ch == '"') { inQ = !inQ; continue }
            if (ch == ';' && !inQ) { parts.add(cur.toString()); cur.clear() } else cur.append(ch)
        }
        parts.add(cur.toString())
        val params = HashMap<String, String>()
        for (p in parts.drop(1)) {
            val eq = p.indexOf('=')
            if (eq > 0) params[p.substring(0, eq).uppercase()] = p.substring(eq + 1)
        }
        return Line(parts[0].trim().uppercase(), params, s.substring(colon + 1))
    }

    /** TEXT unescaped: \n, \, \; \\ . */
    fun text(v: String): String {
        val b = StringBuilder()
        var i = 0
        while (i < v.length) {
            val ch = v[i]
            if (ch == '\\' && i + 1 < v.length) {
                when (val n = v[i + 1]) { 'n', 'N' -> b.append('\n'); else -> b.append(n) }
                i += 2
            } else { b.append(ch); i++ }
        }
        return b.toString().trim()
    }

    /** A DATE or DATE-TIME value: the local time, whether it's a date, and whether it's UTC ("Z"). Null: not a time. */
    data class Stamp(val local: LocalDateTime, val date: Boolean, val utc: Boolean)

    fun stamp(raw: String): Stamp? {
        val v = raw.trim().replace("-", "").replace(":", "")
        return try {
            when {
                v.length == 8 && v.all(Char::isDigit) ->
                    Stamp(LocalDate.of(v.substring(0, 4).toInt(), v.substring(4, 6).toInt(), v.substring(6, 8).toInt()).atStartOfDay(), true, false)
                v.length >= 15 && v[8] == 'T' -> {
                    val d = LocalDate.of(v.substring(0, 4).toInt(), v.substring(4, 6).toInt(), v.substring(6, 8).toInt())
                    val t = LocalTime.of(v.substring(9, 11).toInt(), v.substring(11, 13).toInt(), v.substring(13, 15).toInt())
                    Stamp(LocalDateTime.of(d, t), false, v.endsWith("Z") || v.endsWith("z"))
                }
                else -> null
            }
        } catch (_: Exception) { null }
    }

    /** A stamp in the event's zone: UTC ones moved into it, TZID ones read in their own zone and moved into it. */
    private fun inZone(s: Stamp, tzid: String?, eventZone: ZoneId, fallback: ZoneId): LocalDateTime = when {
        s.date -> s.local
        s.utc -> s.local.atZone(ZoneOffset.UTC).withZoneSameInstant(eventZone).toLocalDateTime()
        tzid != null -> {
            val z = zone(tzid, fallback)
            if (z == eventZone) s.local else s.local.atZone(z).withZoneSameInstant(eventZone).toLocalDateTime()
        }
        else -> s.local
    }

    /** "PT1H30M", "P1D", "-PT15M": seconds. */
    fun duration(v: String): Long? {
        val m = Regex("^([+-])?P(?:(\\d+)W)?(?:(\\d+)D)?(?:T(?:(\\d+)H)?(?:(\\d+)M)?(?:(\\d+)S)?)?$").find(v.trim().uppercase()) ?: return null
        val g = m.groupValues
        val s = (g[2].toLongOrNull() ?: 0) * 7 * 86400 + (g[3].toLongOrNull() ?: 0) * 86400 + (g[4].toLongOrNull() ?: 0) * 3600 +
            (g[5].toLongOrNull() ?: 0) * 60 + (g[6].toLongOrNull() ?: 0)
        return if (g[1] == "-") -s else s
    }

    fun rrule(v: String): Map<String, String> = v.split(';').mapNotNull { p ->
        val eq = p.indexOf('='); if (eq <= 0) null else p.substring(0, eq).trim().uppercase() to p.substring(eq + 1).trim().uppercase()
    }.toMap()

    /** The text read: the calendar's name (X-WR-CALNAME, else NAME) and its events. `isCalendar`: it had a VCALENDAR. */
    fun parse(text: String, fallback: ZoneId = Timetable.amsterdam): Calendar {
        val lines = unfold(if (text.length > MAX_BYTES) text.substring(0, MAX_BYTES) else text)
        var name: String? = null
        var calZone: ZoneId? = null
        var isCal = false
        val stack = ArrayList<String>()
        var props = ArrayList<Line>()
        val events = ArrayList<Event>()
        for (raw in lines) {
            val l = line(raw) ?: continue
            when (l.name) {
                "BEGIN" -> {
                    val what = l.value.trim().uppercase()
                    if (what == "VCALENDAR") isCal = true
                    stack.add(what)
                    if (what == "VEVENT" && stack.size >= 1) props = ArrayList()
                    continue
                }
                "END" -> {
                    val what = l.value.trim().uppercase()
                    if (what == "VEVENT" && stack.lastOrNull() == "VEVENT") event(props, calZone ?: fallback, fallback)?.let(events::add)
                    val i = stack.lastIndexOf(what)
                    if (i >= 0) while (stack.size > i) stack.removeAt(stack.size - 1)
                    continue
                }
            }
            when (stack.lastOrNull()) {
                "VCALENDAR" -> when (l.name) {
                    "X-WR-CALNAME" -> name = text(l.value).ifBlank { null }
                    "NAME" -> if (name == null) name = text(l.value).ifBlank { null }
                    "X-WR-TIMEZONE" -> calZone = zone(l.value, fallback)
                }
                "VEVENT" -> props.add(l)
            }
        }
        return Calendar(name, events, isCal)
    }

    private fun event(props: List<Line>, defaultZone: ZoneId, fallback: ZoneId): Event? {
        fun first(n: String) = props.firstOrNull { it.name == n }
        val dts = first("DTSTART") ?: return null
        val start = stamp(dts.value) ?: return null
        val allDay = start.date || dts.params["VALUE"]?.uppercase() == "DATE"
        // the event's zone: its TZID, else UTC when written with Z (its repeats keep the UTC time), else the calendar's
        val zone = when {
            allDay -> fallback
            start.utc -> ZoneOffset.UTC
            else -> zone(dts.params["TZID"], defaultZone)
        }
        val local = inZone(start, dts.params["TZID"], zone, defaultZone)
        val dte = first("DTEND")?.let { e -> stamp(e.value)?.let { s -> inZone(s, e.params["TZID"], zone, defaultZone) } }
        val dur = when {
            dte != null && allDay -> (dte.toLocalDate().toEpochDay() - local.toLocalDate().toEpochDay()) * 86400
            dte != null -> dte.atZone(zone).toEpochSecond() - local.atZone(zone).toEpochSecond()
            else -> first("DURATION")?.let { duration(it.value) } ?: if (allDay) 86400L else 0L
        }.coerceAtLeast(0)
        val ex = HashSet<LocalDateTime>()
        for (e in props.filter { it.name == "EXDATE" }) for (v in e.value.split(',')) {
            stamp(v)?.let { s -> ex.add(if (allDay) s.local.toLocalDate().atStartOfDay() else inZone(s, e.params["TZID"], zone, defaultZone)) }
        }
        val rid = first("RECURRENCE-ID")?.let { r -> stamp(r.value)?.let { s -> if (allDay) s.local.toLocalDate().atStartOfDay() else inZone(s, r.params["TZID"], zone, defaultZone) } }
        val status = first("STATUS")?.value?.trim()?.uppercase()
        return Event(
            uid = first("UID")?.value?.trim() ?: "",
            title = first("SUMMARY")?.let { text(it.value) } ?: "",
            location = first("LOCATION")?.let { text(it.value) }?.ifBlank { null },
            start = if (allDay) local.toLocalDate().atStartOfDay() else local,
            zone = zone, duration = if (allDay && dur == 0L) 86400 else dur, allDay = allDay,
            cancelled = status == "CANCELLED",
            rrule = first("RRULE")?.let { rrule(it.value) }, exdates = ex, recurrenceId = rid,
        )
    }
}

/** One time an event happens, in the shape the timetable reads (`CalEvent`). */
data class IcsOccurrence(val title: String, val location: String?, val start: Double, val end: Double, val allDay: Boolean, val cancelled: Boolean) {
    fun asCalEvent() = CalEvent(title, location, start, end, allDay, cancelled)
}

/**
 * (0.21.5) Repeats expanded: RRULE FREQ=DAILY, WEEKLY (BYDAY, WKST), MONTHLY and YEARLY (on the start's day), with
 * INTERVAL, UNTIL (a date counts all of its day) and COUNT; EXDATEs left out (they still count); a RECURRENCE-ID
 * event in place of the repeat it replaces. Rules it can't follow (BYMONTHDAY, BYSETPOS, "2TU" in a month) give the
 * first time only. The times that overlap [from, to) come out, sorted.
 */
object IcsExpand {
    const val MAX_STEPS = 20_000

    private val days = mapOf("MO" to DayOfWeek.MONDAY, "TU" to DayOfWeek.TUESDAY, "WE" to DayOfWeek.WEDNESDAY, "TH" to DayOfWeek.THURSDAY,
        "FR" to DayOfWeek.FRIDAY, "SA" to DayOfWeek.SATURDAY, "SU" to DayOfWeek.SUNDAY)

    fun occurrences(cal: Ics.Calendar, from: Double, to: Double, fallback: ZoneId = Timetable.amsterdam): List<IcsOccurrence> {
        val overrides = cal.events.filter { it.recurrenceId != null }
        val replaced = overrides.groupBy { it.uid }.mapValues { (_, l) -> l.mapNotNull { it.recurrenceId }.toSet() }
        val out = ArrayList<IcsOccurrence>()
        for (e in cal.events) {
            if (e.recurrenceId != null) { add(out, e, e.start, from, to, fallback); continue }
            val skip = e.exdates + (replaced[e.uid].takeIf { e.uid.isNotEmpty() } ?: emptySet())
            for (t in starts(e, to, fallback)) if (t !in skip) add(out, e, t, from, to, fallback)
        }
        return out.sortedWith(compareBy<IcsOccurrence> { it.start }.thenBy { it.title })
    }

    private fun add(out: MutableList<IcsOccurrence>, e: Ics.Event, local: LocalDateTime, from: Double, to: Double, fallback: ZoneId) {
        val z = if (e.allDay) fallback else e.zone
        val s = local.atZone(z).toEpochSecond().toDouble()
        val end = if (e.allDay) local.plusDays(e.duration / 86400).atZone(z).toEpochSecond().toDouble() else s + e.duration
        // overlap the window; an event of no length counts at its start
        if (s < to && (end > from || (end == s && s >= from))) out.add(IcsOccurrence(e.title, e.location, s, end, e.allDay, e.cancelled))
    }

    /** Every start (local, in the event's zone) up to `to`, the first one included. */
    fun starts(e: Ics.Event, to: Double, fallback: ZoneId = Timetable.amsterdam): List<LocalDateTime> {
        val r = e.rrule ?: return listOf(e.start)
        val z = if (e.allDay) fallback else e.zone
        val freq = r["FREQ"] ?: return listOf(e.start)
        val interval = (r["INTERVAL"]?.toIntOrNull() ?: 1).coerceAtLeast(1)
        val count = r["COUNT"]?.toIntOrNull()
        val until: LocalDateTime? = r["UNTIL"]?.let { Ics.stamp(it) }?.let { s ->
            when {
                s.date -> s.local.toLocalDate().plusDays(1).atStartOfDay().minusNanos(1)
                s.utc -> s.local.atZone(ZoneOffset.UTC).withZoneSameInstant(z).toLocalDateTime()
                else -> s.local
            }
        }
        val unsupported = listOf("BYMONTHDAY", "BYYEARDAY", "BYWEEKNO", "BYSETPOS", "BYHOUR", "BYMINUTE", "BYMONTH").any { r.containsKey(it) } ||
            (freq != "WEEKLY" && r.containsKey("BYDAY"))
        if (unsupported || freq !in setOf("DAILY", "WEEKLY", "MONTHLY", "YEARLY")) return listOf(e.start)
        val out = ArrayList<LocalDateTime>()
        var n = 0
        fun past(t: LocalDateTime) = (until != null && t > until) || (count != null && n >= count) || t.atZone(z).toEpochSecond() >= to
        val time = e.start.toLocalTime()
        when (freq) {
            "WEEKLY" -> {
                val wkst = days[r["WKST"]] ?: DayOfWeek.MONDAY
                val by = r["BYDAY"]?.split(',')?.mapNotNull { days[it.trim().takeLast(2)] }?.distinct()?.takeIf { it.isNotEmpty() }
                    ?: listOf(e.start.dayOfWeek)
                val order = by.sortedBy { (it.value - wkst.value + 7) % 7 }
                val d0 = e.start.toLocalDate()
                val week0 = d0.minusDays(((d0.dayOfWeek.value - wkst.value + 7) % 7).toLong())
                var k = 0L
                steps@ while (k < MAX_STEPS) {
                    val base = week0.plusWeeks(k * interval)
                    for (d in order) {
                        val t = base.plusDays(((d.value - wkst.value + 7) % 7).toLong()).atTime(time)
                        if (t < e.start) continue
                        if (past(t)) break@steps
                        out.add(t); n++
                    }
                    k++
                }
            }
            else -> {
                var k = 0L
                var t = e.start
                while (k < MAX_STEPS) {
                    t = when (freq) {
                        "DAILY" -> e.start.plusDays(k * interval)
                        "MONTHLY" -> e.start.plusMonths(k * interval)
                        else -> e.start.plusYears(k * interval)
                    }
                    k++
                    // the 31st in a short month (or 29 Feb) doesn't happen that month
                    if (freq != "DAILY" && t.dayOfMonth != e.start.dayOfMonth) continue
                    if (past(t)) break
                    out.add(t); n++
                }
            }
        }
        return out
    }
}
