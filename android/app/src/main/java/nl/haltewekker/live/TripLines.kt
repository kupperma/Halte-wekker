package nl.haltewekker.live

/**
 * (0.23.3, power wave P4, PLAN 3.1, DECISIONS D4 / D21, iOS `TripLines`) OVapi's bus times (`TripUpdates`, the whole
 * country, about 2 MB) asked first from the app's own relay for only the lines being watched (`/ov/v1/tripupdates`,
 * relay/ov-lines.js): the answer is in OVapi's own format (its header and each entity byte for byte), so
 * [TripUpdates.parse] reads it exactly as it reads the whole feed. The app asks by line only (OVapi route ids, learnt only
 * from the same Transitous answer as the trip: [TripRoutes]), never by trip, stop or place, and asks OVapi's whole feed
 * whenever it can't name the lines with certainty or the relay's answer is missing, fails, is not a feed or is too old.
 * Plain values only: docs/trip-lines-vectors.json (TripLinesTest; iOS checks the same).
 */
object TripLines {
    const val PATH = "/ov/v1/tripupdates"
    const val PARAM = "lines"
    const val MAX_LINES = 8
    /** A line asked for stays in the asks this long (s). */
    const val WANT_FOR = 600.0
    /** A relay answer's header timestamp may be this old when the relay sent it (s)… */
    const val MAX_AGE = 120.0
    /** …and this far ahead of the relay's clock (s). */
    const val AHEAD = 60.0
    /** After a 400, 404, 410, 429 or 501 (no such route on today's relay, not set up, its day spent): the whole feed this long. */
    const val PAUSE_GONE = 21_600.0
    /** After any other failure (no answer, 5xx, not a feed, too old). */
    const val PAUSE_FAIL = 600.0
    /** The relay ask's own time limit (s), so the whole feed still has time after it. */
    const val RELAY_WAIT = 4.0

    private val LINE = Regex("^[A-Za-z0-9._:-]{1,40}$")
    private const val OPEN_OV = "nl-OpenOV_"

    /** Transitous's routeId → the OVapi route id the relay filters by (after the first "nl-OpenOV_"); null: not one. */
    fun line(routeId: String?): String? {
        val r = routeId ?: return null
        val i = r.indexOf(OPEN_OV)
        if (i < 0) return null
        val l = r.substring(i + OPEN_OV.length)
        return if (LINE.matches(l)) l else null
    }

    /** One ask of the feed: a Transitous trip, the routeId learnt with that very trip (null: none), when it asked. */
    data class Ask(val trip: String, val route: String?, val at: Double)

    /** The key the relay is asked with ("7001,7002"); null: ask OVapi's whole feed (a line not known, none, too many). */
    fun lineSet(asks: List<Ask>, now: Double): String? {
        val lines = sortedSetOf<String>()
        for (a in asks) {
            if (now - a.at > WANT_FOR) continue
            if (RealPositions.key(a.trip) == null) continue
            lines += line(a.route) ?: return null
        }
        if (lines.isEmpty() || lines.size > MAX_LINES) return null
        return lines.joinToString(",")
    }

    /** The feed kept (asked with `keptLines`; null: OVapi's whole feed) can answer an ask for `need` (null: not known). */
    fun covers(keptLines: String?, need: String?): Boolean {
        if (keptLines == null) return true
        if (need == null) return false
        return keptLines.split(',').contains(need)
    }

    /** A relay answer is not older than the whole feed would be: its header time `feedTs`, when the relay sent it
     *  (`servedAt`: its Date header, else the phone's clock when it came), the newest header time read from either feed. */
    fun fresh(feedTs: Double?, servedAt: Double, newestSeen: Double?): Boolean {
        val t = feedTs ?: return false
        if (servedAt - t > MAX_AGE || t - servedAt > AHEAD) return false
        return newestSeen == null || t >= newestSeen
    }

    /** The answer is a FeedMessage the whole feed's parse can read: every top-level field reads exactly to the end, and a
     *  header (field 1) whose fields read to its end holds a timestamp (field 3) above 0 and below 2^40. */
    fun wellFormed(b: ByteArray): Boolean {
        var hasTs = false
        var i = 0
        while (i < b.size) {
            val key = varint(b, i, b.size) ?: return false
            i = key.second
            val f = key.first ushr 3
            val w = (key.first and 7).toInt()
            if (f <= 0) return false
            if (w == 2) {
                val n = varint(b, i, b.size) ?: return false
                val s = n.second
                if (n.first < 0 || n.first > (b.size - s).toLong()) return false
                val e = s + n.first.toInt()
                if (f == 1L) hasTs = header(b, s, e) || hasTs
                i = e
            } else i = skip(b, i, b.size, w) ?: return false
        }
        return hasTs
    }

    private fun header(b: ByteArray, s: Int, e: Int): Boolean {
        var ts = false
        var i = s
        while (i < e) {
            val key = varint(b, i, e) ?: return false
            i = key.second
            val f = key.first ushr 3
            val w = (key.first and 7).toInt()
            if (f <= 0) return false
            if (f == 3L && w == 0) {
                val v = varint(b, i, e) ?: return false
                i = v.second
                if (v.first > 0 && v.first < (1L shl 40)) ts = true
            } else i = skip(b, i, e, w) ?: return false
        }
        return ts
    }

    private fun varint(b: ByteArray, start: Int, end: Int): Pair<Long, Int>? {
        var r = 0L
        var shift = 0
        var i = start
        while (i < end && shift < 64) {
            val c = b[i].toInt() and 0xff; i++
            r = r or ((c and 0x7f).toLong() shl shift)
            if (c < 0x80) return r to i
            shift += 7
        }
        return null
    }

    private fun skip(b: ByteArray, i: Int, end: Int, w: Int): Int? = when (w) {
        0 -> varint(b, i, end)?.second
        1 -> if (end - i >= 8) i + 8 else null
        5 -> if (end - i >= 4) i + 4 else null
        2 -> varint(b, i, end)?.let { (n, s) -> if (n >= 0 && n <= (end - s).toLong()) s + n.toInt() else null }
        else -> null
    }

    /** The header timestamp of a feed (its first header, read as [TripUpdates.parse] reads it); null: none. Lenient: for
     *  the whole feed too, whose header comes first ([wellFormed] is the strict check of a relay answer). */
    fun headerTime(b: ByteArray): Double? {
        val top = ProtoReader(b, 0, b.size)
        while (true) {
            val f = top.next() ?: return null
            val v = f.value as? ProtoReader.Value.Bytes ?: continue
            if (f.number != 1L) continue
            var ts: Double? = null
            val h = ProtoReader(b, v.start, v.end)
            while (true) {
                val g = h.next() ?: break
                val x = g.value
                if (g.number == 3L && x is ProtoReader.Value.Varint && x.v > 0 && x.v < (1L shl 40)) ts = x.v.toDouble()
            }
            return ts
        }
    }

    /** An HTTP Date header ("Tue, 01 Jan 2030 10:00:00 GMT") in seconds since 1970; null: none or not one. */
    fun httpDate(h: String?): Double? = try {
        h?.let { java.time.ZonedDateTime.parse(it, java.time.format.DateTimeFormatter.RFC_1123_DATE_TIME).toEpochSecond().toDouble() }
    } catch (_: Exception) { null }

    /** What one relay ask leads to: use its answer, or OVapi's whole feed now and for `pause` s. */
    data class After(val use: Boolean, val pause: Double)

    private val GONE = setOf(400, 404, 410, 429, 501)

    /** `status`: the HTTP status (-1: no answer or its time limit passed). */
    fun after(status: Int, wellFormed: Boolean, fresh: Boolean): After = when {
        status == 200 && wellFormed && fresh -> After(true, 0.0)
        status in GONE -> After(false, PAUSE_GONE)
        else -> After(false, PAUSE_FAIL)
    }

    /** (Android host) An ask fetches now: when its paced fetch is due (`paced` and `due`, as before P4), or when a feed is
     *  kept (`hasKept`) that doesn't hold its line ([covers]) and the last fetch went well (`failures` 0: a failing one
     *  keeps its back-off). */
    fun fetchNow(hasKept: Boolean, failures: Int, keptLines: String?, need: String?, paced: Boolean, due: Boolean): Boolean =
        (paced && due) || (hasKept && failures == 0 && !covers(keptLines, need))

    /** This fetch asks the relay first: a key, and no pause on (`pausedUntil`, null: never paused). */
    fun useRelay(key: String?, pausedUntil: Double?, now: Double): Boolean =
        key != null && (pausedUntil == null || now >= pausedUntil)
}

/**
 * (0.23.3, power P4) Which OVapi line each trip is on, learnt only where Transitous names both in the same answer (a plan's
 * leg, a board's departure, a trip): [TripLines.Ask.route]. A trip never learnt has no line, and its ask goes to OVapi's
 * whole feed. Bounded; in memory only (a new start learns again from the next plan, board or trip).
 */
object TripRoutes {
    private const val MAX = 4000
    private val routes = object : LinkedHashMap<String, String>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?) = size > MAX
    }

    /** From one Transitous object: its tripId and its routeId (either may be missing). */
    fun note(tripId: String?, routeId: String?) {
        if (tripId.isNullOrEmpty() || routeId.isNullOrEmpty()) return
        synchronized(routes) { if (routes[tripId] != routeId) routes[tripId] = routeId }
    }

    /** The routeId learnt with this Transitous trip; null: none. */
    fun of(tripId: String): String? = synchronized(routes) { routes[tripId] }

    fun clear() = synchronized(routes) { routes.clear() }
}
