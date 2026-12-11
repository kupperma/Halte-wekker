package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import nl.haltewekker.travelcore.J
import nl.haltewekker.travelcore.Ride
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
        for (f in files) {
            val draft = Json.parseToJsonElement(f.readText()).jsonObject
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
            "field replay (S1a, S1b, aggregates only)",
            "sessions replayed: ${sessions + rideSessions} (dock $sessions, ride $rideSessions; not replayed: $skipped)",
            "watch looks: $events",
            "ride events: $rideEvents",
            "longest arrival swing without a new time: $swing s same source, $switchSwing s at a source change (legacy shown: $legacySwing s); ride sessions over 60 s: $over",
            "violations: " + (violations.entries.joinToString { "${it.key} ${it.value}" }.ifEmpty { "0" }),
            "stopWatching: $stops",
            "keeps watching: $keeps of $anchored anchored dock sessions (anchor: a logged departure, else the trip's start; verdict from holds only)",
            "sparse drift: $drift",
        )
        println(table.joinToString("\n"))
        File("build/travel-out").apply { mkdirs() }.resolve("field-replay.txt").writeText(table.joinToString("\n") + "\n")
        assertEquals(emptyList<String>(), problems)
        assertEquals("violations (VECTORS-PLAN 7.3: 0)", emptyMap<String, Int>(), violations.toMap())
        assertEquals("sparse drift (VECTORS-PLAN 7.3: 0)", 0, drift)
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
