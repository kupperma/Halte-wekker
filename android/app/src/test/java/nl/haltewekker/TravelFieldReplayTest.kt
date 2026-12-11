package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.J
import nl.haltewekker.travelcore.LookIn
import nl.haltewekker.travelcore.Ride
import nl.haltewekker.travelcore.Start
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/**
 * L3b local field replay (VECTORS-PLAN 7.3): `./gradlew --no-daemon testReleaseUnitTest -Dtravel.field=<dir>` replays
 * every `*.json` session draft of `tools/travel/log2events.mjs` in `<dir>` through the core, in normal and sparse mode,
 * and prints aggregates only (sessions, events, violations by INV, stops, sparse drift). Skipped when the property is
 * unset, so CI never sees personal data; the drafts never enter the repository.
 *
 * S1a replays the dock sessions' `watch` fragments (watching on/off, the docked vehicle, live or not, held) and `look`
 * lines as watch looks. (S1u) The log has no timetable departure at your stop; a look's anchor is a stand line's
 * departure ("leaves 08:21") of the docked line when logged, else the docked trip's start at its first stop ("starts
 * 08:01", "(started 07:52)"), the earliest it can leave your stop. So the "keeps watching" score (dock-6 evidence: the
 * old rule, first anchor + 20 min, would stop, the core does not) counts the anchored dock sessions; the verdict comes
 * from the holds only (no position), so it is a rough count, never gated.
 * S1b replays the ride sessions with `ride eta` lines ([rides]): each line is a ride snapshot of the vehicle the session
 * started on (its predicted time a live Transitous time at your stop, the metres left, the speed, the stops left), every
 * other line of the session a clock tick. Scored: the longest swing of the frame's arrival between two events with no
 * new time (VECTORS-PLAN 7.3: at most 60 s), against the legacy shown time's over the same lines, and the violations.
 * S2a replays the dock sessions' `wait` looks (`WaitStart`'s own, the looks the Android watching sends to the start gate)
 * through the gate with the host's ready rule: `WaitStart`'s start is `ready` for its own `pick` ([gateLooks]). Scored
 * ([gateScore]): missed starts (`WaitStart` started, the gate neither started nor asked loudly), wrong starts (the gate
 * started another vehicle than the one you rode, the session's truth), looks from `WaitStart`'s first start to the gate's,
 * looks where the place's pick was not the gate's best, and starts that carry the long-way flag.
 */
class TravelFieldReplayTest {
    /** One session draft as watch looks (VECTORS-PLAN 4.1 event shape); null for a session S1a does not replay. */
    fun looks(draft: JsonObject): List<JsonObject>? {
        if (J.str(draft["session"])?.startsWith("dock") != true) return null
        val tz = J.int(draft["tz"]) ?: 3600
        var watching = false
        var vehicle: String? = null
        var hold = "none"
        val starts = mutableMapOf<String, Double>()
        val leaves = mutableMapOf<String, Double>()
        val out = mutableListOf<JsonObject>()
        for (e in J.arr(draft["events"]).map { it.jsonObject }.sortedBy { J.num(it["t"])!! }) {
            val t = J.num(e["t"])!!
            val w = J.obj(e["watch"])
            val l = J.obj(e["look"])
            if (w != null) {
                J.bool(w["watching"])?.let { watching = it }
                J.str(w["vehicle"])?.let { vehicle = it }
                J.str(w["hold"])?.let { hold = it }
                J.num(w["starts"])?.let { x -> J.str(w["vehicle"])?.let { starts[it] = x } }
                J.num(w["leaves"])?.let { x -> J.str(w["line"])?.let { leaves[it] = x } }
            } else if (l != null) {
                if (J.str(l["held"]) == null) hold = "none"
            } else continue
            val anchor = vehicle?.let { v -> leaves[v.substringBefore("·")] ?: starts[v] }
            out += buildJsonObject {
                put("t", t)
                put("watch", buildJsonObject {
                    put("tz", tz)
                    put("watching", watching)
                    put("idle", true)
                    vehicle?.let { put("dockedKey", "$it|${anchor?.toLong() ?: ""}") }
                    anchor?.let { put("anchor", it) }
                    put("line", vehicle ?: "")
                    put("verdict", if (hold == "none") "left" else "toCome")
                    put("hold", hold)
                    put("movedMax", 0)
                })
            }
        }
        return out
    }

    /** "IC", "SPR", "Sprinter" … from a logged vehicle key ("IC·…"): a train. */
    private val trainLine = Regex("^(IC|ICD|ICE|ICNG|SPR|Sprinter|Intercity|EC|THA|EST|RE|RB|NS|IR)$", RegexOption.IGNORE_CASE)

    /**
     * One ride session's `ride eta` lines as ride events (S1b), with a clock tick at every other line of the session after
     * the first; null without a `ride eta` line. The leg has neutral stops (the log has none); the times bind by the
     * leg's stop key. `shown` keeps the legacy shown time of each line for the legacy swing.
     */
    fun rides(draft: JsonObject): List<JsonObject>? {
        if (J.str(draft["session"])?.startsWith("ride") != true) return null
        val tz = J.int(draft["tz"]) ?: 3600
        val events = J.arr(draft["events"]).map { it.jsonObject }.sortedBy { J.num(it["t"])!! }
        if (events.none { it["ridePatch"] != null }) return null
        val start = events.firstNotNullOfOrNull { J.obj(it["start"]) }
        val key = start?.let { J.str(it["vehicleKey"]) } ?: J.obj(events.first { it["ridePatch"] != null }["ridePatch"])
            ?.let { p -> J.arr(p["times"]).firstOrNull()?.let { J.str(it.jsonObject["owner"]) } } ?: "V"
        val line = key.substringBefore("·")
        val kind = if (trainLine.matches(line)) "train" else "bus"
        val title = Ride.plannedTitle(line, kind)
        val to = buildJsonObject { put("name", "To"); put("short", "To"); put("key", "stop:to") }
        val base = buildJsonObject {
            put("tz", tz); put("phase", "riding")
            put("legNo", J.int(start?.get("legNo")) ?: 0); put("legCount", J.int(start?.get("legCount")) ?: 1)
            put("leg", buildJsonObject {
                put("from", buildJsonObject { put("name", "From"); put("short", "From"); put("key", "stop:from") })
                put("to", to); put("kind", kind); put("line", line); put("plannedTripId", key); put("headsign", "")
            })
            put("vehicle", buildJsonObject { put("tripId", key); put("line", line); put("kind", kind); put("headsign", ""); put("title", title); put("how", "gps") })
            put("routeVersion", 0); put("choosing", 1)
        }
        val out = mutableListOf<JsonObject>()
        var riding = false
        for (e in events) {
            val t = J.num(e["t"])!!
            val p = J.obj(e["ridePatch"])
            if (p == null) {
                if (riding) out += buildJsonObject { put("t", t); put("clock", true) }
                continue
            }
            riding = true
            // A line without the owner logged is the session's own vehicle's time (the legacy wake time).
            val times = J.arr(p["times"]).map { x ->
                JsonObject(mapOf("owner" to JsonPrimitive(key)) + x.jsonObject.filterValues { it != kotlinx.serialization.json.JsonNull } + ("stopKey" to JsonPrimitive("stop:to")))
            }
            val ride = JsonObject(base + listOfNotNull(
                "times" to kotlinx.serialization.json.JsonArray(times),
                J.num(p["straightM"])?.let { "straightM" to JsonPrimitive(it) },
                J.num(p["speedKmh"])?.let { "speed" to JsonPrimitive(it / 3.6) },
                J.int(p["stopsLeft"])?.let { "stopsLeft" to JsonPrimitive(it) },
                J.num(p["shown"])?.let { "legacyArrival" to JsonPrimitive(it) },
            ))
            out += buildJsonObject { put("t", t); put("ride", ride) }
        }
        return out
    }

    /**
     * (S2a) One dock session's `wait` looks as the start gate's looks, as the Android watching sends them (`place: board`;
     * `RideService.gateLook`, `StartLook.candidate`); null for a session S2a does not replay. `WaitStart`'s start is the
     * look's `ready` for its own `pick` (the host's rule). The log has no costs: the logged order is the matcher's, each
     * next row 21 s behind the one before (so no tie the log cannot show). A train's position has no age of its own (NS
     * stamps it when fetched: live-14), so a train by GPS is E2 at most, as both hosts now send it. The docked vehicle
     * (watch fragments) is `docked`; its verdict from the holds, as [looks].
     */
    fun gateLooks(draft: JsonObject): List<LookIn>? {
        if (J.str(draft["session"])?.startsWith("dock") != true) return null
        val tz = J.int(draft["tz"]) ?: 3600
        var vehicle: String? = null
        var hold = "none"
        val out = mutableListOf<LookIn>()
        for (e in J.arr(draft["events"]).map { it.jsonObject }.sortedBy { J.num(it["t"])!! }) {
            J.obj(e["watch"])?.let { w -> J.str(w["vehicle"])?.let { vehicle = it }; J.str(w["hold"])?.let { hold = it } }
            val l = J.obj(e["look"]) ?: continue
            if (J.str(l["held"]) == null) hold = "none"
            if (J.str(l["place"]) != "wait") continue
            val start = J.str(l["verdict"]) == "start"
            val pick = if (start) J.str(l["best"]) else null
            val cs = J.arr(l["candidates"]).map { it.jsonObject }.withIndex().map { (i, c) ->
                val key = J.str(c["key"])!!
                val kind = J.str(c["kind"]) ?: "bus"
                val ev = J.str(c["evidence"])
                val fail = J.str(c["fail"])
                LookIn.Candidate(key = key, line = J.str(c["line"]) ?: "", kind = kind,
                    evidence = when (ev) { "gps" -> LookIn.Evidence.GPS; "live" -> LookIn.Evidence.LIVE; "timetable", "route" -> LookIn.Evidence.TIMETABLE; else -> LookIn.Evidence.SPEED },
                    costS = i * (Start.TIE_S + 1), fail = fail,
                    gpsAgeS = if (ev == "gps" && kind != "train") J.num(c["gpsAgeS"]) else null,
                    movesWithYou = ev == "gps" && fail == null, onYourRoad = fail == null,
                    planned = J.bool(c["planned"]) == true || ev == "route", docked = vehicle == key)
            }
            out += LookIn(t = J.num(e["t"])!!, tz = tz, place = "board", movingMps = J.num(l["movingMps"]) ?: 0.0,
                movingS = J.num(l["movingS"]) ?: 0.0, roughAcc = J.num(l["roughAcc"]), ready = pick != null, pick = pick,
                watched = vehicle?.let { LookIn.Watched(it, it.substringBefore("·"), if (hold == "none") "left" else "toCome") },
                candidates = cs)
        }
        return out
    }

    /** (S2a) A gate replay's aggregate ([gateScore]). */
    data class GateScore(
        val sessions: Int = 0, val looks: Int = 0, val wanted: Int = 0, val started: Int = 0, val missed: Int = 0,
        val short: Int = 0, val loud: Int = 0, val wrong: Int = 0, val placeWrong: Int = 0, val truths: Int = 0, val pickApart: Int = 0,
        val flagged: Int = 0, val maxLooks: Int = 0, val violations: Map<String, Int> = emptyMap(),
    ) {
        operator fun plus(o: GateScore) = GateScore(sessions + o.sessions, looks + o.looks, wanted + o.wanted, started + o.started,
            missed + o.missed, short + o.short, loud + o.loud, wrong + o.wrong, placeWrong + o.placeWrong, truths + o.truths, pickApart + o.pickApart,
            flagged + o.flagged, maxOf(maxLooks, o.maxLooks), (violations.keys + o.violations.keys).associateWith { (violations[it] ?: 0) + (o.violations[it] ?: 0) })
    }

    /**
     * (S2a) One session's looks through the gate until its first `startRide` (the host starts on it and the watching
     * ends). `truth`: the vehicle you rode next (the draft's truth), when known. Wanted: `WaitStart` said start at least
     * once. Missed: wanted, and neither a start nor a loud ask (rule 5.3, INV-38's case) by the session's last look, with
     * at least 3 looks from `WaitStart`'s first start on; fewer is `short` (the log ends where main started).
     */
    fun gateScore(ls: List<LookIn>, truth: String?): GateScore {
        if (ls.isEmpty()) return GateScore()
        val core = State()
        val violations = sortedMapOf<String, Int>()
        var firstReady: Int? = null
        var startAt: Int? = null
        var startKey: String? = null
        var flagged = 0
        var loud = false
        var pickApart = 0
        var placePick: String? = null
        for ((i, l) in ls.withIndex()) {
            if (l.ready && firstReady == null) firstReady = i
            if (l.ready) placePick = l.pick
            val s = TC.step(core, Event.Look(l))
            for (v in s.violations) violations.merge(v.inv, 1, Int::plus)
            if (l.ready && s.frame.start?.best != null && s.frame.start?.best != l.pick) pickApart++
            if (s.effects.any { it is Effect.Ask && it.ask.loud }) loud = true
            val st = s.effects.filterIsInstance<Effect.StartRide>().firstOrNull() ?: continue
            startAt = i
            startKey = st.vehicleKey
            if (st.allowLongWayRefusal) flagged++
            break
        }
        val wanted = firstReady != null
        // the log ends where the watching ended: main started at `WaitStart`'s start, so a session with fewer than 3 looks
        // from it on never shows the gate's 3rd look (cut short), and is not a missed start
        val held = wanted && startKey == null && !loud
        val short = held && ls.size - firstReady!! < Start.LIVE_LOOKS
        return GateScore(sessions = 1, looks = ls.size, wanted = if (wanted) 1 else 0, started = if (startKey != null) 1 else 0,
            missed = if (held && !short) 1 else 0, short = if (short) 1 else 0, loud = if (loud) 1 else 0,
            wrong = if (truth != null && startKey != null && startKey != truth) 1 else 0,
            placeWrong = if (truth != null && placePick != null && placePick != truth) 1 else 0,
            truths = if (truth != null && startKey != null) 1 else 0, pickApart = pickApart, flagged = flagged,
            maxLooks = if (startAt != null && firstReady != null) startAt - firstReady + 1 else 0, violations = violations)
    }

    /** The longest arrival jumps between two events in a row with the same time inputs ([swings]). */
    data class Swings(val same: Long, val switched: Long, val legacy: Long)

    /**
     * The longest jump of the arrival between two events in a row with the same time inputs (`at` of every time; a new
     * `asOf` of the same time is no new time): [Swings.same] where the arrival keeps its source, [Swings.switched] where
     * it changes source (a live time aging out, live-9), and [Swings.legacy] for the legacy shown time over the ride events.
     */
    fun swings(events: List<JsonObject>, results: List<TravelRunner.Result>): Swings {
        var core = 0L
        var switched = 0L
        var legacy = 0L
        var prevSource: Any? = null
        var input: List<Double?>? = null
        var prevInput: List<Double?>? = null
        var prevAt: Long? = null
        var prevShown: Double? = null
        for ((e, r) in events.sortedBy { J.num(it["t"])!! }.zip(results)) {
            val ride = J.obj(e["ride"])
            if (ride != null) input = J.arr(ride["times"]).map { J.num(it.jsonObject["at"]) }
            val at = r.ride?.arrival?.at
            val source = r.ride?.arrival?.source
            if (at != null && prevAt != null && input == prevInput) {
                val d = kotlin.math.abs(at - prevAt)
                if (source == prevSource) core = maxOf(core, d) else switched = maxOf(switched, d)
            }
            if (ride != null) {
                val shown = J.num(ride["legacyArrival"])
                if (shown != null && prevShown != null && input == prevInput) legacy = maxOf(legacy, kotlin.math.abs(shown - prevShown).toLong())
                prevShown = shown
            }
            prevAt = at
            prevSource = source
            prevInput = input
        }
        return Swings(core, switched, legacy)
    }

    @Test fun replay() {
        val dir = System.getProperty("travel.field")
        assumeTrue("set -Dtravel.field=<dir> to replay field drafts", !dir.isNullOrBlank())
        val files = File(dir!!).listFiles { f -> f.isFile && f.name.endsWith(".json") }.orEmpty().sortedBy { it.name }
        var sessions = 0
        var anchored = 0
        var keeps = 0
        var skipped = 0
        var events = 0
        var stops = 0
        var drift = 0
        val violations = sortedMapOf<String, Int>()
        val problems = mutableListOf<String>()
        var rideSessions = 0
        var rideEvents = 0
        var swing = 0L
        var switchSwing = 0L
        var legacySwing = 0L
        var over = 0
        var gate = GateScore()
        for (f in files) {
            val draft = Json.parseToJsonElement(f.readText()).jsonObject
            gateLooks(draft)?.takeIf { it.isNotEmpty() }?.let { gate += gateScore(it, J.str(J.obj(draft["truth"])?.get("vehicleKey"))) }
            val rl = rides(draft)
            if (rl != null) {
                rideSessions++
                rideEvents += rl.size
                val normal = TravelRunner.run(rl) { problems += it }
                for (r in normal) for (v in r.violations) violations.merge(v, 1, Int::plus)
                val sw = swings(rl, normal)
                swing = maxOf(swing, sw.same); switchSwing = maxOf(switchSwing, sw.switched); legacySwing = maxOf(legacySwing, sw.legacy)
                if (maxOf(sw.same, sw.switched) > 60) over++
                val sparse = TravelRunner.run(TravelRunner.sparse(rl)) { problems += it }
                for (r in sparse) for (v in r.violations) violations.merge(v, 1, Int::plus)
                continue
            }
            val list = looks(draft)
            if (list == null || list.isEmpty()) { skipped++; continue }
            sessions++
            events += list.size
            val normal = TravelRunner.run(list) { problems += it }
            val sparse = TravelRunner.run(TravelRunner.sparse(list)) { problems += it }
            for (r in normal) for (v in r.violations) violations.merge(v, 1, Int::plus)
            stops += normal.sumOf { r -> r.kinds.count { it == "stopWatching" } }
            if (list.any { J.obj(it["watch"])?.containsKey("anchor") == true }) anchored++
            if (normal.any { r -> r.lines.any { it.startsWith("ride dock · keeps watching") } }) keeps++
            val a = normal.flatMap { r -> r.effects.map { TravelRunner.kind(it) } }.groupingBy { it }.eachCount()
            val b = sparse.flatMap { r -> r.effects.map { TravelRunner.kind(it) } }.groupingBy { it }.eachCount()
            if ((a.keys + b.keys).sumOf { k -> kotlin.math.abs((a[k] ?: 0) - (b[k] ?: 0)) } > 1) drift++
        }
        val table = listOf(
            "field replay (S1a, S1b, S2a, aggregates only)",
            "sessions replayed: ${sessions + rideSessions} (dock $sessions, ride $rideSessions; not replayed: $skipped)",
            "watch looks: $events",
            "ride events: $rideEvents",
            "longest arrival swing without a new time: $swing s same source, $switchSwing s at a source change (legacy shown: $legacySwing s); ride sessions over 60 s: $over",
            "violations: " + (violations.entries.joinToString { "${it.key} ${it.value}" }.ifEmpty { "0" }),
            "stopWatching: $stops",
            "keeps watching: $keeps of $anchored anchored dock sessions (anchor: a logged departure, else the trip's start; verdict from holds only)",
            "sparse drift: $drift",
            "start gate (S2a, wait looks, the host's ready rule): ${gate.sessions} dock sessions, ${gate.looks} looks; " +
                "WaitStart started in ${gate.wanted}; the gate started in ${gate.started}, asked loudly in ${gate.loud}",
            "start gate: missed starts ${gate.missed} (cut short by main's own start before the gate's 3rd look: ${gate.short}); wrong starts ${gate.wrong} of ${gate.truths} with a known ride " +
                "(WaitStart's own pick other than the ride: ${gate.placeWrong}); most looks from WaitStart's first start to the " +
                "gate's: ${gate.maxLooks}; looks where the place's pick was not the gate's best: ${gate.pickApart}; " +
                "starts with the long-way flag: ${gate.flagged}",
            "start gate violations: " + (gate.violations.entries.joinToString { "${it.key} ${it.value}" }.ifEmpty { "0" }),
        )
        println(table.joinToString("\n"))
        File("build/travel-out").apply { mkdirs() }.resolve("field-replay.txt").writeText(table.joinToString("\n") + "\n")
        assertEquals(emptyList<String>(), problems)
        assertEquals("violations (VECTORS-PLAN 7.3: 0)", emptyMap<String, Int>(), violations.toMap())
        assertEquals("sparse drift (VECTORS-PLAN 7.3: 0)", 0, drift)
        assertEquals("start gate violations (S2a: 0)", emptyMap<String, Int>(), gate.violations)
        assertEquals("start gate missed starts (S2a DoD L3b: 0 outside INV-38's case)", 0, gate.missed)
        assertTrue("longest arrival swing $swing s with the same source (VECTORS-PLAN 7.3: at most 60 s)", swing <= 60)
    }

    /** The draft mapping on a small session: fragments set the look's fields; ride sessions are not replayed. */
    @Test fun mapping() {
        val draft = Json.parseToJsonElement("""{"session":"dock","tz":3600,"events":[
            {"t":10,"watch":{"watching":true,"again":false,"why":"x"}},
            {"t":16,"look":{"place":"wait","held":"standing","candidates":[]}},{"t":16,"watch":{"hold":"waiting"}},
            {"t":30,"watch":{"vehicle":"T305a","live":false}},{"t":40,"look":{"place":"wait","candidates":[]}},
            {"t":50,"change":{}}]}""").jsonObject
        val l = looks(draft)!!
        assertEquals(listOf(10L, 16L, 16L, 30L, 40L), l.map { J.long(it["t"]) })
        val w = l.map { J.obj(it["watch"])!! }
        assertEquals("waiting", J.str(w[2]["hold"]))
        assertEquals("T305a|", J.str(w[3]["dockedKey"]))
        assertEquals("none", J.str(w[4]["hold"]))
        assertEquals(JsonPrimitive(true), w[0]["watching"])
        assertEquals(null, looks(Json.parseToJsonElement("""{"session":"ride","events":[]}""").jsonObject))
        assertEquals(null, w[3]["anchor"])
        // (S1u) the anchor: a stand line's departure of the docked line, else the docked trip's start
        val anchored = looks(Json.parseToJsonElement("""{"session":"dock","tz":3600,"events":[
            {"t":10,"watch":{"watching":true}},{"t":20,"watch":{"vehicle":"305·0001","live":false,"starts":600}},
            {"t":30,"look":{"place":"wait","candidates":[]}},{"t":40,"watch":{"line":"305","leaves":900}},
            {"t":50,"look":{"place":"wait","candidates":[]}}]}""").jsonObject)!!.map { J.obj(it["watch"])!! }
        assertEquals(listOf(null, 600L, 600L, 900L, 900L), anchored.map { J.long(it["anchor"]) })
        assertEquals("305·0001|900", J.str(anchored[4]["dockedKey"]))
        assertEquals(emptyList<String>(), TravelRunner.run(l) { throw AssertionError(it) }.flatMap { it.violations })
    }

    /**
     * (S2a) The gate mapping on a synthetic dock draft shaped like the field log's wait looks (the S2a review's blocker):
     * `WaitStart` starts the planned bus listed second (the matcher put another first). The gate runs the two as one tie
     * and starts the planned one by the 3rd counted look; never the other, never a silent wait; a train by GPS is E2.
     */
    @Test fun gateMapping() {
        fun look(t: Int, start: Boolean) = """{"t":$t,"look":{"place":"wait","movingMps":9,"movingS":${40 + t},""" +
            (if (start) """"verdict":"start","best":"305·0001",""" else """"held":"seen 1 of 3 looks",""") +
            """"candidates":[{"key":"306·0002","line":"306","kind":"bus","evidence":"live"},
            {"key":"305·0001","line":"305","kind":"bus","evidence":"live","planned":true},
            {"key":"IC·0003","line":"IC","kind":"train","evidence":"gps","gpsAgeS":5,"fail":"otherWay"}]}}"""
        val draft = Json.parseToJsonElement("""{"session":"dock","tz":3600,"truth":{"vehicleKey":"305·0001"},"events":[
            {"t":0,"watch":{"watching":true}},{"t":1,"watch":{"vehicle":"305·0001","live":true,"hold":"waiting"}},
            ${look(6, false)},${look(12, true)},${look(18, true)},${look(24, true)},${look(30, true)},
            {"t":31,"look":{"place":"board","candidates":[]}}]}""").jsonObject
        val ls = gateLooks(draft)!!
        assertEquals(5, ls.size)
        assertEquals(listOf(false, true, true, true, true), ls.map { it.ready })
        assertEquals("305·0001", ls[1].pick)
        assertEquals("board", ls[0].place)
        assertEquals(listOf(0.0, 21.0, 42.0), ls[0].candidates.map { it.costS })
        assertEquals(listOf(false, true, false), ls[0].candidates.map { it.docked })
        assertEquals(null, ls[0].candidates[2].gpsAgeS)
        assertEquals("toCome", ls[0].watched?.verdict)
        assertEquals("left", ls[1].watched?.verdict)
        val g = gateScore(ls, "305·0001")
        assertEquals(GateScore(sessions = 1, looks = 5, wanted = 1, started = 1, truths = 1, pickApart = 3, maxLooks = 3), g)
        // the place never said start: nothing wanted, nothing missed
        assertEquals(0, gateScore(ls.map { it.copy(ready = false, pick = null) }, null).missed)
        // the log ends at main's start, 2 looks after WaitStart's first: cut short, not missed
        assertEquals(GateScore(sessions = 1, looks = 3, wanted = 1, short = 1, pickApart = 2), gateScore(ls.take(3), null))
        assertEquals(null, gateLooks(Json.parseToJsonElement("""{"session":"ride","events":[]}""").jsonObject))
    }

    /** (S1b) A ride session's `ride eta` lines: ride snapshots of its vehicle; the steady live time gives no swing. */
    @Test fun rideMapping() {
        val draft = Json.parseToJsonElement("""{"session":"ride","tz":3600,"events":[
            {"t":100,"start":{"vehicleKey":"IC·0001","how":"Go board","legNo":0,"legCount":2,"stopM":30000}},
            {"t":110,"look":{"place":"on board","candidates":[]}},
            {"t":120,"ridePatch":{"shown":2900,"times":[{"owner":"IC·0001","callIndex":null,"stopKey":null,"at":2400,"scheduled":null,"kind":"arr","source":"transitous","asOf":120,"origin":"fetched"}],"straightM":30000,"speedKmh":100,"stopsLeft":2}},
            {"t":124,"ridePatch":{"shown":2500,"times":[{"owner":"IC·0001","callIndex":null,"stopKey":null,"at":2400,"scheduled":null,"kind":"arr","source":"transitous","asOf":124,"origin":"fetched"}],"straightM":29900,"speedKmh":100,"stopsLeft":2}},
            {"t":130,"look":{"place":"on board","candidates":[]}}]}""").jsonObject
        val ev = rides(draft)!!
        assertEquals(listOf("ride", "ride", "clock"), ev.map { TravelRunner.kindOf(it) })
        val r = TravelRunner.run(ev) { throw AssertionError(it) }
        assertEquals(emptyList<String>(), r.flatMap { it.violations })
        assertEquals("train", r.last().ride!!.vehicle.kind)
        assertEquals(2400L, r.last().ride!!.arrival!!.at)
        assertEquals(Swings(0, 0, 400), swings(ev, r))
        assertEquals(null, rides(Json.parseToJsonElement("""{"session":"ride","events":[{"t":1,"start":{}}]}""").jsonObject))
    }
}
