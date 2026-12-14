package nl.haltewekker.live

/**
 * (0.21.26, iOS 0.54.24 `TripUpdates`) OVapi's GTFS-Realtime trip updates (from KV6): the predicted time of a bus at each
 * of its stops, keyed by the same OVapi trip_id as the positions ([RealPositions.key]) and stop id (what follows
 * "nl-OpenOV_"). Only the trips asked about are read; never throws. docs/due-left-vectors.json.
 */
object TripUpdates {
    const val FEED_URL = "https://gtfs.ovapi.nl/nl/tripUpdates.pb"
    const val EVERY = 60.0

    data class Event(val delay: Int? = null, val time: Double? = null)
    data class Stop(val seq: Int? = null, val stopId: String = "", val arrival: Event? = null, val departure: Event? = null, val skipped: Boolean = false)
    data class Trip(val stops: List<Stop> = emptyList(), val cancelled: Boolean = false)
    data class Feed(val timestamp: Double? = null, val trips: Map<String, Trip> = emptyMap())

    fun parse(buf: ByteArray, want: Set<String>): Feed {
        if (want.isEmpty()) return Feed()
        var ts: Double? = null
        val trips = HashMap<String, Trip>()
        val top = ProtoReader(buf, 0, buf.size)
        while (true) {
            val f = top.next() ?: break
            val v = f.value as? ProtoReader.Value.Bytes ?: continue
            if (f.number == 1L) {
                val h = ProtoReader(buf, v.start, v.end)
                while (true) {
                    val g = h.next() ?: break
                    val x = g.value
                    if (g.number == 3L && x is ProtoReader.Value.Varint && x.v > 0 && x.v < (1L shl 40)) ts = x.v.toDouble()
                }
            } else if (f.number == 2L) {
                val ent = ProtoReader(buf, v.start, v.end)
                while (true) {
                    val g = ent.next() ?: break
                    val b = g.value as? ProtoReader.Value.Bytes ?: continue
                    if (g.number != 3L) continue
                    trip(buf, b.start, b.end, want)?.let { trips[it.first] = it.second }
                }
            }
        }
        return Feed(ts, trips)
    }

    private fun trip(buf: ByteArray, s: Int, e: Int, want: Set<String>): Pair<String, Trip>? {
        var id: String? = null
        var cancelled = false
        val stops = mutableListOf<Pair<Int, Int>>()
        val r = ProtoReader(buf, s, e)
        while (true) {
            val f = r.next() ?: break
            val b = f.value as? ProtoReader.Value.Bytes ?: continue
            if (f.number == 1L) {
                val d = ProtoReader(buf, b.start, b.end)
                while (true) {
                    val g = d.next() ?: break
                    val x = g.value
                    if (g.number == 1L && x is ProtoReader.Value.Bytes) id = ProtoReader.string(buf, x.start, x.end)
                    if (g.number == 4L && x is ProtoReader.Value.Varint) cancelled = x.v == 3L
                }
                if (id == null || id !in want) return null
            } else if (f.number == 2L) stops.add(b.start to b.end)
        }
        val i = id ?: return null
        if (i !in want) return null
        return i to Trip(stops.map { stop(buf, it.first, it.second) }, cancelled)
    }

    private fun stop(buf: ByteArray, s: Int, e: Int): Stop {
        var seq: Int? = null; var stopId = ""; var arr: Event? = null; var dep: Event? = null; var skipped = false
        val r = ProtoReader(buf, s, e)
        while (true) {
            val f = r.next() ?: break
            val x = f.value
            when {
                f.number == 1L && x is ProtoReader.Value.Varint -> seq = if (x.v in 0 until 100_000) x.v.toInt() else null
                f.number == 2L && x is ProtoReader.Value.Bytes -> arr = event(buf, x.start, x.end)
                f.number == 3L && x is ProtoReader.Value.Bytes -> dep = event(buf, x.start, x.end)
                f.number == 4L && x is ProtoReader.Value.Bytes -> stopId = ProtoReader.string(buf, x.start, x.end) ?: ""
                f.number == 5L && x is ProtoReader.Value.Varint -> skipped = x.v == 1L
            }
        }
        return Stop(seq, stopId, arr, dep, skipped)
    }

    private fun event(buf: ByteArray, s: Int, e: Int): Event {
        var delay: Int? = null; var time: Double? = null
        val r = ProtoReader(buf, s, e)
        while (true) {
            val f = r.next() ?: break
            val x = f.value as? ProtoReader.Value.Varint ?: continue
            if (f.number == 1L) delay = x.v.toInt()          // int32: the low 32 bits of the two's complement varint
            if (f.number == 2L && x.v > 0 && x.v < (1L shl 40)) time = x.v.toDouble()
        }
        return Event(delay, time)
    }

    /** "4268125" of "nl-OpenOV_4268125"; null: not an OpenOV stop. */
    fun stopKey(transitousStopId: String): String? = RealPositions.key(transitousStopId)

    /** Its predicted departure at `stopKey` from the stop's own update only (its time, else the timetable's plus its
     *  delay; the arrival without one): main's rule, `docs/due-left-vectors.json` (`TC.Feeds.propagate`'s own part). */
    fun departure(t: Trip?, stopKey: String, scheduled: Double): Double? =
        predicted(t, stopKey, scheduled)?.takeIf { it.how == "own" }?.at

    /**
     * (travel S8b, live-2) Its predicted departure at `stopKey` for the dock: the stop's own update as [departure], else
     * the delay of the nearest earlier stop (GTFS-RT delay propagation, `TC.Feeds.propagate`: the trip's other updates by
     * their own timetable time, strictly before, as the asked stop's seq is not known here). `how` says which ("own",
     * "earlier"). No alarm input reads it (SPEC 2.1). Null: no trip.
     */
    fun predicted(t: Trip?, stopKey: String, scheduled: Double): nl.haltewekker.travelcore.Propagated? {
        if (t == null) return null
        return nl.haltewekker.travelcore.Feeds.propagate(t.stops.map(::update), t.cancelled, stopKey, null, scheduled,
            nl.haltewekker.travelcore.TimeKind.DEP)
    }

    private fun event(e: Event?) = e?.let { nl.haltewekker.travelcore.FeedEvent(it.time, it.delay?.toDouble()) }

    /** One stop update as the core's (`TC.Feeds`). */
    fun update(s: Stop) = nl.haltewekker.travelcore.FeedUpdate(s.seq, s.stopId, event(s.arrival), event(s.departure), s.skipped)

    /** (0.21.27, iOS 0.54.25) Its predicted arrival at the stop, for the ride you're on: the arrival, else the departure.
     *  (travel S8b) Only the stop's own update, as before: it feeds the ride's ETA (`ovLive`, an alarm input, SPEC 2.1). */
    fun arrival(t: Trip?, stopKey: String, scheduled: Double): Double? {
        if (t == null || t.cancelled) return null
        val s = t.stops.firstOrNull { it.stopId == stopKey } ?: return null
        if (s.skipped) return null
        for (ev in listOf(s.arrival, s.departure)) {
            if (ev == null) continue
            ev.time?.let { return it }
            ev.delay?.let { return scheduled + it }
        }
        return null
    }

    /** "trip update · bus 5·6856 · +3 min at your stop", "… · not in it". */
    fun logLine(line: String, tripKey: String, delay: Double?): String {
        val what = "trip update · bus $line·${tripKey.takeLast(4)}"
        if (delay == null) return "$what · not in it"
        val m = Math.round(delay / 60).toInt()
        return "$what · ${if (m >= 0) "+" else ""}$m min at your stop"
    }
}

/**
 * (travel S5, live-3, SPEC 4.11 "feed keep-last-good") The last good trip-updates feed, kept with its own time (`asOf`,
 * when it came in): one failed fetch no longer drops the whole feed. A failed fetch keeps the last good one as it was
 * (same data, same `asOf`: it ages, it is never made new); a good one replaces it. The ages are the core's (`TC.Time`):
 * a kept time is live while `asOf` is at most `RideEta.OV_FRESH` old, may be read up to [MAX_AGE], and is gone after
 * that. Plain values, so the rule is tested (`TripUpdatesKeepTest`). The iOS twin is `TripUpdatesKeep`.
 */
object TripUpdatesKeep {
    /** The kept feed: its bytes, when they came in (null: nothing kept) and whether the last fetch gave these very bytes. */
    class Kept(val data: ByteArray? = null, val asOf: Double? = null, val fresh: Boolean = false)

    /** The most a kept feed is read at all: the core's last-live limit (SPEC 4.2). */
    const val MAX_AGE = 900.0

    /** After a fetch: a good answer (`fetched`) is the feed from `now`; a failed one (null) keeps the last good one. */
    fun keep(old: Kept, fetched: ByteArray?, now: Double): Kept =
        if (fetched != null) Kept(fetched, now, true) else Kept(old.data, old.asOf, false)

    /** The kept data while it may still be read (at most [MAX_AGE] old); null: none, or too old. */
    fun usable(k: Kept, now: Double): ByteArray? {
        val d = k.data ?: return null
        val a = k.asOf ?: return null
        return if (now - a <= MAX_AGE) d else null
    }

    /** A time read from a feed that came in at `asOf` is live at `now` (OVapi's limit, `RideEta.OV_FRESH`, inclusive). */
    fun live(asOf: Double, now: Double): Boolean = now - asOf <= nl.haltewekker.ride.RideEta.OV_FRESH
}
