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
     *  kept (`hasKept`) that doesn't answer its buses (`covered`: [answered]) and the last fetch went well (`failures` 0: a
     *  failing one keeps its back-off). */
    fun fetchNow(hasKept: Boolean, failures: Int, covered: Boolean, paced: Boolean, due: Boolean): Boolean =
        (paced && due) || (hasKept && failures == 0 && !covered)

    /** This fetch asks the relay first: a key, and no pause on (`pausedUntil`, null: never paused). */
    fun useRelay(key: String?, pausedUntil: Double?, now: Double): Boolean =
        key != null && (pausedUntil == null || now >= pausedUntil)

    // (power P4 review fix, iOS `answers` / `absent` / `unsure`) A relay answer answers a bus exactly as the whole feed
    // would, or the whole feed is fetched: the relay files a bus by the route id in OVapi's own trip update, the app names
    // its line by Transitous's routeId, and a bus where the two differ would be missing from every relay answer (the
    // ride's arrival is an alarm input). docs/trip-lines-vectors.json (answers, absent, unsure, route, scan).

    /** An asked line the whole feed has nothing of either ([absent]): the relay's "not in it" is believed this long (s). */
    const val ABSENT_FOR = 300.0
    /** A line whose asked bus the whole feed files under another route id ([unsure]): its asks count as a line not known
     *  (OVapi's whole feed) this long (s). */
    const val UNSURE_FOR = 3600.0

    /** What a kept relay answer holds: the route ids seen in it and the trips in it (OVapi trip keys). */
    data class Held(val seen: Set<String>, val trips: Set<String>)

    /** One asked bus: its OVapi trip key ([RealPositions.key]) and its line ([line]; null: not known). */
    data class Want(val trip: String, val line: String?)

    /** A light read of a feed ([scan]): its header time, the route ids of its trip updates and, by trip key, each one's
     *  route id ("" for none). */
    data class Scan(val timestamp: Double? = null, val lines: Set<String> = emptySet(), val trips: Map<String, String> = emptyMap())

    /** The routeId learnt with a trip (`route`, null: none) as the asks use it: null while its line is unsure (marked in
     *  `unsure` (line -> when) less than [UNSURE_FOR] s ago, or at a time ahead of `now`), so the ask takes OVapi's whole
     *  feed ([lineSet], [covers]). */
    fun route(route: String?, unsure: Map<String, Double>, now: Double): String? {
        val r = route ?: return null
        val l = line(r) ?: return r
        val at = unsure[l] ?: return r
        return if (now - at < UNSURE_FOR) null else r
    }

    /** The kept answer answers `want` exactly as the whole feed would (with [covers] for its lines): the whole feed (`held`
     *  null) answers everything; a relay answer a bus that is in it, or whose line is seen in it (other buses of that line
     *  are there: a bus missing from it is missing from the whole feed too), or whose line the whole feed had nothing of
     *  within [ABSENT_FOR] s (`absent`: line -> when). Otherwise the whole feed. */
    fun answers(held: Held?, want: List<Want>, absent: Map<String, Double>, now: Double): Boolean {
        val h = held ?: return true
        for (w in want) {
            val l = w.line ?: return false
            if (w.trip in h.trips || l in h.seen) continue
            val a = absent[l] ?: return false
            if (now - a > ABSENT_FOR || now < a - 1) return false
        }
        return true
    }

    /** The feed kept (asked with `keptLines`, holding `held`; both null: OVapi's whole feed) answers every one of `want`:
     *  each line is one it was asked for ([covers]) and [answers]. */
    fun answered(keptLines: String?, held: Held?, want: List<Want>, absent: Map<String, Double>, now: Double): Boolean =
        want.all { covers(keptLines, it.line) } && answers(held, want, absent, now)

    /** After a whole feed (its [scan]): the asked lines it has no entity of, none of their asked buses in it either (a bus
     *  found there on another line makes its line [unsure] instead). */
    fun absent(want: List<Want>, scan: Scan): Set<String> {
        val out = sortedSetOf<String>()
        for (w in want) {
            val l = w.line ?: continue
            if (l in scan.lines || scan.trips.containsKey(w.trip)) continue
            out += l
        }
        return out - unsure(want, scan)
    }

    /** After a whole feed: the asked lines whose asked bus is in it under another route id (or none): the relay can't
     *  answer for them, so their buses take the whole feed ([UNSURE_FOR]). */
    fun unsure(want: List<Want>, scan: Scan): Set<String> {
        val out = sortedSetOf<String>()
        for (w in want) {
            val l = w.line ?: continue
            val r = scan.trips[w.trip] ?: continue
            if (r != l) out += l
        }
        return out
    }

    /** The light read: only the header time and each trip update's trip id and route id (never the stops: the times are
     *  [TripUpdates.parse]'s). `lines` / `trips`: keep only these (null: all). Never throws ([ProtoReader]). */
    fun scan(b: ByteArray, lines: Set<String>? = null, trips: Set<String>? = null): Scan {
        var ts: Double? = null
        val seen = HashSet<String>()
        val byTrip = HashMap<String, String>()
        val top = ProtoReader(b, 0, b.size)
        while (true) {
            val f = top.next() ?: break
            val v = f.value as? ProtoReader.Value.Bytes ?: continue
            if (f.number == 1L) {
                val h = ProtoReader(b, v.start, v.end)
                while (true) {
                    val g = h.next() ?: break
                    val x = g.value
                    if (g.number == 3L && x is ProtoReader.Value.Varint && x.v > 0 && x.v < (1L shl 40)) ts = x.v.toDouble()
                }
            } else if (f.number == 2L) {
                val ent = ProtoReader(b, v.start, v.end)
                while (true) {
                    val g = ent.next() ?: break
                    val tu = g.value as? ProtoReader.Value.Bytes ?: continue
                    if (g.number != 3L) continue
                    val r = ProtoReader(b, tu.start, tu.end)
                    while (true) {
                        val t = r.next() ?: break
                        val d = t.value as? ProtoReader.Value.Bytes ?: continue
                        if (t.number != 1L) continue
                        var id: String? = null
                        var rid: String? = null
                        val dr = ProtoReader(b, d.start, d.end)
                        while (true) {
                            val k = dr.next() ?: break
                            val x = k.value as? ProtoReader.Value.Bytes ?: continue
                            if (k.number == 1L) id = ProtoReader.string(b, x.start, x.end)
                            if (k.number == 5L) rid = ProtoReader.string(b, x.start, x.end)
                        }
                        if (!rid.isNullOrEmpty() && (lines == null || rid in lines)) seen += rid
                        if (!id.isNullOrEmpty() && (trips == null || id in trips)) byTrip[id] = rid ?: ""
                        break
                    }
                }
            }
        }
        return Scan(ts, seen, byTrip)
    }

    /** Why one fetch took OVapi's whole feed (or [RELAY]: the relay's answer is the feed), for the field log. */
    enum class Why { RELAY, NO_KEY, PAUSED, STATUS, NOT_FEED, OLD, NOT_SEEN, UNSURE }

    /** The net log's line for where the bus times came from (iOS `logLine`): counts and reasons only, no line, trip or
     *  place. `status`: the relay's HTTP status for [Why.STATUS] (-1: no answer). No pause times in it, so a relay that
     *  keeps failing writes the same line again and again (logged only when it changes). */
    fun logLine(why: Why, lines: Int, ok: Boolean, status: Int = -1): String {
        val tail = if (ok) "" else " · failed"
        if (why == Why.RELAY) return "bus times · from the relay, $lines line${if (lines == 1) "" else "s"}$tail"
        val text = when (why) {
            Why.NO_KEY -> "a line not known"
            Why.PAUSED -> "the relay paused after a failure"
            Why.STATUS -> if (status < 0) "the relay didn't answer" else "the relay said $status"
            Why.NOT_FEED -> "the relay's answer is not a feed"
            Why.OLD -> "the relay's answer is too old"
            Why.NOT_SEEN -> "a bus and its line not in the relay's answer"
            Why.UNSURE -> "a bus under another line id"
            Why.RELAY -> ""
        }
        return "bus times · the whole feed ($text)$tail"
    }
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
