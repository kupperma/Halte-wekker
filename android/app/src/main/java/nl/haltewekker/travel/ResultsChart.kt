package nl.haltewekker.travel

import nl.haltewekker.data.SafePick
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * (0.19.6, iOS 0.53.0 `ResultsChart`) Plan's trip results as a chart you pan like a camera (concept S3): a two-hour
 * window over a time axis, one row per trip, drag left for later. The window and snap math, which trips get a row,
 * whether a trip can still be caught, the best trip (`SafePick` over the ones you can catch) and every word the screen
 * and TalkBack say. Plain values (tested; docs/results-chart-vectors.json, the same vectors iOS checks).
 *
 * Times are seconds since 1970; `off` is the local time's offset from UTC in seconds (the ticks are local half hours).
 */
object ResultsChart {
    const val WINDOW = 7200.0
    const val TICK = 1800.0
    const val MAX_ROWS = 5
    const val BACK = 1800.0
    const val LABEL_EDGE = 16.0
    const val ROW_HEIGHT = 44.0
    const val MIN_WALK = 6.0
    const val MIN_CHANGE = 14.0
    /** (0.20.2, iOS 0.53.2) The longest track: rows hold whole trips, so a long one widens it (at most five hours). */
    const val MAX_SPAN = 18000.0
    /** (0.20.2) Room right of the track for the arrival flag ("15:50" at the end of each bar). */
    const val CAP_ROOM = 52.0

    // the window

    fun floorTick(t: Double, off: Int): Double = floor((t + off) / TICK) * TICK - off
    fun ceilTick(t: Double, off: Int): Double = ceil((t + off) / TICK) * TICK - off
    fun roundTick(t: Double, off: Int): Double = floor((t + off) / TICK + 0.5) * TICK - off

    /** The earliest window: from the half hour at or before half an hour ago. */
    fun minStart(now: Double, off: Int): Double = floorTick(now - BACK, off)

    /** The latest window: the last service an hour into it (never before the earliest). */
    fun maxStart(lastDepart: Double?, now: Double, off: Int): Double {
        val lo = minStart(now, off)
        return if (lastDepart == null) lo else max(lo, floorTick(lastDepart, off) - 3600)
    }

    /** Where the window opens: now, a leave-at time, or the two hours up to the half hour after an arrive-by time. */
    fun initialStart(now: Double, anchor: Double?, arriveBy: Boolean, off: Int): Double {
        val s = when {
            anchor == null -> floorTick(now, off)
            arriveBy -> ceilTick(anchor, off) - WINDOW
            else -> floorTick(anchor, off)
        }
        return max(s, minStart(now, off))
    }

    private fun clamp(x: Double, lo: Double, hi: Double) = min(max(x, lo), max(lo, hi))

    /** Where a drag comes to rest: no momentum with Reduce Motion, a fling at most two hours, on the nearest half hour. */
    fun settle(start: Double, current: Double, projected: Double, lo: Double, hi: Double, reduceMotion: Boolean, off: Int): Double {
        val t = clamp(if (reduceMotion) current else projected, start - WINDOW, start + WINDOW)
        return clamp(roundTick(t, off), lo, hi)
    }

    /** Earlier (−1) or Later (+1) by one half hour: the buttons and TalkBack's scroll actions. */
    fun step(start: Double, by: Int, lo: Double, hi: Double): Double = clamp(start + by * TICK, lo, hi)

    /** Ask for more trips: the window ends within half an hour of the last one loaded (or none are). */
    fun needsMore(start: Double, loadedUntil: Double?): Boolean = loadedUntil == null || start + WINDOW + TICK >= loadedUntil

    data class Tick(val t: Double, val x: Double, val full: Boolean, val text: String, val visible: Boolean)

    /** The axis: a mark each half hour, "21:00" on the hour, ":30" between; no label within 16 of either edge. */
    fun ticks(view: Double, width: Double, off: Int, scale: Double? = null): List<Tick> {
        val out = mutableListOf<Tick>()
        val k = scale ?: (width / WINDOW)       // (0.20.2) px per second on the fitted track
        var t = floorTick(view, off)
        while (t <= view + width / k) {
            val x = (t - view) * k
            val full = ((t + off) % 3600.0) == 0.0
            out.add(Tick(t, x, full, if (full) hhmm(t, off) else ":30", x > LABEL_EDGE && x < width - LABEL_EDGE))
            t += TICK
        }
        return out
    }

    data class Crossing(val hours: Int, val now: Boolean)

    /** Hour marks and now passed between two positions (the window's middle): a tick each hour, a stronger one for now. */
    fun crossings(a: Double, b: Double, now: Double, off: Int): Crossing =
        Crossing(abs(floor((b + off) / 3600) - floor((a + off) / 3600)).toInt(), (a < now) != (b < now))

    // trips

    data class Leg(val kind: String, val label: String, val depart: Double, val arrive: Double)

    /**
     * A trip as the chart draws it. (travel S8a, SPEC 4.14) `judged`: this row's state as Plan draws it (`judge`: the
     * travel core's, `frame.plan`, INV-33: open, mayBeLate, departed, tooLate, afterDeadline, cancelled); null before
     * `judge` (drawn as not takeable).
     */
    data class Trip(val id: String, val start: Double, val depart: Double, val arrive: Double, val legs: List<Leg>,
                    val tight: Boolean = false, val tightWords: String? = null, val via: String? = null, val cancelled: Boolean = false,
                    val judged: String? = null)

    enum class State(val key: String) { OPEN("open"), DEPARTED("departed"), TOO_LATE("tooLate"), CANCELLED("cancelled") }

    /**
     * The core's state as drawn (travel S8a): a late bus you can still reach (mayBeLate) is to catch; one there after
     * an Arrive-by time (afterDeadline) is drawn Too late, never offered (plan-3, plan-4).
     */
    fun drawn(judged: String): State = when (judged) {
        "open", "mayBeLate" -> State.OPEN
        "departed" -> State.DEPARTED
        "cancelled" -> State.CANCELLED
        else -> State.TOO_LATE
    }

    /**
     * Main's clock rule (docs/results-chart-vectors.json): gone (left more than 30 s ago), too late (set off more than
     * 90 s ago, as `LiveKeep`), cancelled, or to catch. (travel S8a) Plan draws the core's states (`judge`); this rule
     * only while the core holds no plan at all (SPEC 2.5: the core out, Plan as main).
     */
    fun state(t: Trip, now: Double): State = when {
        t.cancelled -> State.CANCELLED
        t.depart < now - 30 -> State.DEPARTED
        t.start < now - 90 -> State.TOO_LATE
        else -> State.OPEN
    }

    fun catchable(t: Trip, now: Double) = state(t, now) == State.OPEN

    /** (travel S8a) The states a Plan row can be taken in (`Plan.TAKEABLE`: open, or a late bus you may still reach). */
    fun takeable(row: String?): Boolean = row == "open" || row == "mayBeLate"

    /** (travel S8a) This trip's row state as drawn (`judged`); one not judged is never offered (as iOS: too late). */
    fun row(t: Trip): String = t.judged ?: "tooLate"

    fun takeable(t: Trip): Boolean = takeable(row(t))

    /**
     * (travel S8a review, SPEC 4.14, 2.5) Plan's trips with their row states: the core's (`frame.plan.rows`, INV-33) while
     * it holds a plan, a trip it has not judged not takeable ("tooLate", as iOS); main's clock rule (`state`) only with no
     * plan frame at all (`plan` null: the core out).
     */
    fun judge(trips: List<Trip>, plan: Map<String, String>?, now: Double): List<Trip> =
        trips.map { it.copy(judged = if (plan == null) state(it, now).key else plan[it.id] ?: "tooLate") }

    /**
     * (0.20.2, iOS 0.53.2) The trips with a row in the window from `start`: whole ones only (you set off in the window,
     * there within `MAX_SPAN`), the best one and one per first line first, the rest by when they're there
     * (`TripVariety.pick`); by when they leave. (travel S8a review) `open`: whether a trip can still be taken (Plan:
     * `takeable`, the core's states), always given (no clock rule of its own).
     */
    fun rows(trips: List<Trip>, start: Double, open: (Trip) -> Boolean, best: String? = null, max: Int = MAX_ROWS,
             cap: Double = MAX_SPAN): List<Trip> {
        val inWin = trips.filter { it.start >= start && it.depart < start + WINDOW && it.arrive <= start + cap }
        return TripVariety.pick(inWin, open, best, max)
    }

    /** (0.20.2) The track's time for these rows: to the half hour after the last arrival, two hours to `MAX_SPAN`. */
    fun span(rows: List<Trip>, start: Double, cap: Double = MAX_SPAN): Double {
        val end = rows.maxOfOrNull { it.arrive } ?: return WINDOW
        return min(cap, max(WINDOW, ceil((end - start) / TICK) * TICK))
    }

    /** (Berlin) The longest track ever: 16 hours. */
    const val MAX_CAP = 57600.0

    /**
     * (Berlin, 0.24.0, iOS 0.57.0) The longest track for a plan, in place of `MAX_SPAN`: five hours as before, unless the
     * plan's from or to is German (`german`) and even its shortest trip (`shortest`, the least arrive − start) takes
     * longer, as Utrecht to Berlin (7 to 7.5 h): then whole half hours past it plus the two-hour window, 16 h at most.
     * Every Dutch plan keeps five hours (a night search with only long trips too). docs/germany-vectors.json `chartCap`.
     */
    fun cap(shortest: Double?, german: Boolean): Double {
        if (!german || shortest == null || shortest <= MAX_SPAN) return MAX_SPAN
        return min(MAX_CAP, ceil(shortest / TICK) * TICK + WINDOW)
    }

    /** (0.20.2) Px per second on a chart `width` wide showing `span` (the flag's room kept free on the right). */
    fun scale(width: Double, span: Double): Double = max(1.0, width - CAP_ROOM) / span

    /** (0.20.2) A bar's line number only where it fits whole, 4 to spare each side (never a cut "1"). */
    fun labelFits(text: Double, bar: Double): Boolean = text + 8 <= bar

    /** (0.20.2) The line under the chart: how to see later trips, or why Later can't (at the last one loaded). */
    fun laterHint(atEnd: Boolean, loading: Boolean): String =
        if (!atEnd) "← drag left for later" else if (loading) "Loading later trips…" else "No later trips loaded"

    /** The best trip: the hotfix's pick (`SafePick`) among the ones `open` says you can still take. */
    fun best(trips: List<Trip>, open: (Trip) -> Boolean, fastest: String?): String? {
        val can = trips.filter(open)
        val f = if (can.any { it.id == fastest }) fastest else null
        return SafePick.suggested(can.map { SafePick.Way(it.id, it.arrive, it.tight) }, f)
    }

    /**
     * (travel S8a review) Plan's best by the core's states (`judged`): `SafePick` among the open rows; a may-be-late bus
     * (no live time, there only if it runs late) only when no row is open, never over a sure one.
     */
    fun best(trips: List<Trip>, fastest: String?): String? =
        if (trips.any { row(it) == "open" }) best(trips, { row(it) == "open" }, fastest) else best(trips, ::takeable, fastest)

    data class Segment(val kind: String, val from: Double, val to: Double, val label: String = "", val mode: String = "")

    /** A trip's bars: the walk to the first ride, each ride, a change between rides, the walk at the end. */
    fun segments(t: Trip): List<Segment> {
        val out = mutableListOf<Segment>()
        val first = t.legs.firstOrNull() ?: return out
        val last = t.legs.last()
        if (first.depart > t.start) out.add(Segment("walk", t.start, first.depart))
        t.legs.forEachIndexed { i, l ->
            if (i > 0) out.add(Segment("change", t.legs[i - 1].arrive, l.depart))
            out.add(Segment("ride", l.depart, l.arrive, l.label, l.kind))
        }
        if (t.arrive > last.arrive) out.add(Segment("walk", last.arrive, t.arrive))
        return out
    }

    fun minWidth(kind: String) = if (kind == "change") MIN_CHANGE else MIN_WALK

    data class Place(val x: Double, val w: Double)

    /** A bar's place on a chart `width` wide whose left edge is `origin`: never thinner than `minWidth`, centred. */
    fun place(from: Double, to: Double, origin: Double, width: Double, minWidth: Double, scale: Double? = null): Place {
        val ppm = scale ?: (width / WINDOW)
        val raw = (to - from) * ppm
        val w = max(minWidth, raw)
        return Place((from - origin) * ppm - (w - raw) / 2, w)
    }

    data class Part(val kind: String, val f: Double)

    /** The large-text list's strip: each part's share of the trip, door to door. */
    fun strip(t: Trip): List<Part> {
        val tot = t.arrive - t.start
        return segments(t).map { Part(if (it.kind == "ride") it.mode else it.kind, if (tot > 0) (it.to - it.from) / tot else 0.0) }
    }

    // words

    fun hhmm(t: Double, off: Int): String {
        val m = ((floor((t + off) / 60).toLong() % 1440 + 1440) % 1440).toInt()
        return "%02d:%02d".format(java.util.Locale.ROOT, m / 60, m % 60)
    }

    fun rangeText(start: Double, off: Int) = hhmm(start, off) + "–" + hhmm(start + WINDOW, off)

    fun bubble(later: Boolean, start: Double, off: Int) =
        (if (later) "Later" else "Earlier") + " · " + hhmm(start, off) + " – " + hhmm(start + WINDOW, off)

    fun announcement(start: Double, count: Int, off: Int): String {
        val c = when (count) { 0 -> "no trips"; 1 -> "1 trip"; else -> "$count trips" }
        return "Showing ${hhmm(start, off)} to ${hhmm(start + WINDOW, off)}, $c"
    }

    fun duration(minutes: Int): String {
        val m = max(0, minutes)
        return if (m < 60) "$m min" else "%d h %02d min".format(java.util.Locale.ROOT, m / 60, m % 60)
    }

    fun bestWord(dest: String, home: Boolean) = if (home) "Best way home" else "Best way to $dest"

    fun word(l: Leg) = if (l.kind == "train") l.label else "${l.kind} ${l.label}"
    fun lines(legs: List<Leg>) = legs.joinToString(", then ") { word(it) }

    data class Tag(val text: String, val tone: String)

    /** The line under the times: a tight change (warning), the best one ("Best way home · direct bus 306"), else how. */
    fun tag(t: Trip, best: Boolean, bestWord: String): Tag {
        val ln = lines(t.legs)
        val direct = t.legs.size == 1
        if (t.tight) return Tag(t.tightWords ?: "Tight change", "warning")
        val n = t.legs.size - 1
        if (best) return Tag(bestWord + " · " + (if (direct) "direct $ln" else if (n == 1) "1 change" else "$n changes"), "best")
        return Tag(if (direct) "Direct · $ln" else (t.via ?: ln), "plain")
    }

    /**
     * (travel S8a review, iOS `tag(_:row:)`) The line under the times with the row's state: "May be late · …" (warning)
     * for a no-live late bus you may still reach, "Too late · …" (warning) for one there after the Arrive-by time; else
     * `tag`.
     */
    fun tag(t: Trip, row: String, best: Boolean, bestWord: String): Tag {
        val base = tag(t, best, bestWord)
        return when (row) {
            "mayBeLate" -> Tag("May be late · " + base.text, "warning")
            "afterDeadline" -> Tag("Too late · " + base.text, "warning")
            else -> base
        }
    }

    /**
     * One trip for TalkBack: "Leave 20:49, arrive 21:14, 25 min, bus 306. Best way home." (travel S8a review, iOS
     * `label(_:row:)`) by its row state: a no-live late bus you may still reach "May be late, leave"; one there after the
     * Arrive-by time "Too late for" (main's clock rule: `state(t, now).key`).
     */
    fun label(t: Trip, row: String, best: Boolean, bestWord: String, off: Int): String {
        val p = when (row) {
            "open" -> "Leave"; "mayBeLate" -> "May be late, leave"; "departed" -> "Departed"; "cancelled" -> "Cancelled"
            else -> "Too late for"
        }
        val mins = ((t.arrive - t.depart) / 60).roundToInt()
        var s = "$p ${hhmm(t.depart, off)}, arrive ${hhmm(t.arrive, off)}, ${duration(mins)}, ${lines(t.legs)}."
        if (t.tight) s += " " + (t.tightWords ?: "Tight change") + "."
        if (best) s += " $bestWord."
        return s
    }
}
