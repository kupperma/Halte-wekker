package nl.haltewekker.travelcore

/**
 * TCChange (SPEC 4.8, S3a; iOS `TC.Change`): the next ride at the change from leg k to k+1, one truth for every surface
 * (INV-13). Vectors: docs/travel/tc-change-vectors.json (its `about` holds the rules). Pure: no clock, no I/O.
 */
data class ChangeStop(val name: String, val short: String?, val key: String)

/** A ride of the change (`planned` or an option): its RideKey, its own departure and arrival times at the change. */
data class ChangeRide(
    val key: String,
    val line: String = "",
    val kind: String = "bus",
    val from: ChangeStop? = null,
    val depSched: Double? = null,
    val depTimes: List<TimeIn> = emptyList(),
    val arrSched: Double? = null,
    val arrTimes: List<TimeIn> = emptyList(),
    val cancelled: Boolean = false,
    val callsAtLegEnd: Boolean = false,
    /** S3b: its own GPS (fresh): true past its stop, false not left it; null: no read. */
    val ownGpsLeft: Boolean? = null,
    /** S3b: s, that fix's age (null: the host sends only fresh reads). */
    val ownGpsAgeS: Double? = null,
    /** S3b: m, you to its stop (null: `you.metresToStop`). */
    val metresToStop: Double? = null,
    /** S3b: the vehicle key the ride frame names it by (null: its key), for the outcome. */
    val trip: String? = null,
)

/** When you get to the change (or got off there, `off`); S3b `gpsAgeS`: the feeding vehicle's own GPS fix age. */
data class ArriveIn(val at: Double, val off: Boolean, val gpsAgeS: Double? = null)

/** S3b: where you are: metres to the next ride's stop, moving toward it, the ride you move with (its RideKey). */
data class YouIn(val metresToStop: Double? = null, val movingToward: Boolean = false, val movingWithKey: String? = null)

/**
 * The host's change snapshot (SPEC 3.4: Android `RideService` on every tick, iOS `TripManager`). `nextLeg`: the 0-based
 * index of the next ride's leg (as `RideIn.legNo`). `isLastLeg`: no change ahead (nothing else is read).
 */
data class ChangeIn(
    val tz: Int = 3600,
    val nextLeg: Int,
    val legCount: Int,
    val isLastLeg: Boolean = false,
    val arrive: ArriveIn? = null,
    val planned: ChangeRide,
    val switchedTo: String? = null,
    val options: List<ChangeRide> = emptyList(),
    val walkS: Double? = null,
    /** S3b: where you are; your walk (SPEC 4.7); the RideKey of the ride you boarded for the next leg. */
    val you: YouIn? = null,
    val walk: WalkIn? = null,
    val boardedNextKey: String? = null,
    /** S7: the itinerary version this snapshot was made for (INV-29: an older one is dropped). */
    val version: Int? = null,
)

data class NextRideFrame(
    val key: String, val line: String, val kind: String, val name: String, val from: String?,
    val dep: TimeView?, val arr: TimeView?, val switched: Boolean,
)

data class InsteadRow(val key: String, val line: String, val kind: String, val name: String, val from: String?, val dep: TimeView, val arr: TimeView?)

/** S3b: a ride you may still take at the change: its Reach, whether it is yours (the next ride), "run" when canRun. */
data class ChoiceRow(val key: String, val line: String, val kind: String, val name: String, val from: String?, val dep: TimeView?, val arr: TimeView?,
                     val reach: String, val yours: Boolean, val run: Boolean)

/** `frame.change` (SPEC 3.3): leg numbers 1-based (`fromLeg` = nextLeg, `toLeg` = nextLeg + 1). */
data class ChangeFrame(
    val tz: Int,
    val fromLeg: Int,
    val toLeg: Int,
    val anchor: Long,
    val ride: NextRideFrame,
    val inWindow: Boolean,
    val call: String,
    val reason: String?,
    val showChange: Boolean,
    val instead: List<InsteadRow>,
    val walkS: Long?,
    /** S3b (null in S3a's frame): fresh data, the ride's Reach, its own GPS read, near its stop, aboard it, leg k+1 boarded. */
    val fresh: Boolean? = null,
    val reach: String? = null,
    val seen: String? = null,
    val near: Boolean? = null,
    val aboard: Boolean? = null,
    val boarded: Boolean? = null,
    /** S3b: at the change the rides you may take (null on the way); Switch offered. */
    val choices: List<ChoiceRow>? = null,
    val canSwitch: Boolean? = null,
) {
    val missed: Boolean get() = call == Change.MISSED
}

/**
 * The change's memory: the last snapshot, the frame made from it, and the last logged (ride key, call) per boundary.
 * S3b: the miss hold (`MissCall.step`'s, one per ride key) and the outcome given per boundary (toLeg).
 */
class ChangeMemory {
    var last: ChangeIn? = null
    var frame: ChangeFrame? = null
    val logged = mutableMapOf<Int, Pair<String, String>>()
    var hold: Change.Hold? = null
    val outcomes = mutableMapOf<Int, String?>()
}

object Change {
    /** s: a ride whose departure is live (fresh) may leave this long before the anchor and still be the next one. */
    const val WINDOW_BACK = 60L
    /**
     * s: a departure that is not live (a lent last-live time, a timetable or the plan) gets the look-out grace of
     * `MissCall.UNSURE` (180 s): such a bus is often still there, so the window never calls it missed sooner (S3a fix).
     */
    const val WINDOW_BACK_UNSURE = 180L
    const val WINDOW_AHEAD = 10800L
    /** s: a ride offered instead leaves at least this long after you are there (the walk, if longer). */
    const val LEAST_NEED = 60L
    const val PENDING = "pending"
    const val MISSED = "missed"
    const val OUTSIDE = "outsideWindow"

    /** The words of a ride's line (train IC Intercity, SPR Sprinter; bus N; tram N). */
    fun name(kind: String, line: String): String = when (kind) {
        "train" -> when (line) { "IC" -> "Intercity"; "SPR" -> "Sprinter"; "" -> "train"; else -> line }
        "bus", "replacementBus" -> if (line.isEmpty()) "bus" else "bus $line"
        else -> if (line.isEmpty()) kind else "$kind $line"
    }

    private fun plan(owner: String, at: Double, kind: TimeKind, stopKey: String?) =
        TimeIn(owner, null, stopKey, at, at, kind, Feed.PLAN, null, Origin.PLANNED)

    /** The ride's departure (or arrival) view at t: its own times of that kind plus the plan time (TCTime.view). */
    fun view(t: Double, r: ChangeRide, kind: TimeKind): TimeView? {
        val own = (if (kind == TimeKind.DEP) r.depTimes else r.arrTimes).filter { it.kind == kind }
        val sched = if (kind == TimeKind.DEP) r.depSched else r.arrSched
        val inputs = if (sched != null) own + plan(r.key, sched, kind, r.from?.key) else own
        return Time.view(t, r.kind == "train", inputs)
    }

    fun anchor(t: Double, a: ArriveIn?): Long = when {
        a == null -> Num.round(t)
        a.off -> Num.round(a.at)
        else -> Num.round(maxOf(t, a.at))
    }

    /** An offered ride's window (INV-14): `[anchor - 60, anchor + 3 h]`. */
    fun inWindow(v: TimeView?, anchor: Long): Boolean = v != null && v.at >= anchor - WINDOW_BACK && v.at <= anchor + WINDOW_AHEAD

    /** How long before the anchor the next ride may leave: 60 s when its departure is live, else 180 s. */
    fun back(v: TimeView): Long = if (v.source == Source.LIVE) WINDOW_BACK else WINDOW_BACK_UNSURE

    /** The next ride's own window (`frame.change.inWindow`): `[anchor - back(dep), anchor + 3 h]`. */
    fun rideInWindow(v: TimeView?, anchor: Long): Boolean = v != null && v.at >= anchor - back(v) && v.at <= anchor + WINDOW_AHEAD

    /**
     * When an offered ride must leave at the earliest to be one you make: you are there at `max(t, arrive.at)` (now,
     * once you got off) and need the walk at the change, at least [LEAST_NEED].
     */
    fun reachBy(t: Double, c: ChangeIn): Long =
        Num.round(maxOf(t, c.arrive?.at ?: t)) + maxOf(LEAST_NEED, Num.round(maxOf(0.0, c.walkS ?: 0.0)))

    private fun from(r: ChangeRide): String? = r.from?.let { it.short ?: it.name }

    fun row(t: Double, r: ChangeRide): InsteadRow? {
        val dep = view(t, r, TimeKind.DEP) ?: return null
        return InsteadRow(r.key, r.line, r.kind, name(r.kind, r.line), from(r), dep, view(t, r, TimeKind.ARR))
    }

    /** By arrival (unknown last), then departure, then key bytes. */
    val ORDER: Comparator<InsteadRow> = Comparator { a, b ->
        val ka = if (a.arr != null) 0 else 1
        val kb = if (b.arr != null) 0 else 1
        when {
            ka != kb -> ka - kb
            a.arr != null && b.arr != null && a.arr.at != b.arr.at -> a.arr.at.compareTo(b.arr.at)
            a.dep.at != b.dep.at -> a.dep.at.compareTo(b.dep.at)
            else -> Num.compareKeys(a.key, b.key)
        }
    }

    /** The rides offered instead of a missed one: they call at the leg's end, run, are in the window and you make them. */
    fun instead(t: Double, c: ChangeIn, rideKey: String, anchor: Long): List<InsteadRow> {
        val by = reachBy(t, c)
        return c.options.filter { it.key != rideKey && it.callsAtLegEnd && !it.cancelled }
            .mapNotNull { row(t, it) }.filter { inWindow(it.dep, anchor) && it.dep.at >= by }.sortedWith(ORDER)
    }

    /**
     * `frame.change` for `c` at t, given the step's (repaired) ride frame's 1-based `legNo` (null: no ride frame) and
     * whether that ride does not call at its stop without an off-plan pick. Null: no change section.
     */
    fun frame(t: Double, c: ChangeIn?, legNo: Int?, notCalling: Boolean): ChangeFrame? {
        if (c == null || c.isLastLeg || legNo == null) return null
        val nl = c.nextLeg
        if (legNo > nl + 1) return null
        val chosen = c.switchedTo?.let { k -> c.options.firstOrNull { it.key == k } }
        val ride = chosen ?: c.planned
        val a = anchor(t, c.arrive)
        val dep = view(t, ride, TimeKind.DEP)
        val arr = view(t, ride, TimeKind.ARR)
        val win = rideInWindow(dep, a)
        val missed = dep != null && !win
        return ChangeFrame(
            tz = c.tz, fromLeg = nl, toLeg = nl + 1, anchor = a,
            ride = NextRideFrame(ride.key, ride.line, ride.kind, name(ride.kind, ride.line), from(ride), dep, arr, chosen != null),
            inWindow = win, call = if (missed) MISSED else PENDING, reason = if (missed) OUTSIDE else null,
            showChange = !(legNo == nl && notCalling),
            instead = if (missed) instead(t, c, ride.key, a) else emptyList(),
            walkS = c.walkS?.let(Num::round),
        )
    }

    /** "ride change · 1→2 bus 9 16:01 · pending" when the boundary's (ride key, call) changes (SPEC 7.3). */
    fun log(m: ChangeMemory, c: ChangeFrame?): List<String> {
        if (c == null) return emptyList()
        val r = c.ride
        val at = r.dep?.let { " " + Num.hhmm(it.at.toDouble(), c.tz) } ?: ""
        val head = "ride change · ${c.fromLeg}→${c.toLeg} ${r.name}$at · "
        val tail = if (c.reason == OUTSIDE) " · outside the window" else ""
        val was = m.logged[c.toLeg]
        val now = r.key to c.call
        if (was == now) return emptyList()
        m.logged[c.toLeg] = now
        return if (was != null && was.first == r.key) listOf(head + "${was.second} → ${c.call}$tail") else listOf(head + c.call + tail)
    }

    /**
     * What a missed ride's section says (never a countdown), by why it is missed: on the way "You’ll miss the X" (you get
     * there too late for it); outside the window after the anchor "No X soon" (the data is of another day: no such ride
     * soon); every other miss "Missed the X" (it left before you got there, or it left or is gone at the change). (S3b
     * review: the ride exists and you missed it, so only the window's miss after the anchor says "No X soon".)
     */
    fun missedWords(c: ChangeFrame): String {
        val dep = c.ride.dep
        val before = dep != null && dep.at < c.anchor           // missed before the window (else after it: another day's)
        val n = c.ride.name
        var w = when (c.reason) {
            ON_THE_WAY -> "You’ll miss the $n"
            OUTSIDE -> if (before) "Missed the $n" else "No $n soon"     // S3a's rule
            else -> "Missed the $n"                                      // left, gone (as iOS TC.Change.missedWords)
        }
        c.instead.firstOrNull()?.let { w += " · take ${it.name} at ${Num.hhmm(it.dep.at.toDouble(), c.tz)}" }
        return w
    }

    // ------------------------------------------------------------------ S3b: the call (SPEC 4.8; tc-change-vectors.json aboutS3b)

    const val TIGHT = "tight"
    const val LOOK_OUT = "lookOut"
    const val MAYBE = "maybe"
    const val CANCELLED = "cancelled"
    const val MADE = "made"
    const val ON_THE_WAY = "onTheWay"
    const val LEFT = "left"
    const val GONE = "gone"
    /** Calls counted down ("N min to change"): pending (S3b's fine) and tight. */
    val COUNTED = setOf(PENDING, TIGHT)
    /** Calls that offer the rides instead (and Switch). */
    val OFFERS = setOf(MISSED, CANCELLED, MAYBE)
    private val CHOOSE = setOf(Reach.TO_COME, Reach.MAY_BE_LATE, Reach.CAN_RUN)
    /** s: a fix this old or younger is a read (`MissCall.GPS_FRESH`). */
    const val GPS_FRESH = 90.0
    /** s: no live time: look out this long after its time (`MissCall.UNSURE`). */
    const val UNSURE = 180L
    /** m: you are near its stop (`MissCall.NEAR_STOP`). */
    const val NEAR_STOP = 150.0
    /** s: a miss is held this long as maybe before it is told (`MissCall.HOLD`). */
    const val HOLD = 60L
    /** min: short by more than this on the way, with fresh data, is a miss (`MissCall.MARGIN`). */
    const val MARGIN = 1.0
    const val PASS_GRACE = 60L
    const val GRACE = 300L

    /** The miss hold (`MissCall.Hold`): one per ride key; `since` the first missed step, `told` once it held. */
    data class Hold(val key: String, val since: Long? = null, val told: Boolean = false)

    data class Called(val frame: ChangeFrame?, val hold: Hold?)

    private fun freshAge(a: Double?): Boolean = a != null && a >= -60 && a <= GPS_FRESH

    fun seen(r: ChangeRide): String? {
        val l = r.ownGpsLeft ?: return null
        val a = r.ownGpsAgeS
        if (a != null && !freshAge(a)) return null
        return if (l) Reach.SEEN_LEFT else Reach.SEEN_NOT_LEFT
    }

    private fun metres(r: ChangeRide, c: ChangeIn): Double? = r.metresToStop ?: c.you?.metresToStop

    fun reach(t: Double, r: ChangeRide, c: ChangeIn, dep: TimeView?): String =
        Reach.verdict(t, dep, r.cancelled, metres(r, c), c.you?.movingToward ?: false, c.walk, seen(r))

    /** Fresh: the leg's arrival is live, or the feeding vehicle's own GPS is at most 90 s old (never "a vehicle is known"). */
    fun fresh(c: ChangeIn, arrivalLive: Boolean): Boolean = arrivalLive || freshAge(c.arrive?.gpsAgeS)

    private fun rideOf(c: ChangeIn): ChangeRide = c.switchedTo?.let { k -> c.options.firstOrNull { it.key == k } } ?: c.planned

    private fun aboard(c: ChangeIn, key: String): Boolean = c.boardedNextKey == key || (c.you?.movingWithKey != null && c.you.movingWithKey == key)

    private data class Raw(val call: String, val reason: String?, val exempt: Boolean)

    /** Rules 1-5 of the call, before the hold. */
    private fun raw(t: Double, c: ChangeIn, f: ChangeFrame, ride: ChangeRide, arrivalLive: Boolean): Raw {
        val dep = f.ride.dep
        val off = c.arrive?.off == true
        val seen = seen(ride)
        val m = metres(ride, c)
        val near = m != null && m <= NEAR_STOP
        val live = dep != null && dep.source == Source.LIVE
        if (ride.cancelled) return Raw(CANCELLED, null, false)
        if (aboard(c, ride.key)) return Raw(MADE, null, false)
        var exempt = false
        if (f.call == MISSED) {
            // carried-over 8: at the change, a departure before the window that its own GPS has not left, or that has no
            // live time while you are near its stop, is MissCall's at-change read, not the window's miss
            if (off && dep != null && dep.at < f.anchor && (seen == Reach.SEEN_NOT_LEFT || (!live && near))) exempt = true
            else return Raw(MISSED, OUTSIDE, false)
        }
        if (dep == null) return Raw(PENDING, null, exempt)
        if (!off) {
            val arrive = c.arrive?.at ?: t
            val need = maxOf(LEAST_NEED.toDouble(), c.walkS ?: 0.0) / 60.0
            val short = need - (dep.at - maxOf(arrive, t)) / 60.0
            if (short <= 0) return Raw(PENDING, null, exempt)
            if (short > MARGIN && fresh(c, arrivalLive) && seen != Reach.SEEN_NOT_LEFT) return Raw(MISSED, ON_THE_WAY, exempt)
            return Raw(TIGHT, null, exempt)
        }
        val past = Num.round(t) - dep.at
        if (seen == Reach.SEEN_NOT_LEFT) return Raw(PENDING, null, exempt)
        if (seen == Reach.SEEN_LEFT && past > -PASS_GRACE) return Raw(MISSED, GONE, exempt)
        val r = reach(t, ride, c, dep)
        if (past < 0) return Raw(if (r == Reach.TO_COME) PENDING else TIGHT, null, exempt)
        if (live && past <= PASS_GRACE) return Raw(PENDING, null, exempt)
        if (live) return if (past <= UNSURE) Raw(if (near) LOOK_OUT else MAYBE, null, exempt) else Raw(MISSED, LEFT, exempt)
        if (past <= UNSURE) return Raw(LOOK_OUT, null, exempt)
        if (r == Reach.MAY_BE_LATE || near || (m == null && past <= GRACE)) return Raw(MAYBE, null, exempt)
        return Raw(MISSED, LEFT, exempt)
    }

    private fun choiceOf(r: InsteadRow, reach: String, yours: Boolean) =
        ChoiceRow(r.key, r.line, r.kind, r.name, r.from, r.dep, r.arr, reach, yours, reach == Reach.CAN_RUN)

    /** By arrival (unknown last), then departure (unknown first), then key bytes. */
    val CHOICE_ORDER: Comparator<ChoiceRow> = Comparator { a, b ->
        val ka = if (a.arr != null) 0 else 1
        val kb = if (b.arr != null) 0 else 1
        val da = a.dep?.at ?: 0L
        val db = b.dep?.at ?: 0L
        when {
            ka != kb -> ka - kb
            a.arr != null && b.arr != null && a.arr.at != b.arr.at -> a.arr.at.compareTo(b.arr.at)
            da != db -> da.compareTo(db)
            else -> Num.compareKeys(a.key, b.key)
        }
    }

    private fun choices(t: Double, c: ChangeIn, f: ChangeFrame, ride: ChangeRide, exempt: Boolean): List<ChoiceRow> {
        val a = f.anchor
        val out = mutableListOf<ChoiceRow>()
        val dep = view(t, ride, TimeKind.DEP)
        val rr = reach(t, ride, c, dep)
        if (rr in CHOOSE && (dep == null || rideInWindow(dep, a) || exempt)) {
            out += ChoiceRow(ride.key, ride.line, ride.kind, name(ride.kind, ride.line), from(ride), dep, view(t, ride, TimeKind.ARR), rr, true, rr == Reach.CAN_RUN)
        }
        for (o in c.options) {
            if (o.key == ride.key || !o.callsAtLegEnd || o.cancelled) continue
            val r = row(t, o) ?: continue
            val v = reach(t, o, c, r.dep)
            if (v in CHOOSE && inWindow(r.dep, a)) out += choiceOf(r, v, false)
        }
        return out.sortedWith(CHOICE_ORDER)
    }

    /**
     * `frame.change` with the S3b call (SPEC 4.8): the S3a frame ([frame]) and rules 1-5, the miss hold when `useHold`
     * (the engine's; the unit vectors call it without), instead filtered by Reach, choices, showChange and canSwitch.
     */
    fun called(t: Double, c: ChangeIn?, legNo: Int?, notCalling: Boolean, arrivalLive: Boolean, hold: Hold?, useHold: Boolean): Called {
        val f = frame(t, c, legNo, notCalling) ?: return Called(null, hold)
        c!!
        val ride = rideOf(c)
        val raw = raw(t, c, f, ride, arrivalLive)
        var call = raw.call
        var reason = raw.reason
        var h = hold
        if (useHold) {
            val n = if (hold != null && hold.key == ride.key) hold else Hold(ride.key)
            val now = Num.round(t)
            h = if (call == MISSED && (reason == ON_THE_WAY || reason == LEFT || reason == GONE)) {
                val since = n.since ?: now
                if (n.told || now - since >= HOLD) Hold(ride.key, since, true)
                else { call = MAYBE; reason = null; Hold(ride.key, since, false) }
            } else Hold(ride.key)
        }
        val off = c.arrive?.off == true
        val m = metres(ride, c)
        val boarded = c.boardedNextKey != null
        val show = f.showChange && !boarded
        val instead = if (call in OFFERS) {
            val byKey = c.options.associateBy { it.key }
            instead(t, c, ride.key, f.anchor).filter { r -> byKey[r.key]?.let { reach(t, it, c, r.dep) } !in setOf(Reach.LEFT, Reach.CANCELLED, Reach.TOO_LATE) }
        } else emptyList()
        val g = f.copy(call = call, reason = reason, showChange = show, instead = instead)
        val choices = when {
            off && show && call != MADE -> choices(t, c, g, ride, raw.exempt)
            off -> emptyList()
            else -> null
        }
        return Called(g.copy(
            fresh = fresh(c, arrivalLive), reach = reach(t, ride, c, f.ride.dep), seen = seen(ride),
            near = m != null && m <= NEAR_STOP, aboard = aboard(c, ride.key), boarded = boarded, choices = choices,
            canSwitch = show && instead.isNotEmpty() && call in OFFERS,
        ), h)
    }

    /** What the section says for a call that is not counted down (SPEC 7.3). */
    fun words(c: ChangeFrame): String {
        val n = c.ride.name
        if (c.call == MISSED) return missedWords(c)
        var w = when (c.call) {
            LOOK_OUT -> "The $n should be leaving now · look out for it"
            MAYBE -> "May have missed the $n"
            CANCELLED -> "The $n is cancelled"
            MADE -> "On the $n"
            else -> return ""
        }
        if (c.call in OFFERS) c.instead.firstOrNull()?.let { w += " · take ${it.name} at ${Num.hhmm(it.dep.at.toDouble(), c.tz)}" }
        return w
    }

    // ------------------------------------------------------------------ S3b: the outcome (change-22, logs-11)

    const val OUT_MADE = "made"
    const val OUT_TOOK_ANOTHER = "tookAnother"
    const val OUT_MISSED = "missed"

    /** Leg k+1 is under way: the ride frame is on it with a known vehicle, or the host says it boarded the next ride. */
    fun legStarted(legNo: Int?, how: String?, c: ChangeIn): Boolean =
        legNo != null && legNo >= c.nextLeg + 1 && ((how ?: "none") != "none" || c.boardedNextKey != null)

    /** (outcome, boarded key): made, tookAnother or missed; null outcome when the boarded ride is not known. */
    fun outcome(t: Double, c: ChangeIn, vehicleKey: String?, how: String?, board: BoardCall? = null): Pair<String?, String?> {
        val planned = c.planned
        val rides = listOf(planned) + c.options
        val found = c.boardedNextKey ?: rides.firstOrNull { (it.trip ?: it.key) == vehicleKey }?.key
        // S5 (carried over, LOW c): a ride outside the planned one and the options: its own board call stands in
        val bk = found ?: board?.key
        if (c.switchedTo != null) return OUT_TOOK_ANOTHER to bk
        if (bk == null) return null to null
        if (bk == planned.key) return OUT_MADE to bk
        if (how == "hand") return OUT_TOOK_ANOTHER to bk
        val pd = view(t, planned, TimeKind.DEP)
        val bat = if (found != null) {
            val b = rides.firstOrNull { it.key == bk } ?: return null to bk
            val bd = view(t, b, TimeKind.DEP) ?: return null to bk
            if (pd == null) return null to bk
            bd.at.toDouble()
        } else {
            if (pd == null) return null to bk
            board!!.dep
        }
        return (if (bat - pd.at <= 60) OUT_MADE else OUT_MISSED) to bk
    }

    /** A boarded ride's own board call: its RideKey and departure (S5, carried over from S3b). */
    data class BoardCall(val key: String, val dep: Double)

    /**
     * The boarded vehicle's own board call (S5, LOW c): the ride's own calls (owner = the vehicle key) at the frame's
     * boardIndex; key = RideKey(vehicle, its scheduled time (else arr), the call's key), dep = arr when the calls are live
     * (and arr known), else sched (else arr). Null without them.
     */
    fun boardOf(ride: RideFrame?, last: RideIn?): BoardCall? {
        val vk = ride?.vehicle?.key ?: return null
        val bi = ride.boardIndex ?: return null
        val calls = last?.calls ?: return null
        if (calls.owner != vk) return null
        val c = calls.list.getOrNull(bi) ?: return null
        val sched = c.sched ?: c.arr ?: return null
        val dep = if (calls.live && c.arr != null) c.arr else sched
        return BoardCall(Keys.rideKey(vk, sched, c.key), dep)
    }

    fun outcomeLog(o: String, c: ChangeIn): String =
        "ride change · outcome $o · ${c.nextLeg}→${c.nextLeg + 1} ${name(c.planned.kind, c.planned.line)}"
}
