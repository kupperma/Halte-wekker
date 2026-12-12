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
 */
object TC {
    fun step(s: State, e: Event): Step {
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
                    val (o, bk) = Change.outcome(t, cIn, ride?.vehicle?.key, ride?.vehicle?.how)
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
}

data class Violation(val inv: String, val key: String, val detail: String)

/**
 * The only screen input (SPEC 3.3). Whole seconds. S1a: the time and the watching; S1b: the ride (null unless one runs);
 * S2a: the start gate's last decision (null before the first look). S3a: the next ride at the change and the trip end.
 */
data class Frame(val t: Long, val watch: WatchFrame?, val ride: RideFrame? = null, val start: StartFrame? = null,
                 val change: ChangeFrame? = null, val trip: TripFrame? = null)
