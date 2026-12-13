package nl.haltewekker.travelcore

import nl.haltewekker.travel.BoardAsk
import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DockLine
import nl.haltewekker.travel.DueLeft
import nl.haltewekker.travel.TripDock

/*
 * TCDock (travel S6a, SPEC 4.12; INV-25, 26, 28): one dock state machine for the docked trip, read the same by the dock
 * bar, the chosen page and Plan. Rules and vectors: docs/travel/tc-dock-vectors.json, tc-scenarios-s6a.json (its about),
 * tc-reach-vectors.json (best, atStop) and tc-inv-vectors.json (aboutS6a). The iOS twin is `TCDock.swift`.
 */

/** (S6a) A vehicle around you as the host sees it (`NearVehicles`): its trip, line, kind and metres from you. */
data class NearIn(val trip: String, val line: String = "", val train: Boolean = false, val headsign: String = "", val metres: Double? = null)

/**
 * (S6a) The dock event's `look`: what the host knows of you and the docked trip's first ride at this t. It replaces the
 * last look; the core drops it when the docked key changes and on a restore, and never keeps it in the Memo.
 * `fixes`: the fixes the host heard (Reach.best picks one); `times`: the first ride's departure at its stop (as RideIn
 * times); `seen`: its own GPS (left | notLeft); `permission`: always | inUse | denied; `watching`: the host's watch runs;
 * `leaveAt`: the host's leave time (null: the docked start); `canWalk`: a walk to the first stop the dock can show;
 * `next`: the trip Take next offers.
 */
data class DockLook(
    val fixes: List<FixIn> = emptyList(),
    val movingToward: Boolean = false,
    val fast: Boolean = false,
    val standing: Boolean = false,
    val moving: Boolean = false,
    val near: List<NearIn> = emptyList(),
    val times: List<TimeIn> = emptyList(),
    val cancelled: Boolean = false,
    val seen: String? = null,
    val walk: WalkIn? = null,
    val permission: String = Dock.IN_USE,
    val watching: Boolean = true,
    val leaveAt: Double? = null,
    val canWalk: Boolean = false,
    val next: PlanTrip? = null,
)

/** (S6a) The ring: the time it counts down to and its minutes (`DockLine.minutes`). */
data class DockRing(val target: Long, val minutes: Int)

object Dock {
    const val ALWAYS = "always"
    const val IN_USE = "inUse"
    const val DENIED = "denied"

    const val NEEDS_LOCATION = "needsLocation"
    const val ENDED = "ended"
    const val PLANNED = "planned"
    const val BOARDING = "boarding"
    const val GONE = "gone"
    const val MOVING = "moving"
    const val MAY_BE_LATE = "mayBeLate"
    const val AT_STOP = "atStop"
    const val LEAVE_SOON = "leaveSoon"
    const val WATCHING = "watching"

    const val ALLOW_LOCATION = "allowLocation"

    /** The states that may ask "On the <line>?" / "Which one?". */
    private val ASKING = setOf(WATCHING, LEAVE_SOON, AT_STOP, MAY_BE_LATE, BOARDING, MOVING)

    /** The dock bar's state for each TCDock state but mayBeLate and needsLocation (see [shown]). */
    private val TRIP_DOCK = mapOf(PLANNED to TripDock.State.PICKED, WATCHING to TripDock.State.WATCHING, MOVING to TripDock.State.WATCHING,
        LEAVE_SOON to TripDock.State.LEAVE_SOON, AT_STOP to TripDock.State.AT_STOP,
        BOARDING to TripDock.State.BOARDING, GONE to TripDock.State.GONE, ENDED to TripDock.State.ENDED)

    /**
     * The dock bar's state (DockLine.primary, the ring, the host's words) for the TCDock state `st` at the at-stop bit.
     * (S6a fix) mayBeLate is at the stop only with the bit; on the way it is watching: "Walk to", never "I'm on the
     * <line>", "At <stop>" or the departure ring. needsLocation: none (its own primary, the ring on the leave time).
     */
    fun shown(st: String, atStop: Boolean): TripDock.State? =
        if (st == MAY_BE_LATE) (if (atStop) TripDock.State.AT_STOP else TripDock.State.WATCHING) else TRIP_DOCK[st]

    /** DockLine.primary for the dock frame `d` at its own at-stop (INV-26); null for needsLocation. */
    fun wantPrimary(d: DockFrame, canWalk: Boolean): String? {
        val s = shown(d.state, d.atStop == true) ?: return null
        val ask = BoardAsk.Prompt.entries.firstOrNull { it.key == d.ask } ?: BoardAsk.Prompt.NONE
        return DockLine.primary(s, ask, canWalk, d.next != null, d.state == PLANNED, d.atStop == true).key
    }

    val REPAIR_WORDS = mapOf("INV-25" to "may be late", "INV-26" to "at-stop recomputed", "INV-28" to "needs location")

    /** Taken as planned and not yet within the watch lead (S5 `Keys.state` planned). */
    fun s5Planned(m: DockMemory, t: Double): Boolean {
        val s = m.snap ?: return false
        return m.key != null && m.planned && t <= s.start - Keys.WATCH_LEAD
    }

    private fun planView(r: SnapRide) = TimeView(at = r.at, scheduled = r.dep, source = Source.PLAN, feed = Feed.PLAN, asOf = null, ageS = null,
        live = false, stale = false, delayMin = 0, label = "planned")

    /**
     * The S6a fields on the S5 dock frame `f` (only with a docked key and a look). Reads `m.atStop` as the bit before the
     * step; every fix is `t - m.lookT` older than at its look.
     */
    fun part(f: DockFrame, m: DockMemory, t: Double, sf: StartFrame?): DockFrame {
        val lk = m.look ?: return f
        val sn = m.snap ?: return f
        if (m.key == null) return f
        val r0 = sn.rides[0]
        val train = r0.kind == "train"
        val grow = t - (m.lookT ?: t)
        val fixes = lk.fixes.map { it.copy(age = it.age + grow) }
        val b = Reach.best(fixes)
        val metres = b?.let { Num.round(fixes[it.index].metres) }
        val fixAge = b?.let { Num.round(fixes[it.index].age) }
        val rough = b?.rough ?: false
        val bit = Reach.atStop(m.atStop, metres?.toDouble())
        val dep = Time.view(t, train, lk.times) ?: planView(r0)
        val toward = lk.movingToward
        val v = Reach.verdict(t, dep, lk.cancelled, metres?.toDouble(), toward, lk.walk, lk.seen)
        val bv = sf?.boardingVehicle
        val leave = lk.leaveAt ?: sn.start.toDouble()
        val st = when {
            lk.permission == DENIED -> NEEDS_LOCATION
            !lk.watching -> ENDED
            s5Planned(m, t) -> PLANNED
            bv != null -> BOARDING
            v == Reach.LEFT || v == Reach.CANCELLED -> GONE
            lk.fast -> MOVING
            v == Reach.MAY_BE_LATE -> MAY_BE_LATE
            bit -> AT_STOP
            leave - t > TripDock.WATCH_WINDOW -> PLANNED
            leave - t <= TripDock.LEAVE_SOON_WINDOW && dep.at > t -> LEAVE_SOON
            else -> WATCHING
        }
        val next = if (st == GONE) lk.next?.let(Keys::tripKey) else null
        val ask = if (st in ASKING) BoardAsk.prompt(BoardAsk.Input(
            riding = false, docked = true, standing = lk.standing, own = BoardAsk.Vehicle(r0.trip, r0.line, train),
            departure = dep.at.toDouble(), now = t, stopMetres = metres?.toDouble(), atStop = bit, seen = bv != null, moving = lk.moving,
            vehicles = lk.near.map { BoardAsk.Vehicle(it.trip, it.line, it.train, it.headsign, it.metres) }, sameKind = true, fast = lk.fast,
            asked = sf?.ask?.rows.orEmpty().map { BoardAsk.Vehicle(it, "", false) },
            boarding = bv?.let { BoardAsk.Vehicle(it.key, it.line, it.kind == "train") },
        )).key else BoardAsk.Prompt.NONE.key
        val shown = shown(st, bit)
        val primary = if (shown == null) ALLOW_LOCATION
        else DockLine.primary(shown, BoardAsk.Prompt.entries.single { it.key == ask }, lk.canWalk, next != null, st == PLANNED, bit).key
        val target = if (shown == TripDock.State.AT_STOP || shown == TripDock.State.BOARDING) dep.at else Num.round(leave)
        return f.copy(state = st, metres = metres, fixAge = fixAge, rough = rough.takeIf { it }, toward = toward.takeIf { it }, atStop = bit,
            permission = lk.permission, departure = dep, verdict = v, boardingVehicle = bv, ask = ask, primary = primary,
            ring = DockRing(target, DockLine.minutes(target.toDouble(), t)), next = next)
    }

    /** Drops the look and what follows from it (a new docked key, a clear, a restore). */
    fun dropLook(m: DockMemory) {
        m.look = null
        m.lookT = null
        m.atStop = false
        m.logged = null
    }

    // ---------------------------------------------------------------- invariants (pure: the dock frame, its t, the bit before)

    /** INV-25, 26, 28 in that order on the S6a part (none without it); `canWalk` is the look's (INV-26's primary). */
    fun check(d: DockFrame?, t: Long, bitBefore: Boolean, canWalk: Boolean = false): List<Violation> {
        if (d == null || d.verdict == null) return emptyList()
        val key = d.tripKey ?: ""
        val found = mutableListOf<Violation>()
        val v = d.verdict
        val dep = d.departure
        val live = dep?.live ?: false
        val m = d.metres
        if (d.state == GONE && v != Reach.LEFT && v != Reach.CANCELLED) found += Violation("INV-25", key, "gone, verdict $v")
        else if (d.state == MAY_BE_LATE && live) found += Violation("INV-25", key, "may be late with a live time")
        else if (v == Reach.LEFT && !live && d.toward == true && m != null && dep != null && t <= dep.at + DueLeft.GRACE &&
            DockHold.reach(m.toDouble(), dep.at + DueLeft.GRACE, t.toDouble())) found += Violation("INV-25", key, "left while on the way")
        val want = Reach.atStop(bitBefore, m?.toDouble())
        if (d.atStop != want || (d.state == AT_STOP && d.atStop != true)) found += Violation("INV-26", key, "atStop ${d.atStop == true}, want $want")
        else wantPrimary(d, canWalk)?.let { p -> if (d.primary != p) found += Violation("INV-26", key, "primary ${d.primary}, want $p") }
        if (d.permission == DENIED && (d.state != NEEDS_LOCATION || d.primary != ALLOW_LOCATION)) found += Violation("INV-28", key, "permission denied, state ${d.state}")
        return found
    }

    /** The release repairs (SPEC 2.5): never gone while it may still come, the at-stop bit by the one rule, no location asks for it. */
    fun repair(d0: DockFrame, found: List<Violation>, bitBefore: Boolean, canWalk: Boolean = false): DockFrame {
        var d = d0
        for (x in found) when (x.inv) {
            "INV-25" -> d = when {
                x.detail.startsWith("gone") -> d.copy(state = if (d.atStop == true) AT_STOP else if (d.verdict == Reach.MAY_BE_LATE) MAY_BE_LATE else WATCHING, next = null)
                x.detail.startsWith("may be late") -> d.copy(state = if (d.atStop == true) AT_STOP else WATCHING)
                else -> if (d.state == GONE) d.copy(verdict = Reach.MAY_BE_LATE, state = MAY_BE_LATE, next = null) else d.copy(verdict = Reach.MAY_BE_LATE)
            }
            "INV-26" -> {
                val a = Reach.atStop(bitBefore, d.metres?.toDouble())
                d = d.copy(atStop = a, state = if (d.state == AT_STOP && !a) WATCHING else d.state)
                wantPrimary(d, canWalk)?.let { d = d.copy(primary = it) }
            }
            "INV-28" -> d = d.copy(state = NEEDS_LOCATION, primary = ALLOW_LOCATION)
        }
        return d
    }

    // ---------------------------------------------------------------- logs (dock-19, plan-16; INV-24)

    private fun you(d: DockFrame): String {
        val m = d.metres ?: return "you ? m"
        return "you ${if (d.rough == true) "~" else ""}$m m (fix ${d.fixAge ?: 0} s)"
    }

    /**
     * The decision line for the dock frame `d` after the invariants, when its (state, verdict, ask) differs from the one
     * last logged (none at first and after a key change or restore); updates `m.logged`.
     */
    fun line(m: DockMemory, d: DockFrame?): String? {
        val v = d?.verdict
        if (d == null || v == null) { m.logged = null; return null }
        val now = Triple(d.state, v, d.ask ?: "none")
        val was = m.logged
        if (now == was) return null
        m.logged = now
        val r0 = m.snap?.rides?.firstOrNull() ?: return null
        val dep = d.departure ?: return null
        val tail = "${Log.label(r0.line, r0.trip)} ${Num.hhmm(dep.at.toDouble(), m.tz)} ${dep.source.key} · ${you(d)}"
        val p = was ?: Triple("none", null, "none")
        return when {
            p.first != now.first -> "ride dock · ${p.first} → ${now.first} · $tail"
            p.second != now.second -> "ride dock · verdict ${p.second} → ${now.second} · $tail"
            else -> "ride dock · ask ${p.third} → ${now.third} · $tail"
        }
    }
}
