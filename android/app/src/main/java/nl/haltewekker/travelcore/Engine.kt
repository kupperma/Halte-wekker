package nl.haltewekker.travelcore

/**
 * The travel core's one entry (SPEC 3.3, iOS `TC.step`): `step(s, e)` mutates `s` and returns the frame, the effects
 * for the host to run and the invariants it repaired. Deterministic: the same state and event give the same result; no
 * clock, no I/O, no randomness (SPEC 2.3, checked by `TravelPurityTest`). Grows per step: S1a has the watching, S1b the ride.
 */
object TC {
    fun step(s: State, e: Event): Step {
        val t: Double
        val effects = mutableListOf<Effect>()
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
        }
        val frame = Frame(Num.round(t), s.watch.last?.let(Watch::frame), s.ride.frame)
        val checked = Inv.check(frame, effects, s.ride.used, vehicle = s.ride.last?.vehicle)
        val guards = checked.violations.mapNotNull { v ->
            if (!s.once.add("guard|${v.inv}|${v.key}")) null
            else {
                val label = if (v.inv == "INV-05") s.watch.last?.line ?: v.key
                else s.ride.frame?.let { Log.label(it.vehicle.line, it.vehicle.key) } ?: v.key
                Effect.Log(LogKind.RIDE, Log.guard(v.inv, label, v.detail, Inv.repairWords(v.inv)))
            }
        }
        checked.frame.ride?.let { s.ride.frame = it }
        return Step(checked.frame, checked.effects + guards, checked.violations)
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
}

data class Violation(val inv: String, val key: String, val detail: String)

/** The only screen input (SPEC 3.3). Whole seconds. S1a: the time and the watching; S1b: the ride (null unless one runs). */
data class Frame(val t: Long, val watch: WatchFrame?, val ride: RideFrame? = null)
