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
 * (0.23.3, power P4, PLAN 3.1, DECISIONS D4 / D21) Asked first from the app's own relay for only the lines of the trips
 * asked about in the last 10 minutes (a few KB, the same format: [TripUpdates.parse] reads it exactly as the whole feed):
 * the relay learns which lines, never the trip, the stop or where you are. OVapi's whole feed as before whenever a trip's
 * line is not known for certain, the relay is paused after a failure, or its answer fails, is not a feed or is too old
 * (`TripLines`, docs/trip-lines-vectors.json). An ask whose line the kept answer doesn't hold fetches at once.
 */
object TripUpdatesFeed {
    private val lock = Mutex()
    /** (travel S5, live-3) The last good feed with when it came in: a failed fetch keeps it (`TripUpdatesKeep`). */
    private var kept = TripUpdatesKeep.Kept()
    /** (power P4) The key the kept feed was asked with; null: OVapi's whole feed (it answers every ask). */
    private var keptLines: String? = null
    private var at = 0.0
    private var failures = 0
    private val logged = HashMap<String, String>()
    /** (power P4) The asks of the last [TripLines.WANT_FOR] s, by trip, each with the line learnt with that trip. */
    private val asks = HashMap<String, TripLines.Ask>()
    /** (power P4) Until when the relay is not asked ([TripLines.after]); the newest header time read; how it went last. */
    private var pausedUntil: Double? = null
    private var newestSeen: Double? = null
    private var how: String? = null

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
        val k = fetchIfDue(r.tripId, TripUpdatesPace.FETCH_SLACK, paced = fetch)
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
        val k = fetchIfDue(tripId)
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
     *  ask passes none, exactly as before. `paced` false: the feed kept (a way that newly asks shows its time at once).
     *  (power P4) `trip`: the Transitous trip asked about; when the kept feed is a relay answer without its line, and the
     *  last fetch went well, the feed is fetched at once (a few KB). */
    private suspend fun fetchIfDue(trip: String, slack: Double = 0.0, paced: Boolean = true): TripUpdatesKeep.Kept = lock.withLock {
        val now = Iso.now()
        val route = TripRoutes.of(trip)
        asks[trip] = TripLines.Ask(trip, route, now)
        asks.values.removeAll { now - it.at > TripLines.WANT_FOR }
        if (!TripLines.fetchNow(kept.data != null, failures, keptLines, TripLines.line(route), paced,
                TripUpdatesPace.fetchDue(now - at, failures, slack))) return@withLock kept
        val key = TripLines.lineSet(asks.values.toList(), now)
        var good: ByteArray? = null
        var lines: String? = null
        var why = if (key == null) "a line not known" else "relay paused"
        if (TripLines.useRelay(key, pausedUntil, now)) {
            val a = Net.get(RealPositions.RELAY + TripLines.PATH, listOf(TripLines.PARAM to key!!), limit = TripLines.RELAY_WAIT)
            val body = a.body?.takeIf { a.status == 200 }
            val ts = body?.takeIf { TripLines.wellFormed(it) }?.let { TripLines.headerTime(it) }
            val fresh = TripLines.fresh(ts, TripLines.httpDate(a.date) ?: Iso.now(), newestSeen)
            val v = TripLines.after(a.status, ts != null, fresh)
            if (v.use) { good = body; lines = key }
            else {
                pausedUntil = Iso.now() + v.pause
                why = "relay " + (if (a.status < 0) "no answer" else if (a.status != 200) "${a.status}" else if (ts == null) "not a feed" else "too old") +
                    ", again in ${Math.round(v.pause / 60)} min"
            }
        }
        if (good == null) {
            val a = Net.get(TripUpdates.FEED_URL)
            good = a.body?.takeIf { a.status == 200 && it.isNotEmpty() }
        }
        at = Iso.now()
        kept = TripUpdatesKeep.keep(kept, good, at)
        if (good != null) {
            keptLines = lines
            TripLines.headerTime(good)?.let { t -> newestSeen = maxOf(newestSeen ?: t, t) }
        }
        failures = if (good != null) 0 else failures + 1
        // (power P4) the field log says which way it went when that changes (no lines, trips or places)
        val now2 = if (good == null) null else if (lines != null) "trip updates · relay, your lines only" else "trip updates · whole feed ($why)"
        if (now2 != null && now2 != how) { how = now2; nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.RIDE, now2) }
        kept
    }
}
