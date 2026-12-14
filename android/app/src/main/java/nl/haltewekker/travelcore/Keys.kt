package nl.haltewekker.travelcore

/*
 * TCKeys (travel S5, SPEC 4.11, 3.8; INV-22, 23, 24, 37): the trip you take is the trip that is docked, reminded and
 * watched, held by a key that survives live changes and a relaunch. Rules and vectors: docs/travel/tc-keys-vectors.json,
 * tc-scenarios-s5.json (its about), tc-inv-vectors.json (aboutS5). The iOS twin is `TCKeys.swift`.
 */

/** One ride of a trip as the host passes it: the trip id, its line, the boarding stop id, the SCHEDULED departure, the
 *  current one (`at`, default dep) and the scheduled arrival. */
data class PlanRide(val trip: String, val line: String = "", val from: String, val dep: Double, val at: Double? = null,
                      val arr: Double? = null, val kind: String? = null)

/** A trip (one Plan row, the docked trip): its rides, the door start (default the first ride's at) and end (default the
 *  last ride's arr). */
data class PlanTrip(val rides: List<PlanRide>, val start: Double? = null, val end: Double? = null)

/**
 * One plan or dock answer: its trips, the suggested one (`best`, an index) and where it came from (`plan` logs it).
 * (S6a) `trips` null: no answer, only a `look` (TCDock, Dock.kt): the answer part (best, its line, the want) is skipped.
 */
data class DockIn(val t: Double, val trips: List<PlanTrip>?, val best: Int? = null, val source: String = "dock", val tz: Int? = null,
                  val look: DockLook? = null)

/** S5 relaunch: the host's last stored memo (null or empty: first launch). */
data class RestoreIn(val t: Double, val memo: Memo?, val tz: Int? = null)

/** A take-like record: `verb` take | byTrain | choose | takeNext | watchAgain | switch (with `why`). */
data class TakeIn(val verb: String, val trip: PlanTrip, val why: String? = null)

/** "Leave at" / "Arrive by" / now: what was asked of the planner (the ask line). */
data class AskPlanIn(val mode: String = "now", val at: Double? = null)

/** The docked trip as kept: dep cut toward zero (as in its key), the other numbers rounded. */
data class SnapRide(val trip: String, val line: String, val from: String, val dep: Long, val at: Long, val kind: String? = null,
                    val arr: Long? = null)

data class Snapshot(val key: String, val rides: List<SnapRide>, val start: Long, val end: Long?)

/** What survives a relaunch (SPEC 3.8): the host stores it, nothing else writes it. */
data class Memo(val tripKey: String? = null, val snap: Snapshot? = null, val planned: Boolean = false, val remind: String? = null,
                val version: Int = 0, val plannedBy: List<String> = emptyList(), val told: List<String> = emptyList(),
                val once: List<String> = emptyList(),
                /** S7 (once an edit was applied): the itinerary's legs, the user version's legs and number, dest, the open offer. */
                val legs: List<ItinLeg>? = null, val userLegs: List<ItinLeg>? = null, val userVersion: Int? = null,
                val dest: String? = null, val offer: ItinOffer? = null)

/** The Memo by another name, for `Effect.Memo`'s field (inside `Effect`, `Memo` is the effect itself). */
typealias KeptMemo = Memo

data class DockRideFrame(val key: String, val line: String, val at: Long)

/**
 * `frame.dock` (S5 part): state none|planned|watching, the docked key and its rides, the remind key, the key the watch
 * and Time to go use (`watchKey`: docked, else the tapped row, else the card's suggestion; never a chip; S6a: while the
 * dock is taken as planned and not yet within the watch lead, no docked key: the tapped row, else the suggestion), the
 * page's chip, the tap, the suggestion and whether the last answer held the docked trip.
 * (S6a part, TCDock, with a docked key and a look) `state` is the dock's: needsLocation | ended | planned | boarding |
 * gone | moving | mayBeLate | atStop | leaveSoon | watching; the best fix's metres and age (rough when only rough),
 * toward (moving toward the stop), the at-stop bit, the permission, the first ride's departure, Reach's verdict, the start
 * gate's boarding vehicle, the ask (none | confirm | pick), the one primary action, the ring and the next trip's key (gone).
 * (S6b part, with an S6b look: one carrying walkBefore) the one leave clock `leaveAt` (Reach.leaveAt) and its words
 * `leaveWords` (TripDock.leaveWords); the dock, chosen page, home card, widget and Time to go read them (INV-27).
 */
data class DockFrame(val state: String, val tripKey: String? = null, val rides: List<DockRideFrame>? = null, val dep: Long? = null,
                     val start: Long? = null, val end: Long? = null, val inAnswer: Boolean? = null, val remindKey: String? = null,
                     val watchKey: String? = null, val selected: String? = null, val tapped: String? = null, val best: String? = null,
                     val told: List<String>? = null,
                     val metres: Long? = null, val fixAge: Long? = null, val rough: Boolean? = null, val toward: Boolean? = null,
                     val atStop: Boolean? = null, val permission: String? = null, val departure: TimeView? = null, val verdict: String? = null,
                     val boardingVehicle: BoardingVehicle? = null, val ask: String? = null, val primary: String? = null,
                     val ring: DockRing? = null, val next: String? = null,
                     val leaveAt: Long? = null, val leaveWords: String? = null)

/**
 * `frame.itinerary` (S5 part): the version (a new docked key + 1) and who planned each leg. (S7, once an edit was applied)
 * the latest user version, the fixed destination, the legs (absolute numbers, who planned each), `meant` (the user
 * version's rides by leg number - 1, INV-30) and the open offer (INV-29).
 */
data class ItinFrame(val version: Int, val plannedBy: List<String>, val userVersion: Int? = null, val dest: String? = null,
                     val legs: List<ItinLeg>? = null, val meant: List<String>? = null, val offer: ItinOffer? = null)

/** The dock's memory; best, tapped, selected, inAnswer, the answer last logged and the wants are rebuilt, never kept. */
class DockMemory {
    var key: String? = null
    var snap: Snapshot? = null
    var planned = false
    var remind: String? = null
    var version = 0
    var plannedBy: List<String> = emptyList()
    val told = mutableSetOf<String>()
    var best: String? = null
    var tapped: String? = null
    var selected: String? = null
    var inAnswer: Boolean? = null
    var answer: Pair<Int, String?>? = null
    val wantAt = mutableMapOf<String, Double>()
    var memo: Memo? = null
    var tz = 3600
    /** (S6a) The last look and its t, the at-stop bit, the (state, verdict, ask) last logged; never kept over a relaunch. */
    var look: DockLook? = null
    var lookT: Double? = null
    var atStop = false
    var logged: Triple<String, String?, String>? = null
    /** (S7) The itinerary: legs, the latest user version's legs and number, the fixed destination, the open offer. */
    var legs: List<ItinLeg> = emptyList()
    var userLegs: List<ItinLeg> = emptyList()
    var userVersion = 0
    var dest: String? = null
    var offer: ItinOffer? = null
    /** (S8a, LOW 7) The docked key a tap just set and the tap's t, until its first look (never kept). */
    var seen: Pair<String, Double>? = null

    fun empty(): Boolean = key == null && remind == null && version == 0 && best == null && tapped == null && selected == null &&
        inAnswer == null && told.isEmpty()
}

object Keys {
    const val DOCK_FAR = 10_800.0
    const val WATCH_LEAD = 1_200.0
    const val WANT_EVERY = 60.0
    const val WANT_TRIP = "tripAnswer"
    private val VERBS = mapOf("take" to "take", "byTrain" to "by train", "choose" to "choose", "takeNext" to "take next",
        "watchAgain" to "watch again", "switch" to "switch")
    val TAKES = VERBS.keys

    /** `trip|whole(scheduled departure)|from` (whole: cut toward zero). Survives live moves; another day is another key. */
    fun rideKey(trip: String, dep: Double, from: String): String = "$trip|${dep.toLong()}|$from"
    fun rideKey(r: PlanRide): String = rideKey(r.trip, r.dep, r.from)
    fun rideKey(r: SnapRide): String = "${r.trip}|${r.dep}|${r.from}"

    /** The RideKeys joined with `+` (two itineraries sharing their first ride are two trips, plan-7). */
    fun tripKey(t: PlanTrip): String = t.rides.joinToString("+") { rideKey(it) }

    /** The rides' log labels joined with `+`. */
    fun short(t: PlanTrip): String = t.rides.joinToString("+") { Log.label(it.line, it.trip) }
    fun short(s: Snapshot): String = s.rides.joinToString("+") { Log.label(it.line, it.trip) }

    private fun atOf(r: PlanRide): Double = r.at ?: r.dep
    fun startOf(t: PlanTrip): Double = t.start ?: atOf(t.rides[0])
    fun endOf(t: PlanTrip): Double? = t.end ?: t.rides.last().arr

    fun norm(t: PlanTrip): Snapshot = Snapshot(tripKey(t),
        t.rides.map { SnapRide(it.trip, it.line, it.from, it.dep.toLong(), Num.round(atOf(it)), it.kind, it.arr?.let(Num::round)) },
        Num.round(startOf(t)), endOf(t)?.let(Num::round))

    private fun hhmm(t: Double, tz: Int): String = Num.hhmm(Num.round(t).toDouble(), tz)

    private fun span(t: PlanTrip, tz: Int): String {
        val s = hhmm(startOf(t), tz)
        return endOf(t)?.let { "$s→${hhmm(it, tz)}" } ?: s
    }

    fun state(m: DockMemory, t: Double): String {
        val s = m.snap
        return if (m.key == null || s == null) "none" else if (m.planned && t <= s.start - WATCH_LEAD) "planned" else "watching"
    }

    /** The dock frame (S5 part; S6a: the planned watch key and, with a look, TCDock's part from the start frame `sf`). */
    fun frame(m: DockMemory, t: Double, sf: StartFrame? = null): DockFrame? {
        if (m.empty()) return null
        val sn = m.snap.takeIf { m.key != null }
        val f = DockFrame(state(m, t), tripKey = m.key, rides = sn?.rides?.map { DockRideFrame(rideKey(it), it.line, it.at) },
            dep = sn?.rides?.first()?.at, start = sn?.start, end = sn?.end, inAnswer = if (m.key != null) m.inAnswer else null,
            remindKey = m.remind, watchKey = if (Dock.s5Planned(m, t)) m.tapped ?: m.best else m.key ?: m.tapped ?: m.best,
            selected = m.selected, tapped = m.tapped, best = m.best, told = m.told.sorted().takeIf { it.isNotEmpty() })
        return Dock.part(f, m, t, sf)
    }

    fun itinerary(m: DockMemory): ItinFrame = Itinerary.frame(m)

    /** The memo: the docked trip, version, plannedBy, told, and the once set's guard keys of the current ride key. */
    fun memo(m: DockMemory, once: Set<String>, rideKey: String?): Memo = Memo(
        tripKey = m.key, snap = if (m.key != null) m.snap else null, planned = m.planned, remind = m.remind, version = m.version,
        plannedBy = m.plannedBy, told = m.told.sorted(),
        once = if (rideKey == null) emptyList() else once.filter { it.startsWith("guard|") && it.split("|", limit = 3).getOrNull(2) == rideKey }.sorted(),
        legs = m.legs.takeIf { it.isNotEmpty() }, userLegs = m.userLegs.takeIf { m.legs.isNotEmpty() },
        userVersion = m.userVersion.takeIf { m.legs.isNotEmpty() }, dest = m.dest.takeIf { m.legs.isNotEmpty() },
        offer = m.offer.takeIf { m.legs.isNotEmpty() })

    /** One S5 user event (one member): the take-like records, remind, chip, select, ask, clear. */
    fun user(m: DockMemory, u: UserIn, t: Double): List<Effect> {
        val k0 = m.key
        val out = userS5(m, u, t)
        if (m.key != k0) Dock.dropLook(m)
        // S7: a take with a new docked key starts a new itinerary (its take edit comes from the host)
        if (u.take != null && m.key != k0) Itinerary.clear(m)
        return out
    }

    private fun userS5(m: DockMemory, u: UserIn, t: Double): List<Effect> {
        val tz = u.tz ?: m.tz
        val out = mutableListOf<Effect>()
        val tk = u.take
        when {
            tk != null -> {
                val k = tripKey(tk.trip)
                if (k != m.key) m.version += 1
                m.key = k
                m.snap = norm(tk.trip)
                m.planned = atOf(tk.trip.rides[0]) - t > DOCK_FAR
                m.plannedBy = List(tk.trip.rides.size) { "user" }
                m.tapped = null; m.selected = null; m.inAnswer = null
                // S6a: the switch record is the dock's ("ride dock · switch"), the other take-likes the plan's
                out += if (tk.verb == "switch") line("ride dock · switch ${short(tk.trip)} ${span(tk.trip, tz)} · ${tk.why ?: "switched"}")
                else line("ride plan · ${VERBS[tk.verb] ?: tk.verb} ${short(tk.trip)} ${span(tk.trip, tz)} · docked as ${if (m.planned) "planned" else "watch"}")
            }
            u.remind != null -> {
                m.remind = tripKey(u.remind)
                out += line("ride plan · remind ${short(u.remind)} ${span(u.remind, tz)}")
            }
            u.chip != null -> m.selected = u.chip
            u.select != null -> m.tapped = u.select
            u.ask != null -> {
                val a = u.ask
                val what = when (a.mode) { "leave" -> "leave ${hhmm(a.at ?: t, tz)}"; "arrive" -> "arrive by ${hhmm(a.at ?: t, tz)}"; else -> "now" }
                m.answer = null
                out += line("ride plan · ask $what")
            }
            u.clear != null -> {
                val sn = m.snap
                if (m.key != null && sn != null) {
                    out += line("ride plan · clear ${short(sn)} · ${u.clear}")
                    m.key = null; m.snap = null; m.planned = false; m.inAnswer = null
                }
            }
        }
        return out
    }

    private fun line(s: String) = Effect.Log(LogKind.RIDE, s)

    private fun answerLine(trips: List<PlanTrip>, bi: Int?, tz: Int): String {
        val n = trips.size
        if (n == 0) return "ride plan · answer no trips"
        val word = if (n == 1) "trip" else "trips"
        if (bi == null) return "ride plan · answer $n $word"
        val b = trips[bi]
        return "ride plan · answer $n $word · best ${short(b)} ${hhmm(startOf(b), tz)}"
    }

    /** One answer: the suggestion, the answer line (plan, when it changed), the snapshot refreshed by key or kept (want). */
    fun dock(m: DockMemory, d: DockIn): List<Effect> {
        val out = answer(m, d)
        // S6a: the look replaces the last one (only with a docked trip)
        if (d.look != null && m.key != null) { m.look = d.look; m.lookT = d.t }
        return out
    }

    private fun answer(m: DockMemory, d: DockIn): List<Effect> {
        val out = mutableListOf<Effect>()
        val tz = d.tz ?: m.tz
        m.tz = tz
        val trips = d.trips ?: return out
        val keys = trips.map(::tripKey)
        val bi = d.best?.takeIf { it in trips.indices }
        m.best = bi?.let { keys[it] }
        if (d.source == "plan") {
            val sig = trips.size to m.best
            if (sig != m.answer) { m.answer = sig; out += line(answerLine(trips, bi, tz)) }
        }
        val k = m.key
        val sn = m.snap
        if (k != null && sn != null) {
            val i = keys.indexOf(k)
            if (i >= 0) { m.snap = norm(trips[i]); m.inAnswer = true }
            else {
                m.inAnswer = false
                val rk = rideKey(sn.rides[0])
                val last = m.wantAt[rk]
                if (last == null || d.t - last >= WANT_EVERY) { m.wantAt[rk] = d.t; out += Effect.Want(WANT_TRIP, rk) }
            }
        }
        return out
    }

    /** Seeds the memories from the memo; one line. */
    fun restore(m: DockMemory, once: MutableSet<String>, r: RestoreIn): List<Effect> {
        Dock.dropLook(m)
        val mm = r.memo ?: Memo()
        m.tz = r.tz ?: m.tz
        m.key = mm.tripKey
        m.snap = if (mm.tripKey != null) mm.snap else null
        m.planned = mm.planned
        m.remind = mm.remind
        m.version = mm.version
        m.plannedBy = mm.plannedBy
        Itinerary.clear(m)
        if (!mm.legs.isNullOrEmpty()) {
            m.legs = mm.legs; m.userLegs = mm.userLegs ?: emptyList(); m.userVersion = mm.userVersion ?: 0; m.dest = mm.dest; m.offer = mm.offer
        }
        m.told.clear(); m.told += mm.told
        once += mm.once
        val sn = m.snap
        val name = if (m.key != null && sn != null) short(sn) else "none"
        return listOf(line("ride restore · $name v${m.version} · ${m.told.size} told"))
    }

    // ---------------------------------------------------------------- invariants (pure: frames, event, effects)

    /** The S5 part of a frame: the dock and the itinerary (both null without a dock). */
    data class Part(val dock: DockFrame?, val itinerary: ItinFrame?)

    val REPAIR_WORDS = mapOf("INV-22" to "set to the tapped trip", "INV-23" to "previous trip kept", "INV-24" to "one line",
        "INV-37" to "restored")

    /** The S5 decision lines INV-24 counts (S6a: the switch record's "ride dock · switch" line among them). */
    private fun isLine(e: Effect) = e is Effect.Log && (e.line.startsWith("ride plan ·") || e.line.startsWith("ride restore ·") ||
        e.line.startsWith("ride dock · switch "))

    private fun linesNeeded(e: Event, pd: DockFrame?): Pair<Int, Int> = when (e) {
        is Event.Restore -> 1 to 1
        is Event.Dock -> 0 to 1
        is Event.User -> {
            val u = e.i
            if (u.take != null || u.remind != null || u.ask != null) 1 to 1
            else if (u.clear != null) (if (pd?.tripKey != null) 1 else 0).let { it to it }
            else 0 to 0
        }
        else -> 0 to 0
    }

    /** INV-22, 23, 24, 37 in that order (`prev`: the S5 part before the step, null without a dock). */
    fun check(prev: Part?, now: Part, e: Event, effects: List<Effect>): List<Violation> {
        val found = mutableListOf<Violation>()
        val pd = prev?.dock
        val fd = now.dock
        val pk = pd?.tripKey
        val nk = fd?.tripKey
        val u = (e as? Event.User)?.i
        val tk = u?.take
        if (tk != null) {
            val want = tripKey(tk.trip)
            if (nk != want) found += Violation("INV-22", want, "docked ${nk ?: "none"}, not the tapped trip")
        } else if (u?.remind != null) {
            val want = tripKey(u.remind)
            if (fd?.remindKey != want) found += Violation("INV-22", want, "reminded ${fd?.remindKey ?: "none"}, not the tapped trip")
        } else if (u?.chip != null) {
            if (fd?.watchKey != pd?.watchKey || nk != pk) found += Violation("INV-22", u.chip, "a chip moved the watch to ${fd?.watchKey ?: "none"}")
        }
        val allowed = e is Event.Restore || (u != null && (tk != null || u.clear != null))
        if (nk != pk && !allowed) found += Violation("INV-23", pk ?: "", "docked key moved to ${nk ?: "none"} without a take")
        val (lo, hi) = linesNeeded(e, pd)
        val n = effects.count(::isLine)
        if (n < lo || n > hi) found += Violation("INV-24", nk ?: pk ?: "", "$n plan lines, want ${if (lo == hi) "$lo" else "$lo-$hi"}")
        if (e is Event.Restore) {
            val mm = e.i.memo ?: Memo()
            val it = now.itinerary
            if (nk != mm.tripKey || (it?.version ?: 0) != mm.version || (it?.plannedBy ?: emptyList()) != mm.plannedBy ||
                (fd?.told ?: emptyList()) != mm.told.sorted()) found += Violation("INV-37", mm.tripKey ?: "", "restored frame differs from the memo")
        }
        val told = fd?.told.orEmpty().toSet()
        effects.firstOrNull { it is Effect.Notice && it.id in told }?.let { found += Violation("INV-37", (it as Effect.Notice).id, "notice ${it.id} told before") }
        return found
    }

    /** The release repairs (removals or the previous values; SPEC 2.5). */
    fun repair(prev: Part?, now: Part, e: Event, effects: List<Effect>, found: List<Violation>): Pair<Part, List<Effect>> {
        var d = now.dock
        var it = now.itinerary
        var eff = effects
        val pd = prev?.dock
        for (v in found) when (v.inv) {
            "INV-22" -> {
                val u = (e as Event.User).i
                val x = d ?: DockFrame("none")
                d = if (u.chip != null) x.copy(watchKey = pd?.watchKey, tripKey = pd?.tripKey)
                else if (u.remind != null) x.copy(remindKey = v.key)
                else x.copy(tripKey = v.key, watchKey = v.key)
            }
            "INV-23" -> {
                val x = d ?: DockFrame("none")
                d = x.copy(tripKey = pd?.tripKey, rides = pd?.rides, dep = pd?.dep, start = pd?.start, end = pd?.end, watchKey = pd?.watchKey,
                    state = pd?.state ?: x.state)
            }
            "INV-24" -> {
                val at = eff.indices.filter { i -> isLine(eff[i]) }
                val (lo, hi) = linesNeeded(e, pd)
                if (at.size > hi) {
                    val drop = at.drop(hi).toSet()
                    eff = eff.filterIndexed { i, _ -> i !in drop }
                } else if (at.size < lo) eff = eff + line(missingLine(e, d, it))
            }
            "INV-37" -> {
                if (e is Event.Restore && v.key == (e.i.memo?.tripKey ?: "")) {
                    val mm = e.i.memo ?: Memo()
                    d = (d ?: DockFrame("none")).copy(tripKey = mm.tripKey, told = mm.told.sorted().takeIf { l -> l.isNotEmpty() })
                    it = ItinFrame(mm.version, mm.plannedBy)
                }
                val told = d?.told.orEmpty().toSet()
                eff = eff.filter { x -> !(x is Effect.Notice && x.id in told) }
            }
        }
        return Part(d, it) to eff
    }

    private fun missingLine(e: Event, d: DockFrame?, it: ItinFrame?): String {
        if (e is Event.Restore) return "ride restore · ${d?.tripKey ?: "none"} v${it?.version ?: 0} · ${d?.told?.size ?: 0} told"
        val u = (e as? Event.User)?.i
        val verb = u?.take?.let { VERBS[it.verb] ?: it.verb } ?: if (u?.remind != null) "remind" else if (u?.ask != null) "ask" else "clear"
        return "ride plan · $verb"
    }

    /**
     * The engine's S5 step (after the earlier modules): the S5 part of the frame, then INV-22..37 with their repairs (the
     * memory follows the repaired key; a guard line once per (inv, key)), then the memo effect when it changed.
     */
    /** (S6b fix) told keeps a ride's notice ids for a day after its scheduled departure (the RideKey's whole seconds). */
    const val TOLD_KEEP = 86400L

    /**
     * (S8a, LOW finding 7 of the S6b review) The taps whose screen showed the leave time and the delay (not the dock's
     * own switch), how long after the tap its first look still counts as that screen, and the notices it then holds back.
     */
    val TAP_VERBS = setOf("take", "byTrain", "choose", "takeNext", "watchAgain")
    const val SEEN_WINDOW = 60.0
    val SEEN_KINDS = setOf("timeToGo", "late", "early", "onTimeAgain")

    /** The scheduled departure in a notice id `dock.<kind>|<trip>|<dep>|<from>[|...]`; null when that is not a number. */
    fun toldDep(id: String): Long? = id.split('|').takeIf { it.size >= 4 }?.get(2)?.toLongOrNull()

    /**
     * (S6b fix) At the start of every step but a restore, told drops the ids of rides whose scheduled departure is more
     * than [TOLD_KEEP] before `t` (an id it can't read stays): no notice of such a ride can come again, and the set (and
     * the Memo) no longer grows with every ride. A restore takes the memo's told as it is (INV-37).
     */
    fun pruneTold(m: DockMemory, t: Double) {
        m.told.removeAll { id -> toldDep(id)?.let { it < t - TOLD_KEEP } == true }
    }

    fun after(s: State, e: Event, t: Double, prev: Part?, before: Triple<String?, Snapshot?, Boolean>, frame: Frame,
              effects: List<Effect>, viol: List<Violation>, bitBefore: Boolean = false): Step {
        val m = s.dock
        val toldBefore = m.told.toSet()
        val df = frame(m, t, s.start.frame)
        var part = Part(df, if (df != null) itinerary(m) else null)
        var eff = effects
        val vs = viol.toMutableList()
        if (df != null || prev != null) {
            val found = check(prev, part, e, eff)
            if (found.isNotEmpty()) {
                val (p2, e2) = repair(prev, part, e, eff, found)
                part = p2
                eff = e2
                for (v in found) {
                    vs += v
                    when (v.inv) {
                        "INV-23" -> { m.key = before.first; m.snap = before.second; m.planned = before.third; Dock.dropLook(m) }
                        "INV-22" -> if (e is Event.User && e.i.take != null) m.key = part.dock?.tripKey
                        else if (e is Event.User && e.i.remind != null) m.remind = part.dock?.remindKey
                        "INV-37" -> if (e is Event.Restore) restore(m, s.once, e.i)
                    }
                    if (s.once.add("guard|${v.inv}|${v.key}")) eff = eff + line(Log.guard(v.inv, v.key.ifEmpty { "none" }, v.detail, REPAIR_WORDS[v.inv]!!))
                }
            }
        }
        // S6a: INV-25, 26, 28 on TCDock's part (after the S5 ones), guard lines once per (inv, key); the at-stop bit
        // follows the frame; then one ride dock line when (state, verdict, ask) changed
        val canWalk = m.look?.canWalk ?: false
        val f6 = Dock.check(part.dock, Num.round(t), bitBefore, canWalk)
        if (f6.isNotEmpty()) {
            part = part.copy(dock = Dock.repair(part.dock!!, f6, bitBefore, canWalk))
            for (v in f6) {
                vs += v
                if (s.once.add("guard|${v.inv}|${v.key}")) eff = eff + line(Log.guard(v.inv, v.key.ifEmpty { "none" }, v.detail, Dock.REPAIR_WORDS[v.inv]!!))
            }
        }
        // S8a (LOW 7): a tap that changed the docked key marks it at the step's whole second (the frame's t, as iOS);
        // any other change of it (or a restore) drops the mark
        if (e is Event.Restore) m.seen = null
        else if (m.key != before.first) m.seen = if (e is Event.User && e.i.take?.verb in TAP_VERBS) m.key?.let { it to Num.round(t).toDouble() } else null
        val d = part.dock
        if (d?.atStop != null) m.atStop = d.atStop else if (m.look == null) m.atStop = false
        Dock.line(m, d)?.let { eff = eff + line(it) }
        // S6b: Time to go and the dock notices on the repaired frame (never on a restore), INV-27 on them, each notice
        // with its line; the ids join told (the Memo), so none fires twice, also after a relaunch
        val tw = Num.round(t)
        var ns = if (e is Event.Restore) emptyList() else Dock.notices(m, part.dock, tw)
        val f27 = Dock.check27(part.dock, tw, m.tz, ns, toldBefore)
        if (f27.isNotEmpty()) {
            val (d27, n27) = Dock.repair27(part.dock!!, ns, f27, tw, m.tz)
            part = part.copy(dock = d27)
            ns = n27
            for (v in f27) {
                vs += v
                if (s.once.add("guard|${v.inv}|${v.key}")) eff = eff + line(Log.guard(v.inv, v.key.ifEmpty { "none" }, v.detail, Dock.REPAIR_WORDS[v.inv]!!))
            }
        }
        // S8a (LOW 7): the first look after the tap (within 60 s) is what the tapped screen showed: its Time to go and
        // live-delay notices join told unposted, with a seen line each; cancelled, left and too late still post
        var quiet = emptyList<Effect.Notice>()
        val sn = m.seen
        if (sn != null && e !is Event.Restore) {
            if (sn.first != m.key || tw - sn.second > SEEN_WINDOW) m.seen = null
            else if (part.dock?.leaveAt != null && m.look != null) {
                quiet = ns.filter { it.kind in SEEN_KINDS }
                ns = ns.filter { it.kind !in SEEN_KINDS }
                m.seen = null
            }
        }
        for (n in ns) {
            eff = eff + n + line(Dock.noticeLine(m, part.dock!!, n))
            m.told += n.id
        }
        for (n in quiet) {
            eff = eff + line(Dock.seenLine(m, part.dock!!, n))
            m.told += n.id
        }
        if (ns.isNotEmpty() || quiet.isNotEmpty()) part = part.copy(dock = part.dock!!.copy(told = m.told.sorted()))
        if (part.dock != null) {
            val mo = memo(m, s.once, s.ride.frame?.key)
            if (e is Event.Restore) m.memo = mo
            else if (mo != m.memo) { m.memo = mo; eff = eff + Effect.Memo(mo) }
        }
        return Step(frame.copy(dock = part.dock, itinerary = part.itinerary), eff, vs)
    }
}
