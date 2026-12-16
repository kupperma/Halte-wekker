package nl.haltewekker.live

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import nl.haltewekker.core.Iso
import nl.haltewekker.data.Net
import nl.haltewekker.data.Ride

/**
 * (0.21.26, iOS 0.54.24 `TripUpdatesStore`) OVapi's trip updates, fetched only when asked (a first bus without a live
 * time of its own, close: `DueLeft.asks`), at most once a minute, gzipped (about 2 MB). Kept for that minute and read
 * again for each ask. No place of yours goes with it.
 */
object TripUpdatesFeed {
    private val lock = Mutex()
    /** (travel S5, live-3) The last good feed with when it came in: a failed fetch keeps it (`TripUpdatesKeep`). */
    private var kept = TripUpdatesKeep.Kept()
    private var at = 0.0
    private var failures = 0
    private val logged = HashMap<String, String>()

    /** One predicted time and when the feed it is from came in (its own age, for the core's rules: `TC.Time`). */
    data class Fed(val at: Double, val asOf: Double)

    /**
     * The predicted departure of the first ride `r` at its stop, with the feed's own time; null: not in the feed (or no
     * feed). (travel S5, live-3) After a failed fetch it is the last good feed's, with that feed's `asOf`
     * (`TripUpdatesKeep`): the caller takes it as live only while that age is within OVapi's limit. (travel S8b, live-2)
     * A stop with no update of its own takes the nearest earlier stop's delay (`TripUpdates.predicted`); the log says so.
     * (0.23.1, power P2 review fix, as iOS `departures`) `fetch`: the dock's and the watch's paced ask fetches the feed
     * when it is due (`TripUpdatesPace`, up to half a minute early: [TripUpdatesPace.FETCH_SLACK]); without it the feed kept
     * is read (a way that newly asks shows its time at once, never a fetch of its own).
     */
    suspend fun departure(r: Ride, fetch: Boolean = true): Fed? = withContext(Dispatchers.Default) {
        val t = RealPositions.key(r.tripId) ?: return@withContext null
        val s = TripUpdates.stopKey(r.fromId) ?: return@withContext null
        val k = if (fetch) fetchIfDue(TripUpdatesPace.FETCH_SLACK) else lock.withLock { kept }
        val b = TripUpdatesKeep.usable(k, Iso.now()) ?: return@withContext null
        val asOf = k.asOf ?: return@withContext null
        val p = TripUpdates.predicted(TripUpdates.parse(b, setOf(t)).trips[t], s, r.scheduledDeparture)
        val dep = p?.at
        val line = TripUpdates.logLine(r.line, t, dep?.let { it - r.scheduledDeparture }) + if (p?.how == "earlier") " (an earlier stop's)" else ""
        val log = lock.withLock { if (logged[t] != line) { logged[t] = line; true } else false }
        if (log) nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.RIDE, line)
        dep?.let { Fed(it, asOf) }
    }

    /** (0.21.27, iOS 0.54.25) The predicted arrival of the trip `tripId` (Transitous's) at the stop `stopId` (Transitous's,
     *  your stop on the ride); null: not in the feed (or the feed didn't come). (travel S5) Only from a feed whose last
     *  fetch gave it (never the one kept after a failure): the ride's time is an alarm input (SPEC 2.1), so it reads
     *  exactly what it read before. */
    suspend fun arrival(tripId: String, stopId: String, scheduled: Double, line: String): Double? = withContext(Dispatchers.Default) {
        val t = RealPositions.key(tripId) ?: return@withContext null
        val s = TripUpdates.stopKey(stopId) ?: return@withContext null
        val k = fetchIfDue()
        val b = (if (k.fresh) k.data else null) ?: return@withContext null
        val arr = TripUpdates.arrival(TripUpdates.parse(b, setOf(t)).trips[t], s, scheduled)
        val ln = TripUpdates.logLine(line, t, arr?.let { it - scheduled })
        val log = lock.withLock { if (logged[t] != ln) { logged[t] = ln; true } else false }
        if (log) nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.RIDE, ln)
        arr
    }

    /** The feed, fetched again once it's `TripUpdates.EVERY` old (after failures: 1, 2, 4… minutes, at most 10). (travel
     *  S5, live-3) A failed fetch keeps the last good feed with its own `asOf` (`TripUpdatesKeep.keep`); it used to drop it.
     *  (power P2 review fix) `slack`: the paced dock and watch ask only ([TripUpdatesPace.fetchDue]); the ride's arrival
     *  ask passes none, exactly as before. */
    private suspend fun fetchIfDue(slack: Double = 0.0): TripUpdatesKeep.Kept = lock.withLock {
        val now = Iso.now()
        if (!TripUpdatesPace.fetchDue(now - at, failures, slack)) return@withLock kept
        val a = Net.get(TripUpdates.FEED_URL)
        at = Iso.now()
        val good = a.body?.takeIf { a.status == 200 && it.isNotEmpty() }
        kept = TripUpdatesKeep.keep(kept, good, at)
        failures = if (good != null) 0 else failures + 1
        kept
    }
}
