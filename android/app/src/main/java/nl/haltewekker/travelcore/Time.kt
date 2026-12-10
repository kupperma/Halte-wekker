package nl.haltewekker.travelcore

/** The feed a time came from (SPEC 4.2 `TimeIn.source`); also `TimeView.feed`. */
enum class Feed(val key: String) {
    TRANSITOUS("transitous"), OVAPI("ovapi"), NS("ns"), IRAIL("irail"), PLAN("plan");

    companion object {
        fun of(key: String): Feed = entries.first { it.key == key }
    }
}

/** How the host got the value: answered now, kept from an earlier answer, or the planner's (SPEC 4.2 `origin`). */
enum class Origin(val key: String) {
    FETCHED("fetched"), SAVED("saved"), PLANNED("planned");

    companion object {
        fun of(key: String): Origin = entries.first { it.key == key }
    }
}

enum class TimeKind(val key: String) {
    ARR("arr"), DEP("dep");

    companion object {
        fun of(key: String): TimeKind = entries.first { it.key == key }
    }
}

/** What a shown time rests on (SPEC 3.3 `TimeView.source`). */
enum class Source(val key: String) {
    LIVE("live"), LAST_LIVE("lastLive"), LATE("late"), TIMETABLE("timetable"), PLAN("plan"), PHYSICS("physics");

    companion object {
        fun of(key: String): Source = entries.first { it.key == key }
    }
}

/**
 * One time from one answer (SPEC 4.2). Every time is absolute epoch seconds: the host adds the service date to the
 * feed's seconds past midnight, which may pass 24 h for a night trip. `asOf` is the source's own time for this value;
 * null means its age is unknown, and such a value is never live (live-14). `fetchedAt` (S1b, DECISIONS): when the host
 * got a fetched value that has no `asOf` of its own (NS positions stamped with the fetch time); such a value lends its
 * delay as `lastLive` for 900 s from it, never as live.
 */
data class TimeIn(
    val owner: String,
    val callIndex: Int?,
    val stopKey: String?,
    val at: Double?,
    val scheduled: Double?,
    val kind: TimeKind,
    val source: Feed,
    val asOf: Double?,
    val origin: Origin,
    val fetchedAt: Double? = null,
)

/** The one shape of every time a screen shows (SPEC 3.3). Whole seconds. */
data class TimeView(
    val at: Long,
    val scheduled: Long?,
    val source: Source,
    val feed: Feed?,
    val asOf: Long?,
    val ageS: Long?,
    val live: Boolean,
    val stale: Boolean,
    val delayMin: Int?,
    val label: String,
)

/** TCTime (SPEC 4.2, iOS `TC.Time`): one time truth. Vectors: docs/travel/tc-time-vectors.json. */
object Time {
    /** A fetched value older than its limit lends its delay as `lastLive` up to this age; a saved one too. */
    const val LAST_LIVE = 900.0

    /** Freshness limits, inclusive: transitous twice `RideNet.tripEvery` far, ovapi `RideEta.ovFresh`, NS and iRail 180 s. */
    fun limit(f: Feed): Double? = when (f) {
        Feed.TRANSITOUS -> 240.0
        Feed.OVAPI -> 300.0
        Feed.NS, Feed.IRAIL -> 180.0
        Feed.PLAN -> null
    }

    /** Live only if fetched, with an age of its own, within its source's limit (SPEC 4.2, INV-04). */
    fun isLive(source: Feed, origin: Origin, asOf: Double?, t: Double): Boolean {
        if (origin != Origin.FETCHED || asOf == null) return false
        val lim = limit(source) ?: return false
        return t - asOf <= lim
    }

    fun isLive(x: TimeIn, t: Double): Boolean = x.at != null && isLive(x.source, x.origin, x.asOf, t)

    /** `round((at − scheduled)/60)` (INV-06). */
    fun delayMin(at: Double, scheduled: Double): Int = Num.round((at - scheduled) / 60.0).toInt()

    /** SPEC 4.2 label table: "on time" only for live; "+N"/"N early" only for live, lastLive and late. */
    fun label(source: Source, delayMin: Int?): String = when {
        source == Source.TIMETABLE -> "timetable"
        source == Source.PLAN -> "planned"
        source == Source.PHYSICS || delayMin == null -> ""
        delayMin >= 1 -> "+$delayMin"
        delayMin <= -1 -> "${-delayMin} early"
        source == Source.LIVE -> "on time"
        else -> ""
    }

    /**
     * The one view of the bound inputs at `t` (SPEC 4.2): the freshest live value, else the newest value that may lend
     * its delay (lastLive, up to 900 s), else the trip's own timetable, else the planner's time; null with no input.
     */
    fun view(t: Double, isTrain: Boolean, inputs: List<TimeIn>): TimeView? =
        winner(t, isTrain, inputs.map(::finite))?.let { (source, x) -> shown(source, x, t) }

    /**
     * The view's choice among `inputs` (already [finite]) with the input it shows: a timetable pick with `at` set to its
     * scheduled time, a plan pick with `scheduled` set to its time when it had none. S1b: the ride's Trust reads the
     * live or lent input itself (its `at`, `asOf`, `scheduled`), not only its view.
     */
    fun winner(t: Double, isTrain: Boolean, inputs: List<TimeIn>): Pair<Source, TimeIn>? {
        val idx = inputs.withIndex().toList()

        idx.filter { isLive(it.value, t) }.minWithOrNull(freshOrder(isTrain))?.let { return Source.LIVE to it.value }

        idx.filter { lends(it.value, t) }.minWithOrNull(lentFirst(isTrain))?.let { return Source.LAST_LIVE to it.value }

        idx.filter { (_, x) -> x.source != Feed.PLAN && x.origin != Origin.PLANNED && x.scheduled != null }
            .minWithOrNull(
                compareByDescending<IndexedValue<TimeIn>> { it.value.asOf ?: 0.0 }
                    .thenBy { it.value.scheduled!! }
                    .then { a, b -> Num.compareKeys(a.value.stopKey, b.value.stopKey) }
                    .thenBy { it.index }
            )?.let { return Source.TIMETABLE to it.value.copy(at = it.value.scheduled) }

        idx.filter { (_, x) -> x.source == Feed.PLAN && x.at != null }
            .minWithOrNull(
                compareBy<IndexedValue<TimeIn>> { it.value.at!! }
                    .then { a, b -> Num.compareKeys(a.value.stopKey, b.value.stopKey) }
                    .thenBy { it.index }
            )?.let { return Source.PLAN to it.value.copy(scheduled = it.value.scheduled ?: it.value.at) }

        return null
    }

    /**
     * The value with every non-finite time dropped (S1b, DECISIONS): a NaN or infinite `at`, `scheduled`, `asOf` or
     * `fetchedAt` (a host value made by division) reads as unknown, so it never reaches a delay or a clock text.
     */
    fun finite(x: TimeIn): TimeIn {
        fun ok(v: Double?): Double? = v?.takeIf { it.isFinite() }
        if (listOf(x.at, x.scheduled, x.asOf, x.fetchedAt).all { it == null || it.isFinite() }) return x
        return x.copy(at = ok(x.at), scheduled = ok(x.scheduled), asOf = ok(x.asOf), fetchedAt = ok(x.fetchedAt))
    }

    /**
     * May lend its delay as `lastLive` at `t` (SPEC 4.2 step 2): fetched and past its limit but at most 900 s old; saved
     * and at most 900 s old; or fetched with no age of its own, at most 900 s after the host fetched it (`fetchedAt`).
     */
    fun lends(x: TimeIn, t: Double): Boolean {
        if (x.at == null) return false
        val asOf = x.asOf
        if (asOf == null) {
            val f = x.fetchedAt ?: return false
            return x.origin == Origin.FETCHED && limit(x.source) != null && t - f >= 0 && t - f <= LAST_LIVE
        }
        val age = t - asOf
        val lim = limit(x.source)
        return when (x.origin) {
            Origin.FETCHED -> lim != null && lim < age && age <= LAST_LIVE
            Origin.SAVED -> age <= LAST_LIVE
            Origin.PLANNED -> false
        }
    }

    /** The lastLive order: the newest `asOf` (a value without one by its `fetchedAt`), then as [freshOrder]. */
    private fun lentFirst(isTrain: Boolean): Comparator<IndexedValue<TimeIn>> =
        compareByDescending<IndexedValue<TimeIn>> { it.value.asOf ?: it.value.fetchedAt!! }
            .thenBy { rank(it.value.source, isTrain) }
            .thenBy { it.value.at!! }
            .then { a, b -> Num.compareKeys(a.value.stopKey, b.value.stopKey) }
            .thenBy { it.index }

    /** Ties (SPEC 4.2): the newest asOf; then ns > irail > ovapi > transitous on a train, ovapi > transitous on a bus; the lower at; the stop key bytes; the input order. */
    private fun freshOrder(isTrain: Boolean): Comparator<IndexedValue<TimeIn>> =
        compareByDescending<IndexedValue<TimeIn>> { it.value.asOf!! }
            .thenBy { rank(it.value.source, isTrain) }
            .thenBy { it.value.at!! }
            .then { a, b -> Num.compareKeys(a.value.stopKey, b.value.stopKey) }
            .thenBy { it.index }

    private fun rank(f: Feed, isTrain: Boolean): Int = if (isTrain) when (f) {
        Feed.NS -> 0
        Feed.IRAIL -> 1
        Feed.OVAPI -> 2
        Feed.TRANSITOUS -> 3
        Feed.PLAN -> 9
    } else when (f) {
        Feed.OVAPI -> 0
        Feed.TRANSITOUS -> 1
        Feed.NS, Feed.IRAIL -> 2
        Feed.PLAN -> 9
    }

    private fun shown(source: Source, x: TimeIn, t: Double): TimeView {
        val at = x.at!!
        val sched = x.scheduled
        val aged = source == Source.LIVE || source == Source.LAST_LIVE
        val delay = when (source) {
            Source.TIMETABLE, Source.PLAN -> 0
            else -> sched?.let { delayMin(at, it) }
        }
        return TimeView(
            at = Num.round(at),
            scheduled = sched?.let(Num::round),
            source = source,
            feed = x.source,
            asOf = if (aged) x.asOf?.let(Num::round) else null,
            // a lent value without an age of its own: at least this old (since the host fetched it)
            ageS = if (aged) (x.asOf ?: x.fetchedAt)?.let { Num.round(t - it) } else null,
            live = source == Source.LIVE,
            stale = source == Source.LAST_LIVE,
            delayMin = delay,
            label = label(source, delay),
        )
    }
}
