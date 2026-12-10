package nl.haltewekker.travel

import nl.haltewekker.live.TripUpdates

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
        (lastAsk == null || now - lastAsk >= TripUpdates.EVERY) &&
            (DueLeft.asks(isTrain, live, cancelled, scheduled, now) || (fed != null && now <= fed + DueLeft.PASS_GRACE))
}
