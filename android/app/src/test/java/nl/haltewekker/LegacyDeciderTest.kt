package nl.haltewekker

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.travelcore.J
import nl.haltewekker.travelcore.TravelFiles
import nl.haltewekker.travelcore.TravelSteps
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * SPEC 3.7, A.3: every place that starts a ride or sets the vehicle is listed in docs/travel/decider-allow.json. From S0
 * on, every app file's number of call lines of every pattern is pinned there (a file not listed has none), so no new
 * decider appears unseen; from a site's step on, each of its lines also carries `// TC: <tag>`. S1c adds
 * `vehicleWritesOnlyInSetVehicle`, S2a `startsOnlyFromEffects`. S0: the schema, the counts, the (still empty) tagged list,
 * and self-tests.
 */
class LegacyDeciderTest {
    private val file: JsonObject by lazy { TravelFiles.json("decider-allow.json") }
    private fun sites(): List<JsonObject> = J.arr(file["sites"]).map { it.jsonObject }

    /** The problems of one site in `text`: its count, and a tag from its list on every call line. */
    fun problems(site: JsonObject, text: String): List<String> {
        val path = J.str(site["file"])!!
        val pattern = J.str(site["pattern"])!!
        val lines = SourceScan.sites(text, pattern)
        val out = mutableListOf<String>()
        val count = J.int(site["count"])!!
        if (lines.size != count) out += "$path $pattern: $count call lines listed, ${lines.size} found at ${lines.joinToString()}"
        val tags = J.strings(site["tags"])
        for (l in lines) {
            val tag = SourceScan.tagOf(text, l)
            if (tag !in tags) out += "$path:$l $pattern: tag ${tag ?: "none"}, wants // TC: one of $tags"
        }
        return out
    }

    /**
     * The call lines of each pattern in each file that has any (A.3 check 1, on every file): `files` maps a repository
     * path to its text. Returns one problem per file and pattern whose count is not the listed one (0 when not listed).
     */
    fun unlisted(files: Map<String, String>, patterns: List<String>, listed: Map<Pair<String, String>, Int>): List<String> {
        val out = mutableListOf<String>()
        for ((path, text) in files) for (p in patterns) {
            val lines = SourceScan.sites(text, p)
            val want = listed[path to p] ?: 0
            if (lines.size != want) out += "$path $p: $want call lines listed, ${lines.size} found at ${lines.joinToString()}"
        }
        for ((key, want) in listed) if (key.first !in files && want > 0) out += "${key.first} ${key.second}: listed, file not found"
        return out
    }

    /** The app's own sources: every .kt under android/app/src/main/java except the pure core, by repository path. */
    private fun appFiles(): Map<String, String> {
        val src = TravelFiles.repo("android/app/src/main/java")
        return src.walkTopDown().filter { it.isFile && it.name.endsWith(".kt") && "/travelcore/" !in it.invariantSeparatorsPath }
            .associate { "android/app/src/main/java/" + it.relativeTo(src).invariantSeparatorsPath to it.readText() }
    }

    /** A.3 check 1 from S0 on: every app file's count of call lines per pattern is the listed one, so a new site shows. */
    @Test fun noUnlistedSites() {
        val patterns = J.strings(J.obj(file["patterns"])!!["android"])
        val listed = sites().filter { J.str(it["file"])!!.startsWith("android/") }
            .associate { (J.str(it["file"])!! to J.str(it["pattern"])!!) to J.int(it["count"])!! }
        val files = appFiles()
        assertTrue("app sources found", files.size > 50)
        val bad = unlisted(files, patterns, listed)
        assertEquals("start and vehicle-write call lines not as listed (SPEC 3.7, A.3):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /** Sites whose step has shipped (A.3 checks 1 and 2). Empty in S0. */
    @Test fun sitesTagged() {
        val active = sites().filter { it["file"].let(J::str)!!.startsWith("android/") && TravelSteps.shipped(J.str(it["step"])!!) }
        val bad = active.flatMap { s -> problems(s, TravelFiles.repo(J.str(s["file"])!!).readText()) }
        assertEquals("start and vehicle-write sites (SPEC 3.7, A.3):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /** Every site is well formed: a known step, a pattern that compiles, tags, and a file that exists on this platform. */
    @Test fun schema() {
        val pats = J.obj(file["patterns"])!!
        val android = J.strings(pats["android"]).toSet()
        assertTrue(J.strings(pats["ios"]).isNotEmpty() && android.isNotEmpty())
        val seen = mutableSetOf<Pair<String, String>>()
        for (s in sites()) {
            val path = J.str(s["file"])!!
            val pattern = J.str(s["pattern"])!!
            Regex(pattern)
            assertTrue("one entry per file and pattern: $path $pattern", seen.add(path to pattern))
            assertTrue("known step in $s", TravelSteps.known(J.str(s["step"])!!))
            assertTrue("count in $s", (J.int(s["count"]) ?: -1) >= 0)
            val tags = J.strings(s["tags"])
            assertTrue("tags in $s", tags.isNotEmpty() && tags.all { Regex("^(D1|(effect|look|hand|edit|setVehicle) S[0-9][a-z]?)$").matches(it) })
            if (path.startsWith("android/")) {
                assertTrue("android pattern $pattern listed", pattern in android)
                assertTrue("$path exists", TravelFiles.repo(path).isFile)
            }
        }
    }

    /** Self-test: counts leave out definitions and comments; a tag counts on the line or the line above. */
    @Test fun harness() {
        val src = """
            private suspend fun startOn(id: String): String? = null
            fun a() {
                // TC: effect S2a
                startOn("x")
                startOn("y") // TC: effect S2a
                // startOn("commented out")
                startOn("z")
                s.copy(vehicleTripId = "t")
                if (s.vehicleTripId == null) return
            }
        """.trimIndent()
        assertEquals(listOf(4, 5, 7), SourceScan.sites(src, "startOn\\("))
        assertEquals("effect S2a", SourceScan.tagOf(src, 4))
        assertEquals("effect S2a", SourceScan.tagOf(src, 5))
        assertEquals(null, SourceScan.tagOf(src, 7))
        assertEquals(listOf(8), SourceScan.sites(src, "vehicleTripId\\s*=(?!=)"))
        val site = kotlinx.serialization.json.Json.parseToJsonElement(
            """{"file":"x.kt","pattern":"startOn\\(","count":3,"tags":["effect S2a"],"step":"s2a"}""").jsonObject
        assertEquals(1, problems(site, src).size)
        assertTrue(problems(site, src).single().contains(":7 "))
        val wrongCount = kotlinx.serialization.json.Json.parseToJsonElement(
            """{"file":"x.kt","pattern":"startOn\\(","count":2,"tags":["effect S2a"],"step":"s2a"}""").jsonObject
        assertEquals(2, problems(wrongCount, src).size)
        // A.3 check 1 on every file: a new file with a site, an extra line in a listed file, a listed file gone.
        val files = mapOf("a/One.kt" to src, "a/Two.kt" to "fun b() {\n    startOn(\"w\")\n}")
        assertEquals(emptyList<String>(), unlisted(files, listOf("startOn\\("), mapOf(("a/One.kt" to "startOn\\(") to 3, ("a/Two.kt" to "startOn\\(") to 1)))
        val one = unlisted(files, listOf("startOn\\("), mapOf(("a/One.kt" to "startOn\\(") to 3))
        assertEquals(listOf("a/Two.kt startOn\\(: 0 call lines listed, 1 found at 2"), one)
        assertEquals(1, unlisted(files, listOf("startOn\\("), mapOf(("a/One.kt" to "startOn\\(") to 2, ("a/Two.kt" to "startOn\\(") to 1)).size)
        assertEquals(1, unlisted(mapOf("a/One.kt" to src), listOf("startOn\\("), mapOf(("a/One.kt" to "startOn\\(") to 3, ("a/Gone.kt" to "startOn\\(") to 1)).size)
    }
}
