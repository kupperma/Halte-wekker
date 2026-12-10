package nl.haltewekker

import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * SPEC A.4 and 2.3: the travel core (`travelcore/`) is pure. No platform, clock, coroutine, context or location, and it
 * imports only kotlin.* and the pure, vector-tested helpers of SPEC 2.3 (by simple name). A helper not listed here is
 * added to [PURE] in the step that needs it, with the reason in the commit. The iOS twin is TravelPurityTests.swift.
 */
class TravelPurityTest {
    /** SPEC A.4, plus `java.`/`javax.`/`System.`/`Math.`/`Random`/`kotlin.random`/`kotlin.system`/`BuildConfig` from SPEC 2.3. */
    private val forbidden = listOf(
        "import android." to Regex("\\bimport\\s+android\\."),
        "java.time" to Regex("\\bjava\\.time\\b"),
        "System.currentTimeMillis" to Regex("\\bSystem\\.currentTimeMillis\\b"),
        "Iso.now" to Regex("\\bIso\\.now\\b"),
        "kotlinx.coroutines" to Regex("\\bkotlinx\\.coroutines\\b"),
        "Context" to Regex("\\bContext\\b"),
        "Locator" to Regex("\\bLocator\\b"),
        "java./javax." to Regex("\\bjavax?\\."),
        "System." to Regex("\\bSystem\\."),
        "Math." to Regex("\\bMath\\."),
        "Random" to Regex("\\bRandom\\b|\\bkotlin\\.random\\b"),
        "kotlin.system" to Regex("\\bkotlin\\.system\\b"),
        "BuildConfig" to Regex("\\bBuildConfig\\b"),
        "WalkPlan.mine" to Regex("\\bWalkPlan\\.mine\\b"),
        "Thread" to Regex("\\bThread\\b"),
    )

    /** SPEC 2.3: the existing pure helpers the core may call (Android names of the iOS list), plus the S1a DockHold port. */
    private val PURE = setOf(
        "RideEta", "OwnCalls", "TrainRules", "Geo", "GeoPoint", "DueLeft", "DockHold", "TripDock", "DockLine", "BoardAsk",
        "FarStart", "WaitStart", "OnBoardRules", "MissCall", "ChangeGuide", "ChangeChoices", "ChangeRoom", "RideAhead",
        "RideBar", "WalkPlan", "GoPace", "TripUpdates", "LiveReason", "ResultsChart", "TrainNotice", "Country", "IRail",
        "Habits", "ChangeOdds", "DockFresh",
    )

    /** The problems of one core file: forbidden tokens in code, imports outside kotlin.*, travelcore and [PURE]. */
    fun problems(name: String, text: String): List<String> {
        val code = SourceScan.code(text)
        val out = mutableListOf<String>()
        for ((ln, line) in code.split('\n').withIndex()) {
            for ((what, rx) in forbidden) if (rx.containsMatchIn(line)) out += "$name:${ln + 1}: $what"
            val imp = Regex("^\\s*import\\s+([A-Za-z0-9_.]+)").find(line)?.groupValues?.get(1)
            if (imp != null && !importAllowed(imp)) out += "$name:${ln + 1}: import $imp"
            if (imp == null && !line.trimStart().startsWith("package ") && Regex("\\bnl\\.haltewekker\\.").containsMatchIn(line)) {
                out += "$name:${ln + 1}: qualified nl.haltewekker reference"
            }
        }
        return out
    }

    private fun importAllowed(imp: String): Boolean {
        if (imp.startsWith("kotlin.") && !imp.startsWith("kotlin.random") && !imp.startsWith("kotlin.system")) return true
        if (imp.startsWith("nl.haltewekker.travelcore.")) return true
        return imp.startsWith("nl.haltewekker.") && imp.split('.').any { it in PURE }
    }

    private fun coreFiles(): List<File> =
        File(TravelFiles.root, "android/app/src/main/java/nl/haltewekker/travelcore").listFiles { f -> f.name.endsWith(".kt") }!!
            .sortedBy { it.name }

    @Test fun core() {
        val files = coreFiles()
        assertTrue("the core has its S0 files", files.map { it.name }.containsAll(listOf("Num.kt", "Time.kt")))
        val bad = files.flatMap { problems(it.name, it.readText()) }
        assertEquals("travel core purity (SPEC A.4):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    /** Self-test: each rule catches its case, and clean code, comments and strings pass. */
    @Test fun harness() {
        val clean = """
            package nl.haltewekker.travelcore
            import kotlin.math.floor
            import nl.haltewekker.ride.RideEta
            import nl.haltewekker.travel.DueLeft
            // Context and System.currentTimeMillis in a comment are fine
            val s = "java.time in a string is fine"
            object X { fun f(t: Double) = floor(t) }
        """.trimIndent()
        assertEquals(emptyList<String>(), problems("clean.kt", clean))
        val cases = mapOf(
            "import android.content.Context" to "import android.",
            "val n = System.currentTimeMillis()" to "System.currentTimeMillis",
            "import java.time.Instant" to "java.time",
            "val t = Iso.now()" to "Iso.now",
            "import kotlinx.coroutines.flow.Flow" to "kotlinx.coroutines",
            "fun f(c: Context) = 1" to "Context",
            "val l = Locator.last" to "Locator",
            "val r = Random.nextInt()" to "Random",
            "val d = BuildConfig.DEBUG" to "BuildConfig",
            "import nl.haltewekker.ride.RideService" to "import nl.haltewekker.ride.RideService",
            "val x = nl.haltewekker.ride.RideStore.state" to "qualified nl.haltewekker reference",
        )
        for ((line, want) in cases) {
            val got = problems("bad.kt", "package nl.haltewekker.travelcore\n$line\n")
            assertTrue("$line -> $got", got.any { it.endsWith(": $want") })
        }
    }
}
