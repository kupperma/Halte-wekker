package nl.haltewekker.travelcore

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft
import nl.haltewekker.ride.RideBar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * L1 unit vectors of the travel core (VECTORS-PLAN 3, 7.1): one test per section of each tc-*-vectors.json. S0: TCNum and
 * TCTime against docs/travel/tc-time-vectors.json (SPEC 4.1, 4.2); the iOS twin is ios/Tests/TravelCoreTests.swift. S1a:
 * TCWatch (tc-watch-vectors.json, SPEC 4.4) and TCInv INV-05 (tc-inv-vectors.json, SPEC 5), all through `TC.step`.
 */
class TravelCoreTest {
    private val time: JsonObject by lazy { TravelFiles.json("tc-time-vectors.json") }
    private val watch: JsonObject by lazy { TravelFiles.json("tc-watch-vectors.json") }
    private val inv: JsonObject by lazy { TravelFiles.json("tc-inv-vectors.json") }

    /** Every section has its test and every test its section (VECTORS-PLAN 3). Grows with each vector file. */
    @Test fun coverage() {
        assertEquals(setOf("isLive", "view", "delay", "label", "hhmm", "minutesRound"), J.sections(time))
        assertEquals(setOf("mayStop", "anchor", "sequence"), J.sections(watch))
        assertEquals("one test per invariant", setOf("INV-05"), J.sections(inv))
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

    /**
     * `minutesRound` (SPEC 4.1, S1b): the minute value of the ride countdown. The host's own `RideBar.countdown` agrees
     * on every case it shows ("Arriving" at 0 with no distance), so the countdown text and the core never part.
     */
    @Test fun minutesRound() {
        val cs = J.cases(time, "minutesRound")
        assertTrue(cs.size >= 10)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = c["in"]!!.jsonObject
            val at = J.num(i["at"])!!
            val now = J.num(i["now"])!!
            val m = J.long(c["want"]!!.jsonObject["minutes"])!!
            assertEquals(name, m, Num.minutesRound(at, now))
            if (at > now - 120) {
                val cd = RideBar.countdown(at, null, now)
                assertEquals(name, if (m == 0L) "Arriving" else "$m", cd?.value)
            }
        }
    }

    /**
     * Non-finite times are dropped before the view (DECISIONS, S1b): a NaN or infinite `at`, `scheduled`, `asOf` or
     * `fetchedAt` reads as unknown. JSON cannot carry NaN, so this is a unit test, the twin of iOS `test_nonFiniteView`.
     */
    @Test fun nonFinite() {
        val t = 1_797_000_000.0
        fun x(at: Double?, sched: Double?, asOf: Double?, fetchedAt: Double? = null, origin: Origin = Origin.FETCHED) =
            TimeIn("T-IC-A", null, "stop:b", at, sched, TimeKind.ARR, Feed.NS, asOf, origin, fetchedAt)
        // a NaN at: the value is not live; its scheduled time is the timetable
        val a = Time.view(t, true, listOf(x(Double.NaN, t + 1200, t - 30)))!!
        assertEquals(Source.TIMETABLE, a.source)
        assertEquals(1_797_001_200L, a.at)
        // an infinite scheduled: live, no delay, no label, never Int.max minutes
        val b = Time.view(t, true, listOf(x(t + 1320, Double.POSITIVE_INFINITY, t - 30)))!!
        assertEquals(Source.LIVE, b.source)
        assertNull(b.scheduled)
        assertNull(b.delayMin)
        assertEquals("", b.label)
        // an infinite asOf: no age, so not live and lends nothing; the timetable
        val c = Time.view(t, true, listOf(x(t + 1320, t + 1200, Double.NEGATIVE_INFINITY)))!!
        assertEquals(Source.TIMETABLE, c.source)
        assertNull(c.ageS)
        // a NaN fetchedAt lends nothing either
        val d = Time.view(t, true, listOf(x(t + 1320, t + 1200, null, Double.NaN)))!!
        assertEquals(Source.TIMETABLE, d.source)
        // nothing finite at all: no view
        assertNull(Time.view(t, true, listOf(x(Double.NaN, Double.NaN, Double.NaN))))
        assertNull(Time.view(t, false, listOf(x(Double.POSITIVE_INFINITY, null, null, origin = Origin.PLANNED).copy(source = Feed.PLAN))))
        // a finite value is unchanged
        val ok = x(t + 1320, t + 1200, t - 30)
        assertTrue(ok === Time.finite(ok))
    }

    /** TCWatch.mayStop (SPEC 4.4): the frame of one look, through `TC.step`. */
    @Test fun mayStop() {
        val cs = J.cases(watch, "mayStop")
        assertTrue(cs.size >= 12)
        for (c in cs) {
            val w = watchIn(c["in"]!!.jsonObject)
            assertEquals(J.str(c["name"]), J.bool(c["want"]!!.jsonObject["mayStop"]), Watch.mayStop(w))
            assertEquals(J.str(c["name"]), Watch.mayStop(w), TC.step(State(), Event.Watch(w)).frame.watch?.mayStop)
        }
    }

    @Test fun anchor() {
        val cs = J.cases(watch, "anchor")
        assertTrue(cs.size >= 4)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            assertEquals(J.str(c["name"]), J.long(c["want"]!!.jsonObject["anchor"]), Num.round(Watch.anchor(J.num(i["scheduled"])!!, J.num(i["live"]))))
        }
    }

    /** Looks in order through one State: the stopWatching effects and the log lines, with their t. */
    @Test fun sequence() {
        val cs = J.cases(watch, "sequence")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val name = J.str(c["name"])
            val s = State()
            val effects = mutableListOf<String>()
            val logs = mutableListOf<String>()
            for (l in J.arr(c["in"]!!.jsonObject["looks"])) {
                val w = watchIn(l.jsonObject)
                val step = TC.step(s, Event.Watch(w))
                assertEquals("$name: no violation", emptyList<Violation>(), step.violations)
                for (e in step.effects) when (e) {
                    is Effect.StopWatching -> effects += "${Num.round(w.t)} stopWatching ${e.why}"
                    is Effect.Log -> logs += "${Num.round(w.t)} ${e.line}"
                }
            }
            val want = c["want"]!!.jsonObject
            assertEquals("$name: effects", J.arr(want["effects"]).map { val o = it.jsonObject; "${J.long(o["t"])} ${J.str(o["kind"])} ${J.str(o["why"])}" }, effects)
            assertEquals("$name: logs", J.arr(want["logs"]).map { val o = it.jsonObject; "${J.long(o["t"])} ${J.str(o["line"])}" }, logs)
        }
    }

    /** INV-05 (SPEC 5): the frame and effects in; the violations and the repaired effects (removal only, SPEC 2.5). */
    @Test fun inv05() {
        val cs = J.cases(inv, "INV-05")
        assertTrue(cs.size >= 10)
        for (c in cs) {
            val name = J.str(c["name"])
            val got = Inv.check(frame(c["frame"]!!.jsonObject), J.arr(c["effects"]).map { effect(it.jsonObject) })
            val want = c["want"]!!.jsonObject
            assertEquals("$name: violations", J.strings(want["violations"]), got.violations.map { it.inv })
            assertEquals("$name: repaired", J.arr(want["repaired"]!!.jsonObject["effects"]).map { effect(it.jsonObject) }, got.effects)
        }
    }

    /** The core's watch constants (iOS `GoPace.missedAfter`, `movedEnough`); the host keeps "after 3 hours" and "you're there". */
    @Test fun watchConstants() {
        assertEquals(20 * 60.0, Watch.MISSED_AFTER, 0.0)
        assertEquals(300.0, Watch.MOVED_ENOUGH, 0.0)
        assertEquals("the trip you waited for has gone", Watch.GONE_WHY)
    }

    /** A repaired stop logs `ride guard ·` once per (INV, docked key), with the line label, never the trip id. */
    @Test fun guardOnce() {
        val s = State()
        s.watch.first = 0.0
        val w = WatchIn(1_797_001_500.0, 3600, true, true, "T305b|1797000000", "305·0001", 1_797_001_400.0, DueLeft.Verdict.TO_COME,
            DockHold.Why.NONE, 0.0, null)
        val frame = TC.step(s, Event.Watch(w)).frame
        val forced = Inv.check(frame, listOf(Effect.StopWatching(Watch.GONE_WHY)))
        assertEquals(listOf("INV-05"), forced.violations.map { it.inv })
        assertEquals("verdict toCome", forced.violations.single().detail)
        assertEquals(emptyList<Effect>(), forced.effects)
        assertEquals("ride guard · INV-05 305·0001 · verdict toCome · keeps watching", Log.guard("INV-05", w.line, "verdict toCome", Inv.repairWords("INV-05")))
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
        fun watchIn(o: JsonObject) = WatchIn(
            t = J.num(o["t"])!!,
            tz = J.int(o["tz"]) ?: 3600,
            watching = J.bool(o["watching"])!!,
            idle = J.bool(o["idle"])!!,
            dockedKey = J.str(o["dockedKey"]),
            line = J.str(o["line"]) ?: "",
            anchor = J.num(o["anchor"]),
            verdict = verdict(J.str(o["verdict"])!!),
            hold = hold(J.str(o["hold"])!!),
            movedMax = J.num(o["movedMax"]) ?: 0.0,
            deadline = J.num(o["deadline"]),
        )

        fun verdict(k: String) = DueLeft.Verdict.entries.single { it.key == k }
        fun hold(k: String) = DockHold.Why.entries.single { it.key == k }

        /** A canonical frame (nulls left out). */
        fun frame(o: JsonObject) = Frame(J.long(o["t"])!!, J.obj(o["watch"])?.let { w ->
            WatchFrame(J.bool(w["watching"])!!, J.bool(w["idle"])!!, J.str(w["dockedKey"]), J.long(w["anchor"]), verdict(J.str(w["verdict"])!!),
                hold(J.str(w["hold"])!!), J.bool(w["moved"])!!, J.long(w["deadline"]), J.bool(w["mayStop"])!!)
        })

        fun effect(o: JsonObject): Effect = when (val k = J.str(o["kind"])) {
            "stopWatching" -> Effect.StopWatching(J.str(o["why"])!!)
            "log" -> Effect.Log(LogKind.entries.single { it.key == J.str(o["logKind"]) }, J.str(o["line"])!!)
            else -> throw AssertionError("unknown effect $k")
        }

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
            fetchedAt = J.num(o["fetchedAt"]),
        )
    }
}
