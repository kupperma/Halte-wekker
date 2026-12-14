package nl.haltewekker.travel

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.travelcore.Dock
import nl.haltewekker.travelcore.DockFrame
import nl.haltewekker.travelcore.Feed
import nl.haltewekker.travelcore.FixIn
import nl.haltewekker.travelcore.Origin
import nl.haltewekker.travelcore.Reach
import nl.haltewekker.travelcore.TimeIn
import nl.haltewekker.travelcore.TimeKind

/**
 * (travel S6a, SPEC 3.4, 4.12) The host's half of the dock, pure: the dock event's look as the core reads it (the fixes
 * the phone heard, by metres to the docked trip's first stop, accuracy and age; the first ride's times at its stop, each
 * with its own feed and age), and the docked trip as the core's one dock machine says it ([view]: state, departure,
 * at-stop, ask, primary, ring, next) for the dock bar, the chosen page and Plan. Nothing here judges "at the stop", "may
 * be late" or "has left" itself (INV-25, INV-26): those come from `frame.dock`. The iOS twin is `DockLooks.swift`.
 */
object DockLooks {
    /** One fix heard: where, its accuracy in m (negative: none given) and when (epoch s). */
    data class Heard(val p: GeoPoint, val acc: Double, val t: Double)

    /** The fixes kept: at most this many, none older than [KEEP_S] before the newest (`Reach.best` reads up to 120 s). */
    const val KEEP = 20
    const val KEEP_S = 300.0
    /** Moving toward the stop: the newest usable fix is at least this much closer than one up to [TOWARD_S] before it. */
    const val TOWARD_M = 15.0
    /**
     * (S6a fix) How far back [toward] looks: GPS every 3 s while watching moves about 4 m a fix at walking pace, so two
     * neighbouring fixes are never 15 m apart; 30 s of walking is about 40 m.
     */
    const val TOWARD_S = 30.0
    /** An accuracy the phone did not give counts as this rough (never best, never rough). */
    const val NO_ACC = 9999.0

    /** `h` added to `heard`: in time order, the same fix once, the old ones and the surplus dropped. */
    fun keep(heard: List<Heard>, h: Heard): List<Heard> {
        if (!h.t.isFinite() || !h.p.lat.isFinite() || !h.p.lon.isFinite()) return heard
        val all = (heard.filter { it != h } + h).sortedBy { it.t }
        val newest = all.last().t
        return all.filter { newest - it.t <= KEEP_S }.takeLast(KEEP)
    }

    private fun acc(h: Heard): Double = if (h.acc.isFinite() && h.acc >= 0) h.acc else NO_ACC

    /** The look's fixes: metres to `stop`, accuracy, age at `now` (never below 0); none without a stop. */
    fun fixes(heard: List<Heard>, stop: GeoPoint?, now: Double): List<FixIn> {
        if (stop == null) return emptyList()
        return heard.map { FixIn(Geo.metres(it.p, stop), acc(it), maxOf(0.0, now - it.t)) }
    }

    /** The fixes by accuracy and age only (no stop: metres 0), for `Reach.best` on where you are. */
    fun anywhere(heard: List<Heard>, now: Double): List<FixIn> = heard.map { FixIn(0.0, acc(it), maxOf(0.0, now - it.t)) }

    /** The core's best fix (`Reach.best`) among the heard ones, by accuracy and age only; null: none good enough. */
    fun best(heard: List<Heard>, now: Double): Heard? = Reach.best(anywhere(heard, now))?.let { heard[it.index] }

    /**
     * Moving toward `stop`: of the fixes `Reach.best` could read (rough or better), the newest is [TOWARD_M] closer than
     * the oldest one at most [TOWARD_S] before it (none that close: the one just before it).
     */
    fun toward(heard: List<Heard>, stop: GeoPoint?, now: Double): Boolean {
        if (stop == null) return false
        val ok = heard.filter { acc(it) <= Reach.ROUGH_ACC && now - it.t <= Reach.ROUGH_AGE }.sortedBy { it.t }
        if (ok.size < 2) return false
        val newest = ok.last()
        val from = ok.dropLast(1).firstOrNull { newest.t - it.t <= TOWARD_S } ?: ok[ok.size - 2]
        return Geo.metres(from.p, stop) - Geo.metres(newest.p, stop) >= TOWARD_M
    }

    /**
     * The docked first ride's departure at its stop, as the core's times (SPEC 4.2): its own trip as the watching (or the
     * core's `want`) last asked it (Transitous; live with the answer's time as its `asOf`, else the timetable), OVapi's
     * trip updates with the feed's own `asOf` (the core ages it: live, then `lastLive`, then gone; dock-6), (travel S8b,
     * dock-5) a train's row on NS's board with the board's own fetch time (`TC.Feeds.nsMerge`), and the plan.
     */
    fun times(t: DoorTrip, l: DockFresh.Live?): List<TimeIn> {
        val f = t.first
        val out = mutableListOf<TimeIn>()
        fun add(at: Double?, feed: Feed, asOf: Double?, origin: Origin) {
            if (at == null || !at.isFinite()) return
            out += TimeIn(owner = f.tripId, callIndex = null, stopKey = f.fromId, at = at, scheduled = f.scheduledDeparture,
                kind = TimeKind.DEP, source = feed, asOf = asOf, origin = origin)
        }
        l?.seen?.let { s -> add(s.departure, Feed.TRANSITOUS, if (s.live) l.seenAt else null, Origin.FETCHED) }
        l?.fed?.let { add(it, Feed.OVAPI, l.fedAt, Origin.FETCHED) }
        l?.ns?.let { b -> nl.haltewekker.travelcore.Feeds.nsMerge(f.tripId, f.fromId, b).first.takeIf { it.at?.isFinite() == true }?.let { out += it } }
        add(f.departure, Feed.PLAN, null, Origin.PLANNED)
        return out
    }

    /** (travel S8b, INV-34) The docked trip's door end as the core says it (`frame.fed.destAt`: moved by the first ride's
     *  fed lateness when the rest still fits, else the plan's), only while the core's dock is this trip; else the plan's. */
    fun end(t: DoorTrip, f: DockFrame?, fed: nl.haltewekker.travelcore.FedFrame?): Double =
        if (fed != null && f?.tripKey == TripKeys.of(t)) fed.destAt.toDouble() else t.end

    /** (travel S8b, dock-5) Where a docked train leaves from: NS's live platform when its board gave one, else the plan's. */
    fun platform(t: DoorTrip, l: DockFresh.Live?): String? = l?.nsPlatform?.takeIf { t.first.isTrain } ?: t.first.platform

    /** Cancelled at your stop: by the answer it came with, or the watching's own. */
    fun cancelled(t: DoorTrip, l: DockFresh.Live?): Boolean = WatchedRide.cancelled(t, l)

    /**
     * The docked trip as the core says it (`frame.dock`, its S6a part). `core` false: the frame has no word on this trip
     * yet (before its first look, or the core failed), so the dock degrades (SPEC 2.5) to the plain watch: never at the
     * stop, never late or gone, no ask, the planned (or last heard) departure.
     */
    data class View(val state: TripDock.State, val departure: Double, val late: Boolean, val cancelled: Boolean, val atStop: Boolean,
                    val ask: BoardAsk.Prompt, val primary: DockLine.Primary, val needsLocation: Boolean, val ringTarget: Double,
                    val metres: Double?, val next: String?, val core: Boolean, val fast: Boolean = false,
                    val boarding: nl.haltewekker.travelcore.BoardingVehicle? = null, val leaveAt: Double = departure,
                    val leaveWords: String = "")

    /** How the dock bar says "may be late": not at all, on the way to the stop, or at it. */
    enum class Late { NONE, ON_THE_WAY, AT_STOP }

    /**
     * (S6a fix) The core's "may be late" in the dock bar's words: "Bus 5 due · may be late" either way, "At <stop> ·
     * home <time> · else <time>" only at the stop (the core's at-stop); on the way the walk's words ("Leave now · …").
     */
    fun lateWords(v: View): Late = when {
        !v.late || v.state == TripDock.State.RIDING -> Late.NONE
        v.atStop && v.state == TripDock.State.AT_STOP -> Late.AT_STOP
        else -> Late.ON_THE_WAY
    }

    fun view(t: DoorTrip, planned: Boolean, f: DockFrame?, riding: Boolean, ended: Boolean, now: Double, departure: Double, canWalk: Boolean): View {
        val mine = f?.takeIf { it.tripKey == TripKeys.of(t) && it.primary != null }
        if (mine == null) {
            val s = if (planned) TripDock.State.PICKED else TripDock.state(TripDock.Input(docked = true, leave = t.start, departure = departure,
                now = now, seen = false, riding = riding, ended = ended, atStop = false, late = false))
                .let { if (it == TripDock.State.GONE) TripDock.State.WATCHING else it }     // gone only by the core's Reach (INV-25)
            val p =DockLine.primary(s, BoardAsk.Prompt.NONE, canWalk, hasNext = false, planned = planned)
            return View(s, departure, false, false, false, BoardAsk.Prompt.NONE, p, false, if (s == TripDock.State.AT_STOP) departure else t.start,
                null, null, false, leaveAt = t.start, leaveWords = leaveWords(t.start, now))
        }
        val needs = mine.state == Dock.NEEDS_LOCATION
        val s = when {
            riding -> TripDock.State.RIDING
            needs -> TripDock.State.WATCHING
            // (S6a fix) "may be late" is at the stop only with the core's at-stop: on the way it is watching (Walk to)
            else -> Dock.shown(mine.state, mine.atStop == true) ?: TripDock.State.WATCHING
        }
        return View(state = s, departure = mine.departure?.at?.toDouble() ?: departure, late = mine.state == Dock.MAY_BE_LATE,
            cancelled = mine.verdict == Reach.CANCELLED, atStop = mine.atStop == true,
            ask = BoardAsk.Prompt.entries.firstOrNull { it.key == mine.ask } ?: BoardAsk.Prompt.NONE,
            primary = DockLine.Primary.entries.firstOrNull { it.key == mine.primary } ?: DockLine.Primary.NONE, needsLocation = needs,
            ringTarget = mine.ring?.target?.toDouble() ?: t.start, metres = mine.metres?.toDouble(), next = mine.next, core = true,
            fast = mine.state == Dock.MOVING, boarding = mine.boardingVehicle,
            // (travel S7, carried over from S6b, INV-27) the core's one leave time, counted at the bar's own ticking `now`
            // (as the home card and the widget): the frame's words are of the frame's t, up to one dock event old
            leaveAt = mine.leaveAt?.toDouble() ?: t.start, leaveWords = leaveWords(mine.leaveAt?.toDouble() ?: t.start, now))
    }

    /**
     * (travel S6b, SPEC 4.12, INV-27) The leave clock's words (`TripDock.leaveWords`: "Leave now", "Leave in 4 min",
     * "Leave at 16:40") of one leave time: the core's `leaveWords` while it docks the trip, else these of the plan's start.
     */
    fun leaveWords(leaveAt: Double, now: Double): String = TripDock.leaveWords(leaveAt, now, nl.haltewekker.ui.Fmt.time(leaveAt))

    /**
     * (travel S6b, SPEC 4.12, INV-27, plan-14) The docked trip's one leave clock for another surface showing the same trip
     * (the home card): the core's `leaveAt` and its words when `f` docks `t` (same TripKey), else null.
     */
    fun leave(t: DoorTrip, f: DockFrame?): Pair<Double, String>? {
        val mine = f?.takeIf { it.tripKey == TripKeys.of(t) } ?: return null
        val at = mine.leaveAt ?: return null
        return at.toDouble() to (mine.leaveWords ?: "")
    }

    /**
     * (travel S6b, SPEC 4.7) The walk inputs of the core's leave clock (the dock look's `walk`): your learned walking speed
     * and how many walks it is from, and the planner's pace (asked at your speed when there is one).
     */
    fun walkIn(b: HabitBook): nl.haltewekker.travelcore.WalkIn =
        nl.haltewekker.travelcore.WalkIn(Habits.walkSpeed(b), b.walks.size, Habits.pedestrianSpeed(b) ?: Habits.PLANNER_WALK)

    /**
     * (S6b fix, INV-27) The walk line under the docked trip on another surface (the home card): the walk minutes and the
     * spare from the core's own reading (`Reach.shown` over the frame's metres and the same walk inputs, as Time to go
     * says them), when to leave by the core's `leaveAt` counted at that surface's `now`. Null when `f` does not dock `t`.
     */
    fun walkLine(t: DoorTrip, f: DockFrame?, b: HabitBook, now: Double): String? {
        val mine = f?.takeIf { it.tripKey == TripKeys.of(t) } ?: return null
        val at = mine.leaveAt ?: return null
        if (t.first.walkBefore <= 0) return null
        return WalkWords.lineAt(Reach.shown(t.first.walkBefore, mine.metres, walkIn(b)), now, at.toDouble())
    }
}
