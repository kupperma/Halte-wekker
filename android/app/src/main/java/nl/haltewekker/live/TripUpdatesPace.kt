package nl.haltewekker.live

/**
 * (0.23.1, power P2 ios-net-L1 / miss-L4) How often the dock and the watch ask OVapi's bus times for the whole country
 * (`TripUpdates`, about 2 MB each) for a first bus with no live time of its own (`DueLeft.asks`): every minute with the
 * screen on and the bus at most 5 minutes off, else every 3 minutes (about 15 MB less per wait with the screen off). The
 * dock's "may be late" time can then be up to 3 minutes old. The ride's own arrival ask (`TripUpdatesFeed.arrival`, an
 * alarm input) is not paced by this: it keeps `TripUpdates.EVERY`. docs/power-save-vectors.json `tripUpdatesPace`.
 */
object TripUpdatesPace {
    const val NEAR = 60.0
    const val FAR = 180.0
    const val NEAR_IN = 5 * 60.0

    /** `onScreen`: the screen is on; `departIn`: the bus's best known time (OVapi's, else the timetable's) less now (null: not known). */
    fun every(onScreen: Boolean, departIn: Double?): Double {
        if (!onScreen) return FAR
        val d = departIn ?: return NEAR
        return if (d <= NEAR_IN) NEAR else FAR
    }

    fun due(lastAsk: Double?, now: Double, onScreen: Boolean, departIn: Double?): Boolean =
        lastAsk == null || now - lastAsk >= every(onScreen, departIn)

    /**
     * (Android, review fix) The file is one for the whole country: due for the buses that ask it now (`departIns`, each
     * one's best known time less now; none: not due), paced from when it was last asked for any of them (`lastAsk`), by the
     * soonest (as iOS `TripUpdatesStore.fetchIfDue(pace:)`). Two ways asking never fetch it more often than one would.
     */
    fun dueFor(lastAsk: Double?, now: Double, onScreen: Boolean, departIns: List<Double>): Boolean =
        departIns.isNotEmpty() && due(lastAsk, now, onScreen, departIns.minOrNull())
}
