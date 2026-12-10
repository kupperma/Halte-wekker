package nl.haltewekker.travel

import kotlin.math.max
import kotlin.math.min

/**
 * (travel S1a, port of iOS `DockHold.swift`) The trip in the dock is the one you are waiting for or getting on. The rules,
 * with iOS's constants and wording:
 * - waiting: within [WAIT_WINDOW] of its departure, you're at its stop or can still get there before it goes (a brisk
 *   walk, [reach]), and it hasn't left ([verdict]);
 * - boarding: going at vehicle speed ([VEHICLE_SPEED]) within [BOARD_METRES] of its stop, from [BOARD_BEFORE] before its
 *   departure until `DueLeft.GRACE` after it: you may be on it (the look at what you got on decides that, not this);
 * - "has it left" without a live time: "may be late" for `DueLeft.GRACE` for anyone at its stop or on the way there
 *   (`DueLeft` alone wanted 200 m and standing still), never at vehicle speed. With a live time, `DueLeft` as it is;
 * - after a switch, the dock's "has it left" clock follows the new trip unless the old one has really left ([follows]).
 * Android had none of this (SPEC 7.4); the watching's verdict and hold come from here on both platforms (SPEC 4.4).
 * Plain values (tested against docs/dock-hold-vectors.json, the iOS file, unchanged).
 */
object DockHold {
    enum class Why(val key: String) { NONE("none"), WAITING("waiting"), BOARDING("boarding") }

    /**
     * `scheduled`: its first ride's timetable departure (epoch s); `live`: a live departure (Transitous's, else OVapi's
     * trip updates); `metres`: from you to its first stop, null when not known; `speed`: m/s now (unknown: 0).
     */
    data class Input(val scheduled: Double, val live: Double? = null, val cancelled: Boolean = false,
                     val metres: Double? = null, val speed: Double = 0.0, val now: Double)

    /** s: from this close to its departure the one you're on your way to stays (as `TripDock.watchWindow`). */
    const val WAIT_WINDOW = 15 * 60.0
    /** m/s: faster than this you're in or on something (as Fastest trip's keep rule). */
    const val VEHICLE_SPEED = 2.5
    /** m: getting on: at vehicle speed this close to its stop (half a minute at 25 km/h, a fix 100 m off). */
    const val BOARD_METRES = 800.0
    /** s: getting on: from this long before its departure (it can come early; you can run for it). */
    const val BOARD_BEFORE = 3 * 60.0
    /** m/s: a brisk walk (as Fastest trip's "hurry"), over streets this many times the straight line. */
    const val BRISK = 1.7
    const val STREETS = 1.3

    /** At its stop (`DueLeft.NEAR_METRES`), or you can still be there by `by` at a brisk walk. */
    fun reach(metres: Double, by: Double, now: Double): Boolean =
        metres <= DueLeft.NEAR_METRES || metres * STREETS / BRISK <= by - now

    /**
     * `DueLeft`'s verdict for you: on your way to its stop counts as at it (no live time: "may be late" until
     * `DueLeft.GRACE` after its time while you can still be there by then); at vehicle speed it doesn't.
     */
    fun verdict(i: Input): DueLeft.Verdict {
        val m = i.metres
        val shown = if (m == null) null else if (reach(m, i.scheduled + DueLeft.GRACE, i.now)) min(m, DueLeft.NEAR_METRES) else m
        return DueLeft.verdict(DueLeft.Input(i.scheduled, i.live, shown, i.speed >= VEHICLE_SPEED, i.now))
    }

    /** Does the dock hold on to it (and why)? */
    fun hold(i: Input): Why {
        val m = i.metres
        if (i.cancelled || m == null || !m.isFinite()) return Why.NONE
        val dep = DueLeft.departure(DueLeft.Input(i.scheduled, i.live, now = i.now))
        if (i.speed >= VEHICLE_SPEED) {
            val until = max(dep, i.scheduled) + DueLeft.GRACE
            return if (m <= BOARD_METRES && i.now >= dep - BOARD_BEFORE && i.now <= until) Why.BOARDING else Why.NONE
        }
        if (dep - i.now > WAIT_WINDOW) return Why.NONE
        val v = verdict(i)
        if (v == DueLeft.Verdict.LEFT) return Why.NONE
        val by = if (v == DueLeft.Verdict.MAY_BE_LATE) i.scheduled + DueLeft.GRACE else max(dep, i.now) + DueLeft.PASS_GRACE
        return if (reach(m, by, i.now)) Why.WAITING else Why.NONE
    }

    /**
     * After a switch away from the docked one: does the dock's departure (its "has it left" clock) move to the new one?
     * Yes, unless the old one has left by [verdict]: then the dock says so and offers the new one.
     */
    fun follows(old: Input): Boolean = verdict(old) != DueLeft.Verdict.LEFT
}
