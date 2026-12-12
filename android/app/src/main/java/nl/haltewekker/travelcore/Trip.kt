package nl.haltewekker.travelcore

/**
 * TCTrip (SPEC 4.9, S3a; iOS `TC.Trip`): one trip end for every surface (INV-36). Vectors: docs/travel/tc-trip-vectors.json.
 * `RideIn.tripIn` (JSON `trip`) carries the host's planned last arrival and the walk after it (the planned trip's end minus the last
 * leg's arrival, as `RideTabsUi` computed it).
 */
data class TripIn(val lastArr: Double? = null, val walkAfterS: Double? = null)

/** `frame.trip`: `end` (station kind) and `doorEnd` (door kind), whole seconds. */
data class TripFrame(val end: TimeView?, val doorEnd: Long?, val walkAfterS: Long, val legsLeft: Int)

class TripMemory {
    var frame: TripFrame? = null
}

object Trip {
    /**
     * `frame.trip` from the ride frame's 1-based `legNo`, `legCount` and `arrival`, the snapshot's trip input and the
     * change frame of this step. A missed next ride gives no end (never an end from a ride you will not make).
     */
    fun frame(t: Double, legNo: Int, legCount: Int, arrival: TimeView?, trip: TripIn, change: ChangeFrame?): TripFrame {
        val c = change?.takeIf { it.toLeg >= legNo }
        val end: TimeView? = when {
            c != null && c.missed -> null
            legNo == legCount -> arrival
            c != null && c.toLeg == legCount -> c.ride.arr
            trip.lastArr != null -> Time.view(t, false, listOf(TimeIn("trip", null, null, trip.lastArr, trip.lastArr, TimeKind.ARR, Feed.PLAN, null, Origin.PLANNED)))
            else -> null
        }
        val walk = Num.round(maxOf(0.0, trip.walkAfterS ?: 0.0))
        return TripFrame(end, end?.let { it.at + walk }, walk, legCount - legNo)
    }
}
