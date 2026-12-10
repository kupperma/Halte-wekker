package nl.haltewekker.travelcore

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * L1 unit vectors of the travel core (VECTORS-PLAN 3, 7.1): one test per section of each tc-*-vectors.json. S0: TCNum and
 * TCTime against docs/travel/tc-time-vectors.json (SPEC 4.1, 4.2); the iOS twin is ios/Tests/TravelCoreTests.swift.
 */
class TravelCoreTest {
    private val time: JsonObject by lazy { TravelFiles.json("tc-time-vectors.json") }

    /** Every section has its test and every test its section (VECTORS-PLAN 3). Grows with each vector file. */
    @Test fun coverage() {
        assertEquals(setOf("isLive", "view", "delay", "label", "hhmm"), J.sections(time))
    }

    @Test fun isLive() {
        val cs = J.cases(time, "isLive")
        assertTrue(cs.size >= 14)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val got = Time.isLive(Feed.of(J.str(i["source"])!!), Origin.of(J.str(i["origin"])!!), J.num(i["asOf"]), J.num(i["t"])!!)
            assertEquals(J.str(c["name"]), J.bool(c["want"]!!.jsonObject["live"]), got)
        }
    }

    @Test fun view() {
        val cs = J.cases(time, "view")
        assertTrue(cs.size >= 13)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = c["in"]!!.jsonObject
            val inputs = J.arr(i["inputs"]).map { timeIn(it.jsonObject) }
            val got = Time.view(J.num(i["t"])!!, J.bool(i["isTrain"])!!, inputs)
            val want = J.obj(c["want"])
            if (want == null) {
                assertNull(name, got)
                continue
            }
            requireNotNull(got) { "$name: no view" }
            for ((k, w) in want) {
                val g: Any? = when (k) {
                    "at" -> got.at
                    "scheduled" -> got.scheduled
                    "source" -> got.source.key
                    "feed" -> got.feed?.key
                    "asOf" -> got.asOf
                    "ageS" -> got.ageS
                    "live" -> got.live
                    "stale" -> got.stale
                    "delayMin" -> got.delayMin?.toLong()
                    "label" -> got.label
                    else -> throw AssertionError("$name: unknown view key $k")
                }
                val e: Any? = when (k) {
                    "source", "feed", "label" -> J.str(w)
                    "live", "stale" -> J.bool(w)
                    else -> J.long(w)
                }
                assertEquals("$name: $k", e, g)
            }
        }
    }

    @Test fun delay() {
        val cs = J.cases(time, "delay")
        assertTrue(cs.size >= 7)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            assertEquals(J.str(c["name"]), J.int(c["want"]!!.jsonObject["delayMin"]), Time.delayMin(J.num(i["at"])!!, J.num(i["scheduled"])!!))
        }
    }

    @Test fun label() {
        val cs = J.cases(time, "label")
        assertTrue(cs.size >= 13)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            assertEquals(J.str(c["name"]), J.str(c["want"]!!.jsonObject["label"]), Time.label(Source.of(J.str(i["source"])!!), J.int(i["delayMin"])))
        }
    }

    @Test fun hhmm() {
        val cs = J.cases(time, "hhmm")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            assertEquals(J.str(c["name"]), J.str(c["want"]!!.jsonObject["s"]), Num.hhmm(J.num(i["t"])!!, J.int(i["tz"])!!))
        }
    }

    /** TCNum (SPEC 4.1, 2.3) by hand, the same values as iOS TravelCoreTests.test_num. */
    @Test fun num() {
        assertEquals(1L, Num.round(0.5))
        assertEquals(0L, Num.round(-0.5))
        assertEquals(-1L, Num.round(-1.5))
        assertEquals(2L, Num.round(2.49))
        assertEquals(2L, Num.minutesRound(1_797_000_090.0, 1_797_000_000.0))
        assertEquals(0L, Num.minutesRound(1_796_999_000.0, 1_797_000_000.0))
        assertEquals(0L, Num.minutesRound(1_797_000_029.0, 1_797_000_000.0))
        assertEquals("+30 s is 1 min", 1L, Num.minutesRound(1_797_000_030.0, 1_797_000_000.0))
        assertEquals(1L, Num.minutesRound(1_797_000_031.0, 1_797_000_000.0))
        assertEquals("-30 s is 0, not -1", 0L, Num.minutesRound(1_796_999_970.0, 1_797_000_000.0))
        assertEquals(3L, Num.clamp(5L, 0L, 3L))
        assertEquals(0.0, Num.clamp(-1.0, 0.0, 3.0), 0.0)
        assertTrue(Num.compareKeys("stop:a", "stop:b") < 0)
        assertTrue("bytewise: upper case before lower case", Num.compareKeys("Z", "a") < 0)
        assertEquals(0, Num.compareKeys("b", "b"))
        assertTrue("bytewise: a UTF-8 lead byte after ASCII", Num.compareKeys("z", "\u00e9") < 0)
        assertTrue("a prefix first", Num.compareKeys("stop", "stop:a") < 0)
        assertTrue("null as empty", Num.compareKeys(null, "a") < 0)
        assertEquals("a GTFS 24:20 on the base day", "00:20", Num.hhmm(1_797_031_200.0, 3600))
    }

    companion object {
        fun timeIn(o: JsonObject) = TimeIn(
            owner = J.str(o["owner"])!!,
            callIndex = J.int(o["callIndex"]),
            stopKey = J.str(o["stopKey"]),
            at = J.num(o["at"]),
            scheduled = J.num(o["scheduled"]),
            kind = TimeKind.of(J.str(o["kind"])!!),
            source = Feed.of(J.str(o["source"])!!),
            asOf = J.num(o["asOf"]),
            origin = Origin.of(J.str(o["origin"])!!),
        )
    }
}
