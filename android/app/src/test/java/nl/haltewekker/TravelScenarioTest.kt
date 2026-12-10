package nl.haltewekker

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.travelcore.J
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
 * S1a adds the scenario runner (`all`) beside it.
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
