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

    /**
     * The writes of the vehicle fields (a named argument or an assignment, in code: comments and strings left out; a
     * `val`/`var` of the same name is a declaration, not a write) in each file, "path:line name", leaving out those in
     * `home`'s `keep` range (a character range of its text).
     */
    fun vehicleWrites(files: Map<String, String>, home: String, keep: IntRange?): List<String> {
        val rx = Regex("(?<![A-Za-z0-9_\$])(?<!val )(?<!var )(vehicleTripId|vehicleLine|vehicleIsTrain|vehicleSource)\\s*=(?!=)")
        val out = mutableListOf<String>()
        for ((path, text) in files) {
            val c = SourceScan.code(text)
            for (m in rx.findAll(c)) {
                if (path == home && keep != null && m.range.first in keep) continue
                out += "$path:${c.substring(0, m.range.first).count { it == '\n' } + 1} ${m.groupValues[1]}"
            }
        }
        return out
    }

    /**
     * S1c (SPEC 3.7, A.3, Android task 1; ride-3, live-8): the vehicle you're on is written in one place,
     * `RideService.setVehicle`, which writes its trip, line, own kind (`vehicleIsTrain`) and source together. No app
     * file writes those fields anywhere else, and the former sites (8 on main, the two starts among them) call it.
     */
    @Test fun vehicleWritesOnlyInSetVehicle() {
        val service = "android/app/src/main/java/nl/haltewekker/ride/RideService.kt"
        val files = appFiles()
        val text = files.getValue(service)
        val body = SourceScan.bodyRange(text, "fun setVehicle\\(")
        assertTrue("RideService.setVehicle has a body", body != null)
        val bad = vehicleWrites(files, service, body)
        assertEquals("vehicle writes outside RideService.setVehicle (SPEC 3.7, A.3):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
        val inside = vehicleWrites(mapOf(service to text.substring(body!!)), "", null).map { it.substringAfter(' ') }.toSet()
        assertEquals(setOf("vehicleTripId", "vehicleLine", "vehicleIsTrain", "vehicleSource"), inside)
        val calls = SourceScan.sites(text, "(?<![A-Za-z0-9_])setVehicle\\(")
        assertTrue("the vehicle sites call setVehicle: ${calls.size} lines", calls.size >= 8)
        for (start in listOf("private suspend fun autoStartDoor\\b", "private fun boardOn\\b")) {
            val b = SourceScan.body(text, start)
            assertTrue("$start sets its vehicle through setVehicle", b != null && "setVehicle(" in b)
        }
    }

    /** The effect runners `TravelHost.EFFECT_RUNNERS` names, by file, read from its source (`"<file>" to listOf("<fun>", …)`). */
    fun runners(host: String): Map<String, List<String>> {
        val code = SourceScan.code(host, keepStrings = true)
        val decl = Regex("EFFECT_RUNNERS[^=]*=\\s*mapOf\\((.*)\\)\\s*$", RegexOption.MULTILINE).find(code)?.groupValues?.get(1) ?: return emptyMap()
        val entry = Regex("\"([^\"]+)\"\\s+to\\s+listOf\\(([^)]*)\\)")
        val name = Regex("\"(\\w+)\"")
        return entry.findAll(decl).associate { m -> m.groupValues[1] to name.findAll(m.groupValues[2]).map { it.groupValues[1] }.toList() }
    }

    /** The 1-based line of character `offset` of `text`. */
    private fun lineOf(text: String, offset: Int): Int = text.substring(0, offset).count { it == '\n' } + 1

    /** The call lines of `pattern` tagged `// TC: effect …` that lie outside the bodies of `runners` ("<path>:<line> …"). */
    fun outsideRunners(text: String, path: String, pattern: String, runners: List<String>): List<String> {
        val bodies = runners.mapNotNull { r -> SourceScan.bodyRange(text, "fun $r\\(")?.let { lineOf(text, it.first)..lineOf(text, it.last) } }
        return SourceScan.sites(text, pattern).filter { l -> SourceScan.tagOf(text, l)?.startsWith("effect ") == true && bodies.none { l in it } }
            .map { l -> "$path:$l $pattern: tagged ${SourceScan.tagOf(text, l)} outside the effect runners $runners" }
    }

    /**
     * A runner's own rules: a function `<runner>(fx: List<…Effect>, …)`, called at least once, and every call hands it
     * what `TravelHost.send(` returned, on the call's line.
     */
    fun runnerProblems(text: String, path: String, runner: String): List<String> {
        val code = SourceScan.code(text)
        val out = mutableListOf<String>()
        if (!Regex("fun $runner\\(\\s*\\w+\\s*:\\s*List<(?:[\\w.]+\\.)?Effect>").containsMatchIn(code)) out += "$path: no fun $runner(fx: List<Effect>, …)"
        val lines = code.split('\n')
        val calls = SourceScan.sites(code, "(?<![A-Za-z0-9_])$runner\\(")
        if (calls.isEmpty()) out += "$path: $runner is never called"
        for (l in calls) if (!lines[l - 1].contains("$runner(TravelHost.send(")) out += "$path:$l $runner called with something else than TravelHost.send(…)"
        return out
    }

    /**
     * S2a (SPEC 3.7, A.3 point 4; logs-4, logs-10): a start site tagged `// TC: effect …` lies inside one of the effect
     * runners `TravelHost.EFFECT_RUNNERS` names for its file, and each runner takes the core's effects and is called only
     * with what `TravelHost.send(` returned. The S2a `startOn` sites carry that tag on every call line whatever step the
     * claims have shipped: Fastest trip's watching (its look and the stand rule's) starts only on the gate's `startRide`.
     * The region start (`autoStartDoor`) is likewise reached only from its runner (`runRegion`).
     */
    @Test fun startsOnlyFromEffects() {
        val runners = runners(TravelFiles.repo("android/app/src/main/java/nl/haltewekker/ride/TravelHost.kt").readText())
        assertTrue("TravelHost.EFFECT_RUNNERS lists the effect runners: $runners", runners.isNotEmpty())
        val bad = mutableListOf<String>()
        var tagged = 0
        for (s in sites()) {
            val path = J.str(s["file"])!!
            val pattern = J.str(s["pattern"])!!
            if (!path.startsWith("android/") || J.strings(s["tags"]).none { it.startsWith("effect ") }) continue
            val text = TravelFiles.repo(path).readText()
            for (l in SourceScan.sites(text, pattern)) {
                if (SourceScan.tagOf(text, l)?.startsWith("effect ") == true) tagged++
                else if (J.str(s["step"]) == "s2a") bad += "$path:$l $pattern: not tagged // TC: effect S2a"
            }
            bad += outsideRunners(text, path, pattern, runners[path] ?: emptyList())
        }
        for ((path, rs) in runners.toSortedMap()) {
            val text = TravelFiles.repo(path).readText()
            for (r in rs) bad += runnerProblems(text, path, r)
        }
        val service = "android/app/src/main/java/nl/haltewekker/ride/RideService.kt"
        val text = TravelFiles.repo(service).readText()
        val region = SourceScan.bodyRange(text, "fun runRegion\\(")?.let { lineOf(text, it.first)..lineOf(text, it.last) }
        for (l in SourceScan.sites(text, "autoStartDoor\\(")) if (region == null || l !in region) bad += "$service:$l autoStartDoor outside runRegion"
        assertTrue("effect-tagged start sites: $tagged", tagged > 0)
        assertEquals("starts outside the core's effects (SPEC 3.7, A.3 point 4):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /** Self-test of the effect-runner checks: a tagged call inside a runner passes, one outside fails; a runner called with its own list fails. */
    @Test fun effectHarness() {
        val host = "    val EFFECT_RUNNERS: Map<String, List<String>> = mapOf(\"a/Go.kt\" to listOf(\"runGate\", \"runPicked\"))"
        assertEquals(mapOf("a/Go.kt" to listOf("runGate", "runPicked")), runners(host))
        val src = """
            suspend fun look() {
                if (runGate(TravelHost.send(Event.Look(l)), ctx) != null) return
            }
            private suspend fun runGate(fx: List<nl.haltewekker.travelcore.Effect>, c: Int): String? {
                for (e in fx) {
                    val why = startOn(v) // TC: effect S2a
                }
                return null
            }
            suspend fun other() {
                // TC: effect S2a
                startOn(w)
                runGate(mine, ctx)
            }
        """.trimIndent()
        val out = outsideRunners(src, "x.kt", "startOn\\(", listOf("runGate"))
        assertEquals(out.toString(), 1, out.size)
        assertTrue(out.toString(), out.single().startsWith("x.kt:12 "))
        val calls = runnerProblems(src, "x.kt", "runGate")
        assertEquals(calls.toString(), 1, calls.size)
        assertTrue(calls.toString(), calls.single().startsWith("x.kt:13 "))
        assertEquals(2, runnerProblems(src, "x.kt", "runPicked").size)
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
        // S1c: vehicle writes outside the kept range; declarations, comparisons, reads, comments and strings are not writes.
        val w = "fun set(s: S) {\n    s.copy(vehicleTripId = 1, vehicleLine = 2)\n}\nfun b() {\n    val vehicleLine = s.vehicleLine\n" +
            "    if (s.vehicleTripId == null) log(\"vehicleTripId = x\") // vehicleSource = y\n    t.copy(vehicleSource = z)\n}"
        val keep = SourceScan.bodyRange(w, "fun set\\(")
        assertEquals(listOf("a/W.kt:7 vehicleSource"), vehicleWrites(mapOf("a/W.kt" to w), "a/W.kt", keep))
        assertEquals(listOf("a/W.kt:2 vehicleTripId", "a/W.kt:2 vehicleLine", "a/W.kt:7 vehicleSource"), vehicleWrites(mapOf("a/W.kt" to w), "", null))
    }
}
