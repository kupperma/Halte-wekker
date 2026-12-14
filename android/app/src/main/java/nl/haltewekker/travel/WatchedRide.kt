package nl.haltewekker.travel

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.travelcore.Num
import nl.haltewekker.travelcore.Watch
import nl.haltewekker.travelcore.WatchIn

/**
 * (travel S1a, SPEC 4.4) The ride the watching waits for, and the look the travel core gets (`WatchIn`), built by
 * `RideService` on every look, so it works with the phone locked:
 * - the watched way is the first of the request's ways that has not left by [DockHold.verdict]; all left: the one that
 *   left last;
 * - its live departure is the service's own ([DockFresh.Live] in `WaitStore.live`, asked by [DockFreshLoop]), else the
 *   live time the way had when it was put there;
 * - its anchor is `DueLeft.departure` of that, recomputed on every look: it follows Take next and Watch again.
 * Pure (tested in `WatchedRideTest`); the iOS twin is `GoWatch.input`.
 */
object WatchedRide {
    /** Where you are now: a fix (≤ 200 m) and its speed in m/s. */
    data class Fix(val p: GeoPoint, val speed: Double)

    /** The docked key of a way (`dockedKey`): its first ride's trip id and timetable departure, the same through every live time. */
    fun key(t: DoorTrip): String = "${t.first.tripId}|${Num.round(t.first.scheduledDeparture)}"

    /** Its log label: "305·0001" (line·last 4 of its trip id). */
    fun label(t: DoorTrip): String = "${t.first.line}·${t.first.tripId.takeLast(4)}"

    /** Its live departure: the service's answer's live time, else OVapi's, else the live time it had when put there. */
    fun live(t: DoorTrip, live: DockFresh.Live?): Double? =
        DockFresh.live(live?.seen, live?.fed, if (t.first.live) t.first.departure else null)

    /** Cancelled at your stop, by the answer it came with or the service's own; (travel S8b, dock-5) or NS's board. */
    fun cancelled(t: DoorTrip, live: DockFresh.Live?): Boolean =
        t.first.cancelled || live?.seen?.cancelled == true || live?.ns?.cancelled == true

    /** `DockHold`'s input for a way: from you to its first stop, your speed, its live time. */
    fun hold(t: DoorTrip, live: DockFresh.Live?, fix: Fix?, now: Double): DockHold.Input {
        val from = t.first.from
        val metres = if (fix != null && from != null) Geo.metres(fix.p, from) else null
        return DockHold.Input(t.first.scheduledDeparture, live(t, live), cancelled(t, live), metres, fix?.speed ?: 0.0, now)
    }

    /**
     * The watched way (SPEC 4.4): the first that has not left; all left: the one that left last (the latest anchor, of
     * equal ones the later in the list). Take next and Watch again put the departed run after the later ways, so the
     * list's last can be the departed run itself while a later way still comes. Null: no ways.
     */
    fun watched(ways: List<DoorTrip>, live: Map<String, DockFresh.Live>, fix: Fix?, now: Double): DoorTrip? {
        ways.firstOrNull { DockHold.verdict(hold(it, live[key(it)], fix, now)) != DueLeft.Verdict.LEFT }?.let { return it }
        val latest = ways.maxOfOrNull { anchor(it, live) } ?: return null
        return ways.last { anchor(it, live) == latest }
    }

    /** The anchor of a way: `Watch.anchor` (`DueLeft.departure`) of its timetable and live departure. */
    fun anchor(w: DoorTrip, live: Map<String, DockFresh.Live>): Double = Watch.anchor(w.first.scheduledDeparture, live(w, live[key(w)]))

    /** The look for the travel core (SPEC 4.4 `WatchIn`); with no way, no docked key and no anchor (nothing to stop on; as iOS `GoWatch.input`). */
    fun input(ways: List<DoorTrip>, live: Map<String, DockFresh.Live>, fix: Fix?, now: Double, tz: Int, watching: Boolean,
              idle: Boolean, movedMax: Double): WatchIn {
        val w = watched(ways, live, fix, now)
            ?: return WatchIn(now, tz, watching, idle, null, "", null, DueLeft.Verdict.TO_COME, DockHold.Why.NONE, movedMax, null)
        val i = hold(w, live[key(w)], fix, now)
        return WatchIn(now, tz, watching, idle, key(w), label(w), anchor(w, live), DockHold.verdict(i), DockHold.hold(i), movedMax, null)
    }

    /**
     * Watch again after the watching stopped (dock-7): the docked way while it has not left, else `next` (the dock's
     * next departure, `TripDockStore.next`), so it never docks the departed one again while a later one comes. With no
     * next, the docked one: the core stops again at its first look (`Watch.look` forgets its stops when watching ends).
     */
    fun again(docked: DoorTrip, live: Map<String, DockFresh.Live>, fix: Fix?, now: Double, next: DoorTrip?): DoorTrip =
        if (DockHold.verdict(hold(docked, live[key(docked)], fix, now)) == DueLeft.Verdict.LEFT && next != null) next else docked

    /**
     * A sheet or Plan closed with a trip docked (`TripDockStore.rewatch`): while the watching runs the docked trip stays,
     * as on main (the core's anchor already follows the first way that has not left, and the request's first way is
     * what a ride boarded by the route alone starts on, so a late bus with no live time stays the one it starts on;
     * taking the next one is the dock's "Take", by hand). With no watching running, as [again].
     */
    fun rewatch(docked: DoorTrip, live: Map<String, DockFresh.Live>, fix: Fix?, now: Double, next: DoorTrip?, watching: Boolean): DoorTrip =
        if (watching) docked else again(docked, live, fix, now, next)
}
