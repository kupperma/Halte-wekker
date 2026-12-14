package nl.haltewekker.travelcore

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S8b) TCFeed against docs/travel/tc-feed-vectors.json (SPEC 4.14; its `about` holds the rules) and INV-34,
 * INV-35 against tc-inv-vectors.json. The iOS twin reads the same files. All pure; `frame.fed` through `TC.step` is in
 * the s8b scenarios.
 */
class FeedTest {
    private val v: JsonObject by lazy { TravelFiles.json("tc-feed-vectors.json") }
    private val inv: JsonObject by lazy { TravelFiles.json("tc-inv-vectors.json") }

    @Test fun coverage() {
        assertEquals(setOf("propagate", "fedEnd", "nsMerge", "nsLays", "flags", "positionsKeep"), J.sections(v))
        assertTrue(J.str(v["about"])!!.contains("nearest earlier update"))
    }

    private fun ev(o: JsonObject?) = o?.let { FeedEvent(J.num(it["time"]), J.num(it["delay"])) }

    private fun update(o: JsonObject) = FeedUpdate(J.int(o["seq"]), J.str(o["stopKey"])!!, ev(J.obj(o["arr"])), ev(J.obj(o["dep"])),
        J.bool(o["skipped"]) ?: false)

    @Test fun propagate() {
        val cs = J.cases(v, "propagate")
        assertTrue(cs.size >= 12)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val got = Feeds.propagate(J.arr(c["updates"]).map { update(it.jsonObject) }, J.bool(c["cancelled"]) ?: false, J.str(c["stopKey"])!!,
                J.int(c["seq"]), J.num(c["scheduled"])!!, TimeKind.of(J.str(c["kind"])!!))
            val w = c0["want"]!!.jsonObject
            assertEquals("$name: at", J.num(w["at"]), got.at)
            assertEquals("$name: how", J.str(w["how"]), got.how)
        }
    }

    private fun ride(o: JsonObject) = SnapRide(J.str(o["trip"])!!, J.str(o["line"]) ?: "", J.str(o["from"])!!, J.long(o["dep"])!!,
        J.long(o["at"])!!, J.str(o["kind"]), J.long(o["arr"]))

    private fun fedJson(f: FedFrame?) = f?.let { TravelCanon.fed(it) } ?: JsonNull

    @Test fun fedEnd() {
        val cs = J.cases(v, "fedEnd")
        assertTrue(cs.size >= 7)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val got = Feeds.fedEnd(J.arr(c["rides"]).map { ride(it.jsonObject) }, J.long(c["end"])!!, TravelDecode.timeView(c["departure"]!!.jsonObject))
            assertTrue("$name: $got want ${c0["want"]}", TravelCanon.same(c0["want"]!!, fedJson(got)))
        }
    }

    @Test fun nsMerge() {
        val cs = J.cases(v, "nsMerge")
        assertTrue(cs.size >= 3)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val b = c["board"]!!.jsonObject
            val (time, cancelled) = Feeds.nsMerge(J.str(c["owner"])!!, J.str(c["stopKey"]),
                NsBoard(J.num(b["planned"])!!, J.num(b["actual"]), J.bool(b["cancelled"]) ?: false, J.num(b["asOf"])!!),
                TimeKind.of(J.str(c["kind"]) ?: "dep"))
            val w = c0["want"]!!.jsonObject
            assertEquals("$name: cancelled", J.bool(w["cancelled"]), cancelled)
            assertEquals("$name: time", TravelDecode.timeIn(w["time"]!!.jsonObject), time)
        }
    }

    /** (S8b review) The NS board's merge in Plan: laid only when fresh and newer than a live way's own time. */
    @Test fun nsLays() {
        val cs = J.cases(v, "nsLays")
        assertTrue(cs.size >= 8)
        for (c0 in cs) {
            val c = c0["in"]!!.jsonObject
            assertEquals(J.str(c0["name"]), J.bool(c0["want"]!!.jsonObject["lays"]),
                Feeds.nsLays(J.num(c["boardAsOf"]), J.bool(c["wayLive"])!!, J.num(c["answered"]), J.num(c["t"])!!))
        }
    }

    @Test fun flags() {
        val cs = J.cases(v, "flags")
        assertTrue(cs.size >= 3)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val got = Feeds.flags(J.arr(c0["in"]!!.jsonObject["answers"]).map { it.jsonObject }.map {
                FeedFlags(J.num(it["t"])!!, J.bool(it["cancelled"]) ?: false, J.bool(it["platformChanged"]) ?: false)
            })
            val w = c0["want"]!!.jsonObject
            assertEquals("$name: cancelled", J.bool(w["cancelled"]), got?.cancelled ?: false)
            assertEquals("$name: platformChanged", J.bool(w["platformChanged"]), got?.platformChanged ?: false)
        }
    }

    @Test fun positionsKeep() {
        val cs = J.cases(v, "positionsKeep")
        assertTrue(cs.size >= 4)
        for (c0 in cs) {
            val c = c0["in"]!!.jsonObject
            assertEquals(J.str(c0["name"]), J.bool(c0["want"]!!.jsonObject["keep"]),
                Feeds.keepFixes(J.int(c["old"]) ?: 0, J.num(c["oldAt"]), J.int(c["new"]), J.num(c["now"])!!))
        }
    }

    // ---------------------------------------------------------------- INV-34, INV-35 (pure)

    @Test fun inv34() {
        val cs = J.cases(inv, "INV-34")
        assertTrue(cs.size >= 4)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val rides = J.arr(c["rides"]).map { ride(it.jsonObject) }
            val d = c["dock"]!!.jsonObject
            val dock = DockFrame("watching", tripKey = J.str(d["tripKey"]), end = J.long(d["end"]), departure = TravelDecode.timeView(d["departure"]!!.jsonObject))
            val snap = Snapshot(J.str(d["tripKey"])!!, rides, rides[0].at, J.long(d["end"]))
            val fed = J.obj(c["fed"])?.let { FedFrame(J.long(it["destAt"])!!, J.str(it["source"])!!, J.long(it["lateS"])!!) }
            val found = Feeds.check34(snap, dock, fed)
            val w = c0["want"]!!.jsonObject
            assertEquals("$name: violations", J.arr(w["violations"]).map { it.jsonObject }.map {
                Violation(J.str(it["inv"])!!, J.str(it["key"])!!, J.str(it["detail"])!!)
            }, found)
            val rep = if (found.isEmpty()) fed else Feeds.fedOf(snap, dock)
            assertTrue("$name: fed $rep want ${w["fed"]}", TravelCanon.same(w["fed"] ?: JsonNull, fedJson(rep)))
            assertTrue("$name: recomputed clean", Feeds.check34(snap, dock, Feeds.fedOf(snap, dock)).isEmpty())
        }
        assertEquals("recomputed", Feeds.REPAIR_WORDS["INV-34"])
    }

    /** (S8b review) INV-34 is checked on its own: `check34` never asks `fedEnd` or `fedOf`, so a slip in them shows. */
    @Test fun inv34OnItsOwn() {
        val src = nl.haltewekker.SourceRules.source("android/app/src/main/java/nl/haltewekker/travelcore/Feed.kt")
        assertEquals(emptyList<String>(), nl.haltewekker.SourceRules.problems(src, "fun check34\\(", listOf("Violation\\(\"INV-34\""),
            listOf("fedEnd\\(", "fedOf\\(")))
    }

    @Test fun inv35() {
        val cs = J.cases(inv, "INV-35")
        assertTrue(cs.size >= 4)
        for (c0 in cs) {
            val name = J.str(c0["name"])
            val c = c0["in"]!!.jsonObject
            val t = J.long(c["t"])!!
            val dep = TravelDecode.timeView(c["departure"]!!.jsonObject)
            val bad = Feeds.check35(dep, t)
            val w = c0["want"]!!.jsonObject
            assertEquals("$name: violations", J.arr(w["violations"]).map { J.str(it.jsonObject["detail"]) }, listOfNotNull(bad))
            val got = TravelCanon.time(if (bad == null) dep else Feeds.downgrade(dep, t))
            assertTrue("$name: departure $got want ${w["departure"]}", TravelCanon.same(w["departure"]!!, got))
            if (bad != null) assertEquals("$name: downgraded clean", null, Feeds.check35(Feeds.downgrade(dep, t), t))
        }
        assertEquals("downgraded", Feeds.REPAIR_WORDS["INV-35"])
    }
}
