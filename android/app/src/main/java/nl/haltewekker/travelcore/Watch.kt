package nl.haltewekker.travelcore

import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft
import kotlin.math.abs

/**
 * One look of the watching (SPEC 4.4), built by the host on every look: Android `WatchedRide.input`, iOS `GoWatch.input`.
 * - `idle`: the trip phase is idle and nothing is on board;
 * - `dockedKey`: `tripId|scheduledDeparture` of the CURRENT docked first ride (the watched way on Android);
 * - `line`: its log label, `line·last4` of its trip id;
 * - `anchor`: its expected departure, `DueLeft.departure` (the live time within an hour of the timetable, else the
 *   timetable); null with nothing docked;
 * - `verdict`, `hold`: `DockHold.verdict`/`DockHold.hold` on both platforms;
 * - `movedMax`: metres moved from where watching began; `deadline`: nothing else is wanted before it (iOS), else null.
 */
data class WatchIn(
    val t: Double,
    val tz: Int,
    val watching: Boolean,
    val idle: Boolean,
    val dockedKey: String?,
    val line: String,
    val anchor: Double?,
    val verdict: DueLeft.Verdict,
    val hold: DockHold.Why,
    val movedMax: Double,
    val deadline: Double?,
)

/**
 * The watching as the frame shows it (SPEC 3.3 `frame.watch`): the current docked ride, its anchor, verdict and hold,
 * and `mayStop`. `moved` (you moved [Watch.MOVED_ENOUGH] or more since it began) and `deadline` are here so INV-05 can be
 * checked on the frame alone (VECTORS-PLAN 3.5). Whole seconds.
 */
data class WatchFrame(
    val watching: Boolean,
    val idle: Boolean,
    val dockedKey: String?,
    val anchor: Long?,
    val verdict: DueLeft.Verdict,
    val hold: DockHold.Why,
    val moved: Boolean,
    val deadline: Long?,
    val mayStop: Boolean,
)

/** What the core keeps between looks of the watching (SPEC 3.3 `State.watch`). Not in the Memo: rebuilt on every look. */
class WatchMemory {
    /** The anchor of the first look of this watching (the legacy rule's clock: logged as "keeps watching" only). */
    var first: Double? = null
    /** The anchor last written in a `ride dock · clock` line (the first look's, without a line). */
    var logged: Double? = null
    /**
     * Docked keys already stopped on (one `stopWatching` per docked key) and already logged as kept, within one
     * watching: a look with watching off forgets them, so the same key watched again stops again.
     */
    val stopped = mutableSetOf<String?>()
    val kept = mutableSetOf<String?>()
    /** The last look, for the frame of a `clock` event. */
    var last: WatchIn? = null
}

/**
 * TCWatch (SPEC 4.4, iOS `TC.Watch`): watch life. Watching stops by itself only when the CURRENT docked ride has left
 * (verdict `left`, nothing holds it) 20 minutes ago, you stayed (moved < 300 m) and nothing else is wanted. The anchor is
 * the current docked ride's, recomputed on every look, so it follows every switch, Take next and Watch again (dock-6,
 * dock-7, dock-8). Vectors: docs/travel/tc-watch-vectors.json.
 */
object Watch {
    /** s: `GoPace.missedAfter` / `WaitWatch.MISSED_AFTER`. */
    const val MISSED_AFTER = 20 * 60.0
    /** m: `GoPace.movedEnough` / `WaitWatch.MOVED_ENOUGH`. */
    const val MOVED_ENOUGH = 300.0
    /** s: an anchor move this big (from the anchor last logged) gets a `ride dock · clock` line. */
    const val CLOCK_MOVE = 60.0
    const val GONE_WHY = "the trip you waited for has gone"

    /** SPEC 4.4: true only when all hold (watching and idle, left, no hold, 20 min after the anchor, moved < 300, no deadline ahead). */
    fun mayStop(w: WatchIn): Boolean {
        if (!w.watching || !w.idle) return false
        if (w.verdict != DueLeft.Verdict.LEFT || w.hold != DockHold.Why.NONE) return false
        val a = w.anchor ?: return false
        return stopsBy(a, w.deadline, w.movedMax, w.t)
    }

    /** The time, moved and deadline part (iOS `GoPace.autoStop(watched:deadline:movedMetres:now:)`). */
    fun stopsBy(anchor: Double, deadline: Double?, movedMax: Double, t: Double): Boolean {
        if (t - anchor < MISSED_AFTER) return false
        if (!(movedMax < MOVED_ENOUGH)) return false
        return deadline == null || t >= deadline
    }

    /** The anchor of a docked ride: `DueLeft.departure` (live within `DueLeft.MAX_LATE` of the timetable, else the timetable). */
    fun anchor(scheduled: Double, live: Double?): Double = DueLeft.departure(DueLeft.Input(scheduled, live, now = scheduled))

    /** What the old rule (the first anchor + 20 min, moved < 300 m, no deadline ahead) would have done: log only. */
    fun legacyStop(w: WatchIn, first: Double?): Boolean {
        if (!w.watching || !w.idle || first == null) return false
        return stopsBy(first, w.deadline, w.movedMax, w.t)
    }

    fun frame(w: WatchIn): WatchFrame = WatchFrame(
        watching = w.watching, idle = w.idle, dockedKey = w.dockedKey, anchor = w.anchor?.let(Num::round),
        verdict = w.verdict, hold = w.hold, moved = !(w.movedMax < MOVED_ENOUGH), deadline = w.deadline?.let(Num::round),
        mayStop = mayStop(w),
    )

    /**
     * One look (the engine's `watch` event): the anchor line when it moved, one `stopWatching` per docked key when
     * [mayStop], else one "keeps watching" line per docked key where the old rule would have stopped. A look with
     * watching off ends that watching: its first and logged anchor and its stopped and kept keys are forgotten (a key
     * docked again after Watch again stops again, as the first time; it must not watch on for hours).
     */
    fun look(m: WatchMemory, w: WatchIn): List<Effect> {
        m.last = w
        if (!w.watching) {
            m.first = null
            m.logged = null
            m.stopped.clear()
            m.kept.clear()
            return emptyList()
        }
        val out = mutableListOf<Effect>()
        val a = w.anchor
        val logged = m.logged
        if (m.first == null) {
            m.first = a
            m.logged = a
        } else if (a != null && logged != null && abs(a - logged) >= CLOCK_MOVE) {
            out += Effect.Log(LogKind.RIDE, Log.clock(a, logged, w.tz, w.line))
            m.logged = a
        }
        val k = w.dockedKey
        if (mayStop(w)) {
            if (m.stopped.add(k)) out += Effect.StopWatching(GONE_WHY)
        } else if (legacyStop(w, m.first) && m.kept.add(k)) {
            out += Effect.Log(LogKind.RIDE, Log.keepsWatching(w.line))
        }
        return out
    }
}
