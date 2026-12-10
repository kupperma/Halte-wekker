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
 * SPEC 2.6, A.2: once a step moves a screen's fields to the frame, the listed files and builder bodies no longer read
 * the legacy fields. The lists are shared with iOS in docs/travel/legacy-readers.json (rule in its `about`). Each step
 * adds `@Test fun <step>() = checkStep("<step>")` with its entries; S0 has none, only the harness self-test.
 */
class LegacyReaderTest {
    private val file: JsonObject by lazy { TravelFiles.json("legacy-readers.json") }
    private fun checks(): List<JsonObject> = J.arr(file["checks"]).map { it.jsonObject }

    /** The android entries of `step`, each read and checked; a shipped step needs at least one. */
    fun checkStep(step: String) {
        val mine = checks().filter { J.str(it["step"]) == step && J.str(it["platform"]) == "android" }
        if (TravelSteps.shipped(step)) assertTrue("$step has no android entry in legacy-readers.json", mine.isNotEmpty())
        val bad = mine.flatMap { violations(it) }
        assertEquals("legacy reads left in $step (SPEC A.2):\n" + bad.joinToString("\n"), emptyList<String>(), bad)
    }

    fun violations(c: JsonObject): List<String> {
        val path = J.str(c["file"])!!
        val f = TravelFiles.repo(path)
        assertTrue("$path exists", f.isFile)
        val text = f.readText()
        val within = J.str(c["within"])
        val scope = if (within == null) text else {
            val r = SourceScan.bodyRange(text, within) ?: throw AssertionError("$path: no body for $within")
            text.substring(r)
        }
        val roots = J.strings(c["roots"]).ifEmpty { listOf("frame") }
        return SourceScan.reads(scope, J.strings(c["forbidden"]), roots).map { "$path${within?.let { " ($it)" } ?: ""} $it" }
    }

    /** Every entry is well formed, and every step with android entries has its test method here. */
    @Test fun schema() {
        val methods = LegacyReaderTest::class.java.methods.filter { it.isAnnotationPresent(Test::class.java) }.map { it.name }.toSet()
        for (c in checks()) {
            val step = J.str(c["step"])!!
            assertTrue("known step $step", TravelSteps.known(step))
            assertTrue("platform of $c", J.str(c["platform"]) in setOf("ios", "android"))
            assertTrue("forbidden names in $c", J.strings(c["forbidden"]).isNotEmpty())
            if (J.str(c["platform"]) == "android") assertTrue("LegacyReaderTest.$step() exists", step in methods)
        }
    }

    /** Self-test of the read rule (legacy-readers.json `about`) and of the body extraction. */
    @Test fun harness() {
        val src = """
            fun title(frame: Frame, s: RideState): String {
                val a = frame.ride.nextStop            // passes: rooted at frame
                val b = frame.ride?.arrival!!.at       // passes
                // nextStop in a comment passes
                val c = "nextStop in a string passes"
                return nextStop + s.shownArrival + this.nextStop + trip.legTo + list[0].nextStop
            }
            fun other() { val x = shownArrival }
        """.trimIndent()
        val hits = SourceScan.reads(src, listOf("nextStop", "shownArrival", "legTo"))
        assertEquals(listOf(6, 8), hits.map { it.substringAfter("line ").substringBefore(":").toInt() })
        val body = SourceScan.body(src, "fun title\\b")!!
        assertTrue(body.trimEnd().endsWith("}") && !body.contains("fun other"))
        assertEquals(listOf(6), SourceScan.reads(SourceScan.body(src, "fun title\\b")!!, listOf("legTo")).map {
            it.substringAfter("line ").substringBefore(":").toInt()
        })
        assertEquals("frame", SourceScan.root("x = frame.ride?.to!!.name", "x = frame.ride?.to!!.".length))
        assertEquals("self", SourceScan.root("self.nextStop", 5))
        assertEquals(null, SourceScan.root("nextStop", 0))
        assertEquals("?", SourceScan.root("rows[0].nextStop", 8))
    }
}
