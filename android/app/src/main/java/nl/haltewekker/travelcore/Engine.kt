package nl.haltewekker.travelcore

import nl.haltewekker.ride.RideEta

/**
 * The travel core's one entry (SPEC 3.3, iOS `TC.step`): `step(s, e)` mutates `s` and returns the frame, the effects
 * for the host to run and the invariants it repaired. Deterministic: the same state and event give the same result; no
 * clock, no I/O, no randomness (SPEC 2.3, checked by `TravelPurityTest`). Grows per step: S1a has the watching, S1b the ride.
 * S2a: the start gate before boarding (`look`, `startResult`, `user` pick; `startRide`, `ask`; `frame.start`, INV-09/10/38).
 * S2b: the in-ride places, the boarding vehicle (INV-11) and the by-hand starts (`user` hand, INV-12).
 * S3a: the next ride at the change (`change`, TCChange) and the one trip end (TCTrip): `frame.change`, `frame.trip`,
 * INV-13/14/36, made again on every ride, clock and change event.
 * S5: TCKeys (Keys.kt): the docked trip by its TripKey (`dock`, `restore` and the S5 `user` members; `frame.dock`,
 * `frame.itinerary`; the `want` and `memo` effects; INV-22, 23, 24, 37), after the earlier modules on every event.
 * S6a: TCDock (Dock.kt): the dock event's `look`, one dock state machine on `frame.dock` (made again on every event from
 * the last look, aged to the event's t, and the start gate's frame), its `ride dock ·` lines and INV-25, 26, 28.
 * S7: TCItinerary (Itinerary.kt): every route rebuild is an `edit` event (versioned, `frame.itinerary` legs and meant,
 * the `edit`/`offer` effects, INV-29..32); an edit runs as an empty user step after it, and a change snapshot of an
 * older version is dropped the same way (INV-29). INV-29 (offer) and INV-30 close every step, before the memo.
 * S8a: TCPlan (Plan.kt): the `plan` event (Plan's question and answer) into the plan memory, then an empty user step;
 * `frame.plan` made again on every step from it at the step's t, INV-33 last. A restore drops it (never kept).
 * S8b: TCFeed (Feed.kt): INV-35 on the dock's departure, `frame.fed` from the docked snapshot and INV-34, after S8a.
 */
object TC {
    fun step(s: State, e: Event): Step = Feeds.tail(s, Plan.tail(s, e, step7(s, e)))

    /** Every event up to S7; S8a's `plan` event runs as an empty user step after it is taken into the plan memory. */
    private fun step7(s: State, e: Event): Step {
        if (e is Event.Plan) {
            Plan.take(s.plan, e.i, s.dock.tz)
            return Itinerary.tail(s, e, step6(s, Event.User(UserIn(t = e.i.t))), emptyList(), emptyList())
        }
        if (e is Event.Edit) {
            val (eff, vs) = Itinerary.step(s, e.i)
            return Itinerary.tail(s, e, step6(s, Event.User(UserIn(t = e.i.t))), eff, vs)
        }
        if (e is Event.Change) Itinerary.stale(s.dock, e.i)?.let { v ->
            val eff = Itinerary.guard(s, v)
            return Itinerary.tail(s, e, step6(s, Event.User(UserIn(t = e.t))), eff, listOf(v))
        }
        return Itinerary.tail(s, e, step6(s, e), emptyList(), emptyList())
    }

    /** Every event up to S6b (the S7 edit and a stale change run as an empty user step here). */
    private fun step6(s: State, e: Event): Step {
        val t = timeOf(e)
        val m = s.dock
        // S6b fix: told forgets the notice ids of rides that left more than a day ago (never on a restore)
        if (e !is Event.Restore) Keys.pruneTold(m, t)
        // the S5 part before this step (at this step's t), and the docked identity INV-23's repair keeps
        val prev = Keys.frame(m, t, s.start.frame)?.let { Keys.Part(it, Keys.itinerary(m)) }
        val before = Triple(m.key, m.snap, m.planned)
        // S6a: the at-stop bit before this step (none after a restore or a new docked key)
        val bit = m.atStop
        val base = if (e is Event.Dock || e is Event.Restore || (e is Event.User && e.i.s5)) s5(s, e, t) else core(s, e)
        val bitBefore = bit && e !is Event.Restore && m.key == before.first
        return Keys.after(s, e, t, prev, before, base.frame, base.effects, base.violations, bitBefore)
    }

    private fun timeOf(e: Event): Double = when (e) {
        is Event.Watch -> e.i.t
        is Event.Clock -> e.t
        is Event.Ride -> e.i.t
        is Event.Look -> e.i.t
        is Event.StartResult -> e.i.t
        is Event.User -> e.i.t
        is Event.Change -> e.t
        is Event.Dock -> e.i.t
        is Event.Restore -> e.i.t
        is Event.Edit -> e.i.t
        is Event.Plan -> e.i.t
    }

    /** S5: an answer, a restore or a plan tap touches the dock memory only; the rest of the frame is as it was. */
    private fun s5(s: State, e: Event, t: Double): Step {
        val effects = when (e) {
            is Event.User -> Keys.user(s.dock, e.i, t)
            is Event.Dock -> Keys.dock(s.dock, e.i)
            is Event.Restore -> Keys.restore(s.dock, s.once, e.i)
            else -> emptyList()
        }
        return Step(Frame(Num.round(t), s.watch.last?.let(Watch::frame), s.ride.frame, s.start.frame, s.change.frame, s.trip.frame), effects, emptyList())
    }

    private fun core(s: State, e: Event): Step {
        val t: Double
        val effects = mutableListOf<Effect>()
        // S4: the passed index kept before this step (INV-19)
        val prevKey = s.ride.along.key
        val prevPassed = s.ride.along.passed
        when (e) {
            is Event.Watch -> { t = e.i.t; effects += Watch.look(s.watch, e.i) }
            // S1a: a clock tick moves the frame's time. Every time rule of S1a needs a fresh look (the verdict and hold are
            // the host's for that look's time), so the stop comes at the first look with t past its threshold. S1b: the
            // ride's frame is made again from its last snapshot at this t (ages grow; no new sample).
            is Event.Clock -> {
                t = e.t
                s.ride.last?.let { ride(s, it.copy(t = e.t), false, effects) }
            }
            // S1b: a full snapshot of the leg (SPEC 4.3); S1u: then rule 13, the way on adopted (U3)
            is Event.Ride -> {
                t = e.i.t
                s.ride.last = e.i
                ride(s, e.i, true, effects)
                effects += Ride.adopt(s.ride, s.once, e.i)
            }
            // S2a: one matcher look through the start gate; the host's answer to a startRide; a pick
            is Event.Look -> { t = e.i.t; effects += Start.look(s.start, s.once, e.i).second }
            is Event.StartResult -> { t = e.i.t; effects += Start.result(s.start, s.once, e.i) }
            is Event.User -> { t = e.i.t; e.i.pick?.let { effects += Start.pick(s.start, s.once, it) } }
            // S3a: the host's change snapshot (Android: every tick); the frame is made below
            is Event.Change -> { t = e.t; s.change.last = e.i }
            is Event.Dock, is Event.Restore -> throw IllegalArgumentException("S5 events run in s5")
            is Event.Edit -> throw IllegalArgumentException("S7 edits run in Itinerary.step")
            is Event.Plan -> throw IllegalArgumentException("S8a plan events run as an empty user step")
        }
        // S2b rule 8: a by-hand start (INV-12 checked on its step)
        var hand: Pair<HandIn, Boolean>? = null
        if (e is Event.User && e.i.pick == null) e.i.hand?.let { h ->
            val (_, out, asked) = Start.hand(s.start, s.once, h)
            effects += out
            hand = h to asked
        }
        val frame = Frame(Num.round(t), s.watch.last?.let(Watch::frame), s.ride.frame, s.start.frame)
        // the start invariants on a look's step (with that look); the others on the watching's and the ride's events
        val gate = e is Event.Look || e is Event.StartResult || e is Event.User
        val h = hand
        val checked = if (e is Event.Look) Inv.checkStart(frame, effects, e.i)
        else if (h != null) Inv.checkHand(frame, effects, h.first, h.second)
        else if (gate || e is Event.Change) Inv.Checked(frame, effects, emptyList())
        else Inv.check(frame, effects, s.ride.used, vehicle = s.ride.last?.vehicle).let { c ->
            if (e is Event.Ride || e is Event.Clock) along(s, c, t, prevKey, prevPassed) else c
        }
        val guards = checked.violations.mapNotNull { v ->
            if (!s.once.add("guard|${v.inv}|${v.key}")) null
            else {
                val label = if (v.inv == "INV-05") s.watch.last?.line ?: v.key
                else if (v.inv == "INV-12") Log.label(h?.first?.line ?: "", v.key)
                else if (v.inv in Inv.START) {
                    if (v.key.isEmpty()) "gate" else Log.label(s.start.last?.candidates?.firstOrNull { it.key == v.key }?.line ?: "", v.key)
                }
                else s.ride.frame?.let { Log.label(it.vehicle.line, it.vehicle.key) } ?: v.key
                Effect.Log(LogKind.RIDE, Log.guard(v.inv, label, v.detail, Inv.repairWords(v.inv)))
            }
        }
        if (!gate) checked.frame.ride?.let { s.ride.frame = it }
        if (e is Event.Look && checked.violations.isNotEmpty()) Inv.repairMemory(s.start, checked.violations, checked.frame.start)
        if (h != null && checked.violations.isNotEmpty()) {
            // INV-12's repair: the far-start ask is made (remembered as asked); the start never was
            s.start.frame = checked.frame.start
            s.start.farAsked += h.first.key
            if (s.start.started == h.first.key) s.start.started = null
            if (s.start.picked == h.first.key) s.start.picked = null
        }
        // S3a: the change and the trip end, from the step's (repaired) ride frame, then INV-13, 14, 36
        val s3a = mutableListOf<Effect>()
        val viol = checked.violations.toMutableList()
        if (e is Event.Clock || e is Event.Ride || e is Event.Change) {
            val ride = checked.frame.ride
            // the ride ended (or none runs): the change, its log memory, its hold and the outcomes told go with it, so a
            // later trip in the same process gets its own outcome for a leg number an earlier trip used (as iOS)
            if (e is Event.Ride && ride == null) { s.change.last = null; s.change.logged.clear(); s.change.hold = null; s.change.outcomes.clear() }
            var cIn = s.change.last?.takeIf { !it.isLastLeg }
            // S3b: once leg k+1 is under way, its outcome once (change-22), then the change is over (no stale call on
            // the new leg's first step, carried over from S3a)
            if (cIn != null && Change.legStarted(ride?.legNo, ride?.vehicle?.how, cIn)) {
                val toLeg = cIn.nextLeg + 1
                if (toLeg !in s.change.outcomes) {
                    // S5 (carried over, LOW c): a ride outside the planned one and the options stands in by its own board call
                    val (o, bk) = Change.outcome(t, cIn, ride?.vehicle?.key, ride?.vehicle?.how, Change.boardOf(ride, s.ride.last))
                    s.change.outcomes[toLeg] = o
                    if (o != null) {
                        s3a += Effect.Outcome(toLeg, o, cIn.planned.key, bk)
                        s3a += Effect.Log(LogKind.RIDE, Change.outcomeLog(o, cIn))
                    }
                }
                s.change.last = null
                s.change.hold = null
                cIn = null
            }
            val called = Change.called(t, cIn, ride?.legNo, ride?.notCalling ?: false, ride?.arrival?.source == Source.LIVE,
                s.change.hold, useHold = true)
            s.change.hold = if (cIn != null) called.hold else null
            val cf = called.frame
            for (l in Change.log(s.change, cf)) s3a += Effect.Log(LogKind.RIDE, l)
            val tripIn = if (ride != null) s.ride.last?.tripIn else null
            val tf = if (ride != null && tripIn != null) Trip.frame(t, ride.legNo, ride.legCount, ride.arrival, tripIn, cf) else null
            val c3 = Inv.checkS3a(checked.frame.copy(change = cf, trip = tf))
            for (v in c3.violations) {
                viol += v
                if (s.once.add("guard|${v.inv}|${v.key}")) {
                    val label = ride?.let { Log.label(it.vehicle.line, it.vehicle.key) } ?: v.key
                    s3a += Effect.Log(LogKind.RIDE, Log.guard(v.inv, label, v.detail, Inv.repairWords(v.inv)))
                }
            }
            s.change.frame = c3.frame.change
            s.trip.frame = c3.frame.trip
        }
        val out = checked.frame.copy(change = s.change.frame, trip = s.trip.frame)
        return Step(out, checked.effects + guards + s3a, viol)
    }

    /**
     * S4: INV-19, 20, 21 on the ride frame after the S1c ones (TCAlong, SPEC 4.10); their repairs on the frame, the
     * Trust's samples (INV-20) and the kept passed index (INV-19); the violations join the step's (guards logged once).
     */
    private fun along(s: State, c: Inv.Checked, t: Double, prevKey: String?, prevPassed: Int?): Inv.Checked {
        val r = c.frame.ride ?: return c
        val m = s.ride
        val isTrain = r.vehicle.kind == "train"
        val samples = m.samples.map { Along.Sample(it.t, it.remaining) }
        val a = Along.check(r, prevKey, prevPassed, samples, isTrain, m.cross, m.late.lateness(emptyList(), t))
        if (a.violations.isEmpty()) return c
        if (a.violations.any { it.inv == "INV-20" }) {
            m.samples.clear()
            m.samples += a.samples.map { RideEta.Sample(it.t, it.m) }
        }
        // S4 fix: INV-19's repair is kept under the same keep rule as the rows (a time pass shown is not kept)
        if (a.violations.any { it.inv == "INV-19" }) a.ride.along?.let { Along.keepPassed(m.along, it.passed, it.by, null) }
        return c.copy(frame = c.frame.copy(ride = a.ride), violations = c.violations + a.violations)
    }

    private fun ride(s: State, i: RideIn, fresh: Boolean, effects: MutableList<Effect>) {
        for (l in Ride.step(s.ride, s.once, i, fresh).logs) effects += Effect.Log(LogKind.RIDE, l)
    }
}

/** Owned by exactly one caller: the platform's `TravelHost`, or a test (SPEC 2.3). Later steps add their memories. */
class State {
    val watch = WatchMemory()
    /** S1b: the last ride snapshot and frame, and the frame's own Trust, Late and samples per key. */
    val ride = RideMemory()
    /** S2a: the start gate's run of looks, its open ask, what was started or refused. */
    val start = StartMemory()
    /** S3a: the last change snapshot, its frame and log memory; the trip end's frame. */
    val change = ChangeMemory()
    val trip = TripMemory()
    /** S5: the docked trip by its TripKey, the remind key, the itinerary version, the Plan taps and the last memo. */
    val dock = DockMemory()
    /** S8a: Plan's last question and answer (never kept over a relaunch). */
    val plan = PlanMemory()
    /** Once-per-key logs and repaired violations (`guard|<INV>|<key>`). */
    val once = mutableSetOf<String>()
}

sealed interface Event {
    /** S1a: one look of the watching (SPEC 3.4: `RideService.watchLook`, every pass). */
    data class Watch(val i: WatchIn) : Event
    /** S1a: whatever the existing loops deliver (SPEC 3.5); no new timers. `tz`: seconds east of UTC. */
    data class Clock(val t: Double, val tz: Int) : Event
    /** S1b: a full snapshot of the leg (SPEC 3.4: `RideService.sendTravel`). */
    data class Ride(val i: RideIn) : Event
    /** S2a: one matcher look before boarding, at each start site (SPEC 3.7, 4.6). */
    data class Look(val i: LookIn) : Event
    /** S2a: what the host's start path did with a `startRide`. */
    data class StartResult(val i: StartResultIn) : Event
    /** S2a: what you did on a screen (the answer to "Which one?"); S2b a by-hand start from a row. */
    data class User(val i: UserIn) : Event
    /** S3a: the change snapshot at t (SPEC 3.4: Android `RideService` on every tick, outside the trip-fetch gate). */
    data class Change(val t: Double, val i: ChangeIn) : Event
    /** S5: one plan or dock answer (Plan, the chosen page, the dock's own refresh, Home's card). */
    data class Dock(val i: DockIn) : Event
    /** S5 relaunch (SPEC 3.8): on launch, before any other event, with the last stored memo. */
    data class Restore(val i: RestoreIn) : Event
    /** S7: one route rebuild (take, stay on, better stop, switch, ...) through TCItinerary.apply (SPEC 4.13). */
    data class Edit(val i: EditIn) : Event
    /** S8a: Plan's question and the planner's answer, a failed ask, a re-read or Plan closed (SPEC 4.14). */
    data class Plan(val i: PlanIn) : Event
}

data class Step(val frame: Frame, val effects: List<Effect>, val violations: List<Violation>)

enum class LogKind(val key: String) { RIDE("ride"), MATCH("match") }

sealed interface Effect {
    /** A field-log line of `kind` (`FieldLog.ride`/`FieldLog.match`), exported as today. */
    data class Log(val kind: LogKind, val line: String) : Effect
    /** S1a: stop watching through the host's existing stop path (Android `stopWatch(why)` + `Notifications.news`). */
    data class StopWatching(val why: String) : Effect

    /**
     * S1u (U3): take the way on at `stopKey` (the vehicle's call `callIndex`) through the host's existing way-on edit
     * (Android `takeBetterStop`, iOS the OwnCalls reroute); that moves the wake target. `legNo` is 0-based.
     */
    data class AdoptWayOn(val id: String, val legNo: Int, val vehicleKey: String, val stopKey: String, val name: String, val callIndex: Int) : Effect

    /** S1u (S6b adds the dock's): a notice for the host to post once (`kind`: `wayOn`). */
    data class Notice(val id: String, val kind: String, val title: String, val body: String) : Effect

    /**
     * S2a: start the ride on `vehicleKey` through the host's existing start path (Android `RideService.startOn`); it may
     * refuse "a long way round" only with `allowLongWayRefusal` (SPEC 4.6 rule 6) and says what it did (`startResult`).
     */
    data class StartRide(val vehicleKey: String, val why: String, val allowLongWayRefusal: Boolean) : Effect

    /** S2a: "Which one?"; a loud one is also a heads-up through `Notifications.news` (never the alarm). */
    data class Ask(val ask: AskIn) : Effect

    /**
     * S3b (change-22, logs-11): leg `toLeg` (1-based) started; `outcome` made, tookAnother or missed. The host records
     * `ChangeOdds` / `HabitStore.recordChange` only for made and missed, never for tookAnother.
     */
    data class Outcome(val toLeg: Int, val outcome: String, val plannedKey: String, val boardedKey: String?) : Effect

    /** S5: the docked trip was not in an answer: ask for its own trip answer (`what` tripAnswer) through the existing limiter. */
    data class Want(val what: String, val rideKey: String) : Effect

    /** S5: the memo changed; the host stores it (SPEC 3.8) and nothing else writes it. */
    data class Memo(val memo: KeptMemo) : Effect

    /**
     * S7: the edit `what` was applied as itinerary version `version` (`by` user or engine); the host runs its existing
     * rewrite of trip.rides (U9) only on this effect, and sends the new Ride and Change snapshots in the same pass.
     */
    data class Edit(val what: String, val version: Int, val by: String) : Effect

    /** S7: offer the edit `what` (on version `version`) with "Do this"; the host shows the card only on this effect. */
    data class Offer(val what: String, val version: Int) : Effect
}

data class Violation(val inv: String, val key: String, val detail: String)

/**
 * The only screen input (SPEC 3.3). Whole seconds. S1a: the time and the watching; S1b: the ride (null unless one runs);
 * S2a: the start gate's last decision (null before the first look). S3a: the next ride at the change and the trip end.
 * S5: the docked trip by key and the itinerary (null while the dock memory holds nothing). S8a: Plan's rows (null
 * while no plan is held). S8b: the docked trip's fed door end (`fed`, INV-34; null without a dock departure or an end).
 */
data class Frame(val t: Long, val watch: WatchFrame?, val ride: RideFrame? = null, val start: StartFrame? = null,
                 val change: ChangeFrame? = null, val trip: TripFrame? = null, val dock: DockFrame? = null, val itinerary: ItinFrame? = null,
                 val plan: PlanFrame? = null, val fed: FedFrame? = null)
