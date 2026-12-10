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
 * - the watched way is the first of the request's ways that has not left by [DockHold.verdict]; all left: the last;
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

    /** Cancelled at your stop, by the answer it came with or the service's own. */
    fun cancelled(t: DoorTrip, live: DockFresh.Live?): Boolean = t.first.cancelled || live?.seen?.cancelled == true

    /** `DockHold`'s input for a way: from you to its first stop, your speed, its live time. */
    fun hold(t: DoorTrip, live: DockFresh.Live?, fix: Fix?, now: Double): DockHold.Input {
        val from = t.first.from
        val metres = if (fix != null && from != null) Geo.metres(fix.p, from) else null
        return DockHold.Input(t.first.scheduledDeparture, live(t, live), cancelled(t, live), metres, fix?.speed ?: 0.0, now)
    }

    /** The watched way (SPEC 4.4): the first that has not left; all left: the last. Null: no ways. */
    fun watched(ways: List<DoorTrip>, live: Map<String, DockFresh.Live>, fix: Fix?, now: Double): DoorTrip? =
        ways.firstOrNull { DockHold.verdict(hold(it, live[key(it)], fix, now)) != DueLeft.Verdict.LEFT } ?: ways.lastOrNull()

    /** The look for the travel core (SPEC 4.4 `WatchIn`); with no way, no docked key and no anchor (nothing to stop on; as iOS `GoWatch.input`). */
    fun input(ways: List<DoorTrip>, live: Map<String, DockFresh.Live>, fix: Fix?, now: Double, tz: Int, watching: Boolean,
              idle: Boolean, movedMax: Double): WatchIn {
        val w = watched(ways, live, fix, now)
            ?: return WatchIn(now, tz, watching, idle, null, "", null, DueLeft.Verdict.TO_COME, DockHold.Why.NONE, movedMax, null)
        val l = live[key(w)]
        val i = hold(w, l, fix, now)
        return WatchIn(now, tz, watching, idle, key(w), label(w), Watch.anchor(w.first.scheduledDeparture, live(w, l)),
            DockHold.verdict(i), DockHold.hold(i), movedMax, null)
    }

    /**
     * Watch again after the watching stopped (dock-7): the docked way while it has not left, else `next` (the dock's
     * next departure, `TripDockStore.next`), so it never docks the departed one again.
     */
    fun again(docked: DoorTrip, live: Map<String, DockFresh.Live>, fix: Fix?, now: Double, next: DoorTrip?): DoorTrip =
        if (DockHold.verdict(hold(docked, live[key(docked)], fix, now)) == DueLeft.Verdict.LEFT && next != null) next else docked
}

/**
 * (travel S1a, SPEC 4.4) When `RideService` asks about the watched way, a thin wrapper of the dock's own gates (they
 * moved here from `rememberDockDue`, so the asks run while the phone is locked, as many as the dock made while open):
 * its trip from [DockFresh.ASK_BEFORE] before it leaves, once a [DockFresh.EVERY]; OVapi's trip updates for a bus with
 * no live time near its time (`DueLeft.asks`), or one OVapi has later until just after that, once a `TripUpdates.EVERY`.
 */
object DockFreshLoop {
    fun due(lastAsk: Double?, departure: Double, scheduled: Double, now: Double): Boolean =
        (lastAsk == null || now - lastAsk >= DockFresh.EVERY) && DockFresh.asks(departure, scheduled, now)

    fun fedDue(lastAsk: Double?, isTrain: Boolean, live: Boolean, cancelled: Boolean, scheduled: Double, fed: Double?, now: Double): Boolean =
        (lastAsk == null || now - lastAsk >= nl.haltewekker.live.TripUpdates.EVERY) &&
            (DueLeft.asks(isTrain, live, cancelled, scheduled, now) || (fed != null && now <= fed + DueLeft.PASS_GRACE))
}
