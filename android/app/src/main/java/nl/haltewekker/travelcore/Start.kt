package nl.haltewekker.travelcore

import kotlin.math.abs

/**
 * One matcher look before boarding (SPEC 4.6, S2a), as the `match …` log line prints it: where it looked, how you move,
 * whether the place's own rule (`WaitStart`'s looks, the region's count) would start the best now, the ride watched for
 * you, the rides just ended, and each candidate on its own evidence. No coordinates: only keys, lines, ages in seconds and
 * metres. iOS twin: `TC.LookIn` (TravelCore/TCStart.swift).
 */
data class LookIn(
    val t: Double,
    val tz: Int = 3600,
    /** `board|confirm|detect|home|wait|region|line|nextLeg`. */
    val place: String,
    val movingMps: Double = 0.0,
    val movingS: Double = 0.0,
    /** m: the accuracy of your fixes when only rough ones came (null: good fixes). */
    val roughAcc: Double? = null,
    /** The place's own rule would start now (`WaitStart` said start, the region's count is reached): for [pick] when given,
     *  else for the gate's best. */
    val ready: Boolean = false,
    /** S2a fix: the key the place's own rule would start (`WaitStart`'s pick, the region's sure best); null: none named. */
    val pick: String? = null,
    val watched: Watched? = null,
    val justEnded: List<String> = emptyList(),
    /** `TimetableStart.allowed` for the planned ride. */
    val timetableAllowed: Boolean = false,
    /** The leg's target stop key. */
    val target: String? = null,
    val candidates: List<Candidate> = emptyList(),
) {
    /** The ride watched or docked for you, with its `DueLeft` verdict (`toCome|mayBeLate|left`). */
    data class Watched(val rideKey: String, val line: String = "", val verdict: String)

    /** How a candidate fits you: its own GPS, its live times, its timetable, or your speed alone. */
    enum class Evidence(val key: String) {
        GPS("gps"), LIVE("live"), TIMETABLE("timetable"), SPEED("speed");

        companion object {
            fun of(key: String): Evidence = entries.first { it.key == key }
        }
    }

    /** One vehicle the look found, judged on its own evidence (its own GPS age, never a shared look's, match-15). */
    data class Candidate(
        val key: String,
        val line: String,
        /** `bus|replacementBus|train|tram|metro|ferry` (SPEC 4.3 vehicle.kind). */
        val kind: String,
        val evidence: Evidence,
        /** s off its times (the matcher's cost); null: not known. */
        val costS: Double? = null,
        /** Why it does not fit you ("off its path 311 m"); null: it fits. */
        val fail: String? = null,
        /** s: its own GPS fix's age; null: no position with an age of its own (an NS position stamped at fetch, live-14). */
        val gpsAgeS: Double? = null,
        val movesWithYou: Boolean = false,
        val onYourRoad: Boolean = false,
        val planned: Boolean = false,
        val docked: Boolean = false,
        val nearStop: Boolean = false,
        /** Whether its own calls reach the leg's target stop. */
        val callsAtTarget: Calls = Calls.UNKNOWN,
        val source: String = "",
    )
}

/** What the host's start path did with a `startRide` (rule 6): started (`refused` null), or why not ("a long way round"). */
data class StartResultIn(val t: Double, val key: String, val refused: String? = null)

/** (S2a: the answer to "Which one?"; S2b adds the by-hand starts) What you did on a screen. */
data class UserIn(val t: Double, val pick: String? = null)

/** "Which one?": the rows in rule 4's order; `loud`: also a heads-up notification (rule 5.3), never the alarm. */
data class AskIn(val rows: List<String>, val loud: Boolean, val why: String)

/** The start gate's part of the frame (SPEC 4.6). */
data class StartFrame(
    val place: String,
    /** The best candidate's key after the refusals and the GPS rule; null: none left. */
    val best: String? = null,
    /** Its evidence level, 0-3 (E0-E3). */
    val level: Int? = null,
    /** The keys tied with the best (rule 3), best first; empty: no tie. */
    val tie: List<String> = emptyList(),
    /** Looks in a row with this best (or tied set), ready, at vehicle speed (rule 5). */
    val looks: Int = 0,
    val decision: Decision = Decision.WAIT,
    /** The key the decision names (start, refuse). */
    val key: String? = null,
    val why: String = "",
    /** The open ask; loud once rule 5.3 holds. */
    val ask: AskIn? = null,
    /** A start's `allowLongWayRefusal` (rule 6). */
    val longWay: Boolean = false,
) {
    enum class Decision(val key: String) { START("start"), ASK("ask"), WAIT("wait"), REFUSE("refuse") }
}

/** The start gate's memory: the run of looks, the open ask, what was started or refused. */
class StartMemory {
    /** The last look (the guard label reads its lines), and the frame it gave. */
    var last: LookIn? = null
    var frame: StartFrame? = null
    /** The run: the best's key, or the tied keys sorted bytewise and joined by "|". */
    var run: String = ""
    var looks: Int = 0
    var ask: AskIn? = null
    var loudAt: Double? = null
    /** The last `startRide` emitted (key and flag) and not refused since. */
    var started: String? = null
    var startedFlag: Boolean = false
    val refused = mutableMapOf<String, Int>()
    /** A pick answered the ask: that key, until the run changes. */
    var picked: String? = null
}

/**
 * TCStart (SPEC 4.6 rules 1-6 and 9; S2b adds 7, 8, 10): the start gate before boarding. Evidence levels on each
 * candidate's own GPS age, the hard refusals, GPS over timetable, the tie, who may start, liveness with U4's default and
 * the loud ask, the long-way flag. Pure (SPEC 2.3). Vectors: docs/travel/tc-start-vectors.json. iOS twin: `TC.Start`.
 */
object Start {
    /** s: a candidate's own fix at most this old, moving with you, is E3 (`WaitStart.GPS_FRESH`). */
    const val GPS_FRESH = 90.0
    /** m: a bus is never started on fixes rougher than this. */
    const val ROUGH_MAX = 300.0
    /** s: same kind and level this close in cost is a tie. */
    const val TIE_S = 20.0
    /** Looks in a row before liveness starts (INV-10). */
    const val LIVE_LOOKS = 3
    /** s: a loud ask at most this often (INV-38). */
    const val LOUD_EVERY = 60.0
    /** m/s and s: at vehicle speed (`WaitStart.VEHICLE_SPEED`, `MOVING_FOR`). */
    const val VEHICLE_SPEED = 6.0
    const val MOVING_FOR = 30.0
    val LIVENESS_WHY = "liveness $LIVE_LOOKS looks"
    const val WHY_PLANNED = "tie unanswered · the planned ride"
    const val WHY_DOCKED = "tie unanswered · the docked ride"
    const val WHY_SAME = "tie unanswered · all call at your stop"
    const val PICKED = "picked"

    /** E3: its own GPS, finite and at most 90 s old, moving with you; a gps one otherwise E2 on your road. E2: live on your
     *  road. E1: timetable on your road. E0: anything else. */
    fun level(c: LookIn.Candidate): Int = when (c.evidence) {
        LookIn.Evidence.GPS -> {
            val a = c.gpsAgeS
            if (a != null && a.isFinite() && a <= GPS_FRESH && c.movesWithYou) 3 else if (c.onYourRoad) 2 else 0
        }
        LookIn.Evidence.LIVE -> if (c.onYourRoad) 2 else 0
        LookIn.Evidence.TIMETABLE -> if (c.onYourRoad) 1 else 0
        LookIn.Evidence.SPEED -> 0
    }

    fun isBus(kind: String): Boolean = kind == "bus" || kind == "replacementBus"

    /** Rule 1: a ride just ended on it; a bus on fixes rougher than 300 m. */
    fun hardRefusal(c: LookIn.Candidate, l: LookIn): String? {
        if (c.key in l.justEnded) return "you just ended a ride on it"
        val a = l.roughAcc
        if (isBus(c.kind) && a != null && a > ROUGH_MAX) return "a bus on rough fixes ±${Num.round(a)} m"
        return null
    }

    /** Rules 1-2: no fail, no hard refusal; with an E3 left only E2 and E3 stay (logs-17, match-9). */
    fun filter(l: LookIn): List<LookIn.Candidate> {
        val fit = l.candidates.filter { it.fail == null && hardRefusal(it, l) == null }
        return if (fit.any { level(it) == 3 }) fit.filter { level(it) >= 2 } else fit
    }

    private fun cost(c: LookIn.Candidate): Double = c.costS ?: Double.POSITIVE_INFINITY

    /** Best first: level, cost (unknown last), key bytewise. */
    fun ranked(cs: List<LookIn.Candidate>): List<LookIn.Candidate> = cs.sortedWith { a, b ->
        val la = level(a)
        val lb = level(b)
        when {
            la != lb -> lb.compareTo(la)
            cost(a) != cost(b) -> cost(a).compareTo(cost(b))
            else -> Num.compareKeys(a.key, b.key)
        }
    }

    /** Rule 3: the best's kind and level, cost within 20 s of the best's (two unknown costs tie); at least two, else none. */
    fun tie(ranked: List<LookIn.Candidate>): List<LookIn.Candidate> {
        val b = ranked.firstOrNull() ?: return emptyList()
        val lb = level(b)
        val tied = ranked.filter { c ->
            if (c.kind != b.kind || level(c) != lb) false
            else if (c.key == b.key) true
            else {
                val x = c.costS
                val y = b.costS
                if (x == null && y == null) true else if (x == null || y == null) false else abs(x - y) <= TIE_S
            }
        }
        return if (tied.size >= 2) tied else emptyList()
    }

    /** Rule 4's order of an ask's rows: planned, docked, E3, cost, key. */
    fun rows(cs: List<LookIn.Candidate>): List<LookIn.Candidate> = cs.sortedWith { a, b ->
        val a3 = level(a) == 3
        val b3 = level(b) == 3
        when {
            a.planned != b.planned -> if (a.planned) -1 else 1
            a.docked != b.docked -> if (a.docked) -1 else 1
            a3 != b3 -> if (a3) -1 else 1
            cost(a) != cost(b) -> cost(a).compareTo(cost(b))
            else -> Num.compareKeys(a.key, b.key)
        }
    }

    /** Rule 4: E3 or E2; E1 only planned or docked within `TimetableStart.allowed`. */
    fun mayStart(c: LookIn.Candidate, l: LookIn): Boolean {
        val lv = level(c)
        return lv >= 2 || (lv == 1 && (c.planned || c.docked) && l.timetableAllowed)
    }

    /** The place's own pick among the look's candidates; null when none is named or it is not there. */
    fun pickOf(l: LookIn): LookIn.Candidate? = l.pick?.let { p -> l.candidates.firstOrNull { it.key == p } }

    /** Rule 5's ready: the place's own rule said start for its pick, and that pick fits and is not hard-refused (a yes
     *  for an unfit or refused pick is no yes). No pick named: the yes is for the gate's best. */
    fun ready(l: LookIn): Boolean {
        if (!l.ready) return false
        if (l.pick == null) return true
        val c = pickOf(l) ?: return false
        return c.fail == null && hardRefusal(c, l) == null
    }

    /**
     * The run's rows: the tie (rule 3), else the best alone; plus the place's own pick when the gate ranks it apart (below
     * the best and not tied with it): when it is left after rule 2, or dropped by rule 2 (E1 under an E3) while rule 4
     * lets it start (planned or docked inside the timetable window). Two rows or more are run as a tie, so the place and
     * the gate never wait on each other (S2a review blocker).
     */
    fun group(l: LookIn, left: List<LookIn.Candidate>): List<LookIn.Candidate> {
        if (left.isEmpty()) return emptyList()
        val t = tie(left)
        val base = t.ifEmpty { listOf(left.first()) }
        val p = if (ready(l)) pickOf(l) else null
        if (p == null || base.any { it.key == p.key }) return base
        if (left.any { it.key == p.key } || mayStart(p, l)) return base + p
        return base
    }

    /** The rows rule 5 runs on as a tie (two or more), else none. */
    fun tied(l: LookIn, left: List<LookIn.Candidate> = ranked(filter(l))): List<LookIn.Candidate> {
        val g = group(l, left)
        return if (g.size >= 2) g else emptyList()
    }

    /** Rule 5: a look that counts toward liveness: ready, at vehicle speed. */
    fun counts(l: LookIn): Boolean = ready(l) && (l.movingMps >= VEHICLE_SPEED || l.movingS >= MOVING_FOR)

    /** Rule 6: a start may be refused as a long way round only while the watched ride is to come (or may be late), below E3. */
    fun longWayFlag(c: LookIn.Candidate, l: LookIn): Boolean {
        val w = l.watched ?: return false
        return (w.verdict == "toCome" || w.verdict == "mayBeLate") && level(c) < 3
    }

    /** Rule 5.3: a tie with no planned or docked row whose rows do not all call at the target. */
    fun loudTie(tied: List<LookIn.Candidate>): Boolean =
        tied.size >= 2 && tied.none { it.planned || it.docked } && !tied.all { it.callsAtTarget == Calls.YES }

    private fun setKey(keys: List<String>): String = keys.sortedWith { a, b -> Num.compareKeys(a, b) }.joinToString("|")

    private fun label(c: LookIn.Candidate): String = Log.label(c.line, c.key)

    private fun lineOf(m: StartMemory, key: String): String = m.last?.candidates?.firstOrNull { it.key == key }?.line ?: ""

    /** One look through the gate: the frame's start part and the effects (`startRide`, `ask`, `ride gate ·` lines). */
    fun look(m: StartMemory, once: MutableSet<String>, l: LookIn): Pair<StartFrame, List<Effect>> {
        m.last = l
        val out = mutableListOf<Effect>()
        var refusedTop: Pair<String, String>? = null
        for (c in ranked(l.candidates)) {
            if (c.fail != null) continue
            val why = hardRefusal(c, l) ?: continue
            if (refusedTop == null) refusedTop = c.key to why
            // once per (key, reason): the metres of a rough fix change from look to look
            if (once.add("gate|refuse|${c.key}|${why.substringBefore(" ±")}")) out += Effect.Log(LogKind.RIDE, Log.gateRefuse(label(c), why))
        }
        val left = ranked(filter(l))
        val best = left.firstOrNull()
        if (best == null) {
            m.run = ""
            m.looks = 0
            m.ask = null
            m.picked = null
            val f = refusedTop?.let { StartFrame(l.place, decision = StartFrame.Decision.REFUSE, key = it.first, why = it.second) }
                ?: StartFrame(l.place, decision = StartFrame.Decision.WAIT, why = "nothing fits")
            m.frame = f
            return f to out
        }
        val tied = tied(l, left)
        val run = if (tied.isEmpty()) best.key else setKey(tied.map { it.key })
        if (run != m.run) {
            m.run = run
            m.looks = 0
            m.ask = null
            m.loudAt = null
            m.picked = null
        }
        m.looks = if (counts(l)) m.looks + 1 else 0
        val lv = level(best)
        val base = StartFrame(l.place, best.key, lv, tied.map { it.key }, m.looks)
        val picked = m.picked?.let { p -> left.firstOrNull { it.key == p } ?: tied.firstOrNull { it.key == p } }
        val f: StartFrame
        if (picked != null) {
            out += emitStart(m, once, picked.key, picked.line, PICKED, false)
            f = base.copy(decision = StartFrame.Decision.START, key = picked.key, why = PICKED)
        } else if (tied.isNotEmpty()) {
            val order = rows(tied)
            if (!ready(l)) {
                // no "Which one?" before the place's own rule is ready: you are on neither yet
                m.ask = null
                f = base.copy(why = "not ready")
            } else if (m.looks >= LIVE_LOOKS) {
                val p = order.firstOrNull { it.planned || it.docked }
                if (p != null) {
                    val why = if (p.planned) WHY_PLANNED else WHY_DOCKED
                    out += emitStart(m, once, p.key, p.line, why, false)
                    f = base.copy(decision = StartFrame.Decision.START, key = p.key, why = why)
                } else if (!loudTie(tied)) {
                    val first = order.first()
                    out += emitStart(m, once, first.key, first.line, WHY_SAME, false)
                    f = base.copy(decision = StartFrame.Decision.START, key = first.key, why = WHY_SAME)
                } else {
                    val a = AskIn(order.map { it.key }, true, "${order.size} go different ways")
                    out += emitAsk(m, once, a, order, l.t)
                    f = base.copy(decision = StartFrame.Decision.ASK, why = a.why, ask = a)
                }
            } else {
                val a = AskIn(order.map { it.key }, false, "equal fit")
                out += emitAsk(m, once, a, order, l.t)
                f = base.copy(decision = StartFrame.Decision.ASK, why = a.why, ask = a)
            }
        } else {
            m.ask = null
            if (m.looks >= LIVE_LOOKS) {
                out += emitStart(m, once, best.key, best.line, LIVENESS_WHY, false)
                f = base.copy(decision = StartFrame.Decision.START, key = best.key, why = LIVENESS_WHY)
            } else if (ready(l) && mayStart(best, l)) {
                val why = "E$lv"
                val flag = longWayFlag(best, l)
                out += emitStart(m, once, best.key, best.line, why, flag)
                f = base.copy(decision = StartFrame.Decision.START, key = best.key, why = why, longWay = flag)
            } else {
                f = base.copy(why = if (ready(l)) "E$lv · ${m.looks} of $LIVE_LOOKS looks" else "not ready")
            }
        }
        m.frame = f
        return f to out
    }

    /** A `startRide` unless the same key and flag are in force (one start per decision); its line once per key and why. */
    private fun emitStart(m: StartMemory, once: MutableSet<String>, key: String, line: String, why: String, flag: Boolean): List<Effect> {
        val out = mutableListOf<Effect>()
        if (m.started != key || m.startedFlag != flag) {
            m.started = key
            m.startedFlag = flag
            out += Effect.StartRide(key, why, flag)
        }
        if (once.add("gate|start|$key|$why")) out += Effect.Log(LogKind.RIDE, Log.gateStart(Log.label(line, key), why))
        return out
    }

    /** The ask on every look it holds; a loud one loud at most once per 60 s (plain between); its line once per tied set. */
    private fun emitAsk(m: StartMemory, once: MutableSet<String>, a: AskIn, order: List<LookIn.Candidate>, t: Double): List<Effect> {
        val out = mutableListOf<Effect>()
        var loud = a.loud
        if (a.loud) {
            val at = m.loudAt
            if (at != null && t - at < LOUD_EVERY) loud = false else m.loudAt = t
        }
        m.ask = a
        out += Effect.Ask(a.copy(loud = loud))
        val set = setKey(order.map { it.key })
        if (a.loud) {
            if (once.add("gate|loud|$set")) out += Effect.Log(LogKind.RIDE, Log.gateLoud(a.why))
        } else if (once.add("gate|ask|$set")) {
            val costs = order.mapNotNull { it.costS }
            val gap = if (costs.size == order.size) Num.round(costs.max() - costs.min()) else null
            out += Effect.Log(LogKind.RIDE, Log.gateAsk(order.map(::label), gap))
        }
        return out
    }

    /** The host's start path answered a `startRide`: started, or refused (the start let go; its line once per key and
     *  reason, SPEC 4.6 rule 5; the host logs each refusal itself). */
    fun result(m: StartMemory, once: MutableSet<String>, r: StartResultIn): List<Effect> {
        val why = r.refused
        if (why == null) {
            m.started = r.key
            return emptyList()
        }
        val n = (m.refused[r.key] ?: 0) + 1
        m.refused[r.key] = n
        if (m.started == r.key) m.started = null
        if (!once.add("gate|refused|${r.key}|$why")) return emptyList()
        return listOf(Effect.Log(LogKind.RIDE, Log.gateRefused(Log.label(lineOf(m, r.key), r.key), why)))
    }

    /** You picked one of the ask's rows: it starts now (never refused as a long way round). */
    fun pick(m: StartMemory, once: MutableSet<String>, key: String): List<Effect> {
        m.picked = key
        m.ask = null
        val out = emitStart(m, once, key, lineOf(m, key), PICKED, false)
        m.frame = m.frame?.copy(decision = StartFrame.Decision.START, key = key, why = PICKED, ask = null, longWay = false)
        return out
    }

    /** INV-10: the key liveness starts (the best; in a tie the planned or docked row, else the first); null in 5.3's tie. */
    fun livenessKey(l: LookIn): String? {
        val left = ranked(filter(l))
        val tied = tied(l, left)
        if (tied.isEmpty()) return left.firstOrNull()?.key
        if (loudTie(tied)) return null
        val rs = rows(tied)
        return (rs.firstOrNull { it.planned || it.docked } ?: rs.first()).key
    }

    /** A start caused by liveness, an unanswered tie or a pick: INV-09 does not ask evidence of it. */
    fun byLiveness(why: String): Boolean = why.startsWith("liveness") || why.startsWith("tie unanswered") || why == PICKED
}
