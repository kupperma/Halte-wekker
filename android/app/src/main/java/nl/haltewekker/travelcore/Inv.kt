package nl.haltewekker.travelcore

import nl.haltewekker.match.OwnCalls
import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft

/**
 * TCInv (SPEC 5, iOS `TC.Inv`): the invariants, checked at the end of every step. A violation is repaired by removal
 * or downgrade only (SPEC 2.5) and reported; tests fail on it unless a scenario lists it under `repaired`, debug
 * builds stop on it (the host), release logs `ride guard ·` once per (key, INV). Vectors: docs/travel/tc-inv-vectors.json.
 * S1a: INV-05. S1b: INV-01, 02, 03, 04, 06, 08 on `frame.ride`, each checked on the frame as made and reported in that
 * order; the repairs then run in the same order on one copy. S1c: INV-07 (between 06 and 08), the cut in INV-03, and
 * INV-01 over the S1c surfaces (hero, tab, friends, live link).
 */
object Inv {
    data class Checked(val frame: Frame, val effects: List<Effect>, val violations: List<Violation>, val shown: Map<String, Long?>? = null)

    /**
     * Every invariant built so far on (frame, effects); the repaired frame and effects. `used`: the inputs the ride's
     * arrival rests on (null: INV-02 is not checked); `shown`: the leg arrival each surface showed (`dockRide`,
     * `activity`, `notification`, S1c `rideHero`, `tab`, `friends`, `liveLink`; null: the projections of this frame).
     * `Checked.shown`: the surfaces after an INV-01 repair (those `shown` named). `vehicle`: the snapshot's vehicle input
     * (null: INV-07 is not checked).
     */
    fun check(frame: Frame, effects: List<Effect>, used: List<TimeIn>? = null, shown: Map<String, Long?>? = null,
              vehicle: VehicleIn? = null): Checked {
        val violations = mutableListOf<Violation>()
        var out = effects
        val stop = out.filterIsInstance<Effect.StopWatching>()
        if (stop.isNotEmpty()) inv05(frame)?.let { v ->
            violations += v
            out = out.filter { it !is Effect.StopWatching }
        }
        val r = frame.ride ?: return Checked(frame, out, violations)
        val now = frame.t.toDouble()
        val seen = shown ?: Project.shown(r, now)
        val found = listOfNotNull(inv01(r, seen), inv02(r, used), inv03(r), inv04(r), inv06(r), inv07(r, vehicle), inv08(r))
        if (found.isEmpty()) return Checked(frame, out, violations)
        var x = r
        for (v in found) x = repair(v.inv, x, vehicle)
        violations += found
        val shownOut = if (found.any { it.inv == "INV-01" }) Project.shown(x, now).filterKeys { it in seen.keys } else null
        return Checked(frame.copy(ride = x), out, violations, shownOut)
    }

    /** The release repair of one violation (removal or downgrade only), on the frame the earlier repairs left. */
    private fun repair(inv: String, r: RideFrame, vehicle: VehicleIn?): RideFrame = when (inv) {
        "INV-02" -> r.copy(arrival = null)
        "INV-03" -> notCalling(r)
        "INV-04" -> r.arrival?.let { a ->
            val age = a.ageS
            if (age != null && a.asOf != null && age <= Time.LAST_LIVE) {
                if (a.live || a.source == Source.LIVE) r.copy(arrival = a.copy(source = Source.LAST_LIVE, live = false, stale = true,
                    label = Time.label(Source.LAST_LIVE, a.delayMin))) else r
            } else r.copy(arrival = null)
        } ?: r
        "INV-06" -> r.arrival?.let { a ->
            val d = wantDelay(a)
            r.copy(arrival = a.copy(delayMin = d, label = Time.label(a.source, d)))
        } ?: r
        "INV-07" -> vehicle?.let { v ->
            val fixed = r.vehicle.copy(kind = v.kind, line = v.line, title = v.title, headsign = v.headsign, source = v.source)
            r.copy(vehicle = fixed, kicker = if (r.kicker in CHECKING) Ride.checking(fixed.kind) else r.kicker)
        } ?: r
        "INV-08" -> r.copy(key = wantKey(r))
        else -> r
    }

    private val CHECKING = setOf("Checking which train", "Checking which bus")

    /**
     * INV-07 (S1c, match-12, match-16c): with a known vehicle the frame's kind, line, title, headsign and source are the
     * vehicle input's (a replacement bus is never `train`), and a "Checking which" kicker names the kind's word.
     * Repair: those recomputed from the input.
     */
    fun inv07(r: RideFrame, vehicle: VehicleIn?): Violation? {
        if (!r.known || vehicle == null) return null
        val f = r.vehicle
        val why = when {
            f.kind != vehicle.kind -> "kind ${f.kind} ≠ ${vehicle.kind}"
            f.line != vehicle.line -> "line"
            f.title != vehicle.title -> "title"
            f.headsign != vehicle.headsign -> "headsign"
            f.source != vehicle.source -> "source ${f.source ?: "none"} ≠ ${vehicle.source ?: "none"}"
            r.kicker in CHECKING && r.kicker != Ride.checking(f.kind) -> "kicker"
            else -> return null
        }
        return Violation("INV-07", r.key, why)
    }

    /** INV-01 (one leg time): every surface's leg arrival is `ride.arrival.at`, or none. Repair: the projections rebuilt. */
    fun inv01(r: RideFrame, shown: Map<String, Long?>): Violation? {
        val want = r.arrival?.at
        val bad = shown.entries.firstOrNull { it.value != want } ?: return null
        return Violation("INV-01", r.key, "${bad.key} ${bad.value ?: "none"} ≠ ${want ?: "none"}")
    }

    /**
     * INV-02 (owner binding): every input the arrival rests on is the vehicle's own and binds to the target by call
     * index or (without one) stop key; while the planned trip's time binds (no vehicle yet, or the planned one with
     * unknown calls), at the target's stop. Repair: the arrival dropped.
     */
    fun inv02(r: RideFrame, used: List<TimeIn>?): Violation? {
        if (r.arrival == null || used == null) return null
        val fallback = Ride.fallback(r.known, r.planned, r.to.calls)
        val bad = used.firstOrNull { x ->
            val ok = x.owner == r.vehicle.key && (
                (x.callIndex != null && r.to.index != null && x.callIndex == r.to.index) ||
                    (x.callIndex == null && x.stopKey == r.to.key) ||
                    (fallback && x.stopKey == r.to.key))
            !ok
        } ?: return null
        val detail = if (bad.owner != r.vehicle.key) "owner ${Log.short(bad.owner)} ≠ ${Log.short(r.vehicle.key)}"
        else if (bad.callIndex != null) "call ${bad.callIndex} ≠ ${r.to.index ?: "?"}" else "stop"
        return Violation("INV-02", r.key, detail)
    }

    /**
     * INV-03 (K15, ride-4): a target among known calls comes after the board call; not called at and no off-plan pick:
     * no arrival, no metres, no change, and no title "to <planned stop>". Repair: those fields nilled, the OwnCalls
     * headline and words.
     */
    fun inv03(r: RideFrame): Violation? {
        val b = r.boardIndex
        val i = r.to.index
        if (r.to.cutAt != null && r.to.calls != Calls.NO) return Violation("INV-03", r.key, "past the cut at ${r.to.cutAt}")
        if (r.to.calls == Calls.YES && b != null && i != null && i <= b) return Violation("INV-03", r.key, "index $i ≤ board $b")
        if (!r.notCalling) return null
        val to = "to ${r.to.planned}"
        val why = when {
            r.arrival != null -> "arrival"
            r.metres != null -> "metres"
            r.showChange -> "showChange"
            to in r.lockTitle || to in r.dockTitle -> "title"
            else -> return null
        }
        return Violation("INV-03", r.key, why)
    }

    private fun notCalling(r: RideFrame): RideFrame {
        val cut = r.to.cutAt
        val train = r.vehicle.kind == "train"
        val lock = if (cut != null) Ride.cutTitle(r.vehicle.title, cut) else OwnCalls.lockHeadline(r.vehicle.title, r.vehicle.headsign, r.to.planned)
        return r.copy(
            to = r.to.copy(calls = Calls.NO, index = null),
            arrival = null, metres = null, distanceText = null, showChange = false,
            lockTitle = lock, dockTitle = lock, words = if (cut != null) Ride.cutWords(train, cut) else OwnCalls.words(train, r.to.planned),
        )
    }

    /**
     * INV-04 (freshness): live has an age of its own within its feed's limit; a stale value is at most 900 s old.
     * Repair: a live value up to 900 s old becomes lastLive, else the arrival is dropped.
     */
    fun inv04(r: RideFrame): Violation? {
        val a = r.arrival ?: return null
        if (a.live || a.source == Source.LIVE) {
            val lim = a.feed?.let(Time::limit)
            val age = a.ageS
            if (age != null && a.asOf != null && lim != null && age <= lim) return null
            return Violation("INV-04", r.key, if (age == null || a.asOf == null) "live without an age" else "live $age s")
        }
        if (a.stale && a.ageS != null && a.ageS > Time.LAST_LIVE) return Violation("INV-04", r.key, "stale ${a.ageS} s")
        return null
    }

    /** INV-06 (ride-8, live-11, live-12): `delayMin == round((at − scheduled)/60)` (0 for timetable and plan) and the label of 4.2. */
    fun inv06(r: RideFrame): Violation? {
        val a = r.arrival ?: return null
        val d = wantDelay(a)
        if (a.delayMin == d && a.label == Time.label(a.source, a.delayMin)) return null
        return Violation("INV-06", r.key, if (a.delayMin != d) "delay ${a.delayMin} ≠ $d" else "label")
    }

    private fun wantDelay(a: TimeView): Int? = when {
        a.source == Source.TIMETABLE || a.source == Source.PLAN -> 0
        a.scheduled == null -> a.delayMin
        else -> Time.delayMin(a.at.toDouble(), a.scheduled.toDouble())
    }

    /** INV-08 (ride-11): the key is `legNo|vehicle|target`, never the route version. Repair: the key recomputed. */
    fun inv08(r: RideFrame): Violation? = if (r.key == wantKey(r)) null else Violation("INV-08", wantKey(r), "key")

    private fun wantKey(r: RideFrame): String = "${r.legNo}|${r.vehicle.key}|${r.to.key}"

    /**
     * INV-05 (watch life): a `stopWatching` needs the CURRENT docked ride left (verdict `left`), nothing holding it,
     * `t − anchor ≥ 1200`, moved < 300 m and no deadline ahead. Null: the stop is allowed. Repair: the effect is dropped
     * (keep watching).
     */
    fun inv05(frame: Frame): Violation? {
        val w = frame.watch ?: return Violation("INV-05", "", "no watch")
        val why = when {
            w.verdict != DueLeft.Verdict.LEFT -> "verdict ${w.verdict.key}"
            w.hold != DockHold.Why.NONE -> "hold ${w.hold.key}"
            w.anchor == null -> "no anchor"
            frame.t - w.anchor < Watch.MISSED_AFTER.toLong() -> "anchor +${frame.t - w.anchor} s"
            w.moved -> "moved ${Watch.MOVED_ENOUGH.toInt()} m"
            w.deadline != null && frame.t < w.deadline -> "deadline ahead"
            else -> return null
        }
        return Violation("INV-05", w.dockedKey ?: "", why)
    }

    /** What the release repair did, for the `ride guard ·` line. */
    fun repairWords(inv: String): String = when (inv) {
        "INV-05" -> "keeps watching"
        "INV-01" -> "projections rebuilt"
        "INV-02" -> "dropped"
        "INV-03" -> "no countdown"
        "INV-04" -> "downgraded"
        "INV-06" -> "recomputed"
        "INV-07" -> "recomputed"
        "INV-08" -> "reset"
        "INV-09" -> "asks instead"
        "INV-10" -> "started"
        "INV-38" -> "asks loudly"
        "INV-11" -> "moving"
        "INV-12" -> "asks first"
        "INV-13" -> "projections rebuilt"
        "INV-14" -> "missed"
        "INV-36" -> "projections rebuilt"
        "INV-15" -> "cancelled"
        "INV-16" -> "cleared"
        "INV-17" -> "made"
        "INV-18" -> "inserted"
        else -> "repaired"
    }

    // ------------------------------------------------------------------ S2a: the start gate (INV-09, INV-10, INV-38)

    /** The start gate's invariants (S2a; S2b INV-11 and INV-12). */
    val START = setOf("INV-09", "INV-10", "INV-38", "INV-11", "INV-12")

    /**
     * INV-09, 10, 38 and (S2b) 11 on a look's step (`frame.start` and the effects as the gate made them, with that look),
     * checked in that order and repaired in that order: the repaired frame and effects. `shown`: the dock's board as the
     * host showed it (null: the projection of this frame, moving at the look's speed). Vectors: tc-inv-vectors.json.
     */
    fun checkStart(frame: Frame, effects: List<Effect>, look: LookIn, shown: Board? = null): Checked {
        val st = frame.start
        val found = listOfNotNull(inv09(look, effects), st?.let { inv10(it, look) }, st?.let { inv38(it, look, effects) },
            st?.let { inv11(it, look, Start.atSpeed(look), shown) })
        if (found.isEmpty()) return Checked(frame, effects, emptyList())
        var out = effects
        var x = st
        for (v in found) {
            out = repairStart(v, out, look)
            x = x?.let { repairStart(v, it, look) }
        }
        return Checked(frame.copy(start = x), out, found)
    }

    /**
     * INV-11 Boarding names its vehicle (S2b, dock-11): `boardingVehicle` is a candidate of the look left after rules 1-2,
     * E2+, near its stop, as the look has it; the dock is `boarding` only with it and titled with its name.
     */
    fun inv11(st: StartFrame, l: LookIn, moving: Boolean, shown: Board? = null): Violation? {
        val v = st.boardingVehicle
        val b = shown ?: Start.board(st, moving)
        if (v == null) return if (b.state == Board.State.BOARDING) Violation("INV-11", "", "boarding without a vehicle") else null
        val c = Start.ranked(Start.filter(l)).firstOrNull { it.key == v.key } ?: return Violation("INV-11", v.key, "not a candidate")
        if (Start.level(c) < 2) return Violation("INV-11", v.key, "below E2")
        if (!c.nearStop) return Violation("INV-11", v.key, "not near the stop")
        if (v != BoardingVehicle(c.key, c.line, c.kind, Start.level(c))) return Violation("INV-11", v.key, "not as the look has it")
        if (b.state != Board.State.BOARDING || b.title != Start.boardingTitle(v)) return Violation("INV-11", v.key, "the title does not name it")
        return null
    }

    /**
     * INV-12 FarStart (S2b, dock-12), on a hand step: a `startRide` by hand for a row not near, its stop known more than
     * 1000 m away, needs "Start anyway" after the far-start ask made before this step. Repair: that start becomes the
     * far-start ask. Vectors: tc-inv-vectors.json INV-12.
     */
    fun checkHand(frame: Frame, effects: List<Effect>, h: HandIn, askedBefore: Boolean): Checked {
        val bad = effects.any { it is Effect.StartRide && it.why == Start.BY_HAND && it.vehicleKey == h.key } &&
            Start.byHand(h.metresToStop, h.near) == Start.Hand.FAR_START && !(h.sure && askedBefore)
        if (!bad) return Checked(frame, effects, emptyList())
        val a = AskIn(listOf(h.key), false, Start.FAR_WHY)
        val out = effects.map { if (it is Effect.StartRide && it.vehicleKey == h.key && it.why == Start.BY_HAND) Effect.Ask(a) else it }
        val st = frame.start?.copy(decision = StartFrame.Decision.ASK, key = null, why = Start.FAR_WHY, ask = a, longWay = false)
        return Checked(frame.copy(start = st), out, listOf(Violation("INV-12", h.key, "no far start first")))
    }

    /**
     * INV-09 Start evidence: a startRide is never on a ride just ended or a bus on rough fixes; one not caused by
     * liveness, an unanswered tie or a pick is on the single top candidate, ready and allowed to start on its evidence.
     */
    fun inv09(l: LookIn, effects: List<Effect>): Violation? {
        for (e0 in effects) {
            if (e0 !is Effect.StartRide) continue
            var e: Effect.StartRide = e0
            if (e.vehicleKey.isEmpty()) {
                // S2b rule 10: a start without a vehicle key is the planned ride's from a nextLeg look by its timetable
                val left = Start.ranked(Start.filter(l))
                val best = left.firstOrNull()
                val ok = best != null && Start.tied(l, left).isEmpty() && Start.ready(l) && Start.mayStart(best, l) &&
                    Start.nextLegByTimetable(l, best)
                if (!ok) return Violation("INV-09", "", "no vehicle key")
                e = Effect.StartRide(best!!.key, "E1", e.allowLongWayRefusal)
            }
            val key = e.vehicleKey
            if (key in l.justEnded) return Violation("INV-09", key, "a ride just ended on it")
            l.candidates.firstOrNull { it.key == key }?.let { c -> Start.hardRefusal(c, l)?.let { return Violation("INV-09", key, it) } }
            if (Start.byLiveness(e.why)) continue
            val left = Start.ranked(Start.filter(l))
            val best = left.firstOrNull()
            if (best == null || best.key != key) return Violation("INV-09", key, "not the top candidate")
            // the tie, or the place's own pick ranked apart (S2a fix): both are rows of one run
            if (Start.tied(l, left).isNotEmpty()) return Violation("INV-09", key, "a tie")
            val ready = Start.ready(l)
            if (!(ready && Start.mayStart(best, l))) return Violation("INV-09", key, "E${Start.level(best)}" + if (ready) "" else " not ready")
        }
        return null
    }

    /**
     * INV-10 Start liveness: from the 3rd counted look (not a pick), unless the tie goes different ways (INV-38) or nothing
     * is left, the gate starts the liveness key, never with a long-way refusal.
     */
    fun inv10(st: StartFrame, l: LookIn): Violation? {
        if (st.looks < Start.LIVE_LOOKS || st.why == Start.PICKED) return null
        val k = Start.livenessKey(l) ?: return null
        if (st.decision == StartFrame.Decision.START && st.key == k && !st.longWay) return null
        return Violation("INV-10", k, "no start by look ${st.looks}")
    }

    /** INV-38 Loud ask in a tie that goes different ways: from the 3rd counted look no tied row starts and the ask is loud. */
    fun inv38(st: StartFrame, l: LookIn, effects: List<Effect>): Violation? {
        if (st.looks < Start.LIVE_LOOKS || st.why == Start.PICKED) return null
        val tied = Start.tied(l)
        if (!Start.loudTie(tied)) return null
        val keys = tied.map { it.key }.toSet()
        effects.firstOrNull { it is Effect.StartRide && it.vehicleKey in keys }?.let {
            return Violation("INV-38", (it as Effect.StartRide).vehicleKey, "start in a tie that goes different ways")
        }
        if (st.decision != StartFrame.Decision.ASK || st.ask?.loud != true) return Violation("INV-38", tied.firstOrNull()?.key ?: "", "no loud ask")
        return null
    }

    /** The loud ask of rule 5.3's tie in `l`: rows by rule 4. */
    private fun loudAsk(l: LookIn): AskIn {
        val rows = Start.rows(Start.tied(l)).map { it.key }
        return AskIn(rows, true, "${rows.size} go different ways")
    }

    /** The release repair of a start invariant on the effects (removal or a downgrade to an ask; INV-10 the start). */
    private fun repairStart(v: Violation, effects: List<Effect>, l: LookIn): List<Effect> = when (v.inv) {
        "INV-09" -> effects.map { if (it is Effect.StartRide && it.vehicleKey == v.key) Effect.Ask(AskIn(evidenceRows(v, l), false, "evidence")) else it }
        "INV-10" -> effects.filter { it !is Effect.StartRide && it !is Effect.Ask } + Effect.StartRide(v.key, Start.LIVENESS_WHY, false)
        "INV-38" -> {
            val keys = Start.tied(l).map { it.key }.toSet()
            effects.filter { !((it is Effect.StartRide && it.vehicleKey in keys) || it is Effect.Ask) } + Effect.Ask(loudAsk(l))
        }
        else -> effects
    }

    /** The release repair of a start invariant on `frame.start`. */
    private fun repairStart(v: Violation, st: StartFrame, l: LookIn): StartFrame = when (v.inv) {
        "INV-09" -> AskIn(evidenceRows(v, l), false, "evidence").let { st.copy(decision = StartFrame.Decision.ASK, key = null, longWay = false, why = it.why, ask = it) }
        "INV-11" -> st.copy(boardingVehicle = null)
        "INV-10" -> st.copy(decision = StartFrame.Decision.START, key = v.key, longWay = false, why = Start.LIVENESS_WHY, ask = null)
        "INV-38" -> loudAsk(l).let { st.copy(decision = StartFrame.Decision.ASK, key = null, longWay = false, why = it.why, ask = it) }
        else -> st
    }

    /** INV-09's ask rows: the start's key; for a start without a vehicle key (rule 10) the look's best, if any. */
    private fun evidenceRows(v: Violation, l: LookIn): List<String> =
        if (v.key.isNotEmpty()) listOf(v.key) else listOfNotNull(Start.ranked(Start.filter(l)).firstOrNull()?.key)

    /** The gate's memory after a repair: its frame; a start the repair emitted is in force, one it dropped never was. */
    fun repairMemory(m: StartMemory, violations: List<Violation>, start: StartFrame?) {
        m.frame = start
        for (v in violations) when (v.inv) {
            "INV-10" -> {
                m.started = v.key
                m.startedFlag = false
            }
            "INV-09", "INV-38" -> {
                if (m.started == v.key || v.inv == "INV-38" || v.key.isEmpty()) m.started = null
                m.ask = start?.ask
            }
        }
    }
    // ------------------------------------------------------------------ S3a: one next ride, its window, one trip end

    /**
     * INV-13, INV-14, INV-36 on `frame.change` and `frame.trip` (checked on every ride, clock and change step, after the
     * ride's own). `shown13`/`shown36`: what each surface showed (null: the projections of this frame). Repair degrades
     * only: INV-14 drops rows outside the window and calls the ride missed; INV-36 recomputes doorEnd; INV-13 rebuilds
     * the projections (the frame stays). Vectors: tc-inv-vectors.json `aboutS3a`.
     */
    fun checkS3a(frame: Frame, shown13: Map<String, Project.Shown13>? = null, shown36: Map<String, Long?>? = null): Checked {
        // S3b: then INV-15..18 (tc-inv-vectors.json aboutS3b)
        val found = listOfNotNull(inv13(frame, shown13), inv14(frame), inv36(frame, shown36), inv15(frame), inv16(frame), inv17(frame), inv18(frame))
        if (found.isEmpty()) return Checked(frame, emptyList(), emptyList())
        var change = frame.change
        var trip = frame.trip
        for (v in found) when (v.inv) {
            "INV-14" -> change = change?.let { c ->
                val rows = c.instead.filter { Change.inWindow(it.dep, c.anchor) }
                val d = c.ride.dep
                val sw = if (rows.isEmpty() && c.canSwitch != null) false else c.canSwitch
                if (d != null && !Change.rideInWindow(d, c.anchor) && !exempt14(c)) c.copy(instead = rows, call = Change.MISSED, reason = Change.OUTSIDE, inWindow = false, canSwitch = sw)
                else c.copy(instead = rows, canSwitch = sw)
            }
            "INV-36" -> trip = trip?.let { t -> t.copy(doorEnd = t.end?.let { it.at + t.walkAfterS }) }
            "INV-15" -> change = change?.copy(call = Change.CANCELLED, reason = null)
            "INV-16" -> change = change?.let { c -> c.copy(showChange = false, choices = c.choices?.let { emptyList() }, canSwitch = false) }
            "INV-17" -> change = change?.copy(call = Change.MADE, reason = null, instead = emptyList(), canSwitch = false)
            "INV-18" -> change = change?.let { c ->
                val r = c.ride
                val reach = c.reach ?: Reach.TO_COME
                val row = ChoiceRow(r.key, r.line, r.kind, r.name, r.from, r.dep, r.arr, reach, true, reach == Reach.CAN_RUN)
                c.copy(choices = (c.choices.orEmpty() + row).sortedWith(Change.CHOICE_ORDER))
            }
        }
        return Checked(frame.copy(change = change, trip = trip), emptyList(), found)
    }

    /**
     * S3b (INV-14 amended): a ride outside its own window may also be called cancelled or made; look out or maybe near its
     * stop with no live time; pending or tight while its own GPS says it has not left (carried-over 8).
     */
    fun exempt14(c: ChangeFrame): Boolean {
        if (c.call == Change.MISSED || c.call == Change.CANCELLED || c.call == Change.MADE) return true
        val live = c.ride.dep?.source == Source.LIVE
        if (c.near == true && !live && (c.call == Change.LOOK_OUT || c.call == Change.MAYBE)) return true
        return c.seen == Reach.SEEN_NOT_LEFT && c.call in Change.COUNTED
    }

    /** INV-15: a cancelled ride is never fine or tight. */
    fun inv15(frame: Frame): Violation? {
        val c = frame.change ?: return null
        if (c.reach != Reach.CANCELLED || c.call !in Change.COUNTED) return null
        return Violation("INV-15", c.ride.key, "${c.ride.key} cancelled, call ${c.call}")
    }

    /** INV-16: no change section after the end (leg k+1 boarded), and no choices or Switch without one. */
    fun inv16(frame: Frame): Violation? {
        val c = frame.change ?: return null
        val bad = (c.boarded == true && c.showChange) || (!c.showChange && (!c.choices.isNullOrEmpty() || c.canSwitch == true))
        return if (bad) Violation("INV-16", c.ride.key, "${c.ride.key} after the end") else null
    }

    /** INV-17: made when aboard: never look out, maybe or missed while on it. */
    fun inv17(frame: Frame): Violation? {
        val c = frame.change ?: return null
        if (c.aboard != true || c.call !in setOf(Change.LOOK_OUT, Change.MAYBE, Change.MISSED)) return null
        return Violation("INV-17", c.ride.key, "${c.ride.key} aboard, call ${c.call}")
    }

    /** INV-18: the planned ride kept in the choices while its Reach is toCome, mayBeLate or canRun. */
    fun inv18(frame: Frame): Violation? {
        val c = frame.change ?: return null
        val ch = c.choices ?: return null
        if (!c.showChange || c.boarded == true) return null
        if (c.reach !in setOf(Reach.TO_COME, Reach.MAY_BE_LATE, Reach.CAN_RUN) || c.call in setOf(Change.MISSED, Change.CANCELLED, Change.MADE)) return null
        if (ch.any { it.key == c.ride.key }) return null
        return Violation("INV-18", c.ride.key, "${c.ride.key} not in choices")
    }

    private fun none(x: Long?): String = x?.toString() ?: "none"

    fun inv13(frame: Frame, shown: Map<String, Project.Shown13>? = null): Violation? {
        val n = Project.next(frame)
        val seen = shown ?: Project.shown13(frame)
        val wantKey = n?.key
        val wantDep = n?.takeIf { it.call in Change.COUNTED }?.dep
        for (s in listOf("tab", "activity", "notification", "friends", "liveLink")) {
            val v = seen[s] ?: continue
            if (wantDep == null) {
                if (v.dep != null) return Violation("INV-13", wantKey ?: "", "$s ${v.dep} ≠ none")
            } else if (v.dep != wantDep || (v.key != null && v.key != wantKey)) {
                return Violation("INV-13", wantKey ?: "", "$s ${none(v.dep)} ≠ $wantDep")
            }
        }
        return null
    }

    fun inv14(frame: Frame): Violation? {
        val c = frame.change ?: return null
        for (i in c.instead) if (!Change.inWindow(i.dep, c.anchor)) return Violation("INV-14", i.key, "instead ${i.key} outside")
        val d = c.ride.dep
        if (d != null && !Change.rideInWindow(d, c.anchor) && !exempt14(c)) return Violation("INV-14", c.ride.key, "${c.ride.key} outside, call ${c.call}")
        return null
    }

    fun inv36(frame: Frame, shown: Map<String, Long?>? = null): Violation? {
        val t = frame.trip ?: return null
        val wantDoor = t.end?.let { it.at + t.walkAfterS }
        if (t.doorEnd != wantDoor) return Violation("INV-36", "trip", "doorEnd ${none(t.doorEnd)} ≠ ${none(wantDoor)}")
        val seen = shown ?: Project.shown36(frame)
        val want = mapOf("activity" to t.end?.at, "notification" to wantDoor, "friends" to wantDoor, "liveLink" to wantDoor, "tabs" to wantDoor)
        for (s in listOf("activity", "notification", "friends", "liveLink", "tabs")) {
            if (seen.containsKey(s) && seen[s] != want[s]) return Violation("INV-36", "trip", "$s ${none(seen[s])} ≠ ${none(want[s])}")
        }
        return null
    }
}
