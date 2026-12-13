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
 * (S1b review) The core sits on the alarm's paths (a ring, a leg's end): an error in it, or in the glue around it
 * ([guard]), never stops the sender. It degrades (SPEC 2.5): nothing of the core is shown (the frame is emptied, the
 * state starts again from the next event), no effect runs (so the watching goes on), and it is logged once per kind.
 * The iOS twin is `TravelHost.swift`.
 */
object TravelHost {
    private var state = State()
    private val _frame = MutableStateFlow(Frame(0, null))
    val frame: StateFlow<Frame> = _frame
    private val failed = mutableSetOf<String>()
    /** (travel S5) The app's context, for the Memo's store; set by [restore] (the process's first thing, `App.onCreate`). */
    @Volatile private var app: android.content.Context? = null
    private var restored = false

    /** (travel S6a) The app's context once [restore] ran (for the dock's look, `DockFeed`); null before. */
    val appContext: android.content.Context? get() = app

    /**
     * (travel S5, SPEC 3.4, 3.8) Once per process, before any other event (`App.onCreate`, and `RideService.onStartCommand`
     * for a service the system brings back): the Memo kept from the last run goes back into the core (`restore`): the
     * docked trip's key and snapshot, the itinerary's version, the notices told. None kept: nothing to restore.
     */
    fun restore(context: android.content.Context) {
        synchronized(this) {
            if (restored) return
            restored = true
            app = context.applicationContext
        }
        val m = guard("restore") { TravelMemoStore.load(context) } ?: return
        val now = nl.haltewekker.core.Iso.now()
        send(Event.Restore(nl.haltewekker.travelcore.RestoreIn(now, m, tz(now))))
    }

    /**
     * Runs one event: the frame is published, `log` lines go to the field log, (S5) the Memo to `TravelMemoStore`; the
     * other effects come back. (travel S6a, SPEC 3.4) A `want` (the docked trip's own trip answer, when an answer came
     * without it) is run here (`DockFeed.want`: its own trip through `Transit.trip`'s limiter and cache, at most once a
     * minute by the core's own rule), so the dock keeps its times without a new loop (SPEC 3.5).
     * (travel S6b, SPEC 4.12, dock-16, INV-27) The dock's notices (Time to go and the others) are posted by
     * `RideService.tell`, whichever event emitted them (the watching's clock and fixes, with the phone locked, or the
     * dock's redraw): each once, as the core marks it told. The widget's docked entry follows the frame (`DockWidget`).
     */
    fun send(e: Event): List<Effect> = run(e) ?: emptyList()

    /**
     * (travel S7, SPEC 4.13, U9) One route rebuild through the core (`edit`): its effects, or null when the core failed
     * (SPEC 2.5: the host then rebuilds as main did, so a broken core never loses a rebuild). The host runs its existing
     * write of `trip.rides` only on the `edit` effect ([TravelEdits.runs]) and shows an offer only on the `offer` effect.
     */
    fun edit(i: nl.haltewekker.travelcore.EditIn): List<Effect>? = run(Event.Edit(i))

    @Synchronized
    private fun run(e: Event): List<Effect>? {
        val r = try { TC.step(state, e) } catch (x: Exception) {
            state = State()
            _frame.value = Frame(_frame.value.t, null, null)
            note("step", x)
            return null
        }
        if (_frame.value != r.frame) _frame.value = r.frame
        val o = TravelRoute.split(r.effects)
        for (l in o.logs) if (l.kind == LogKind.MATCH) FieldLog.match(l.line) else FieldLog.ride(l.line)
        o.memo?.let(::keep)
        for (w in o.wants) want(w)
        for (n in o.notices) tell(n)
        widget(r.frame)
        if (BuildConfig.DEBUG) r.violations.firstOrNull()?.let(::fail)
        return o.rest
    }

    /** (travel S6a) The core's `want`, run by the dock's own ask (`DockFeed.want`); never stops the sender. */
    private fun want(w: Effect.Want) {
        val c = app ?: return
        guard("want") { nl.haltewekker.ui.DockFeed.want(c, w) }
    }

    /** (travel S6b) A dock notice, posted by the service's runner (`RideService.tell`); never stops the sender. */
    private fun tell(n: Effect.Notice) {
        val c = app ?: return
        guard("notice") { RideService.tell(c, n) }
    }

    /** (travel S6b, SPEC 3.6) The widget's docked entry from the frame (`Project.widget`); never stops the sender. */
    private fun widget(f: Frame) {
        val c = app ?: return
        guard("widget") { nl.haltewekker.widget.DockWidget.keep(c, f) }
    }

    /**
     * (travel S5) The Memo to its store, on the main thread after this step (never inside a caller's own `RideStore`
     * write, which would then put its older copy back).
     */
    private fun keep(m: nl.haltewekker.travelcore.Memo) {
        val c = app ?: return
        try { android.os.Handler(android.os.Looper.getMainLooper()).post { guard("memo") { TravelMemoStore.save(c, m) } } } catch (x: Exception) { note("memo", x) }
    }

    /**
     * A debug build stops on a violated invariant (SPEC 2.5 `check`), loudly: thrown on the main thread, not here, where
     * the sender's own loop (`watchLook`) would catch it and quietly skip the rest of its look. The repaired effects and
     * the `ride guard ·` line are already out, as in release.
     */
    private fun fail(v: nl.haltewekker.travelcore.Violation) {
        android.os.Handler(android.os.Looper.getMainLooper()).post { check(false) { "travel core: ${v.inv} ${v.key} · ${v.detail}" } }
    }

    /**
     * Host glue for the core (a snapshot, a projection) that must never stop its caller: its value, or null when it
     * threw (logged once per kind). (S1b review)
     */
    fun <T> guard(what: String, block: () -> T): T? = try { block() } catch (x: Exception) { note(what, x); null }

    /** One `ride guard ·` line per place and kind of error; a debug build stops on it, as on a violated invariant. */
    @Synchronized
    private fun note(what: String, x: Exception) {
        if (failed.add("$what|${x.javaClass.name}")) FieldLog.ride("ride guard · core $what failed · ${x.javaClass.simpleName} · nothing of it shown")
        if (BuildConfig.DEBUG) android.os.Handler(android.os.Looper.getMainLooper()).post { throw IllegalStateException("travel core: $what", x) }
    }

    /**
     * (travel S2a, SPEC 3.7, A.3 point 4) The host functions that run the core's start effects, by file: every start
     * call tagged `// TC: effect …` lies inside one of them, and each takes the effects and is called only with what
     * [send] hands back (`LegacyDeciderTest.startsOnlyFromEffects` reads this list from the source). iOS:
     * `TravelHost.effectRunners`.
     */
    val EFFECT_RUNNERS: Map<String, List<String>> = mapOf("android/app/src/main/java/nl/haltewekker/ride/RideService.kt" to listOf("runGate", "runRegion", "runRide"))

    /** The phone's offset from UTC at `t` (epoch s), for the core's clock text. */
    fun tz(t: Double): Int = TimeZone.getDefault().getOffset((t * 1000).toLong()) / 1000
}
