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
)

data class ArriveIn(val at: Double, val off: Boolean)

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
)

data class NextRideFrame(
    val key: String, val line: String, val kind: String, val name: String, val from: String?,
    val dep: TimeView?, val arr: TimeView?, val switched: Boolean,
)

data class InsteadRow(val key: String, val line: String, val kind: String, val name: String, val from: String?, val dep: TimeView, val arr: TimeView?)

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
) {
    val missed: Boolean get() = call == Change.MISSED
}

/** The change's memory: the last snapshot, the frame made from it, and the last logged (ride key, call) per boundary. */
class ChangeMemory {
    var last: ChangeIn? = null
    var frame: ChangeFrame? = null
    val logged = mutableMapOf<Int, Pair<String, String>>()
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

    /** What a missed ride's section says (never a countdown). */
    fun missedWords(c: ChangeFrame): String {
        val dep = c.ride.dep
        val before = dep != null && dep.at < c.anchor           // missed before the window (else after it: another day's)
        var w = if (before) "Missed the ${c.ride.name}" else "No ${c.ride.name} soon"
        c.instead.firstOrNull()?.let { w += " · take ${it.name} at ${Num.hhmm(it.dep.at.toDouble(), c.tz)}" }
        return w
    }
}
