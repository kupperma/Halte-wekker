package nl.haltewekker.travelcore

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.TravelRunner
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S8a) TCPlan against docs/travel/tc-plan-vectors.json (SPEC 4.14; its `about` holds the rules) and INV-33
 * against tc-inv-vectors.json. The iOS twin reads the same files. The row rules are pure; emptyAnswer runs through
 * `TC.step` (event kind plan, the scenario runner's normal mode).
 */
class PlanTest {
    private val v: JsonObject by lazy { TravelFiles.json("tc-plan-vectors.json") }
    private val inv: JsonObject by lazy { TravelFiles.json("tc-inv-vectors.json") }

    @Test fun coverage() {
        assertEquals(setOf("rowState", "afterDeadline", "keep", "window", "emptyAnswer", "refreshDue"), J.sections(v))
        assertTrue(J.str(v["about"])!!.contains("door start"))
    }

    @Test fun rowState() = states("rowState", 12)
    @Test fun afterDeadline() = states("afterDeadline", 5)

    private fun walk(c: JsonObject) = J.obj(c["walk"])?.let { TravelDecode.walkIn(it) }

    private fun states(section: String, min: Int) {
        val cs = J.cases(v, section)
        assertTrue(cs.size >= min)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val st = Plan.rowState(J.num(c["t"])!!, TravelDecode.planRow(c["row"]!!.jsonObject), J.str(c["mode"]) ?: "now", J.num(c["at"]), walk(c))
            val w = c0["want"]!!.jsonObject
            assertEquals("$name: state", J.str(w["state"]), st)
            assertEquals("$name: takeable", J.bool(w["takeable"]), st in Plan.TAKEABLE)
        }
    }

    private fun rows(c: JsonObject) = J.arr(c["rows"]).map { TravelDecode.planRow(it.jsonObject) }

    @Test fun keep() {
        val cs = J.cases(v, "keep")
        assertTrue(cs.size >= 5)
        for (c0 in cs) {
            val c = c0["in"]!!.jsonObject
            val got = Plan.keep(J.num(c["t"])!!, rows(c), J.str(c["mode"]) ?: "now", J.num(c["at"]), walk(c))
            assertEquals(J.str(c0["name"]), J.strings(c0["want"]!!.jsonObject["keep"]), got)
        }
    }

    @Test fun window() {
        val cs = J.cases(v, "window")
        assertTrue(cs.size >= 5)
        for (c0 in cs) {
            val c = c0["in"]!!.jsonObject
            val got = Plan.window(J.num(c["t"])!!, J.int(c["tz"]) ?: 3600, J.str(c["mode"]) ?: "now", J.num(c["at"]), rows(c), walk(c))
            assertEquals(J.str(c0["name"]), J.long(c0["want"]!!.jsonObject["window"]), got)
        }
    }

    /** Each step's frame.plan (null: no plan held) and violations, through TC.step. */
    @Test fun emptyAnswer() {
        val cs = J.cases(v, "emptyAnswer")
        assertTrue(cs.size >= 5)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val problems = mutableListOf<String>()
            val rs = TravelRunner.run(J.arr(c0["in"]!!.jsonObject["events"]).map { it.jsonObject }) { problems += it }
            assertTrue("$name: $problems", problems.isEmpty())
            val want = J.arr(c0["want"]!!.jsonObject["steps"]).map { it.jsonObject }
            assertEquals("$name: steps", want.size, rs.size)
            for ((i, w) in want.withIndex()) {
                val r = rs[i]
                val at = "$name step $i"
                assertEquals("$at: t", J.long(w["t"]), r.t)
                val got = r.frame["plan"] ?: JsonNull
                assertTrue("$at: plan $got want ${w["plan"]}", TravelCanon.same(w["plan"] ?: JsonNull, got))
                assertEquals("$at: violations", J.strings(w["violations"]), r.violations)
            }
        }
    }

    @Test fun refreshDue() {
        val cs = J.cases(v, "refreshDue")
        assertTrue(cs.size >= 5)
        for (c0 in cs) {
            val c = c0["in"]!!.jsonObject
            assertEquals(J.str(c0["name"]), J.bool(c0["want"]), Plan.refreshDue(J.num(c["lastAsk"]), J.num(c["now"])!!, J.num(c["moved"])))
        }
    }

    // ---------------------------------------------------------------- INV-33 (pure)

    private fun violations(want: JsonObject): List<Violation> =
        J.arr(want["violations"]).map { it.jsonObject }.map { Violation(J.str(it["inv"])!!, J.str(it["key"])!!, J.str(it["detail"])!!) }

    @Test fun inv33() {
        val cs = J.cases(inv, "INV-33")
        assertTrue(cs.size >= 6)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val t = J.num(c["t"])!!
            val p = TravelDecode.planMemory(c["plan"]!!.jsonObject)
            val f = TravelDecode.planFrame(c["frame"]!!.jsonObject)
            val found = Plan.check33(t, p, f)
            val want = c0["want"]!!.jsonObject
            assertEquals("$name: violations", violations(want), found)
            val got = TravelCanon.plan(if (found.isEmpty()) f else Plan.frame(p, t)!!)
            assertTrue("$name: plan $got want ${want["plan"]}", TravelCanon.same(want["plan"], got))
            assertTrue("$name: recomputed frame clean", Plan.check33(t, p, Plan.frame(p, t)).isEmpty())
        }
        assertEquals("recomputed", Plan.REPAIR_WORDS["INV-33"])
    }

    /** A plan event (an ask, a re-read, a close) writes no line, no memo and no other effect: Plan's rows are its own. */
    @Test fun planEventsAreQuiet() {
        val s = State()
        val rows = listOf(PlanRowIn("A", 1100.0, 4000.0, 1300.0, true, metres = 100.0))
        assertEquals(emptyList<Effect>(), TC.step(s, Event.Plan(PlanIn(1000.0, rows = rows))).effects)
        assertEquals(emptyList<Effect>(), TC.step(s, Event.Plan(PlanIn(1015.0))).effects)
        assertEquals(emptyList<Effect>(), TC.step(s, Event.Plan(PlanIn(1030.0, ok = false))).effects)
        assertEquals(emptyList<Effect>(), TC.step(s, Event.Plan(PlanIn(1045.0, closed = true))).effects)
    }

    /** The plan is never kept: a restore drops it and the memo has no plan member (Plan asks again). */
    @Test fun restoreDropsPlan() {
        val s = State()
        TC.step(s, Event.Plan(PlanIn(1000.0, rows = listOf(PlanRowIn("A", 1100.0, 4000.0, 1300.0, true, metres = 100.0)))))
        assertTrue(s.plan.held)
        val m = Keys.memo(s.dock, s.once, null)
        val step = TC.step(s, Event.Restore(RestoreIn(1010.0, m)))
        assertNull(step.frame.plan)
        assertTrue(!s.plan.held)
        val closed = State()
        TC.step(closed, Event.Plan(PlanIn(1000.0, rows = emptyList())))
        assertEquals(Plan.NO_TRIPS, TC.step(closed, Event.Plan(PlanIn(1005.0))).frame.plan?.words)
        assertNull(TC.step(closed, Event.Plan(PlanIn(1010.0, closed = true))).frame.plan)
    }
}
