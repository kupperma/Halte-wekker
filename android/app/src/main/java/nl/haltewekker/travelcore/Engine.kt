package nl.haltewekker.travelcore

/**
 * The travel core's one entry (SPEC 3.3, iOS `TC.step`): `step(s, e)` mutates `s` and returns the frame, the effects
 * for the host to run and the invariants it repaired. Deterministic: the same state and event give the same result; no
 * clock, no I/O, no randomness (SPEC 2.3, checked by `TravelPurityTest`). Grows per step: S1a has the watching.
 */
object TC {
    fun step(s: State, e: Event): Step {
        val t: Double
        val effects: List<Effect>
        when (e) {
            is Event.Watch -> { t = e.i.t; effects = Watch.look(s.watch, e.i) }
            // S1a: a clock tick moves the frame's time only. Every time rule of S1a needs a fresh look (the verdict and
            // hold are the host's for that look's time), so the stop comes at the first look with t past its threshold.
            is Event.Clock -> { t = e.t; effects = emptyList() }
        }
        val frame = Frame(Num.round(t), s.watch.last?.let(Watch::frame))
        val checked = Inv.check(frame, effects)
        val guards = checked.violations.mapNotNull { v ->
            if (!s.once.add("guard|${v.inv}|${v.key}")) null
            else Effect.Log(LogKind.RIDE, Log.guard(v.inv, s.watch.last?.line ?: v.key, v.detail, Inv.repairWords(v.inv)))
        }
        return Step(checked.frame, checked.effects + guards, checked.violations)
    }
}

/** Owned by exactly one caller: the platform's `TravelHost`, or a test (SPEC 2.3). Later steps add their memories. */
class State {
    val watch = WatchMemory()
    /** Once-per-key logs and repaired violations (`guard|<INV>|<key>`). */
    val once = mutableSetOf<String>()
}

sealed interface Event {
    /** S1a: one look of the watching (SPEC 3.4: `RideService.watchLook`, every pass). */
    data class Watch(val i: WatchIn) : Event
    /** S1a: whatever the existing loops deliver (SPEC 3.5); no new timers. `tz`: seconds east of UTC. */
    data class Clock(val t: Double, val tz: Int) : Event
}

data class Step(val frame: Frame, val effects: List<Effect>, val violations: List<Violation>)

enum class LogKind(val key: String) { RIDE("ride"), MATCH("match") }

sealed interface Effect {
    /** A field-log line of `kind` (`FieldLog.ride`/`FieldLog.match`), exported as today. */
    data class Log(val kind: LogKind, val line: String) : Effect
    /** S1a: stop watching through the host's existing stop path (Android `stopWatch(why)` + `Notifications.news`). */
    data class StopWatching(val why: String) : Effect
}

data class Violation(val inv: String, val key: String, val detail: String)

/** The only screen input (SPEC 3.3). Whole seconds. S1a: the time and the watching. */
data class Frame(val t: Long, val watch: WatchFrame?)
