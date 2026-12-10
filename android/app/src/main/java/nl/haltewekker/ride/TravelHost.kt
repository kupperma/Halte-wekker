package nl.haltewekker.ride

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import nl.haltewekker.BuildConfig
import nl.haltewekker.logs.FieldLog
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.Frame
import nl.haltewekker.travelcore.LogKind
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import java.util.TimeZone

/**
 * (travel S1a, SPEC 3.2) The one owner of the travel core's state on the phone. The app's existing objects send it
 * what they already know ([send]); it runs the pure reducer (`TC.step`), keeps the frame the screens will read, writes
 * the core's log lines to the field log and hands back the other effects, which the sender runs through its own
 * existing code (S1a: `stopWatching`, run by `RideService` with its own stop and notice). It never decides anything
 * itself. A violated invariant is already repaired by the core (SPEC 2.5) and logged once; a debug build stops on it
 * (on the main thread, so no sender's catch hides it).
 * The iOS twin is `TravelHost.swift`.
 */
object TravelHost {
    private val state = State()
    private val _frame = MutableStateFlow(Frame(0, null))
    val frame: StateFlow<Frame> = _frame

    /** Runs one event: the frame is published, `log` lines go to the field log, the other effects come back. */
    @Synchronized
    fun send(e: Event): List<Effect> {
        val r = TC.step(state, e)
        if (_frame.value != r.frame) _frame.value = r.frame
        val out = mutableListOf<Effect>()
        for (x in r.effects) when (x) {
            is Effect.Log -> if (x.kind == LogKind.MATCH) FieldLog.match(x.line) else FieldLog.ride(x.line)
            else -> out += x
        }
        if (BuildConfig.DEBUG) r.violations.firstOrNull()?.let(::fail)
        return out
    }

    /**
     * A debug build stops on a violated invariant (SPEC 2.5 `check`), loudly: thrown on the main thread, not here, where
     * the sender's own loop (`watchLook`) would catch it and quietly skip the rest of its look. The repaired effects and
     * the `ride guard ·` line are already out, as in release.
     */
    private fun fail(v: nl.haltewekker.travelcore.Violation) {
        android.os.Handler(android.os.Looper.getMainLooper()).post { check(false) { "travel core: ${v.inv} ${v.key} · ${v.detail}" } }
    }

    /** The phone's offset from UTC at `t` (epoch s), for the core's clock text. */
    fun tz(t: Double): Int = TimeZone.getDefault().getOffset((t * 1000).toLong()) / 1000
}
