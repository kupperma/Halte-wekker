package nl.haltewekker.ride

import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.travel.FarStart
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.HandIn
import nl.haltewekker.travelcore.Start
import nl.haltewekker.travelcore.UserIn

/**
 * (travel S2b rule 8, dock-12, SPEC 3.7 "hand") Every start by hand goes through the core's `byHand`: the dock's rows
 * and "I'm on it" (the "your trip" row included), the which-one list, and the ride screen's picks. The core says start
 * (`startRide` "by hand") or asks FarStart first (`ask` "far start": the host shows its "Start anyway?"), and checks
 * INV-12. A core that failed (no effect back) leaves the old rule in force (`FarStart.asks`), so a start never gets
 * stricter or looser by an error (SPEC 2.5). iOS twin: `TripDockBar`'s rows through `TC.Start.byHand`.
 */
object HandStart {
    /** The row's key for the core: its trip id, or "trip" when it has none (the far-start memory is per key). */
    fun key(tripId: String): String = tripId.ifEmpty { "trip" }

    /** What the core said to a by-hand start: start now (true) or ask "Start anyway" first (false). */
    fun decide(out: List<Effect>, key: String, metres: Double?, near: Boolean, sure: Boolean): Boolean {
        if (out.any { it is Effect.StartRide && it.why == Start.BY_HAND && it.vehicleKey == key }) return true
        if (out.any { it is Effect.Ask && it.ask.why == Start.FAR_WHY }) return false
        return !FarStart.asks(metres, vehicleKnown = near, sure = sure)
    }

    /**
     * "I'm on it" on the docked or chosen trip `t` (its first ride): `metres` from you to its first stop (null: not known),
     * `near` its vehicle is known near you (`FarStartGate`), `sure` "Start anyway" was tapped. True: start it now.
     */
    fun go(t: DoorTrip, metres: Double?, near: Boolean, sure: Boolean, now: Double = Iso.now()): Boolean {
        val f = t.first
        val h = hand(f.tripId, f.line, f.isTrain, metres, near, sure)
        return decide(TravelHost.send(Event.User(UserIn(now, hand = h))), h.key, h.metresToStop, near, sure)
    }

    /**
     * The core's by-hand row for a tap on `tripId`'s row: an unknown distance (no fix, or a non-finite one) goes as null,
     * which starts (the S2b review: the same as iOS, and as `FarStart.asks` before S2b), never as an infinite one.
     */
    fun hand(tripId: String, line: String, isTrain: Boolean, metres: Double?, near: Boolean, sure: Boolean): HandIn =
        HandIn(key(tripId), line, if (isTrain) "train" else "bus", metres?.takeIf { it.isFinite() }, near, sure)

    /** A pick by hand on the ride (the vehicle you are on: near you). True: take it. */
    fun onRide(tripId: String, line: String, train: Boolean, now: Double = Iso.now()): Boolean {
        val k = key(tripId)
        val h = HandIn(k, line, if (train) "train" else "bus", null, near = true, sure = false)
        return decide(TravelHost.send(Event.User(UserIn(now, hand = h))), k, null, near = true, sure = false)
    }
}
