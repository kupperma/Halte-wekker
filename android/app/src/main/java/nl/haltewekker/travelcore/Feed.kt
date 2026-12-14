package nl.haltewekker.travelcore

/** One StopTimeUpdate event (GTFS-RT): its predicted time and/or delay, seconds. */
data class FeedEvent(val time: Double? = null, val delay: Double? = null)

/** One StopTimeUpdate of a trip: its stop sequence (when the feed has it), stop, arrival, departure, skipped. */
data class FeedUpdate(val seq: Int? = null, val stopKey: String, val arr: FeedEvent? = null, val dep: FeedEvent? = null,
                      val skipped: Boolean = false)

/** [Feeds.propagate]'s answer: the time (null: none) and how it came (own, earlier, none). */
data class Propagated(val at: Double?, val how: String)

/** One NS board answer for a train: its planned and actual time, cancelled flag and the board's own fetch time. */
data class NsBoard(val planned: Double, val actual: Double? = null, val cancelled: Boolean = false, val asOf: Double)

/** One answer's flags (NS): cancelled, platform changed, at its time `t`. */
data class FeedFlags(val t: Double, val cancelled: Boolean = false, val platformChanged: Boolean = false)

/** `frame.fed` (S8b, INV-34): the docked trip's door end moved by the first ride's fed lateness, or the planned one. */
data class FedFrame(val destAt: Long, val source: String, val lateS: Long)

/**
 * TCFeed (SPEC 4.14, S8b; iOS `TC.Feed`): the feeds keep their own ages and their delays reach every later time.
 * Vectors: docs/travel/tc-feed-vectors.json (its `about` holds the rules), INV-34 and INV-35 in tc-inv-vectors.json.
 * (The S1b enum [Feed] names a time's source, hence `Feeds`.)
 */
object Feeds {
    const val POS_KEEP = 120.0
    val REPAIR_WORDS = mapOf("INV-34" to "recomputed", "INV-35" to "downgraded")
    private val FED = setOf(Source.LIVE, Source.LAST_LIVE)

    /**
     * (live-2) The predicted time at `stopKey` (`kind` dep or arr): the stop's own update as before, else the delay of
     * the nearest earlier update (by the asked `seq` when known, else by each update's own timetable time, strictly before),
     * lateness only: an early bus waits at the later stops, so an early delay is never lent (S8b review).
     */
    fun propagate(updates: List<FeedUpdate>, cancelled: Boolean, stopKey: String, seq: Int?, scheduled: Double, kind: TimeKind): Propagated {
        val none = Propagated(null, "none")
        if (cancelled) return none
        val own = updates.firstOrNull { it.stopKey == stopKey }
        if (own != null) {
            if (own.skipped) return none
            val order = if (kind == TimeKind.DEP) listOf(own.dep, own.arr) else listOf(own.arr, own.dep)
            for (ev in order) {
                if (ev == null) continue
                ev.time?.let { return Propagated(it, "own") }
                ev.delay?.let { return Propagated(scheduled + it, "own") }
            }
        }
        var best: Triple<Double, Int, Double>? = null      // (rank, index, delay)
        for ((idx, u) in updates.withIndex()) {
            if (u.stopKey == stopKey || u.skipped) continue
            val d = delayOf(u) ?: continue
            val rank = if (seq != null) {
                val us = u.seq ?: continue
                if (us >= seq) continue
                us.toDouble()
            } else {
                val s = schedOf(u) ?: continue
                if (s >= scheduled) continue          // strictly earlier: the same timetable time is another stop
                s
            }
            val b = best
            if (b == null || rank > b.first || (rank == b.first && idx > b.second)) best = Triple(rank, idx, d)
        }
        return best?.let { Propagated(scheduled + maxOf(0.0, it.third), "earlier") } ?: none
    }

    private fun delayOf(u: FeedUpdate): Double? = u.dep?.delay ?: u.arr?.delay

    private fun schedOf(u: FeedUpdate): Double? {
        for (ev in listOf(u.dep, u.arr)) {
            val t = ev?.time ?: continue
            val d = ev.delay ?: continue
            return t - d
        }
        return null
    }

    /**
     * (live-4, INV-34) The docked trip's door end for the dock's departure (rules: tc-feed-vectors.json fedEnd). One ride:
     * its end moved with the departure as taken (both hosts), so the lateness since `at`; more rides: the end is the last
     * ride's own, so the whole lateness over the timetable `dep` (S8b review).
     */
    fun fedEnd(rides: List<SnapRide>, end: Long, departure: TimeView?): FedFrame {
        val r0 = rides.firstOrNull()
        if (r0 == null || departure == null || departure.source !in FED) return FedFrame(end, Source.PLAN.key, 0)
        if (rides.size == 1) {
            val late = departure.at - r0.at
            return FedFrame(end + late, departure.source.key, late)
        }
        val late = departure.at - r0.dep
        val arr = r0.arr
        if (arr != null && arr + late > rides[1].at) return FedFrame(end + late, departure.source.key, late)
        return FedFrame(end, Source.PLAN.key, late)
    }

    /**
     * (live-13) Whether an NS board's time is laid over a way's first train in Plan: its own fetch time `boardAsOf` within
     * NS's limit of `t`, and not over a live way whose time came at or after that fetch (`answered`). Rules:
     * tc-feed-vectors.json nsLays (iOS `TC.Feed.nsLays`).
     */
    fun nsLays(boardAsOf: Double?, wayLive: Boolean, answered: Double?, t: Double): Boolean {
        val b = boardAsOf ?: return false
        val lim = Time.limit(Feed.NS) ?: return false
        if (t - b > lim) return false
        if (wayLive && answered != null && b <= answered) return false
        return true
    }

    /** (live-13) The NS board's time for one call as a TimeIn: NS's own times whole, with the board's own asOf. */
    fun nsMerge(owner: String, stopKey: String?, board: NsBoard, kind: TimeKind = TimeKind.DEP): Pair<TimeIn, Boolean> =
        TimeIn(owner, null, stopKey, board.actual ?: board.planned, board.planned, kind, Feed.NS, board.asOf, Origin.FETCHED) to board.cancelled

    /** (live-19) The newest answer's flags (by t; a tie: the later in the list); none heard: both false. Never sticky. */
    fun flags(answers: List<FeedFlags>): FeedFlags? {
        var last: IndexedValue<FeedFlags>? = null
        for (a in answers.withIndex()) if (last == null || a.value.t >= last.value.t) last = a
        return last?.value
    }

    /** (live-16) True: keep the old positions (an empty or garbage answer, `new` 0 or null, and old fixes younger than 120 s). */
    fun keepFixes(old: Int, oldAt: Double?, new: Int?, now: Double): Boolean =
        (new == null || new == 0) && old > 0 && oldAt != null && now - oldAt < POS_KEEP

    /**
     * INV-35 on one fed time at `t` (whole): the detail of a break, or null. asOf and ageS are rounded apart (a fractional
     * fetch time), so an ageS within 1 s of t - asOf is its own age (iOS parity, S8b review).
     */
    fun check35(v: TimeView?, t: Long): String? {
        if (v == null || !v.live) return null
        val asOf = v.asOf ?: return "live without asOf"
        val want = t - asOf
        val age = v.ageS
        if (age == null || kotlin.math.abs(age - want) > 1) return "age ${age ?: "null"}, want $want"
        val lim = v.feed?.let { Time.limit(it) }
        if (lim == null || want > lim) return "age $want over ${lim?.let { Num.round(it) } ?: "none"}"
        return null
    }

    /** INV-35's repair: lent (lastLive) while asOf is at most 900 s old, else the timetable time. */
    fun downgrade(v: TimeView, t: Long): TimeView {
        val a = v.asOf
        if (a != null && t - a <= Time.LAST_LIVE) {
            return v.copy(source = Source.LAST_LIVE, live = false, stale = true, ageS = t - a, label = Time.label(Source.LAST_LIVE, v.delayMin))
        }
        return v.copy(at = v.scheduled ?: v.at, source = Source.TIMETABLE, live = false, stale = false, asOf = null, ageS = null,
            delayMin = 0, label = Time.label(Source.TIMETABLE, 0))
    }

    /** `frame.fed` for the dock frame `d` and the docked snapshot (null without a departure or an end). */
    fun fedOf(snap: Snapshot?, d: DockFrame?): FedFrame? {
        val dep = d?.departure ?: return null
        val end = d.end ?: return null
        val sn = snap ?: return null
        return fedEnd(sn.rides, end, dep)
    }

    /**
     * INV-34, stated on its own (never through [fedEnd] or [fedOf], so a slip in either shows): the end moves by the first
     * ride's lateness exactly when that is fed and reaches the end (one ride, or the change gone).
     */
    fun check34(snap: Snapshot?, d: DockFrame?, fed: FedFrame?): List<Violation> {
        val dep = d?.departure ?: return emptyList()
        val end = d.end ?: return emptyList()
        val rides = snap?.rides ?: return emptyList()
        val key = d.tripKey ?: ""
        if (fed == null) return listOf(Violation("INV-34", key, "missing"))
        val isFed = rides.isNotEmpty() && (dep.source == Source.LIVE || dep.source == Source.LAST_LIVE)
        val late = if (!isFed) 0L else dep.at - (if (rides.size == 1) rides[0].at else rides[0].dep)
        val reaches = isFed && (rides.size == 1 || rides[0].arr.let { it != null && it + late > rides[1].at })
        val dest = if (reaches) end + late else end
        val src = if (reaches) dep.source.key else Source.PLAN.key
        val out = mutableListOf<Violation>()
        if (fed.destAt != dest) out += Violation("INV-34", key, "destAt ${fed.destAt}, want $dest")
        if (fed.source != src) out += Violation("INV-34", key, "source ${fed.source}, want $src")
        if (out.isEmpty() && fed.lateS != late) out += Violation("INV-34", key, "lateS ${fed.lateS}, want $late")
        return out
    }

    /**
     * The S8b part of every step, after S8a's: INV-35 on the dock's departure (downgraded), then `frame.fed` from the
     * docked snapshot, then INV-34; guard lines once per (inv, key).
     */
    fun tail(s: State, base: Step): Step {
        var d = base.frame.dock
        var eff = base.effects
        val viol = base.violations.toMutableList()
        fun guard(v: Violation) {
            viol += v
            if (s.once.add("guard|${v.inv}|${v.key}")) eff = eff + Effect.Log(LogKind.RIDE, Log.guard(v.inv, v.key.ifEmpty { "none" }, v.detail, REPAIR_WORDS[v.inv]!!))
        }
        val dep = d?.departure
        if (d != null && dep != null) {
            check35(dep, base.frame.t)?.let {
                guard(Violation("INV-35", d!!.tripKey ?: "", it))
                d = d!!.copy(departure = downgrade(dep, base.frame.t))
            }
        }
        val snap = s.dock.snap.takeIf { s.dock.key != null }
        var fed = fedOf(snap, d)
        val found = check34(snap, d, fed)
        if (found.isNotEmpty()) {
            found.forEach(::guard)
            fed = fedOf(snap, d)
        }
        if (d === base.frame.dock && fed == null && found.isEmpty()) return base
        return Step(base.frame.copy(dock = d, fed = fed), eff, viol)
    }
}
