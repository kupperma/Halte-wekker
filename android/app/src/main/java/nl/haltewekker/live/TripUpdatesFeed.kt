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
 * (power P4 review fix, as iOS) A relay answer is read for a bus only while it answers that bus exactly as the whole feed
 * would (`TripLines.answered`: the bus is in it, or its line is seen there, or the whole feed lately had nothing of that
 * line); else OVapi's whole feed in the same ask, and a line whose bus OVapi files under another route id takes the whole
 * feed for an hour (`TripLines.unsure`). The dock's asks of one pass are noted together ([departures]): one relay ask.
 */
object TripUpdatesFeed {
    private val lock = Mutex()
    /** (travel S5, live-3) The last good feed with when it came in: a failed fetch keeps it (`TripUpdatesKeep`). */
    private var kept = TripUpdatesKeep.Kept()
    /** (power P4) What [kept] holds: null, OVapi's whole feed (it answers every ask); else the relay's answer, asked with
     *  this key ([TripLines.covers]), and what is in it ([held]: [TripLines.answers]). */
    private var keptLines: String? = null
    private var held: TripLines.Held? = null
    private var at = 0.0
    private var failures = 0
    private val logged = HashMap<String, String>()
    /** (power P4) The asks of the last [TripLines.WANT_FOR] s, by trip, each with the line learnt with that trip. */
    private val asks = HashMap<String, TripLines.Ask>()
    /** (power P4) Until when the relay is not asked ([TripLines.after]); the newest header time read; how it went last. */
    private var pausedUntil: Double? = null
    private var newestSeen: Double? = null
    private var how: String? = null
    /** (power P4 review fix) Asked lines the whole feed had nothing of (line -> when): the relay's "not in it" is believed
     *  [TripLines.ABSENT_FOR] s. Lines whose asked bus the whole feed files under another route id (line -> when): their
     *  asks take the whole feed [TripLines.UNSURE_FOR] s. */
    private val absent = HashMap<String, Double>()
    private val unsure = HashMap<String, Double>()

    /** One HTTP ask, the relay's or OVapi's whole feed (url, its parameters, its own time limit in s): [Net.get]. The
     *  clock: the phone's. Replaced only by TripUpdatesFeedTest. */
    internal var ask: suspend (String, List<Pair<String, String>>, Double?) -> nl.haltewekker.data.NetAnswer =
        { u, p, l -> Net.get(u, p, limit = l) }
    internal var clock: () -> Double = { Iso.now() }

    /** Forgets the kept feed and all learnt with it (TripUpdatesFeedTest only). */
    internal suspend fun forget() = lock.withLock {
        kept = TripUpdatesKeep.Kept(); keptLines = null; held = null; at = 0.0; failures = 0; logged.clear(); asks.clear()
        pausedUntil = null; newestSeen = null; how = null; absent.clear(); unsure.clear()
    }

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
    suspend fun departure(r: Ride, fetch: Boolean = true): Fed? = departures(listOf(r), fetch).firstOrNull()

    /** (power P4 review fix, iOS `departures`) [departure] for each of `rides` at once (one per ride, in order): every ask
     *  is noted before the one fetch, so the relay is asked once for all their lines. */
    suspend fun departures(rides: List<Ride>, fetch: Boolean = true): List<Fed?> = withContext(Dispatchers.Default) {
        val keyed = rides.map { r -> RealPositions.key(r.tripId)?.let { t -> TripUpdates.stopKey(r.fromId)?.let { s -> t to s } } }
        val ask = rides.filterIndexed { i, _ -> keyed[i] != null }.map { it.tripId }
        if (ask.isEmpty()) return@withContext rides.map { null }
        val (k, covered) = fetchIfDue(ask, TripUpdatesPace.FETCH_SLACK, paced = fetch)
        val b = (if (covered) TripUpdatesKeep.usable(k, clock()) else null) ?: return@withContext rides.map { null }
        val asOf = k.asOf ?: return@withContext rides.map { null }
        val parsed = TripUpdates.parse(b, keyed.mapNotNull { it?.first }.toSet())
        rides.mapIndexed { i, r ->
            val (t, s) = keyed[i] ?: return@mapIndexed null
            val p = TripUpdates.predicted(parsed.trips[t], s, r.scheduledDeparture)
            val dep = p?.at
            val line = TripUpdates.logLine(r.line, t, dep?.let { it - r.scheduledDeparture }) + if (p?.how == "earlier") " (an earlier stop's)" else ""
            val log = lock.withLock { if (logged[t] != line) { logged[t] = line; true } else false }
            if (log) nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.RIDE, line)
            dep?.let { Fed(it, asOf) }
        }
    }

    /** (0.21.27, iOS 0.54.25) The predicted arrival of the trip `tripId` (Transitous's) at the stop `stopId` (Transitous's,
     *  your stop on the ride); null: not in the feed (or the feed didn't come). (travel S5) Only from a feed whose last
     *  fetch gave it (never the one kept after a failure): the ride's time is an alarm input (SPEC 2.1), so it reads
     *  exactly what it read before. (power P4 review fix) A relay answer only while it answers this bus as the whole feed
     *  would ([TripLines.answered]); else the whole feed is fetched in the same ask. */
    suspend fun arrival(tripId: String, stopId: String, scheduled: Double, line: String): Double? = withContext(Dispatchers.Default) {
        val t = RealPositions.key(tripId) ?: return@withContext null
        val s = TripUpdates.stopKey(stopId) ?: return@withContext null
        val (k, covered) = fetchIfDue(listOf(tripId))
        val b = (if (k.fresh && covered) k.data else null) ?: return@withContext null
        val arr = TripUpdates.arrival(TripUpdates.parse(b, setOf(t)).trips[t], s, scheduled)
        val ln = TripUpdates.logLine(line, t, arr?.let { it - scheduled })
        val log = lock.withLock { if (logged[t] != ln) { logged[t] = ln; true } else false }
        if (log) nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.RIDE, ln)
        arr
    }

    /** (power P4 review fix) The asked buses as [TripLines] takes them (OVapi trip key, line), each ask noted for
     *  [TripLines.lineSet] with its line ([TripLines.route]: none while that line is unsure). Under [lock]. */
    private fun note(trips: List<String>, now: Double): List<TripLines.Want> {
        unsure.values.removeAll { now - it >= TripLines.UNSURE_FOR }
        absent.values.removeAll { now - it > TripLines.ABSENT_FOR || now < it - 1 }
        val out = ArrayList<TripLines.Want>()
        for (trip in trips) {
            val route = TripLines.route(TripRoutes.of(trip), unsure, now)
            asks[trip] = TripLines.Ask(trip, route, now)
            RealPositions.key(trip)?.let { out += TripLines.Want(it, TripLines.line(route)) }
        }
        asks.values.removeAll { now - it.at > TripLines.WANT_FOR }
        return out
    }

    /** The feed, fetched again once it's `TripUpdates.EVERY` old (after failures: 1, 2, 4… minutes, at most 10). (travel
     *  S5, live-3) A failed fetch keeps the last good feed with its own `asOf` (`TripUpdatesKeep.keep`); it used to drop it.
     *  (power P2 review fix) `slack`: the paced dock and watch ask only ([TripUpdatesPace.fetchDue]); the ride's arrival
     *  ask passes none, exactly as before. `paced` false: the feed kept (a way that newly asks shows its time at once).
     *  (power P4) `trips`: the Transitous trips asked about; when the kept feed is a relay answer that doesn't answer them
     *  ([TripLines.answered]) and the last fetch went well, the feed is fetched at once (a few KB). A relay answer that
     *  doesn't answer them is not used: OVapi's whole feed in the same fetch (review fix, as iOS). With the feed kept:
     *  whether it answers `trips` (false: read nothing from it). */
    private suspend fun fetchIfDue(trips: List<String>, slack: Double = 0.0, paced: Boolean = true): Pair<TripUpdatesKeep.Kept, Boolean> = lock.withLock {
        val now = clock()
        val want = note(trips, now)
        val covered = TripLines.answered(keptLines, held, want, absent, now)
        if (!TripLines.fetchNow(kept.data != null, failures, covered, paced,
                TripUpdatesPace.fetchDue(now - at, failures, slack))) return@withLock kept to covered
        val key = TripLines.lineSet(asks.values.toList(), now)
        var good: ByteArray? = null
        var lines: String? = null
        var got: TripLines.Held? = null
        var why = if (key == null) TripLines.Why.NO_KEY else TripLines.Why.PAUSED
        var status = -1
        if (TripLines.useRelay(key, pausedUntil, now)) {
            val a = ask(RealPositions.RELAY + TripLines.PATH, listOf(TripLines.PARAM to key!!), TripLines.RELAY_WAIT)
            val body = a.body?.takeIf { a.status == 200 }
            val ts = body?.takeIf { TripLines.wellFormed(it) }?.let { TripLines.headerTime(it) }
            val fresh = TripLines.fresh(ts, TripLines.httpDate(a.date) ?: clock(), newestSeen)
            val v = TripLines.after(a.status, ts != null, fresh)
            status = a.status
            why = if (a.status != 200) TripLines.Why.STATUS else if (ts == null) TripLines.Why.NOT_FEED else if (!fresh) TripLines.Why.OLD else TripLines.Why.RELAY
            if (v.use) {
                // (review fix, iOS `answers`) only when it answers every asked bus as the whole feed would
                val sc = TripLines.scan(body!!)
                val h = TripLines.Held(sc.lines, sc.trips.keys)
                if (TripLines.answered(key, h, want, absent, clock())) { good = body; lines = key; got = h }
                else why = TripLines.Why.NOT_SEEN
            } else pausedUntil = clock() + v.pause
        }
        if (good == null) {
            val a = ask(TripUpdates.FEED_URL, emptyList(), null)
            good = a.body?.takeIf { a.status == 200 && it.isNotEmpty() }
            // (review fix, iOS) the relay's answer missed an asked bus and its line: which of those lines the whole feed
            // has nothing of (the relay is believed a while), and which it files their bus under another route id
            if (good != null && why == TripLines.Why.NOT_SEEN) {
                val sc = TripLines.scan(good, want.mapNotNull { it.line }.toSet(), want.map { it.trip }.toSet())
                val t = clock()
                for (l in TripLines.absent(want, sc)) absent[l] = t
                val u = TripLines.unsure(want, sc)
                for (l in u) unsure[l] = t
                if (u.isNotEmpty()) why = TripLines.Why.UNSURE
            }
        }
        at = clock()
        kept = TripUpdatesKeep.keep(kept, good, at)
        if (good != null) {
            keptLines = lines
            held = got
            TripLines.headerTime(good)?.let { t -> newestSeen = maxOf(newestSeen ?: t, t) }
        }
        failures = if (good != null) 0 else failures + 1
        // (power P4) the net log says which way it went when that changes (counts and reasons only: no line, trip or
        // place; review fix: the net log as iOS, never the ride's own, no pause times, and no new line for a pause that
        // went well (the failure that started it is the line), so a relay that keeps failing writes one line, not two
        // every 10 minutes)
        val way = TripLines.logLine(why, key?.split(',')?.size ?: 0, good != null, status)
        if (way != how && !(why == TripLines.Why.PAUSED && good != null)) {
            how = way; nl.haltewekker.logs.FieldLog.add(nl.haltewekker.logs.FieldEntry.Kind.NET, way)
        }
        kept to (good == null && covered || good != null && TripLines.answered(keptLines, held, want, absent, at))
    }
}
