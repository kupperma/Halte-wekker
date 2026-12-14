package nl.haltewekker.travel

import nl.haltewekker.data.DoorTrip

/**
 * (0.10.25, iOS 0.43.4 `ChangeRoom.floor`) From a bus to a train at least 5 minutes, arriving to leaving: the bus
 * station is often outside the station (Eindhoven Centraal: the 305 in at 08:12, the IC out at 08:13 or 08:14, missed
 * on 2 of 3 mornings). Less only when your own days of that change (3 or more) show you make it on 4 of 5. Against
 * docs/change-floor-vectors.json (iOS checks the same vectors).
 *
 * A trip with a change under it is a tight change: it says so ("Tight change at Eindhoven: 2 min from the bus to the
 * train"), and goes from the list when one without it gets you there no more than half an hour later (a missed IC is
 * the next one, half an hour on).
 */
object ChangeFloor {
    const val BUS_TO_TRAIN = 5.0
    const val OWN_DAYS = 3
    /** A tight one goes when one without a tight change is there at most this much later (seconds). */
    const val DROP_WITHIN = 35 * 60.0

    /** The least minutes a change needs, arriving to leaving: 5 from a bus to a train; 0: no floor. */
    fun floor(fromTrain: Boolean, toTrain: Boolean, made: Int, days: Int): Double {
        if (fromTrain || !toTrain) return 0.0
        if (days >= OWN_DAYS && made * 5 >= days * 4) return 0.0
        return BUS_TO_TRAIN
    }

    /** Arriving at `arrival`, leaving at `departure` (seconds): under its floor. */
    fun underFloor(arrival: Double, departure: Double, fromTrain: Boolean, toTrain: Boolean, made: Int, days: Int): Boolean {
        val f = floor(fromTrain, toTrain, made, days)
        if (f <= 0) return false
        return (departure - arrival) / 60 < f - 0.01
    }

    /** The first change of `t` under its floor (the index of the ride after it), or null. `tally`: your days of that change. */
    fun tightAt(t: DoorTrip, tally: (Int) -> Pair<Int, Int> = { 0 to 0 }): Int? {
        for (i in 1 until t.rides.size) {
            val a = t.rides[i - 1]; val b = t.rides[i]
            val (made, days) = tally(i)
            if (underFloor(a.arrival, b.departure, a.isTrain, b.isTrain, made, days)) return i
        }
        return null
    }

    /** "Tight change at Eindhoven Centraal: 2 min from the bus to the train" (null: none). */
    fun words(t: DoorTrip, tally: (Int) -> Pair<Int, Int> = { 0 to 0 }): String? {
        val i = tightAt(t, tally) ?: return null
        val m = kotlin.math.max(0, kotlin.math.round((t.rides[i].departure - t.rides[i - 1].arrival) / 60).toInt())
        return "Tight change at ${t.rides[i].fromStop}: $m min from the bus to the train"
    }

    /** The trips without the tight ones that one without a tight change beats by arriving at most `DROP_WITHIN` later. */
    fun keep(trips: List<DoorTrip>, tight: (DoorTrip) -> Boolean): List<DoorTrip> = keep(trips, tight) { true }

    /**
     * (travel S8a review) As `keep`, with only the trips `safe` says you can take (Plan: the ones the travel core calls
     * open) counting as the one without a tight change.
     */
    fun keep(trips: List<DoorTrip>, tight: (DoorTrip) -> Boolean, safe: (DoorTrip) -> Boolean): List<DoorTrip> {
        val ok = trips.filter { !tight(it) && safe(it) }
        return trips.filter { t -> !tight(t) || ok.none { it.end <= t.end + DROP_WITHIN } }
    }
}
