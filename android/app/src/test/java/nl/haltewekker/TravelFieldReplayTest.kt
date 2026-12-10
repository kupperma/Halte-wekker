package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import nl.haltewekker.travelcore.J
import org.junit.Assert.assertEquals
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
 * lines as watch looks. The log has no departure at your stop, so the looks have no anchor: the "keeps watching" score
 * (dock-6 evidence) is n/a until S1b's ride times. Ride sessions wait for S1b.
 */
class TravelFieldReplayTest {
    /** One session draft as watch looks (VECTORS-PLAN 4.1 event shape); null for a session S1a does not replay. */
    fun looks(draft: JsonObject): List<JsonObject>? {
        if (J.str(draft["session"])?.startsWith("dock") != true) return null
        val tz = J.int(draft["tz"]) ?: 3600
        var watching = false
        var vehicle: String? = null
        var hold = "none"
        val out = mutableListOf<JsonObject>()
        for (e in J.arr(draft["events"]).map { it.jsonObject }.sortedBy { J.num(it["t"])!! }) {
            val t = J.num(e["t"])!!
            val w = J.obj(e["watch"])
            val l = J.obj(e["look"])
            if (w != null) {
                J.bool(w["watching"])?.let { watching = it }
                J.str(w["vehicle"])?.let { vehicle = it }
                J.str(w["hold"])?.let { hold = it }
            } else if (l != null) {
                if (J.str(l["held"]) == null) hold = "none"
            } else continue
            out += buildJsonObject {
                put("t", t)
                put("watch", buildJsonObject {
                    put("tz", tz)
                    put("watching", watching)
                    put("idle", true)
                    vehicle?.let { put("dockedKey", "$it|") }
                    put("line", vehicle ?: "")
                    put("verdict", if (hold == "none") "left" else "toCome")
                    put("hold", hold)
                    put("movedMax", 0)
                })
            }
        }
        return out
    }

    @Test fun replay() {
        val dir = System.getProperty("travel.field")
        assumeTrue("set -Dtravel.field=<dir> to replay field drafts", !dir.isNullOrBlank())
        val files = File(dir!!).listFiles { f -> f.isFile && f.name.endsWith(".json") }.orEmpty().sortedBy { it.name }
        var sessions = 0
        var skipped = 0
        var events = 0
        var stops = 0
        var drift = 0
        val violations = sortedMapOf<String, Int>()
        val problems = mutableListOf<String>()
        for (f in files) {
            val list = looks(Json.parseToJsonElement(f.readText()).jsonObject)
            if (list == null || list.isEmpty()) { skipped++; continue }
            sessions++
            events += list.size
            val normal = TravelRunner.run(list) { problems += it }
            val sparse = TravelRunner.run(TravelRunner.sparse(list)) { problems += it }
            for (r in normal) for (v in r.violations) violations.merge(v, 1, Int::plus)
            stops += normal.sumOf { r -> r.kinds.count { it == "stopWatching" } }
            val a = normal.flatMap { r -> r.effects.map { TravelRunner.kind(it) } }.groupingBy { it }.eachCount()
            val b = sparse.flatMap { r -> r.effects.map { TravelRunner.kind(it) } }.groupingBy { it }.eachCount()
            if ((a.keys + b.keys).sumOf { k -> kotlin.math.abs((a[k] ?: 0) - (b[k] ?: 0)) } > 1) drift++
        }
        val table = listOf(
            "field replay (S1a, aggregates only)",
            "sessions replayed: $sessions (not replayed in S1a: $skipped)",
            "watch looks: $events",
            "violations: " + (violations.entries.joinToString { "${it.key} ${it.value}" }.ifEmpty { "0" }),
            "stopWatching: $stops",
            "keeps watching: n/a (no departure in the log)",
            "sparse drift: $drift",
        )
        println(table.joinToString("\n"))
        File("build/travel-out").apply { mkdirs() }.resolve("field-replay.txt").writeText(table.joinToString("\n") + "\n")
        assertEquals(emptyList<String>(), problems)
        assertEquals("violations (VECTORS-PLAN 7.3: 0)", emptyMap<String, Int>(), violations.toMap())
        assertEquals("sparse drift (VECTORS-PLAN 7.3: 0)", 0, drift)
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
        assertEquals(emptyList<String>(), TravelRunner.run(l) { throw AssertionError(it) }.flatMap { it.violations })
    }
}
