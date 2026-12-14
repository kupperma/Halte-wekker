package nl.haltewekker.travelcore

import nl.haltewekker.travel.ResultsChart

/**
 * One row of a planner answer (event `plan`): `start` the door start (when you set off), `dep` the first ride's
 * departure now (live or timetable; null for a walk only), `live` whether `dep` is a fresh live time, `arrive` at the
 * door, `metres` the straight line from your best fix to the first ride's stop (null without a fix).
 */
data class PlanRowIn(val id: String, val start: Double, val arrive: Double, val dep: Double? = null, val live: Boolean = false,
                     val cancelled: Boolean = false, val metres: Double? = null)

/**
 * The `plan` event (SPEC 4.14, S8a): Plan's question (`mode` now|leave|arrive, `at`) and its answer. With `rows` or
 * `ok == false` it is an ask (false: it failed; the last good rows stay); with neither a re-read (the host's own look
 * at its stores: a new `moved`, the rows judged again). `moved`: metres you moved since the place of the last ask (host).
 * `closed`: Plan closed (the plan memory goes).
 */
data class PlanIn(val t: Double, val mode: String = "now", val at: Double? = null, val ok: Boolean = true, val rows: List<PlanRowIn>? = null,
                  val moved: Double? = null, val walk: WalkIn? = null, val tz: Int? = null, val closed: Boolean = false,
                  val page: Boolean = false)

/** One frame row: its state (INV-33) and whether it can be taken (open or mayBeLate). */
data class PlanRow(val id: String, val state: String, val takeable: Boolean)

/** `frame.plan`: every row of the answer judged at t, the kept ids, the chart window, "No trips", the refresh. */
data class PlanFrame(val mode: String, val at: Long?, val rows: List<PlanRow>, val keep: List<String>, val window: Long,
                     val words: String? = null, val failed: Boolean = false, val askDue: Boolean, val lastAsk: Long? = null)

/** The plan memory: the last answer's rows (null before the first answer, empty after an empty one); never kept. */
class PlanMemory {
    var held = false
    var mode = "now"
    var at: Double? = null
    var tz = 3600
    var rows: List<PlanRowIn>? = null
    var failed = false
    var walk: WalkIn? = null
    var moved = 0.0
    var lastAsk: Double? = null

    fun clear() {
        held = false; mode = "now"; at = null; tz = 3600; rows = null; failed = false; walk = null; moved = 0.0; lastAsk = null
    }
}

/**
 * TCPlan (SPEC 4.14, S8a; iOS `TC.Plan`): Plan rows by Reach, the door start and the deadline (INV-33). Vectors:
 * docs/travel/tc-plan-vectors.json (its `about` holds the rules) and tc-inv-vectors.json INV-33. Pure: Reach's and
 * ResultsChart's rules, no clock, no I/O. The rows are never kept over a relaunch (Plan asks again).
 */
object Plan {
    const val OPEN = "open"
    const val MAY_BE_LATE = "mayBeLate"
    const val TOO_LATE = "tooLate"
    const val DEPARTED = "departed"
    const val CANCELLED = "cancelled"
    const val AFTER_DEADLINE = "afterDeadline"
    val TAKEABLE = setOf(OPEN, MAY_BE_LATE)
    val KEPT = setOf(OPEN, MAY_BE_LATE, AFTER_DEADLINE)

    /** LiveKeep's door start rule (set off more than 90 s ago), used only without a fix. */
    const val START_LATE = 90.0
    /** PlanRefresh: re-ask at most every 2 min, or at once on a 150 m move. */
    const val ASK_EVERY = 120.0
    const val ASK_MOVED = 150.0
    const val NO_TRIPS = "No trips"
    val REPAIR_WORDS = mapOf("INV-33" to "recomputed")

    /**
     * A row's state at t: cancelled; Reach's left as departed and tooLate as too late; to come or at a run with no fix
     * and the door start more than 90 s ago too late; (S8a review) to come or at a run for a departure with no live time
     * you cannot reach by its timetable time (`Reach.by` at it too late: you are there only if it runs late) may be late,
     * never open; an Arrive-by row there after the deadline afterDeadline (plan-3); Reach's mayBeLate (plan-4); else
     * open. A departure or distance that is not a finite number counts as none (as iOS `TC.Plan.departure`).
     */
    fun rowState(t: Double, r: PlanRowIn, mode: String, at: Double?, walk: WalkIn?): String {
        if (r.cancelled) return CANCELLED
        val d = r.dep?.takeIf { it.isFinite() }
        val m = r.metres?.takeIf { it.isFinite() }
        val dep = d?.let { TimeView(Num.round(it), null, if (r.live) Source.LIVE else Source.TIMETABLE, null, null, null, r.live, false, null, "") }
        var v = Reach.verdict(t, dep, false, m, false, walk, null)
        if (v == Reach.LEFT) return DEPARTED
        if (v == Reach.TOO_LATE) return TOO_LATE
        val toCome = v == Reach.TO_COME || v == Reach.CAN_RUN
        if (toCome && m == null && t > r.start + START_LATE) return TOO_LATE
        if (toCome && d != null && !r.live && Reach.by(t, Num.round(d).toDouble(), m, walk) == Reach.TOO_LATE) v = Reach.MAY_BE_LATE
        if (mode == "arrive" && at != null && r.arrive > at) return AFTER_DEADLINE
        if (v == Reach.MAY_BE_LATE) return MAY_BE_LATE
        return OPEN
    }

    /** B (open) is better than A: sets off no sooner and is there no later, and one of them strictly (plan-6, door start). */
    private fun dominates(b: PlanRowIn, a: PlanRowIn): Boolean =
        b.start >= a.start && b.arrive <= a.arrive && (b.start > a.start || b.arrive < a.arrive)

    /** The kept ids, in answer order: open, mayBeLate or afterDeadline, less every row an open row is better than. */
    fun keep(t: Double, rows: List<PlanRowIn>, mode: String, at: Double?, walk: WalkIn?): List<String> {
        val st = rows.associate { it.id to rowState(t, it, mode, at, walk) }
        val kept = rows.filter { st[it.id] in KEPT }
        val opens = kept.filter { st[it.id] == OPEN }
        return kept.filter { a -> opens.none { b -> b.id != a.id && dominates(b, a) } }.map { it.id }
    }

    /**
     * The chart window (plan-17): the question's own start (now's tick, a leave-at tick, two hours to the half hour
     * after an arrive-by time), earlier when a kept takeable row sets off before it (its tick), never before half an
     * hour ago (ResultsChart.minStart).
     */
    fun window(t: Double, tz: Int, mode: String, at: Double?, rows: List<PlanRowIn>, walk: WalkIn?): Long {
        var base = when {
            mode == "arrive" && at != null -> ResultsChart.ceilTick(at, tz) - ResultsChart.WINDOW
            mode == "leave" && at != null -> ResultsChart.floorTick(at, tz)
            else -> ResultsChart.floorTick(t, tz)
        }
        val ids = keep(t, rows, mode, at, walk).toSet()
        val e = rows.filter { it.id in ids && rowState(t, it, mode, at, walk) in TAKEABLE }.minOfOrNull { it.start }
        if (e != null) base = minOf(base, ResultsChart.floorTick(e, tz))
        return Num.round(maxOf(ResultsChart.minStart(t, tz), base))
    }

    /** iOS PlanRefresh.due: no ask yet, 2 min since the last, or a 150 m move. */
    fun refreshDue(lastAsk: Double?, now: Double, moved: Double?): Boolean =
        lastAsk == null || now - lastAsk >= ASK_EVERY || (moved ?: 0.0) >= ASK_MOVED

    /**
     * One plan event into the memory (closed clears it; an ask sets lastAsk; a failed one keeps the last rows). The
     * answer's rows once each (S8a review): of a repeated id the first counts, as INV-33 checks it.
     */
    fun take(p: PlanMemory, e: PlanIn, dockTz: Int) {
        if (e.closed) { p.clear(); return }
        p.tz = e.tz ?: if (p.held) p.tz else dockTz
        p.held = true
        p.mode = e.mode
        p.at = e.at
        p.walk = e.walk
        p.moved = e.moved ?: 0.0
        // (S8b, LOW lastMainAsk) a later page of the same question: its rows as an answer's, but lastAsk and failed stay
        // the main ask's, and a failed page changes nothing
        if (e.page) { if (e.ok && e.rows != null) p.rows = e.rows.distinctBy { it.id }; return }
        if (!e.ok) { p.failed = true; p.lastAsk = e.t }
        else if (e.rows != null) { p.rows = e.rows.distinctBy { it.id }; p.failed = false; p.lastAsk = e.t }
    }

    /** `frame.plan` at t (null while no plan is held). */
    fun frame(p: PlanMemory, t: Double): PlanFrame? {
        if (!p.held) return null
        val rows = p.rows.orEmpty()
        return PlanFrame(
            mode = p.mode, at = p.at?.let(Num::round),
            rows = rows.map { r -> rowState(t, r, p.mode, p.at, p.walk).let { PlanRow(r.id, it, it in TAKEABLE) } },
            keep = keep(t, rows, p.mode, p.at, p.walk), window = window(t, p.tz, p.mode, p.at, rows, p.walk),
            words = if (p.rows?.isEmpty() == true && !p.failed) NO_TRIPS else null, failed = p.failed,
            askDue = refreshDue(p.lastAsk, t, p.moved), lastAsk = p.lastAsk?.let(Num::round),
        )
    }

    /** INV-33 on a plan frame against the memory (tc-inv-vectors.json aboutS8a). */
    fun check33(t: Double, p: PlanMemory, f: PlanFrame?): List<Violation> {
        if (f == null) return emptyList()
        val rows = LinkedHashMap<String, PlanRowIn>()
        for (r in p.rows.orEmpty()) rows.putIfAbsent(r.id, r)       // the first of a repeated id, as iOS
        val out = mutableListOf<Violation>()
        for (fr in f.rows) {
            val r = rows[fr.id]
            if (r == null) { out += Violation("INV-33", fr.id, "not in the answer"); continue }
            val want = rowState(t, r, p.mode, p.at, p.walk)
            if (fr.state != want) out += Violation("INV-33", fr.id, "state ${fr.state}, want $want")
            val tw = want in TAKEABLE
            if (fr.takeable != tw) out += Violation("INV-33", fr.id, "takeable ${fr.takeable}, want $tw")
        }
        for (i in f.keep) {
            val r = rows[i] ?: continue
            val want = rowState(t, r, p.mode, p.at, p.walk)
            if (want !in KEPT) out += Violation("INV-33", i, "kept when $want")
        }
        if (p.rows?.isEmpty() == true && !p.failed && (f.rows.isNotEmpty() || f.keep.isNotEmpty() || f.words != NO_TRIPS)) {
            out += Violation("INV-33", "plan", "empty answer not No trips")
        }
        return out
    }

    /**
     * The tail of every step: a restore drops the plan; `frame.plan` from the memory at the step's t, INV-33 on it (the
     * frame recomputed; a guard line once per key).
     */
    fun tail(s: State, e: Event, base: Step): Step {
        if (e is Event.Restore) s.plan.clear()
        val t = base.frame.t.toDouble()
        var f = frame(s.plan, t) ?: return base
        val found = check33(t, s.plan, f)
        var eff = base.effects
        if (found.isNotEmpty()) {
            f = frame(s.plan, t)!!
            for (v in found) if (s.once.add("guard|${v.inv}|${v.key}")) eff = eff + Effect.Log(LogKind.RIDE, Log.guard(v.inv, v.key, v.detail, REPAIR_WORDS[v.inv]!!))
        }
        return Step(base.frame.copy(plan = f), eff, base.violations + found)
    }
}
