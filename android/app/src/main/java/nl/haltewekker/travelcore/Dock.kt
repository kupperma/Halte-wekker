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
 * (S6b) `walkBefore`: the planner's walk to the first ride's stop in whole minutes; with it the look is an S6b look (the
 * leave clock and the notices; without it the S6a rule stays); `stop`: that stop's public name and `what`: the host's
 * words for the first ride ("bus 5"), for the notice words.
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
    val walkBefore: Int? = null,
    val stop: String? = null,
    val what: String? = null,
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

    val REPAIR_WORDS = mapOf("INV-25" to "may be late", "INV-26" to "at-stop recomputed", "INV-28" to "needs location", "INV-27" to "recomputed")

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
        // S6b: with walkBefore the one leave clock (Reach.leaveAt); else the S6a rule (the host's leaveAt, the door start)
        val leaveAt = lk.walkBefore?.let { Reach.leaveAt(dep.at, it, metres, lk.walk) }
        val leave = leaveAt?.toDouble() ?: lk.leaveAt ?: sn.start.toDouble()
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
            ring = DockRing(target, DockLine.minutes(target.toDouble(), t)), next = next,
            leaveAt = leaveAt, leaveWords = leaveAt?.let { Reach.leaveWords(it, t, m.tz) })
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

    // ---------------------------------------------------------------- S6b: Time to go and the dock notices (SPEC 4.12)

    /** (S6b fix) The notice kinds a host posts without a sound: good news (iOS `TC.DockRules.quietKinds`). */
    val QUIET_KINDS = setOf("onTimeAgain")

    const val GO_BEFORE = 60L
    const val GO_AFTER = 180L
    private val GO_STATES = setOf(WATCHING, LEAVE_SOON, NEEDS_LOCATION)
    private val QUIET_STATES = setOf(ENDED, PLANNED, BOARDING)

    private fun cap(s: String) = s.replaceFirstChar { it.uppercaseChar() }

    private fun nextWords(lk: DockLook, tz: Int): String {
        val r = lk.next?.rides?.firstOrNull() ?: return "Pick another way in Plan"
        return "Next: ${r.line.ifEmpty { "?" }} at ${Num.hhmm(Num.round(r.at ?: r.dep).toDouble(), tz)}"
    }

    /**
     * (S6b fix, K10) "Has left" waits while you are at the stop (the at-stop bit), the departure is not live and its own
     * GPS has not seen it leave, until `departure.at + DockHold.WAIT_WINDOW` (900 s): with no live time the bus may only
     * be late. The state is gone all the same (S6a); only the notice waits.
     */
    fun leftHeld(d: DockFrame, lk: DockLook, t: Long): Boolean {
        val dep = d.departure ?: return false
        return d.atStop == true && !dep.live && lk.seen != Reach.SEEN_LEFT && t < dep.at + DockHold.WAIT_WINDOW.toLong()
    }

    /**
     * The S6b notices for the repaired dock frame `d` at `t` (whole), before `told` is updated; each id at most once
     * ever (not when told). Only with an S6b look (walkBefore) and a docked key. Rules: tc-scenarios-s6b.json's about.
     */
    fun notices(m: DockMemory, d: DockFrame?, t: Long): List<Effect.Notice> {
        val la = d?.leaveAt ?: return emptyList()
        val lk = m.look ?: return emptyList()
        val wb = lk.walkBefore ?: return emptyList()
        val r0 = m.snap?.rides?.firstOrNull() ?: return emptyList()
        if (m.key == null) return emptyList()
        val dep = d.departure ?: return emptyList()
        val rk = Keys.rideKey(r0)
        val st = d.state
        val v = d.verdict
        val what = lk.what?.takeIf { it.isNotEmpty() } ?: "your ride"
        val stop = lk.stop?.takeIf { it.isNotEmpty() }
        val hh = Num.hhmm(dep.at.toDouble(), m.tz)
        val hs = Num.hhmm((dep.scheduled ?: r0.dep).toDouble(), m.tz)
        val out = mutableListOf<Effect.Notice>()
        fun add(id: String, kind: String, title: String, body: String) {
            if (id in m.told || out.any { it.id == id }) return
            out += Effect.Notice(id, kind, title, body)
        }
        if (wb >= 2 && st in GO_STATES && v != Reach.TOO_LATE && v != Reach.LEFT && v != Reach.CANCELLED &&
            t >= la - GO_BEFORE && t <= la + GO_AFTER && t < dep.at) {
            val sh = Reach.shown(wb, d.metres, lk.walk)
            val to = stop?.let { " to $it" } ?: ""
            val spare = if (sh.learned && sh.spare > 0) " (${sh.spare} min spare)" else ""
            add("dock.timeToGo|$rk", "timeToGo", "Time to go", "${sh.walk} min walk$to$spare · $what leaves $hh")
        }
        if (st in QUIET_STATES) return out
        val nw = nextWords(lk, m.tz)
        when {
            v == Reach.CANCELLED -> add("dock.cancelled|$rk", "cancelled", "${cap(what)} at $hs is cancelled", nw)
            v == Reach.LEFT && st == GONE -> if (!leftHeld(d, lk, t)) add("dock.left|$rk", "left", "${cap(what)} has left", nw)
            v == Reach.TOO_LATE && (st == WATCHING || st == LEAVE_SOON) && t >= la -> add("dock.tooLate|$rk", "tooLate", "Too late for $what", nw)
        }
        if (dep.live && t < dep.at && v != Reach.CANCELLED && v != Reach.LEFT) {
            val dl = dep.delayMin ?: 0
            val pre = "dock.late|$rk|"
            val lates = m.told.filter { it.startsWith(pre) }.mapNotNull { it.removePrefix(pre).toIntOrNull() }
            when {
                dl >= 2 && lates.all { kotlin.math.abs(dl - it) >= 2 } -> add("$pre$dl", "late", "${cap(what)} is $dl min late", "Leaves $hh instead of $hs")
                dl <= -1 -> add("dock.early|$rk", "early", "${cap(what)} leaves ${-dl} min early",
                    "Leaves $hh instead of $hs${stop?.let { " · be at $it in time" } ?: ""}")
                dl == 0 && lates.isNotEmpty() -> add("dock.onTimeAgain|$rk", "onTimeAgain", "${cap(what)} is on time again", "Leaves $hh")
            }
        }
        return out
    }

    /** The log line after a notice: "ride dock · notice <kind> · <ride> <HH:MM>". */
    fun noticeLine(m: DockMemory, d: DockFrame, n: Effect.Notice): String = line("notice", m, d, n)

    /** (S8a, LOW 7) A notice seen on the screen of the tap: told, not posted. */
    fun seenLine(m: DockMemory, d: DockFrame, n: Effect.Notice): String = line("seen", m, d, n)

    private fun line(what: String, m: DockMemory, d: DockFrame, n: Effect.Notice): String {
        val r0 = m.snap?.rides?.firstOrNull()
        val at = d.departure?.at ?: r0?.at ?: 0L
        return "ride dock · $what ${n.kind} · ${Log.label(r0?.line ?: "", r0?.trip ?: "")} ${Num.hhmm(at.toDouble(), m.tz)}"
    }

    /**
     * INV-27 one leave clock (pure: the dock frame after the step, its t, tz, the step's S6b notices, told before the
     * step): the words are TripDock.leaveWords of leaveAt; a Time to go only for the first ride and from leaveAt - 60; no
     * notice told before.
     */
    fun check27(d: DockFrame?, t: Long, tz: Int, ns: List<Effect.Notice>, toldBefore: Set<String>): List<Violation> {
        val la = d?.leaveAt ?: return emptyList()
        val found = mutableListOf<Violation>()
        val want = Reach.leaveWords(la, t.toDouble(), tz)
        if (d.leaveWords != want) found += Violation("INV-27", d.tripKey ?: "", "words ${d.leaveWords}, want $want")
        val rk = d.rides?.firstOrNull()?.key
        for (n in ns) if (n.id.startsWith("dock.timeToGo|")) {
            if (n.id != "dock.timeToGo|$rk") found += Violation("INV-27", n.id, "time to go for another ride")
            else if (t < la - GO_BEFORE) found += Violation("INV-27", n.id, "time to go before leaveAt - 60")
        }
        for (n in ns) if (n.id in toldBefore) found += Violation("INV-27", n.id, "told before")
        return found
    }

    /** INV-27's repair: the words recomputed, the broken notices dropped. */
    fun repair27(d: DockFrame, ns: List<Effect.Notice>, found: List<Violation>, t: Long, tz: Int): Pair<DockFrame, List<Effect.Notice>> {
        var f = d
        val drop = mutableSetOf<String>()
        for (x in found) {
            if (x.detail.startsWith("words")) f = f.copy(leaveWords = f.leaveAt?.let { Reach.leaveWords(it, t.toDouble(), tz) })
            else drop += x.key
        }
        return f to ns.filter { it.id !in drop }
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
