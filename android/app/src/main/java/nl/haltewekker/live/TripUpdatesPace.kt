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
    fun dueFor(lastAsk: Double?, now: Double, onScreen: Boolean, departIns: List<Double>, fedIns: List<Double> = emptyList()): Boolean =
        departIns.isNotEmpty() && (lastAsk == null || now - lastAsk >= wait(onScreen, departIns, fedIns))

    /**
     * (review fix, iOS `FedRecheck`, DECISIONS D9) The guard on top of the shared pace: an OVapi time is taken as the truth
     * (`DueLeft.verdict`: "left" [nl.haltewekker.travel.DueLeft.PASS_GRACE] after it, however late, with no hold at the
     * stop), so the file is asked again before a kept OVapi time can turn a bus "left". While an asked bus's kept OVapi
     * time is [SOON_IN] or less away (or past), every [NEAR] whatever the screen, as before P2. Further off, and for a bus
     * with no OVapi time (its timetable time has the dock's own "may be late" hold), the shared pace holds.
     * docs/power-save-vectors.json `tripUpdatesPace.fedRecheck`.
     */
    const val SOON_IN = FAR - nl.haltewekker.travel.DueLeft.PASS_GRACE

    /** The wait before the next ask: `shared` ([every]), but never more than [NEAR] while `fedIn` (the soonest kept OVapi
     *  time less now; null: none kept) is [SOON_IN] or less. */
    fun recheck(shared: Double, fedIn: Double?): Double {
        val f = fedIn?.takeIf { it.isFinite() } ?: return shared
        return if (f <= SOON_IN) minOf(shared, NEAR) else shared
    }

    /** The pace's inputs (as iOS `FedRecheck.inputs`): `departIn`, the soonest of each asked bus's best known time (its
     *  kept OVapi time when it has one, else its planned time) less now, and `fedIn`, the soonest kept OVapi time alone. */
    data class Inputs(val departIn: Double?, val fedIn: Double?)

    /** `asked`: each asking bus's planned time and its kept OVapi time (null: none), in seconds since 1970. */
    fun inputs(asked: List<Pair<Double, Double?>>, now: Double): Inputs = Inputs(
        asked.map { (it.second ?: it.first) - now }.filter { it.isFinite() }.minOrNull(),
        asked.mapNotNull { a -> a.second?.let { it - now } }.filter { it.isFinite() }.minOrNull())

    /** The wait for the buses that ask now: [every] by the soonest best known time (`departIns`), guarded by [recheck] with
     *  the soonest kept OVapi time (`fedIns`, each one's kept OVapi time less now). */
    fun wait(onScreen: Boolean, departIns: List<Double>, fedIns: List<Double>): Double =
        recheck(every(onScreen, departIns.filter { it.isFinite() }.minOrNull()), fedIns.filter { it.isFinite() }.minOrNull())

    /**
     * (review fix) The fetch itself (`TripUpdatesFeed.fetchIfDue`): again once [TripUpdates.EVERY] has gone by since the
     * last one came back (after failures: 1, 2, 4… minutes, at most 10). `slack`: the dock's and the watch's paced ask
     * (decided on the look's clock, at most once a minute: [dueFor]) takes the feed up to half a minute early, so the 2 MB
     * download's own time never makes it skip a due ask and wait a whole round more. Not after a failure (the back-off
     * stays). The ride's arrival ask passes none: exactly as before.
     */
    const val FETCH_SLACK = 30.0

    fun fetchWait(failures: Int): Double =
        if (failures == 0) TripUpdates.EVERY else minOf(600.0, TripUpdates.EVERY * Math.pow(2.0, (failures - 1).toDouble()))

    fun fetchDue(sinceFetch: Double, failures: Int, slack: Double): Boolean =
        sinceFetch >= fetchWait(failures) - (if (failures == 0) slack else 0.0)
}
