package nl.haltewekker.travelcore

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.TravelRunner
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.match.OwnCalls
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S7) TCItinerary against docs/travel/tc-itinerary-vectors.json (SPEC 4.13; its `about` holds the rules) and
 * INV-29..32 against tc-inv-vectors.json. The iOS twin reads the same files. Sequences run through `TC.step` (the
 * scenario runner's normal mode); the gate and the host rules are pure.
 */
class ItineraryTest {
    private val v: JsonObject by lazy { TravelFiles.json("tc-itinerary-vectors.json") }
    private val inv: JsonObject by lazy { TravelFiles.json("tc-inv-vectors.json") }

    @Test fun coverage() {
        assertEquals(setOf("apply", "meant", "reset", "rebuildGate", "wrongBusFix", "onwardPlan"), J.sections(v))
        assertTrue(J.str(v["about"])!!.contains("RebuildGate"))
    }

    @Test fun apply() = sequences("apply", 8)
    @Test fun meant() = sequences("meant", 3)
    @Test fun reset() = sequences("reset", 3)

    /** Each step's itinerary, edit/offer effects, log lines, violations and whether a change frame is up. */
    private fun sequences(section: String, min: Int) {
        val cs = J.cases(v, section)
        assertTrue(cs.size >= min)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val problems = mutableListOf<String>()
            val rs = TravelRunner.run(J.arr(c["events"]).map { it.jsonObject }) { problems += it }
            assertTrue("$name: $problems", problems.isEmpty())
            val want = J.arr(c0["want"]).map { it.jsonObject }
            assertEquals("$name: steps", want.size, rs.size)
            for ((i, w) in want.withIndex()) {
                val r = rs[i]
                val at = "$name step $i"
                assertTrue("$at: itinerary ${r.frame["itinerary"]} want ${w["itinerary"]}", TravelCanon.same(w["itinerary"] ?: JsonNull, r.frame["itinerary"] ?: JsonNull))
                val ge = JsonArray(r.effects.filter { it is Effect.Edit || it is Effect.Offer }.map { TravelCanon.effect(it) })
                assertTrue("$at: effects $ge want ${w["effects"]}", TravelCanon.same(w["effects"], ge))
                assertEquals("$at: logs", J.strings(w["logs"]), r.lines.filter { it.startsWith("ride edit") || it.startsWith("ride guard") })
                assertEquals("$at: viol", J.strings(w["viol"]), r.violations)
                assertEquals("$at: change", J.bool(w["change"]), r.frame["change"] != null)
            }
        }
    }

    @Test fun rebuildGate() {
        val cs = J.cases(v, "rebuildGate")
        assertTrue(cs.size >= 12)
        for (c0 in cs) {
            val c = c0["in"]!!.jsonObject
            val g = TravelDecode.gateIn(c["gate"]!!.jsonObject)
            val got = Itinerary.gate(g, J.str(c["how"]), J.num(c["liveEnd"]), J.int(c["changesNew"])!!, J.int(c["changesNow"])!!)
            assertEquals(J.str(c0["name"]), J.str(c0["want"]), got)
        }
    }

    @Test fun wrongBusFix() {
        val cs = J.cases(v, "wrongBusFix")
        assertTrue(cs.size >= 4)
        for (c0 in cs) {
            val c = c0["in"]!!.jsonObject
            val ways = J.arr(c["ways"]).map { w ->
                Itinerary.Way(J.arr(w.jsonObject["rides"]).map { it.jsonObject }.map { J.str(it["trip"])!! to J.str(it["to"])!! })
            }
            assertEquals(J.str(c0["name"]), J.int(c0["want"]), Itinerary.wrongBusFix(J.str(c["vehicle"]), ways, J.strings(c["callsAhead"])))
        }
    }

    @Test fun onwardPlan() {
        val cs = J.cases(v, "onwardPlan")
        assertTrue(cs.size >= 5)
        fun p(o: JsonObject?) = o?.let { GeoPoint(J.num(it["lat"])!!, J.num(it["lon"])!!) }
        for (c0 in cs) {
            val c = c0["in"]!!.jsonObject
            val lasts = J.arr(c["ways"]).map { p(J.obj(it.jsonObject["last"])) }
            assertEquals(J.str(c0["name"]), J.int(c0["want"]), OwnCalls.reaching(lasts, p(J.obj(c["dest"]))))
        }
    }

    // ---------------------------------------------------------------- INV-29..32 (pure)

    private fun violations(want: JsonObject): List<Violation> =
        J.arr(want["violations"]).map { it.jsonObject }.map { Violation(J.str(it["inv"])!!, J.str(it["key"])!!, J.str(it["detail"])!!) }

    private fun itin(o: JsonElementOrNull) = o?.let { TravelDecode.itinFrame(it) }

    @Test fun inv29() {
        val cs = J.cases(inv, "INV-29")
        assertTrue(cs.size >= 3)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val it = itin(J.obj(c["itinerary"]))!!
            val found = Itinerary.check29(it)
            val want = c0["want"]!!.jsonObject
            assertEquals("$name: violations", violations(want), found)
            val got = TravelCanon.itinerary(if (found.isEmpty()) it else Itinerary.repair(null, it, found))
            assertTrue("$name: itinerary $got want ${want["itinerary"]}", TravelCanon.same(want["itinerary"], got))
        }
        assertEquals("dropped", Itinerary.REPAIR_WORDS["INV-29"])
    }

    @Test fun inv30() {
        val cs = J.cases(inv, "INV-30")
        assertTrue(cs.size >= 3)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val it = itin(J.obj(c["itinerary"]))!!
            val userLegs = J.arr(c["userLegs"]).map { TravelDecode.itinLeg(it.jsonObject) }
            val found = Itinerary.check30(it)
            val want = c0["want"]!!.jsonObject
            assertEquals("$name: violations", violations(want), found)
            val got = TravelCanon.itinerary(if (found.isEmpty()) it else Itinerary.repair(null, it, found, userLegs))
            assertTrue("$name: itinerary $got want ${want["itinerary"]}", TravelCanon.same(want["itinerary"], got))
        }
        assertEquals("recomputed", Itinerary.REPAIR_WORDS["INV-30"])
    }

    @Test fun inv31() {
        val cs = J.cases(inv, "INV-31")
        assertTrue(cs.size >= 5)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val prev = itin(J.obj(c["prev"]))
            val it = itin(J.obj(c["itinerary"]))!!
            val ev = c["event"]!!.jsonObject
            val e = TravelDecode.editIn(J.obj(ev["edit"])!!, J.num(ev["t"])!!)
            val found = Itinerary.check31(prev, it, e)
            val want = c0["want"]!!.jsonObject
            assertEquals("$name: violations", violations(want), found)
            val got = TravelCanon.itinerary(if (found.isEmpty()) it else Itinerary.repair(prev, it, found))
            assertTrue("$name: itinerary $got want ${want["itinerary"]}", TravelCanon.same(want["itinerary"], got))
        }
        assertEquals("restored", Itinerary.REPAIR_WORDS["INV-31"])
    }

    @Test fun inv32() {
        val cs = J.cases(inv, "INV-32")
        assertTrue(cs.size >= 5)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val ev = c["event"]!!.jsonObject
            val e = TravelDecode.editIn(J.obj(ev["edit"])!!, J.num(ev["t"])!!)
            val effects = J.arr(c["effects"]).map { TravelDecode.effect(it.jsonObject) }
            val found = Itinerary.check32(e, effects, J.str(c["how"]), J.num(c["liveEnd"]), J.int(c["changesNow"])!!)
            val want = c0["want"]!!.jsonObject
            assertEquals("$name: violations", violations(want), found)
            val kept = if (found.isEmpty()) effects else effects.filter { it !is Effect.Edit && it !is Effect.Offer }
            val got = JsonArray(kept.map { TravelCanon.effect(it) })
            assertTrue("$name: effects $got want ${want["effects"]}", TravelCanon.same(want["effects"], got))
        }
        assertEquals("edit refused", Itinerary.REPAIR_WORDS["INV-32"])
    }

    /** The memo keeps the S7 members once legs are held, and a restore seeds them back (relaunch, INV-37 clean). */
    @Test fun memoRoundTrip() {
        val s = State()
        TC.step(s, Event.Edit(EditIn(1000.0, "take", "user", 1, listOf(EditLeg("T1", "1", "stop:b"), EditLeg("T2", "2", "stop:z")), dest = "place:z")))
        val m = Keys.memo(s.dock, s.once, null)
        assertEquals(2, m.legs?.size)
        assertEquals(1, m.userVersion)
        val back = nl.haltewekker.ride.TravelMemo.decode(nl.haltewekker.ride.TravelMemo.encode(m))
        assertEquals(m, back)
        val s2 = State()
        TC.step(s2, Event.Restore(RestoreIn(1100.0, back)))
        assertEquals(Itinerary.frame(s.dock), Itinerary.frame(s2.dock))
        assertNull(Keys.memo(State().dock, emptySet(), null).legs)
        assertEquals(JsonPrimitive("place:z"), nl.haltewekker.ride.TravelMemo.toJson(m)["dest"])
    }
}

private typealias JsonElementOrNull = JsonObject?
