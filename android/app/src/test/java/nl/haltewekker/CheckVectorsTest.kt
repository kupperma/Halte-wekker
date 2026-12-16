package nl.haltewekker

import nl.haltewekker.travelcore.TravelFiles
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.TimeUnit

/**
 * Runs the travel tools' own checks in CI (VECTORS-PLAN 7.2): `tools/travel/check-vectors.mjs`, its self-test and the
 * `log2events.mjs` self-test (a synthetic log, never a field log) when Node is there, and the `check-a0.sh` self-test when
 * sh and git are there. Skipped, not failed, on a machine without them.
 */
class CheckVectorsTest {
    private fun run(vararg cmd: String): Pair<Int, String>? = try {
        val p = ProcessBuilder(*cmd).directory(TravelFiles.root).redirectErrorStream(true).start()
        val out = p.inputStream.bufferedReader().readText()
        if (!p.waitFor(300, TimeUnit.SECONDS)) { p.destroy(); 124 to out } else p.exitValue() to out
    } catch (e: java.io.IOException) {
        null
    }

    private fun node(): String? =
        listOf("/opt/node22/bin/node", "node").firstOrNull { n -> run(n, "--version")?.first == 0 }

    /** VECTORS-PLAN 7.2: the shared files' schema, ids, claims and privacy rules. */
    @Test fun vectors() {
        val node = node()
        assumeTrue("no node here", node != null)
        val (code, out) = run(node!!, "tools/travel/check-vectors.mjs")!!
        assertEquals(out, 0, code)
    }

    /** check-vectors.mjs's own self-test: each broken copy of the shared files fails for its reason. */
    @Test fun vectorsSelfTest() {
        val node = node()
        assumeTrue("no node here", node != null)
        val (code, out) = run(node!!, "tools/travel/check-vectors.test.mjs")!!
        assertEquals(out, 0, code)
    }

    /** log2events.mjs on a synthetic export: sessions, events, truth, no install id, counts only, all.txt refused. */
    @Test fun log2eventsSelfTest() {
        val node = node()
        assumeTrue("no node here", node != null)
        val (code, out) = run(node!!, "tools/travel/log2events.test.mjs")!!
        assertEquals(out, 0, code)
    }

    /** (power P1, measure-L12) tools/power/compare.mjs on a synthetic export: the lines of docs/power-vectors.json read back, aggregates only. */
    @Test fun powerCompareSelfTest() {
        val node = node()
        assumeTrue("no node here", node != null)
        val (code, out) = run(node!!, "tools/power/compare.test.mjs")!!
        assertEquals(out, 0, code)
    }

    /** The A0 guard's self-test (SPEC A.1): a deleted, a moved and a moved-to-another-file write are all caught. */
    @Test fun a0SelfTest() {
        assumeTrue("no sh or git here", run("sh", "-c", "command -v git")?.first == 0)
        assumeTrue(File(TravelFiles.root, "ios/App/TripManager.swift").isFile)
        val (code, out) = run("sh", "tools/travel/check-a0.test.sh")!!
        assertEquals(out, 0, code)
    }
}
