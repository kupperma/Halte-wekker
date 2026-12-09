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
    private var body: ByteArray? = null
    private var at = 0.0
    private var failures = 0
    private val logged = HashMap<String, String>()

    /** The predicted departure of the first ride `r` at its stop; null: not in the feed (or the feed didn't come). */
    suspend fun departure(r: Ride): Double? = withContext(Dispatchers.Default) {
        val t = RealPositions.key(r.tripId) ?: return@withContext null
        val s = TripUpdates.stopKey(r.fromId) ?: return@withContext null
        val b = feed() ?: return@withContext null
        val dep = TripUpdates.departure(TripUpdates.parse(b, setOf(t)).trips[t], s, r.scheduledDeparture)
        val line = TripUpdates.logLine(r.line, t, dep?.let { it - r.scheduledDeparture })
        val log = lock.withLock { if (logged[t] != line) { logged[t] = line; true } else false }
        if (log) nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.RIDE, line)
        dep
    }

    /** (0.21.27, iOS 0.54.25) The predicted arrival of the trip `tripId` (Transitous's) at the stop `stopId` (Transitous's,
     *  your stop on the ride); null: not in the feed (or the feed didn't come). */
    suspend fun arrival(tripId: String, stopId: String, scheduled: Double, line: String): Double? = withContext(Dispatchers.Default) {
        val t = RealPositions.key(tripId) ?: return@withContext null
        val s = TripUpdates.stopKey(stopId) ?: return@withContext null
        val b = feed() ?: return@withContext null
        val arr = TripUpdates.arrival(TripUpdates.parse(b, setOf(t)).trips[t], s, scheduled)
        val ln = TripUpdates.logLine(line, t, arr?.let { it - scheduled })
        val log = lock.withLock { if (logged[t] != ln) { logged[t] = ln; true } else false }
        if (log) nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.RIDE, ln)
        arr
    }

    private suspend fun feed(): ByteArray? = lock.withLock {
        val now = Iso.now()
        val wait = if (failures == 0) TripUpdates.EVERY else minOf(600.0, TripUpdates.EVERY * Math.pow(2.0, (failures - 1).toDouble()))
        if (now - at < wait) return@withLock body
        val a = Net.get(TripUpdates.FEED_URL)
        at = Iso.now()
        if (a.status == 200 && a.body != null && a.body.isNotEmpty()) { body = a.body; failures = 0 } else { body = null; failures++ }
        body
    }
}
