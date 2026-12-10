package nl.haltewekker

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.travelcore.J
import nl.haltewekker.travelcore.TravelCanon
import nl.haltewekker.travelcore.TravelFiles
import nl.haltewekker.travelcore.TravelSteps
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * L2/L3a scenarios and the coverage test (VECTORS-PLAN 4, 7.1; SPEC 2.8 point 3). S0 has no engine yet, so it holds the
 * claims check only: for every step up to `current` in docs/travel/tc-claims.json, every claimed id has a scenario that
 * covers it, every regression id a case, and every android host test names a test method that exists (SPEC A.5).
 * S1a: the scenario runner (`all`, rules in [TravelRunner]): every shipped step's tc-scenarios file and the shipped field
 * cases, in each mode they list; each run's canonical frames go to android/app/build/travel-out/<id>.<mode>.jsonl.
 * S1b: ride and ridePatch events and project paths (tc-scenarios-s1b.json, F1-F4).
 */
class TravelScenarioTest {
    private val claims: JsonObject by lazy { TravelFiles.json("tc-claims.json") }
    private val testRoot: File get() = TravelFiles.repo("android/app/src/test/java")

    /** The scenarios of one docs/travel file, none when it does not exist. */
    private fun scenarios(name: String): List<JsonObject> =
        if (File(TravelFiles.root, "docs/travel/$name").isFile) J.arr(TravelFiles.json(name)["scenarios"]).map { it.jsonObject } else emptyList()

    /**
     * The ids (`key`: covers or regression) of each shipped step's own scenarios (VECTORS-PLAN 4.2 rule 6): the step's
     * tc-scenarios file, plus the field cases whose `step` is that step. Another step's scenario does not count.
     */
    fun idsByStep(key: String, files: (String) -> List<JsonObject> = ::scenarios): Map<String, Set<String>> {
        val field = files("tc-field-rides.json")
        return TravelSteps.order.filter { TravelSteps.shipped(it) }.associateWith { step ->
            (files("tc-scenarios-$step.json") + field.filter { J.str(it["step"]) == step }).flatMap { J.strings(it[key]) }.toSet()
        }
    }

    /** The ids of every shipped step: its claims and its regression ids. */
    private fun shippedIds(): Map<String, List<String>> {
        val steps = J.obj(claims["steps"])!!
        val reg = J.obj(claims["regression"])!!
        return TravelSteps.order.filter { TravelSteps.shipped(it) }.associateWith { J.strings(steps[it]) + J.strings(reg[it]) }
    }

    /** True if `Class/method` names a JUnit test of this platform: the class file exists and has `@Test fun method(`. */
    fun hostTestExists(ref: String, root: File = testRoot): Boolean {
        val (cls, method) = ref.split('/').let { it[0] to it[1] }
        val f = root.walkTopDown().firstOrNull { it.isFile && it.name == "$cls.kt" } ?: return false
        return Regex("@Test\\s+(?:@\\w+\\s+)*fun\\s+`?" + Regex.escape(method) + "`?\\s*\\(").containsMatchIn(f.readText())
    }

    /** Every scenario of every shipped step and every shipped field case, in every mode it lists (VECTORS-PLAN 4.2, 7.1). */
    @Test fun all() {
        val out = File(TravelFiles.root, "android/app/build/travel-out").apply { mkdirs() }
        val bad = mutableListOf<String>()
        val field = scenarios("tc-field-rides.json").filter { TravelSteps.shipped(J.str(it["step"]) ?: "") }
        val files = TravelSteps.order.filter { TravelSteps.shipped(it) }.map { step -> step to scenarios("tc-scenarios-$step.json") }
        var runs = 0
        for ((step, list) in files + listOf("field" to field)) for (sc in list) {
            val id = J.str(sc["id"])!!
            val modes = J.strings(sc["modes"]).ifEmpty { listOf("normal", "sparse") }
            val own = if (step == "field") J.str(sc["step"])!! else step
            if (own in setOf("s1a", "s2a", "s6b") || step == "field") if ("sparse" !in modes) bad += "$id: no sparse mode (VECTORS-PLAN 4.3)"
            for (mode in modes) {
                if (mode == "relaunch") continue // S5 adds the relaunch mode
                val (problems, rs) = TravelRunner.check(sc, mode)
                bad += problems
                File(out, "$id.$mode.jsonl").writeText(rs.joinToString("") { TravelCanon.line(it.frame) + "\n" })
                runs++
            }
        }
        assertTrue("scenarios ran", runs > 0 || TravelSteps.current == "s0")
        assertEquals("scenarios (VECTORS-PLAN 4.2):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /** The runner's own rules on small cases: sparse thinning, t and within lookups, negatives at every event. */
    @Test fun runner() {
        fun ev(t: Long, vararg kv: Pair<String, kotlinx.serialization.json.JsonElement>) = kotlinx.serialization.json.JsonObject(mapOf("t" to kotlinx.serialization.json.JsonPrimitive(t)) + kv)
        val clock = "clock" to kotlinx.serialization.json.JsonPrimitive(true)
        fun look(anchor: Long) = "watch" to kotlinx.serialization.json.Json.parseToJsonElement(
            """{"tz":3600,"watching":true,"idle":true,"dockedKey":"T305a|$anchor","line":"305·0001","anchor":$anchor,"verdict":"left","hold":"none","movedMax":0}""")
        val events = listOf(ev(0, clock), ev(10, look(0)), ev(20, clock), ev(30, look(0)), ev(70, look(0)), ev(80, look(100)), ev(90, clock))
        assertEquals(listOf(0L, 10L, 70L, 80L, 90L), TravelRunner.sparse(events).map { J.long(it["t"]) })
        val stop = kotlinx.serialization.json.Json.parseToJsonElement("""{"id":"x","events":[
            {"t":0,"watch":{"tz":3600,"watching":true,"idle":true,"dockedKey":"T305a|0","line":"305·0001","anchor":0,"verdict":"left","hold":"none","movedMax":0}},
            {"t":1200,"watch":{"tz":3600,"watching":true,"idle":true,"dockedKey":"T305a|0","line":"305·0001","anchor":0,"verdict":"left","hold":"none","movedMax":0}},
            {"t":1210,"clock":true}],
            "expect":[{"t":1205,"path":"effects","containsKind":"stopWatching"},{"t":1210,"path":"effects","notContainsKind":"stopWatching"},
            {"within":[0,1210],"path":"effects","containsKind":"stopWatching","once":true},{"t":1210,"path":"t","eq":1210},
            {"within":[0,1199],"path":"effects","notContainsKind":"stopWatching"},{"t":0,"path":"watch.deadline","isNull":true}]}""").jsonObject
        assertEquals(emptyList<String>(), TravelRunner.check(stop, "normal").first)
        val wrong = kotlinx.serialization.json.JsonObject(stop + ("expect" to kotlinx.serialization.json.Json.parseToJsonElement(
            """[{"within":[0,1210],"path":"effects","notContainsKind":"stopWatching"},{"t":1199,"path":"effects","containsKind":"stopWatching"}]""")))
        assertEquals(2, TravelRunner.check(wrong, "normal").first.size)
        // S1b: ridePatch is an RFC 7386 merge patch (null removes, objects merge, arrays and values replace)
        val j = kotlinx.serialization.json.Json
        assertEquals(j.parseToJsonElement("""{"a":1,"b":{"d":4},"e":[2],"f":"x"}"""),
            TravelRunner.mergePatch(j.parseToJsonElement("""{"a":1,"b":{"c":2,"d":3},"e":[1]}"""), j.parseToJsonElement("""{"b":{"c":null,"d":4},"e":[2],"f":"x"}""")))
    }

    @Test fun claims() {
        assertEquals(2, J.int(claims["version"]))
        assertTrue("current is a step", TravelSteps.current in TravelSteps.order)
        val steps = J.obj(claims["steps"])!!
        for (s in steps.keys) assertTrue("claims for a known step: $s", s in TravelSteps.order)
        val covered = idsByStep("covers")
        val kept = idsByStep("regression").values.flatten().toSet() + covered.values.flatten()
        val host = J.obj(claims["hostTests"])!!
        val bad = mutableListOf<String>()
        for ((step, ids) in shippedIds()) {
            for (id in J.strings(steps[step])) if (id !in covered[step].orEmpty()) bad += "$step: no $step scenario (or $step field case) covers $id"
            for (id in J.strings(J.obj(claims["regression"])!![step])) if (id !in kept) bad += "$step: no case keeps $id fixed"
            for (id in ids) {
                val ref = J.str(J.obj(host[id])?.get("android")) ?: continue
                if (!hostTestExists(ref)) bad += "$step: host test $ref of $id does not exist"
            }
        }
        assertEquals("coverage (SPEC 2.8, A.5):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /** Self-test of the host-test lookup on this file's own methods, and of the per-step coverage rule. */
    @Test fun harness() {
        fun sc(vararg pairs: Pair<String, Any>): JsonObject = kotlinx.serialization.json.buildJsonObject {
            for ((k, v) in pairs) when (v) {
                is String -> put(k, kotlinx.serialization.json.JsonPrimitive(v))
                is List<*> -> put(k, kotlinx.serialization.json.JsonArray(v.map { kotlinx.serialization.json.JsonPrimitive(it as String) }))
            }
        }
        val first = TravelSteps.order.first()
        val fake = mapOf(
            "tc-scenarios-$first.json" to listOf(sc("id" to "a", "covers" to listOf("x-1"))),
            "tc-field-rides.json" to listOf(sc("id" to "F1", "step" to first, "covers" to listOf("x-2")), sc("id" to "F2", "step" to "zz", "covers" to listOf("x-3"))),
        )
        val by = idsByStep("covers") { fake[it].orEmpty() }
        assertEquals(setOf("x-1", "x-2"), by[first])
        assertTrue("a field case of another step does not count", by.values.none { "x-3" in it })
        assertTrue(hostTestExists("TravelScenarioTest/claims"))
        assertTrue(hostTestExists("TravelCoreTest/view"))
        assertTrue(!hostTestExists("TravelScenarioTest/nope"))
        assertTrue(!hostTestExists("NoSuchTest/claims"))
    }
}
