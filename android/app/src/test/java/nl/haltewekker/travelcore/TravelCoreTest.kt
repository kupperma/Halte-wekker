package nl.haltewekker.travelcore

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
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
 * S1b: TCRide (tc-ride-vectors.json, SPEC 4.3; arrival and nextStop through a fresh `State`), TCProject
 * (tc-project-vectors.json, SPEC 3.6, 4.5) and TCInv INV-01, 02, 03, 04, 06, 08. S1u: TCRide rule 13 (`wayOn`, U3).
 * S1c: the cut (`target` cases with cutAt), `kind`, `source`; rideHero, tab, bus, friends, liveLink; INV-07. S2a: rule 13 on
 * the cut list (`wayOn`), TCStart (tc-start-vectors.json, SPEC 4.6) and INV-09, 10, 38. S3a: TCChange
 * (tc-change-vectors.json, SPEC 4.8), TCTrip (tc-trip-vectors.json, SPEC 4.9), the S3a projections and INV-13, 14, 36.
 * S3b: TCReach.verdict (tc-reach-vectors.json, SPEC 4.7), the call (tc-change-vectors.json aboutS3b: call, instead,
 * choices, showChange, fresh, outcome) and INV-14 amended, 15, 16, 17, 18. S5: TCKeys (tc-keys-vectors.json, SPEC 4.11,
 * 3.8: rideKey, tripKey, dockedChange, handoff, restore), the outcome's board-call fallback and INV-22, 23, 24, 37. S6a:
 * TCDock (tc-dock-vectors.json, SPEC 4.12: state, ask, logs), Reach.best and atStop (tc-reach-vectors.json) and INV-25,
 * 26, 28.
 */
class TravelCoreTest {
    private val time: JsonObject by lazy { TravelFiles.json("tc-time-vectors.json") }
    private val watch: JsonObject by lazy { TravelFiles.json("tc-watch-vectors.json") }
    private val inv: JsonObject by lazy { TravelFiles.json("tc-inv-vectors.json") }
    private val ride: JsonObject by lazy { TravelFiles.json("tc-ride-vectors.json") }
    private val project: JsonObject by lazy { TravelFiles.json("tc-project-vectors.json") }
    private val start: JsonObject by lazy { TravelFiles.json("tc-start-vectors.json") }
    private val change: JsonObject by lazy { TravelFiles.json("tc-change-vectors.json") }
    private val trip: JsonObject by lazy { TravelFiles.json("tc-trip-vectors.json") }
    private val reach: JsonObject by lazy { TravelFiles.json("tc-reach-vectors.json") }

    /** Every section has its test and every test its section (VECTORS-PLAN 3). Grows with each vector file. */
    @Test fun coverage() {
        assertEquals(setOf("isLive", "view", "delay", "label", "hhmm", "minutesRound"), J.sections(time))
        assertEquals(setOf("mayStop", "anchor", "sequence"), J.sections(watch))
        assertEquals("one test per invariant", setOf("INV-01", "INV-02", "INV-03", "INV-04", "INV-05", "INV-06", "INV-07", "INV-08",
            "INV-09", "INV-10", "INV-38", "INV-11", "INV-12", "INV-13", "INV-14", "INV-36",
            "INV-14b", "INV-15", "INV-16", "INV-17", "INV-18", "INV-19", "INV-20", "INV-21", "INV-22", "INV-23", "INV-24", "INV-37",
            "INV-25", "INV-26", "INV-28", "INV-27", "INV-29", "INV-30", "INV-31", "INV-32", "INV-33", "INV-34", "INV-35"), J.sections(inv))
        assertEquals(setOf("state", "ask", "logs", "timeToGo", "notices", "planWait", "resume", "widget", "seen"), J.sections(TravelFiles.json("tc-dock-vectors.json")))
        assertEquals(setOf("rideKey", "tripKey", "dockedChange", "handoff", "restore"), J.sections(TravelFiles.json("tc-keys-vectors.json")))
        assertEquals(setOf("boardIndex", "target", "bind", "trustKey", "titles", "arrival", "nextStop", "wayOn", "kind", "source"), J.sections(ride))
        assertEquals(setOf("dockRide", "activity", "notification", "rideHero", "tab", "bus", "friends", "liveLink",
            "next", "activityS3a", "notificationS3a", "legsS3a", "activityS4", "widget"), J.sections(project))
        assertEquals(setOf("vehicleIndex", "passed", "rows", "nextStop", "samples", "observedLate"), J.sections(TravelFiles.json("tc-along-vectors.json")))
        assertEquals(setOf("nextRide", "window", "missedPlanned", "call", "instead", "choices", "showChange", "fresh", "outcome"), J.sections(change))
        assertEquals(setOf("verdict", "best", "atStop", "leaveAt"), J.sections(reach))
        assertEquals(setOf("end", "doorEnd", "legsLeft"), J.sections(trip))
        assertEquals(setOf("evidence", "filter", "tie", "decide", "liveness", "boardingVehicle", "byHand", "inRide"), J.sections(start))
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
                    else -> effects += "${Num.round(w.t)} $e"     // (S1u) a ride effect from a watch look: never wanted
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

    // ------------------------------------------------------------------ S1b: TCRide

    @Test fun boardIndex() {
        val cs = J.cases(ride, "boardIndex")
        assertTrue(cs.size >= 4)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val got = Ride.boardIndex(J.arr(i["calls"]).map { TravelDecode.call(it.jsonObject) }, TravelDecode.stop(i["from"]!!.jsonObject).point, J.int(i["given"]))
            assertEquals(J.str(c["name"]), J.int(c["want"]!!.jsonObject["index"]), got)
        }
    }

    @Test fun target() {
        val cs = J.cases(ride, "target")
        assertTrue(cs.size >= 21)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = c["in"]!!.jsonObject
            val vKey = J.str(i["vehicleKey"])!!
            val own = Ride.calls(TravelDecode.calls(i["calls"]!!.jsonObject), vKey)
            val offPlan = J.obj(i["offPlan"])?.let { p -> OffPlanIn(J.str(p["name"])!!, J.str(p["short"]) ?: J.str(p["name"])!!, J.str(p["key"])!!, J.int(p["callIndex"])) }
            val board = J.int(i["board"])!!
            val cutAt = J.obj(i["cutAt"])?.let(TravelDecode::cutAt)
            val cut = Ride.cutIndex(own, cutAt, vKey, board)
            val got = Ride.target(if (cut >= 0) own!!.take(cut + 1) else own, TravelDecode.stop(i["to"]!!.jsonObject), board, offPlan,
                if (cut >= 0) cutAt!!.name else null)
            val w = c["want"]!!.jsonObject
            assertEquals("$name: calls", J.str(w["calls"]), got.calls.key)
            assertEquals("$name: index", J.int(w["index"]), got.index)
            assertEquals("$name: offPlan", J.bool(w["offPlan"]), got.offPlan)
            assertEquals("$name: key", J.str(w["key"]), got.key)
            assertEquals("$name: cutAt", J.str(w["cutAt"]), got.cutAt)
        }
    }

    /** S1c (INV-07, match-12): the vehicle's own kind, its title and the kicker word while candidates are weighed. */
    @Test fun kind() {
        val cs = J.cases(ride, "kind")
        assertTrue(cs.size >= 15)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = c["in"]!!.jsonObject
            val leg = i["leg"]!!.jsonObject
            val v = i["vehicle"]!!.jsonObject
            val kind = Ride.kindOf(J.str(leg["kind"])!!, J.str(v["mode"]), J.int(v["routeType"]), J.bool(v["busInstead"]) ?: false, J.bool(v["isTrain"]))
            val title = Ride.plannedTitle(J.str(v["line"]) ?: J.str(leg["line"]) ?: "", kind)
            val to = ToFrame("Stop B", "Stop B", "Stop B", "stop:b", Calls.UNKNOWN, null, "Stop B", false)
            val titles = Ride.titles(title, true, "", "gps", to, "Stop B", null, J.int(i["choosing"]) ?: 1, kind == "train")
            val w = c["want"]!!.jsonObject
            assertEquals("$name: kind", J.str(w["kind"]), kind)
            assertEquals("$name: title", J.str(w["title"]), title)
            assertEquals("$name: kicker", J.str(w["kicker"]), titles.kicker)
        }
    }

    /** S1c rule 11: the source of the vehicle's own times (irail when IRail.overlay patched the answer). */
    @Test fun source() {
        val cs = J.cases(ride, "source")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val a = J.obj(c["in"]!!.jsonObject["answer"])
            assertEquals(J.str(c["name"]), J.str(c["want"]!!.jsonObject["source"]), a?.let { Ride.sourceOf(J.str(it["feed"]), J.str(it["overlay"])) })
        }
    }

    @Test fun bind() {
        val cs = J.cases(ride, "bind")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = c["in"]!!.jsonObject
            val to = i["to"]!!.jsonObject
            val key = J.str(to["key"])!!
            val target = ToFrame(key, key, key, key, Calls.of(J.str(to["calls"])!!), J.int(to["index"]), key, J.bool(to["offPlan"]) ?: false)
            val got = Ride.bind(J.arr(i["times"]).map { TravelDecode.timeIn(it.jsonObject) }, J.str(i["vehicleKey"])!!, J.str(i["plannedTripId"])!!,
                J.bool(i["vehicleKnown"])!!, J.bool(i["isPlanned"])!!, target, J.str(i["legToKey"])!!)
            val w = c["want"]!!.jsonObject
            assertEquals("$name: used", J.arr(w["used"]).map { J.int(it)!! }, got.used)
            assertEquals("$name: dropped", J.arr(w["dropped"]).map { val d = it.jsonObject; J.int(d["i"])!! to J.str(d["kind"])!! }, got.dropped)
        }
    }

    @Test fun trustKey() {
        val cs = J.cases(ride, "trustKey")
        assertTrue(cs.size >= 3)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            assertEquals(J.str(c["name"]), J.str(c["want"]!!.jsonObject["key"]), Ride.trustKey(J.int(i["legNo"])!!, J.str(i["vehicleKey"])!!, J.str(i["toKey"])!!))
        }
    }

    @Test fun titles() {
        val cs = J.cases(ride, "titles")
        assertTrue(cs.size >= 9)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = c["in"]!!.jsonObject
            val v = J.obj(i["vehicle"])
            val to = i["to"]!!.jsonObject
            val short = J.str(to["short"])!!
            val target = ToFrame(short, short, short, "", Calls.of(J.str(to["calls"])!!), null, J.str(i["legToShort"])!!, J.bool(to["offPlan"]) ?: false)
            val isTrain = J.bool(i["isTrain"])!!
            val title = v?.let { J.str(it["title"])!! } ?: Ride.plannedTitle(J.str(i["line"]) ?: "", if (isTrain) "train" else "bus")
            val got = Ride.titles(title, v != null, v?.let { J.str(it["headsign"]) } ?: "", v?.let { J.str(it["how"]) } ?: "none", target,
                J.str(i["legToShort"])!!, J.str(i["stayOnTo"]), J.int(i["choosing"]) ?: 1, isTrain)
            val w = c["want"]!!.jsonObject
            assertEquals("$name: lockTitle", J.str(w["lockTitle"]), got.lockTitle)
            assertEquals("$name: dockTitle", J.str(w["dockTitle"]), got.dockTitle)
            assertEquals("$name: kicker", J.str(w["kicker"]), got.kicker)
        }
    }

    /** One snapshot through a fresh State (no Trust history): its frame, and no violation. */
    private fun rideOnce(name: String?, o: JsonObject): RideFrame? {
        val step = TC.step(State(), Event.Ride(TravelDecode.rideIn(o)))
        assertEquals("$name: no violation", emptyList<String>(), step.violations.map { it.inv })
        return step.frame.ride
    }

    @Test fun arrival() {
        val cs = J.cases(ride, "arrival")
        assertTrue(cs.size >= 16)
        for (c in cs) {
            val name = J.str(c["name"])
            val r = rideOnce(name, c["in"]!!.jsonObject)!!
            val w = c["want"]!!.jsonObject
            val got = r.arrival?.let(TravelCanon::time)
            assertTrue("$name: arrival ${got} want ${w["arrival"]}", TravelCanon.same(w["arrival"], got))
            assertEquals("$name: metres", J.long(w["metres"]), r.metres)
            assertEquals("$name: showChange", J.bool(w["showChange"]), r.showChange)
            assertEquals("$name: words", J.str(w["words"]), r.words)
        }
    }

    @Test fun nextStop() {
        val cs = J.cases(ride, "nextStop")
        assertTrue(cs.size >= 4)
        for (c in cs) {
            val name = J.str(c["name"])
            val r = rideOnce(name, c["in"]!!.jsonObject)!!
            val w = J.obj(c["want"]!!.jsonObject["nextStop"])
            assertEquals("$name: name", J.str(w?.get("name")), r.nextStop?.name)
            assertEquals("$name: at", J.long(w?.get("at")), r.nextStop?.at)
        }
    }

    // ------------------------------------------------------------------ S1u: TCRide rule 13 (U3)

    /** The way on adopted (or not) on one snapshot: the pure rule, and the effects of that snapshot through `TC.step`. */
    @Test fun wayOn() {
        val cs = J.cases(ride, "wayOn")
        assertTrue(cs.size >= 18)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = TravelDecode.rideIn(c["in"]!!.jsonObject)
            val w = c["want"]!!.jsonObject
            val adopt = J.bool(w["adopt"])!!
            assertEquals("$name: callIndex", J.int(w["callIndex"]), Ride.wayOn(i))
            val step = TC.step(State(), Event.Ride(i))
            val a = step.effects.filterIsInstance<Effect.AdoptWayOn>()
            assertEquals("$name: adopt", adopt, a.isNotEmpty())
            if (adopt) {
                val x = a.single()
                assertEquals(name, J.int(w["callIndex"]), x.callIndex)
                assertEquals(name, i.wayOn!!.key, x.stopKey)
                assertEquals(name, Ride.wayOnId(i.legNo, i.vehicle!!.tripId, i.wayOn!!.key), x.id)
                assertEquals(name, 1, step.effects.count { it is Effect.Log && it.line.startsWith("ride edit · wayOn → ") })
            }
            assertTrue("$name: no notice before the host moved the leg", step.effects.none { it is Effect.Notice })
        }
    }

    // ------------------------------------------------------------------ S2a: TCStart (SPEC 4.6)

    /** Each candidate's level and hard refusal (rules 1, 9). */
    @Test fun evidence() {
        val cs = J.cases(start, "evidence")
        assertTrue(cs.size >= 12)
        for (c in cs) {
            val name = J.str(c["name"])
            val l = TravelDecode.lookIn(c["in"]!!.jsonObject)
            val w = c["want"]!!.jsonObject
            assertEquals("$name: levels", J.obj(w["levels"])!!.mapValues { J.int(it.value) }, l.candidates.associate { it.key to Start.level(it) })
            assertEquals("$name: refused", J.obj(w["refused"])!!.mapValues { J.str(it.value) },
                l.candidates.mapNotNull { x -> Start.hardRefusal(x, l)?.let { x.key to it } }.toMap())
        }
    }

    /** The candidates left, best first (rules 1-2, the rank). */
    @Test fun filter() {
        val cs = J.cases(start, "filter")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val l = TravelDecode.lookIn(c["in"]!!.jsonObject)
            assertEquals(J.str(c["name"]), J.strings(c["want"]!!.jsonObject["left"]), Start.ranked(Start.filter(l)).map { it.key })
        }
    }

    /** The tie (rule 3), the ask's rows (rule 4) and rule 5.3's case. */
    @Test fun tie() {
        val cs = J.cases(start, "tie")
        assertTrue(cs.size >= 8)
        for (c in cs) {
            val name = J.str(c["name"])
            val l = TravelDecode.lookIn(c["in"]!!.jsonObject)
            val w = c["want"]!!.jsonObject
            val t = Start.tie(Start.ranked(Start.filter(l)))
            assertEquals("$name: tie", J.strings(w["tie"]), t.map { it.key })
            assertEquals("$name: rows", J.strings(w["rows"]), Start.rows(t).map { it.key })
            assertEquals("$name: loudTie", J.bool(w["loudTie"]), Start.loudTie(t))
        }
    }

    /** Events through a fresh State with `TC.step`: the last step's frame.start, effects (no logs), logs and violations. */
    private fun gate(section: String, min: Int) {
        val cs = J.cases(start, section)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            val s = State()
            var last: Step? = null
            var tz = 3600
            for (e in J.arr(c["in"]!!.jsonObject["events"]).map { it.jsonObject }) {
                val ev = TravelDecode.gateEvent(e, J.num(e["t"])!!, tz)!!
                if (ev is Event.Look) tz = ev.i.tz
                last = TC.step(s, ev)
            }
            val step = last!!
            val w = c["want"]!!.jsonObject
            val got = step.frame.start?.let(TravelCanon::start)
            assertTrue("$name: start $got", TravelCanon.same(w["start"], got))
            assertEquals("$name: effects", J.arr(w["effects"]).map { TravelDecode.effect(it.jsonObject) }, step.effects.filter { it !is Effect.Log })
            assertEquals("$name: logs", J.strings(w["logs"]), step.effects.filterIsInstance<Effect.Log>().map { it.line })
            assertEquals("$name: violations", J.strings(w["violations"]), step.violations.map { it.inv })
        }
    }

    @Test fun decide() = gate("decide", 20)
    @Test fun liveness() = gate("liveness", 13)
    @Test fun inRide() = gate("inRide", 17)

    /** S2b rule 7: the boarding vehicle of a look, and the dock's board with your movement. */
    @Test fun boardingVehicle() {
        val cs = J.cases(start, "boardingVehicle")
        assertTrue(cs.size >= 15)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = c["in"]!!.jsonObject
            val l = TravelDecode.lookIn(i["look"]!!.jsonObject)
            val w = c["want"]!!.jsonObject
            val bv = Start.boardingVehicle(l)
            assertEquals("$name: boardingVehicle", J.obj(w["boardingVehicle"])?.let(TravelDecode::boardingVehicle), bv)
            val b = Start.board(bv?.let { StartFrame("look", boardingVehicle = it) }, J.bool(i["moving"])!!)
            assertTrue("$name: board $b", TravelCanon.same(w["board"], TravelCanon.board(b)))
        }
    }

    /** S2b rule 8: farStart or start. */
    @Test fun byHand() {
        val cs = J.cases(start, "byHand")
        assertTrue(cs.size >= 7)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            assertEquals(J.str(c["name"]), J.str(c["want"]!!.jsonObject["decision"]), Start.byHand(J.num(i["metresToStop"]), J.bool(i["near"])!!).key)
        }
    }

    /** The start invariants on a look's step: the violations (keys, details), the repaired frame.start and effects. */
    private fun startInv(id: String, min: Int) {
        val cs = J.cases(inv, id)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            val fo = c["frame"]!!.jsonObject
            val frame = Frame(J.long(fo["t"])!!, null, null, TravelDecode.startFrame(fo["start"]!!.jsonObject))
            val look = TravelDecode.lookIn(c["look"]!!.jsonObject)
            val got = Inv.checkStart(frame, J.arr(c["effects"]).map { TravelDecode.effect(it.jsonObject) }, look, J.obj(c["shown"])?.let(TravelDecode::board))
            val w = c["want"]!!.jsonObject
            assertEquals("$name: violations", J.strings(w["violations"]), got.violations.map { it.inv })
            assertEquals("$name: keys", J.strings(w["keys"]), got.violations.map { it.key })
            assertEquals("$name: details", J.strings(w["details"]), got.violations.map { it.detail })
            val rep = w["repaired"]!!.jsonObject
            val st = got.frame.start?.let(TravelCanon::start)
            assertTrue("$name: repaired start $st", TravelCanon.same(rep["start"], st))
            assertEquals("$name: repaired effects", J.arr(rep["effects"]).map { TravelDecode.effect(it.jsonObject) }, got.effects)
            // S2b INV-11: the dock shows the projection of the repaired start, moving at the look's speed
            rep["board"]?.let { assertTrue("$name: repaired board", TravelCanon.same(it, TravelCanon.board(Start.board(got.frame.start, Start.atSpeed(look))))) }
        }
    }

    @Test fun inv11() = startInv("INV-11", 10)

    /** S2b INV-12 on a hand step: the violations, the repaired frame.start and effects. */
    @Test fun inv12() {
        val cs = J.cases(inv, "INV-12")
        assertTrue(cs.size >= 8)
        for (c in cs) {
            val name = J.str(c["name"])
            val fo = c["frame"]!!.jsonObject
            val frame = Frame(J.long(fo["t"])!!, null, null, TravelDecode.startFrame(fo["start"]!!.jsonObject))
            val got = Inv.checkHand(frame, J.arr(c["effects"]).map { TravelDecode.effect(it.jsonObject) }, TravelDecode.hand(c["hand"]!!.jsonObject),
                J.bool(c["askedBefore"])!!)
            val w = c["want"]!!.jsonObject
            assertEquals("$name: violations", J.strings(w["violations"]), got.violations.map { it.inv })
            assertEquals("$name: keys", J.strings(w["keys"]), got.violations.map { it.key })
            assertEquals("$name: details", J.strings(w["details"]), got.violations.map { it.detail })
            val rep = w["repaired"]!!.jsonObject
            assertTrue("$name: repaired start", TravelCanon.same(rep["start"], got.frame.start?.let(TravelCanon::start)))
            assertEquals("$name: repaired effects", J.arr(rep["effects"]).map { TravelDecode.effect(it.jsonObject) }, got.effects)
        }
    }

    /** S2b: INV-12's repair through `TC.step` (a far start never runs; the key is asked), its guard line once. */
    @Test fun handGuard() {
        assertEquals("ride gate · far start 305·0001 · its stop 2400 m", Log.gateFar("305·0001", 2400.0))
        assertEquals("moving", Inv.repairWords("INV-11"))
        assertEquals("asks first", Inv.repairWords("INV-12"))
        assertEquals(1000.0, Start.FAR, 0.0)
        val m = StartMemory()
        val (f, out, asked) = Start.hand(m, mutableSetOf(), HandIn("T305-0001", "305", metresToStop = 2400.0))
        assertEquals(StartFrame.Decision.ASK, f.decision)
        assertEquals(listOf<Effect>(Effect.Ask(AskIn(listOf("T305-0001"), false, Start.FAR_WHY))), out.filter { it !is Effect.Log })
        assertEquals(false, asked)
        assertTrue("T305-0001" in m.farAsked)
    }

    @Test fun inv09() = startInv("INV-09", 12)
    @Test fun inv10() = startInv("INV-10", 6)
    @Test fun inv38() = startInv("INV-38", 4)

    /** A repaired start invariant logs `ride guard ·` once per (INV, key) with the vehicle's label; the memory follows the repair. */
    @Test fun startGuardOnce() {
        assertEquals("ride guard · INV-10 306·0004 · no start by look 3 · started", Log.guard("INV-10", "306·0004", "no start by look 3", Inv.repairWords("INV-10")))
        assertEquals("asks instead", Inv.repairWords("INV-09"))
        assertEquals("asks loudly", Inv.repairWords("INV-38"))
        val m = StartMemory()
        m.started = "T306-0004"
        Inv.repairMemory(m, listOf(Violation("INV-09", "T306-0004", "a tie")), StartFrame("wait", ask = AskIn(listOf("T306-0004"), false, "evidence")))
        assertNull(m.started)
        assertEquals(listOf("T306-0004"), m.ask?.rows)
        Inv.repairMemory(m, listOf(Violation("INV-10", "T157-0003", "no start by look 3")), StartFrame("wait"))
        assertEquals("T157-0003", m.started)
    }

    // ------------------------------------------------------------------ S1b: TCProject

    private fun projected(c: JsonObject): Pair<RideFrame, Double> {
        val i = c["in"]!!.jsonObject
        return frame(i["frame"]!!.jsonObject).ride!! to J.num(i["now"])!!
    }

    @Test fun dockRide() {
        val cs = J.cases(project, "dockRide")
        assertTrue(cs.size >= 10)
        for (c in cs) {
            val name = J.str(c["name"])
            val (f, now) = projected(c)
            val got = Project.dockRide(f, now)
            val w = c["want"]!!.jsonObject
            assertEquals("$name: title", J.str(w["title"]), got.title)
            val cd = J.obj(w["countdown"])
            assertEquals("$name: countdown", cd?.let { RideBar.Countdown(J.str(it["value"])!!, J.str(it["unit"])!!) }, got.countdown)
            for (x in J.strings(w["detailContains"])) assertTrue("$name: detail '${got.detail}' has '$x'", x in got.detail)
            for (x in J.strings(w["detailNotContains"])) assertTrue("$name: detail '${got.detail}' without '$x'", x !in got.detail)
            assertEquals("$name: arrival", J.long(w["arrival"]), got.arrival)
        }
    }

    @Test fun activity() {
        val cs = J.cases(project, "activity")
        assertTrue(cs.size >= 10)
        for (c in cs) {
            val name = J.str(c["name"])
            val (f, now) = projected(c)
            val got = Project.activity(f, now, J.str(c["in"]!!.jsonObject["legacyChangeText"]))
            val w = c["want"]!!.jsonObject
            assertEquals("$name: legTitle", J.str(w["legTitle"]), got.legTitle)
            assertEquals("$name: stopName", J.str(w["stopName"]), got.stopName)
            assertEquals("$name: legTo", J.long(w["legTo"]), got.legTo)
            assertEquals("$name: distanceText", J.str(w["distanceText"]), got.distanceText)
            assertEquals("$name: progress", J.num(w["progress"])!!, got.progress, 0.001)
            assertEquals("$name: isTrain", J.bool(w["isTrain"]), got.isTrain)
            assertEquals("$name: nextStop", J.str(w["nextStop"]), got.nextStop)
            assertEquals("$name: delay", J.int(w["delay"]), got.delay)
            assertEquals("$name: changeText", J.str(w["changeText"]), got.changeText)
        }
    }

    @Test fun notification() {
        val cs = J.cases(project, "notification")
        assertTrue(cs.size >= 10)
        for (c in cs) {
            val name = J.str(c["name"])
            val (f, now) = projected(c)
            val got = Project.notification(f, now)
            val w = c["want"]!!.jsonObject
            assertEquals("$name: title", J.str(w["title"]), got.title)
            assertEquals("$name: parts", J.strings(w["parts"]), got.parts)
            assertEquals("$name: text", J.str(w["text"]), got.text)
            assertEquals("$name: progress", J.num(w["progress"])!!, got.progress, 0.001)
            assertEquals("$name: chronometer", J.long(w["chronometer"]), got.chronometer)
        }
    }

    // ------------------------------------------------------------------ S1c: TCProject

    private fun hero(name: String?, w: JsonObject, got: Project.Hero) {
        assertEquals("$name: arrival", J.long(w["arrival"]), got.arrival)
        assertEquals("$name: label", J.str(w["label"]), got.label)
        assertEquals("$name: kicker", J.str(w["kicker"]), got.kicker)
    }

    private fun leg(name: String?, w: JsonObject, got: Project.Leg, f: RideFrame) {
        assertEquals("$name: to", J.str(w["to"]), got.to)
        assertEquals("$name: eta", J.long(w["eta"]), got.eta)
        assertEquals("$name: late", J.int(w["late"]), got.late)
        // the live link's page: "on time" (0) only from a live time (as iOS's test checks it)
        if (got.pageLate == 0) assertEquals("$name: page on time only live", Source.LIVE, f.arrival?.source)
        assertEquals("$name: pageLate", Project.pageLate(got.late, f.arrival?.source == Source.LIVE), got.pageLate)
    }

    /** (S1c review) The page's minutes (iOS `pageLate`): 1 or more as they are, 0 only live, else none. */
    @Test fun pageLate() {
        assertEquals(3, Project.pageLate(3, live = false))
        assertEquals(3, Project.pageLate(3, live = true))
        assertEquals(600, Project.pageLate(900, live = true))
        assertEquals(0, Project.pageLate(0, live = true))
        assertEquals(0, Project.pageLate(-2, live = true))         // live and early: the page says "on time"
        assertNull(Project.pageLate(0, live = false))               // a last live or late time at 0: nothing
        assertNull(Project.pageLate(-2, live = false))              // early, not live: nothing (never "on time")
        assertNull(Project.pageLate(null, live = true))
    }

    @Test fun rideHero() {
        val cs = J.cases(project, "rideHero")
        assertTrue(cs.size >= 10)
        for (c in cs) { val (f, now) = projected(c); hero(J.str(c["name"]), c["want"]!!.jsonObject, Project.rideHero(f, now)) }
    }

    @Test fun tab() {
        val cs = J.cases(project, "tab")
        assertTrue(cs.size >= 10)
        for (c in cs) { val (f, now) = projected(c); hero(J.str(c["name"]), c["want"]!!.jsonObject, Project.tab(f, now)) }
    }

    @Test fun bus() {
        val cs = J.cases(project, "bus")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val (f, now) = projected(c)
            val sh = c["in"]!!.jsonObject["sheet"]!!.jsonObject
            val sheet = Project.Sheet(J.str(sh["key"])!!, J.long(sh["at"]), J.bool(sh["live"]) ?: false, J.int(sh["delayMin"]))
            hero(J.str(c["name"]), c["want"]!!.jsonObject, Project.bus(f, now, sheet))
        }
    }

    @Test fun friends() {
        val cs = J.cases(project, "friends")
        assertTrue(cs.size >= 10)
        for (c in cs) { val r = frame(c["in"]!!.jsonObject["frame"]!!.jsonObject).ride!!; leg(J.str(c["name"]), c["want"]!!.jsonObject, Project.friends(r), r) }
    }

    @Test fun liveLink() {
        val cs = J.cases(project, "liveLink")
        assertTrue(cs.size >= 10)
        for (c in cs) { val r = frame(c["in"]!!.jsonObject["frame"]!!.jsonObject).ride!!; leg(J.str(c["name"]), c["want"]!!.jsonObject, Project.liveLink(r), r) }
    }

    // ------------------------------------------------------------------ S3a: TCChange, TCTrip, projections, INV-13/14/36

    private fun changeSection(section: String, min: Int) {
        val cs = J.cases(change, section)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val r = i["ride"]!!.jsonObject
            val got = Change.frame(J.num(i["t"])!!, TravelDecode.changeIn(i["change"]!!.jsonObject), J.int(r["legNo"]), J.bool(r["notCalling"]) ?: false)
            assertTrue("${J.str(c["name"])}: ${got?.let(TravelCanon::change)}", TravelCanon.same(c["want"], got?.let(TravelCanon::change)))
        }
    }

    @Test fun nextRide() = changeSection("nextRide", 12)
    @Test fun window() = changeSection("window", 8)
    @Test fun missedPlanned() = changeSection("missedPlanned", 4)

    private fun tripSection(section: String, min: Int) {
        val cs = J.cases(trip, section)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val r = i["ride"]!!.jsonObject
            val ti = i["trip"]!!.jsonObject
            val got = Trip.frame(J.num(i["t"])!!, J.int(r["legNo"])!!, J.int(r["legCount"])!!, J.obj(r["arrival"])?.let(TravelDecode::timeView),
                TripIn(J.num(ti["lastArr"]), J.num(ti["walkAfterS"])), J.obj(i["change"])?.let(TravelDecode::changeFrame))
            assertTrue("${J.str(c["name"])}: ${TravelCanon.trip(got)}", TravelCanon.same(c["want"], TravelCanon.trip(got)))
        }
    }

    @Test fun end() = tripSection("end", 6)
    @Test fun doorEnd() = tripSection("doorEnd", 4)
    @Test fun legsLeft() = tripSection("legsLeft", 2)

    /** The S3a projection cases: the frame, with `rideShowChange` standing in for frame.ride.showChange. */
    private fun s3aFrame(c: JsonObject): Frame {
        val i = c["in"]!!.jsonObject
        val f = frame(i["frame"]!!.jsonObject)
        return J.bool(i["rideShowChange"])?.let { show -> f.copy(ride = stubRide(show)) } ?: f
    }

    private fun stubRide(show: Boolean): RideFrame = TravelDecode.rideFrame(J.cases(inv, "INV-01")[0]["frame"]!!.jsonObject["ride"]!!.jsonObject)
        .copy(showChange = show)

    private fun s3aProject(section: String, min: Int, got: (Frame, JsonObject) -> JsonObject?) {
        val cs = J.cases(project, section)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val g = got(s3aFrame(c), c["in"]!!.jsonObject)
            assertTrue("${J.str(c["name"])}: $g", TravelCanon.same(c["want"], g))
        }
    }

    @Test fun next() = s3aProject("next", 5) { f, _ -> TravelCanon.projectS3a(f)["next"]?.let { it as JsonObject } }
    @Test fun activityS3a() = s3aProject("activityS3a", 5) { f, i ->
        val a = Project.activityS3a(f, J.num(i["now"])!!, J.str(i["legacyChangeText"]))
        TravelCanon.obj("nextText" to a.nextText?.let(::JsonPrimitive), "changeText" to a.changeText?.let(::JsonPrimitive),
            "changeLeaves" to a.changeLeaves?.let(::JsonPrimitive), "arrival" to a.arrival?.let(::JsonPrimitive))
    }
    @Test fun notificationS3a() = s3aProject("notificationS3a", 4) { f, i ->
        val n = Project.notificationS3a(f, J.num(i["now"])!!, J.str(i["legacyChangeText"]))
        TravelCanon.obj("change" to n.change?.let(::JsonPrimitive), "end" to n.end?.let(::JsonPrimitive))
    }
    @Test fun legsS3a() = s3aProject("legsS3a", 4) { f, _ -> TravelCanon.projectS3a(f)["legsS3a"] as JsonObject }

    private fun s3aInv(id: String, min: Int) {
        val cs = J.cases(inv, id)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            val s13 = J.obj(c["shown13"])?.let { o -> o.mapValues { (_, v) -> v.jsonObject.let { Project.Shown13(J.str(it["key"]), J.long(it["dep"])) } } }
            val s36 = J.obj(c["shown36"])?.let { o -> o.mapValues { J.long(it.value) } }
            val got = Inv.checkS3a(frame(c["frame"]!!.jsonObject), s13, s36)
            val want = c["want"]!!.jsonObject
            assertEquals("$name: violations", J.strings(want["violations"]), got.violations.map { it.inv })
            assertEquals("$name: details", J.strings(want["details"]), got.violations.map { it.detail })
            val rep = want["repaired"]!!.jsonObject
            assertTrue("$name: change ${got.frame.change}", TravelCanon.same(rep["change"], got.frame.change?.let(TravelCanon::change)))
            assertTrue("$name: trip ${got.frame.trip}", TravelCanon.same(rep["trip"], got.frame.trip?.let(TravelCanon::trip)))
        }
    }

    @Test fun inv13() = s3aInv("INV-13", 5)
    @Test fun inv14() = s3aInv("INV-14", 4)
    @Test fun inv36() = s3aInv("INV-36", 5)

    // ------------------------------------------------------------------ S3b: TCReach, the call, the outcome, INV-14b/15..18

    @Test fun verdict() {
        val cs = J.cases(reach, "verdict")
        assertTrue(cs.size >= 20)
        val seen = mutableSetOf<String>()
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val dep = J.obj(i["dep"])?.let { d ->
                TimeView(J.long(d["at"])!!, J.long(d["scheduled"]), Source.of(J.str(d["source"])!!), null, null, null, false, false, null, "")
            }
            val got = Reach.verdict(J.num(i["t"])!!, dep, J.bool(i["cancelled"]) ?: false, J.num(i["metresToStop"]), J.bool(i["movingToward"]) ?: false,
                J.obj(i["walk"])?.let(TravelDecode::walkIn), J.str(i["seen"]))
            assertEquals(J.str(c["name"]), J.str(c["want"]), got)
            seen += got
        }
        assertEquals("every verdict has a case", setOf(Reach.CANCELLED, Reach.LEFT, Reach.MAY_BE_LATE, Reach.TOO_LATE, Reach.CAN_RUN, Reach.TO_COME), seen)
    }

    /**
     * (S3b review) A distance or pace that is not a finite number is unknown, as iOS `TC.Reach`: to come before the
     * departure (not too late), left in the grace (not "may be late"), and the planner's or a brisk pace.
     */
    @Test fun notFiniteIsUnknown() {
        val dep = TimeView(1000, 1000, Source.TIMETABLE, null, null, null, false, false, null, "")
        val live = TimeView(1000, 1000, Source.LIVE, null, null, null, false, false, null, "")
        for (m in listOf(Double.POSITIVE_INFINITY, Double.NaN)) {
            assertEquals(Reach.TO_COME, Reach.verdict(900.0, dep, false, m, false, null, null))
            assertEquals(Reach.TO_COME, Reach.verdict(900.0, live, false, m, false, null, null))
            assertEquals(Reach.LEFT, Reach.verdict(1000.0 + DueLeft.PASS_GRACE + 1, dep, false, m, false, null, null))
        }
        assertEquals(Reach.TOO_LATE, Reach.verdict(900.0, dep, false, 5000.0, false, null, null))
        assertEquals(1.2, Reach.pace(WalkIn(Double.POSITIVE_INFINITY, 99, 1.2)), 1e-9)
        assertEquals(DockHold.BRISK, Reach.pace(WalkIn(Double.NaN, 99, Double.NaN)), 1e-9)
    }

    /** The S3b call sections: `Change.called` without the engine's hold (tc-change-vectors.json aboutS3b). */
    private fun callSection(section: String, min: Int) {
        val cs = J.cases(change, section)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val r = i["ride"]!!.jsonObject
            val got = Change.called(J.num(i["t"])!!, TravelDecode.changeIn(i["change"]!!.jsonObject), J.int(r["legNo"]), J.bool(r["notCalling"]) ?: false,
                J.bool(r["arrivalLive"]) ?: false, null, useHold = false).frame
            assertTrue("${J.str(c["name"])}: ${got?.let(TravelCanon::change)}", TravelCanon.same(c["want"], got?.let(TravelCanon::change)))
        }
    }

    @Test fun call() = callSection("call", 20)
    @Test fun instead() = callSection("instead", 4)
    @Test fun choices() = callSection("choices", 5)
    @Test fun showChange() = callSection("showChange", 3)
    @Test fun fresh() = callSection("fresh", 4)

    /** change-22, logs-11: leg k+1 under way, and its outcome (made, tookAnother, missed) with the boarded key. */
    @Test fun outcome() {
        val cs = J.cases(change, "outcome")
        assertTrue(cs.size >= 8)
        for (c in cs) {
            val name = J.str(c["name"])
            val i = c["in"]!!.jsonObject
            val r = i["ride"]!!.jsonObject
            val ci = TravelDecode.changeIn(i["change"]!!.jsonObject)
            val want = c["want"]!!.jsonObject
            val started = Change.legStarted(J.int(r["legNo"]), J.str(r["how"]), ci)
            assertEquals("$name: started", J.bool(want["started"]), started)
            if (!started) continue
            // S5 (carried over, LOW c): the boarded ride's own board call, when the host has it
            val board = J.obj(r["board"])?.let { Change.BoardCall(J.str(it["key"])!!, J.num(it["dep"])!!) }
            val (o, bk) = Change.outcome(J.num(i["t"])!!, ci, J.str(r["vehicleKey"]), J.str(r["how"]), board)
            assertEquals("$name: outcome", J.str(want["outcome"]), o)
            assertEquals("$name: boarded", J.str(want["boardedKey"]), bk)
        }
    }

    // ------------------------------------------------------------------ S5: TCKeys, INV-22, 23, 24, 37

    @Test fun rideKey() {
        val cs = J.cases(TravelFiles.json("tc-keys-vectors.json"), "rideKey")
        assertTrue(cs.size >= 5)
        for (c in cs) assertEquals(J.str(c["name"]), J.str(c["want"]!!.jsonObject["key"]), Keys.rideKey(TravelDecode.planRide(c["in"]!!.jsonObject)))
    }

    @Test fun tripKey() {
        val cs = J.cases(TravelFiles.json("tc-keys-vectors.json"), "tripKey")
        assertTrue(cs.size >= 4)
        for (c in cs) {
            val tr = TravelDecode.planTrip(c["in"]!!.jsonObject)
            val want = c["want"]!!.jsonObject
            assertEquals(J.str(c["name"]), J.str(want["key"]), Keys.tripKey(tr))
            assertEquals(J.str(c["name"]), J.str(want["short"]), Keys.short(tr))
        }
    }

    @Test fun dockedChange() = keySequences("dockedChange", 6)
    @Test fun handoff() = keySequences("handoff", 6)
    @Test fun restore() = keySequences("restore", 3)

    /** S5 sequences: the events through a fresh State (the scenario runner); per event the dock, itinerary, effects. */
    private fun keySequences(section: String, min: Int, file: String = "tc-keys-vectors.json", itinerary: Boolean = true) {
        val cs = J.cases(TravelFiles.json(file), section)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            val events = J.arr(c["in"]!!.jsonObject["events"]).map { it.jsonObject }
            val rs = nl.haltewekker.TravelRunner.run(events) { throw AssertionError("$name: $it") }
            val steps = J.arr(c["want"]!!.jsonObject["steps"]).map { it.jsonObject }
            assertEquals("$name: steps", steps.size, rs.size)
            for ((k, w) in steps.withIndex()) {
                val r = rs[k]
                assertEquals("$name[$k] t", J.long(w["t"]), r.t)
                assertTrue("$name[$k] dock: ${r.frame["dock"]} want ${w["dock"]}", TravelCanon.same(w["dock"], r.frame["dock"]))
                if (itinerary) assertTrue("$name[$k] itinerary: ${r.frame["itinerary"]} want ${w["itinerary"]}", TravelCanon.same(w["itinerary"], r.frame["itinerary"]))
                val got = r.effects.map { TravelCanon.effect(it) }
                val want = J.arr(w["effects"]).map { TravelCanon.effect(TravelDecode.effect(it.jsonObject)) }
                assertTrue("$name[$k] effects: $got want $want", TravelCanon.same(kotlinx.serialization.json.JsonArray(want), kotlinx.serialization.json.JsonArray(got)))
                assertEquals("$name[$k] violations", J.strings(w["violations"]), r.violations)
            }
        }
    }

    // ------------------------------------------------------------------ S6a: TCDock, Reach.best/atStop, INV-25, 26, 28

    /** S6a sequences (tc-dock-vectors.json): per event the whole dock frame and the effects (no itinerary). */
    @Test fun state() = keySequences("state", 9, "tc-dock-vectors.json", itinerary = false)
    @Test fun ask() = keySequences("ask", 5, "tc-dock-vectors.json", itinerary = false)
    @Test fun logs() = keySequences("logs", 6, "tc-dock-vectors.json", itinerary = false)

    @Test fun best() {
        val cs = J.cases(reach, "best")
        assertTrue(cs.size >= 8)
        for (c in cs) {
            val fixes = J.arr(c["in"]!!.jsonObject["fixes"]).map { it.jsonObject }.map { FixIn(J.num(it["metres"])!!, J.num(it["acc"])!!, J.num(it["age"])!!) }
            val got = Reach.best(fixes)
            val w = J.obj(c["want"])
            assertEquals(J.str(c["name"]), w?.let { Reach.Best(J.int(it["index"])!!, J.bool(it["rough"])!!) }, got)
        }
    }

    @Test fun atStop() {
        val cs = J.cases(reach, "atStop")
        assertTrue(cs.size >= 6)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            assertEquals(J.str(c["name"]), J.bool(c["want"])!!, Reach.atStop(J.bool(i["bit"]) ?: false, J.num(i["metres"])))
        }
    }

    @Test fun inv25() = s6aInv("INV-25", 6)
    @Test fun inv26() = s6aInv("INV-26", 6)
    @Test fun inv28() = s6aInv("INV-28", 2)

    /** S6a invariants on the dock frame after a step and the bit before it: the violations and the repaired frame. */
    private fun s6aInv(id: String, min: Int) {
        val cs = J.cases(inv, id)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            val fo = c["frame"]!!.jsonObject
            val d = TravelDecode.dockFrame(fo["dock"]!!.jsonObject)
            val bit = J.bool(c["bitBefore"]) ?: false
            val canWalk = J.bool(c["canWalk"]) ?: false
            val found = Dock.check(d, J.long(fo["t"])!!, bit, canWalk)
            val want = c["want"]!!.jsonObject
            val wv = J.arr(want["violations"]).map { it.jsonObject }.map { Violation(J.str(it["inv"])!!, J.str(it["key"])!!, J.str(it["detail"])!!) }
            assertEquals("$name: violations", wv, found)
            val d2 = if (found.isEmpty()) d else Dock.repair(d, found, bit, canWalk)
            val got = TravelCanon.obj("t" to fo["t"], "dock" to TravelCanon.dock(d2))
            assertTrue("$name: frame $got want ${want["repaired"]!!.jsonObject["frame"]}", TravelCanon.same(want["repaired"]!!.jsonObject["frame"], got))
        }
        assertEquals("may be late", Dock.REPAIR_WORDS["INV-25"])
    }

    // ------------------------------------------------------------------ S6b: the leave clock, Time to go, notices, INV-27

    /** S6b sequences (tc-dock-vectors.json): Time to go and the dock notices, per event the dock frame and the effects. */
    @Test fun timeToGo() = keySequences("timeToGo", 8, "tc-dock-vectors.json", itinerary = false)
    @Test fun notices() = keySequences("notices", 5, "tc-dock-vectors.json", itinerary = false)

    /** (S8a, LOW 7 of the S6b review) The first look right after a take-like tap: seen, not posted (aboutS8a). */
    @Test fun seen() = keySequences("seen", 5, "tc-dock-vectors.json", itinerary = false)

    private fun frameOf(o: JsonObject) = Frame(J.long(o["t"])!!, null, ride = J.obj(o["ride"])?.let(TravelDecode::rideFrame),
        dock = J.obj(o["dock"])?.let(TravelDecode::dockFrame))

    /** iOS GoPace.planWait's leaveIn (SPEC 3.5): dock.leaveAt - t. */
    @Test fun planWait() {
        val cs = J.cases(TravelFiles.json("tc-dock-vectors.json"), "planWait")
        assertTrue(cs.size >= 3)
        for (c in cs) {
            val f = frameOf(c["in"]!!.jsonObject["frame"]!!.jsonObject)
            assertEquals(J.str(c["name"]), J.obj(c["want"])?.let { J.long(it["leaveIn"]) }, Project.planWait(f))
        }
    }

    /** logs-13: "Continue your trip" only after a confirmed vehicle or more than 500 m from the first stop. */
    @Test fun resume() {
        val cs = J.cases(TravelFiles.json("tc-dock-vectors.json"), "resume")
        assertTrue(cs.size >= 6)
        for (c in cs) {
            val f = frameOf(c["in"]!!.jsonObject["frame"]!!.jsonObject)
            assertEquals(J.str(c["name"]), J.obj(c["want"])?.let { J.bool(it["offer"]) }, Project.resume(f.ride))
        }
    }

    /** The widget's docked entry (tc-dock and tc-project widget: the same cases). */
    @Test fun widget() {
        for (file in listOf("tc-dock-vectors.json", "tc-project-vectors.json")) {
            val cs = J.cases(TravelFiles.json(file), "widget")
            assertTrue(cs.size >= 4)
            for (c in cs) {
                val f = frameOf(c["in"]!!.jsonObject["frame"]!!.jsonObject)
                val got = Project.widget(f)?.let(TravelCanon::widget)
                assertTrue("$file ${J.str(c["name"])}: $got want ${c["want"]}", TravelCanon.same(c["want"], got))
            }
        }
    }

    /** TCReach.leaveAt and TripDock.leaveWords (SPEC 4.7 S6b). */
    @Test fun leaveAt() {
        val cs = J.cases(reach, "leaveAt")
        assertTrue(cs.size >= 10)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val w = c["want"]!!.jsonObject
            val name = J.str(c["name"])
            val walk = J.obj(i["walk"])?.let(TravelDecode::walkIn)
            val metres = J.long(i["metres"])
            val wb = J.int(i["walkBefore"])!!
            val la = Reach.leaveAt(J.long(i["depAt"])!!, wb, metres, walk)
            assertEquals("$name leaveAt", J.long(w["leaveAt"]), la)
            assertEquals("$name words", J.str(w["leaveWords"]), Reach.leaveWords(la, J.num(i["now"])!!, J.int(i["tz"])!!))
            val sh = Reach.shown(wb, metres, walk)
            assertEquals("$name walk", J.int(w["walk"]), sh.walk)
            assertEquals("$name spare", J.int(w["spare"]), sh.spare)
            assertEquals("$name learned", J.bool(w["learned"]), sh.learned)
        }
    }

    /**
     * (S6b fix) The told set forgets a ride's notice ids a day after its scheduled departure (the RideKey's whole seconds);
     * an id it can't read stays; a restore never prunes (INV-37). The quiet kinds match iOS `TC.DockRules.quietKinds`.
     */
    @Test fun toldKeepsADay() {
        assertEquals(1797003600L, Keys.toldDep("dock.late|T5a|1797003600|S1|3"))
        assertNull(Keys.toldDep("dock.timeToGo|T5a"))
        assertNull(Keys.toldDep("dock.left|T5a|soon|S1"))
        val m = DockMemory()
        m.told += listOf("dock.timeToGo|T5a|1000|S1", "dock.late|T5a|90000|S1|3", "odd")
        Keys.pruneTold(m, 1000.0 + Keys.TOLD_KEEP)
        assertEquals("a day to the second: kept", 3, m.told.size)
        Keys.pruneTold(m, 1001.0 + Keys.TOLD_KEEP)
        assertEquals(setOf("dock.late|T5a|90000|S1|3", "odd"), m.told.toSet())
        assertEquals(setOf("onTimeAgain"), Dock.QUIET_KINDS)
    }

    /** INV-27 one leave clock on (frame, notices, told before): the violations, the repaired frame and notices. */
    @Test fun inv27() {
        val cs = J.cases(inv, "INV-27")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val name = J.str(c["name"])
            val fo = c["frame"]!!.jsonObject
            val d = TravelDecode.dockFrame(fo["dock"]!!.jsonObject)
            val t = J.long(fo["t"])!!
            val tz = J.int(c["tz"])!!
            val ns = J.arr(c["notices"]).map { TravelDecode.effect(it.jsonObject) as Effect.Notice }
            val found = Dock.check27(d, t, tz, ns, J.strings(c["toldBefore"]).toSet())
            val want = c["want"]!!.jsonObject
            val wv = J.arr(want["violations"]).map { it.jsonObject }.map { Violation(J.str(it["inv"])!!, J.str(it["key"])!!, J.str(it["detail"])!!) }
            assertEquals("$name: violations", wv, found)
            val (d2, n2) = if (found.isEmpty()) d to ns else Dock.repair27(d, ns, found, t, tz)
            val got = TravelCanon.obj("t" to fo["t"], "dock" to TravelCanon.dock(d2))
            val rep = want["repaired"]!!.jsonObject
            assertTrue("$name: frame $got want ${rep["frame"]}", TravelCanon.same(rep["frame"], got))
            val gn = kotlinx.serialization.json.JsonArray(n2.map { TravelCanon.effect(it) })
            assertTrue("$name: notices $gn want ${rep["notices"]}", TravelCanon.same(rep["notices"], gn))
        }
        assertEquals("recomputed", Dock.REPAIR_WORDS["INV-27"])
    }

    @Test fun inv22() = s5Inv("INV-22", 4)
    @Test fun inv23() = s5Inv("INV-23", 3)
    @Test fun inv24() = s5Inv("INV-24", 5)
    @Test fun inv37() = s5Inv("INV-37", 3)

    /** S5 invariants on (prev, frame, event, effects): the violations and the repaired frame part and effects. */
    private fun s5Inv(id: String, min: Int) {
        val cs = J.cases(inv, id)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            fun part(o: JsonObject?) = o?.let { Keys.Part(J.obj(it["dock"])?.let(TravelDecode::dockFrame), J.obj(it["itinerary"])?.let(TravelDecode::itinFrame)) }
            val prev = part(J.obj(c["prev"]))
            val fo = c["frame"]!!.jsonObject
            val now = part(fo)!!
            val ev = nl.haltewekker.TravelRunner.event(c["event"]!!.jsonObject)
            val effects = J.arr(c["effects"]).map { TravelDecode.effect(it.jsonObject) }
            val found = Keys.check(prev, now, ev, effects)
            val want = c["want"]!!.jsonObject
            val wv = J.arr(want["violations"]).map { it.jsonObject }.map { Violation(J.str(it["inv"])!!, J.str(it["key"])!!, J.str(it["detail"])!!) }
            assertEquals("$name: violations", wv, found)
            val (p2, e2) = if (found.isEmpty()) now to effects else Keys.repair(prev, now, ev, effects, found)
            val rep = want["repaired"]!!.jsonObject
            val gotFrame = TravelCanon.obj("t" to fo["t"], "dock" to p2.dock?.let(TravelCanon::dock), "itinerary" to p2.itinerary?.let(TravelCanon::itinerary))
            assertTrue("$name: frame $gotFrame want ${rep["frame"]}", TravelCanon.same(rep["frame"], gotFrame))
            val ge = e2.map { TravelCanon.effect(it) }
            val we = J.arr(rep["effects"]).map { TravelCanon.effect(TravelDecode.effect(it.jsonObject)) }
            assertTrue("$name: effects $ge want $we", TravelCanon.same(kotlinx.serialization.json.JsonArray(we), kotlinx.serialization.json.JsonArray(ge)))
        }
        assertEquals("previous trip kept", Keys.REPAIR_WORDS["INV-23"])
    }

    @Test fun inv14b() = s3aInv("INV-14b", 4)
    @Test fun inv15() = s3aInv("INV-15", 3)
    @Test fun inv16() = s3aInv("INV-16", 4)
    @Test fun inv17() = s3aInv("INV-17", 3)
    @Test fun inv18() = s3aInv("INV-18", 3)

    /** The S3b call words for the calls that are not counted down (ref_core_s3b.py `words`). */
    @Test fun callWords() {
        val f = Change.called(1797001300.0, TravelDecode.changeIn(J.cases(change, "call")[0]["in"]!!.jsonObject["change"]!!.jsonObject), 1, false, false, null, false).frame!!
        assertEquals("The bus 9 is cancelled · take bus 8 at 16:10", Change.words(f))
        assertEquals("On the bus 9", Change.words(f.copy(call = Change.MADE, instead = emptyList())))
        assertEquals("The bus 9 should be leaving now · look out for it", Change.words(f.copy(call = Change.LOOK_OUT)))
        assertEquals("May have missed the bus 9 · take bus 8 at 16:10", Change.words(f.copy(call = Change.MAYBE)))
        assertEquals("", Change.words(f.copy(call = Change.TIGHT)))
        // (S3b review) a miss says why: on the way you will miss it, at the change it was missed (left, gone, or before
        // you got there); only the window's miss of a ride after the anchor (another day's) is "No <ride> soon"
        assertEquals("You’ll miss the bus 9 · take bus 8 at 16:10", Change.words(f.copy(call = Change.MISSED, reason = Change.ON_THE_WAY)))
        assertEquals("Missed the bus 9 · take bus 8 at 16:10", Change.words(f.copy(call = Change.MISSED, reason = Change.LEFT)))
        assertEquals("Missed the bus 9 · take bus 8 at 16:10", Change.words(f.copy(call = Change.MISSED, reason = Change.GONE)))
        val dep = f.ride.dep!!.at
        assertEquals("No bus 9 soon · take bus 8 at 16:10", Change.words(f.copy(call = Change.MISSED, reason = Change.OUTSIDE, anchor = dep)))
        assertEquals("No bus 9 soon · take bus 8 at 16:10", Change.words(f.copy(call = Change.MISSED, reason = Change.OUTSIDE, anchor = dep - 60)))
        assertEquals("Missed the bus 9", Change.words(f.copy(call = Change.MISSED, reason = Change.OUTSIDE, anchor = dep + 1, instead = emptyList())))
        assertEquals("a miss with no reason is a miss, as iOS", "Missed the bus 9 · take bus 8 at 16:10", Change.words(f.copy(call = Change.MISSED, reason = null, anchor = dep)))
    }

    /**
     * (S3b review, change-22) Two trips in one state (one app session, `TravelHost` keeps its state as long as the
     * process): the first trip's ride ends, so the second trip's change into the same leg number gets its own outcome.
     * Before the fix the outcome told for leg 2 stayed after the ride ended and the second trip recorded nothing.
     */
    @Test fun outcomeAgainOnTheNextTrip() {
        val sc = J.arr(TravelFiles.json("tc-scenarios-s3b.json")["scenarios"]).map { it.jsonObject }.first { J.str(it["id"]) == "s3b-outcome-two-trips" }
        val problems = mutableListOf<String>()
        val rs = nl.haltewekker.TravelRunner.run(J.arr(sc["events"]).map { it.jsonObject }) { problems += it }
        assertEquals(emptyList<String>(), problems)
        val out = rs.flatMap { r -> r.effects.filterIsInstance<Effect.Outcome>().map { r.t to it } }
        assertEquals("one outcome per trip", 2, out.size)
        assertEquals(listOf(2, 2), out.map { it.second.toLeg })
        assertEquals(listOf(Change.OUT_MADE, Change.OUT_MADE), out.map { it.second.outcome })
        assertTrue("the second one on the second trip", out[1].first - out[0].first > 3600)
    }

    /** Names of the next ride's line (SPEC 4.8). */
    @Test fun changeName() {
        assertEquals("Intercity", Change.name("train", "IC"))
        assertEquals("Sprinter", Change.name("train", "SPR"))
        assertEquals("train", Change.name("train", ""))
        assertEquals("bus 9", Change.name("bus", "9"))
        assertEquals("bus", Change.name("replacementBus", ""))
        assertEquals("tram 2", Change.name("tram", "2"))
    }

    // ------------------------------------------------------------------ S1b: TCInv on frame.ride

    /** The ride invariants: the violations that fire, the repaired ride (canonical) and the surfaces after INV-01. */
    private fun rideInv(id: String, min: Int) {
        val cs = J.cases(inv, id)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            val used = if (c.containsKey("used")) J.arr(c["used"]).map { TravelDecode.timeIn(it.jsonObject) } else null
            val shown = J.obj(c["shown"])?.let { o -> o.mapValues { J.long(it.value) } }
            val vehicle = J.obj(c["vehicle"])?.let(TravelDecode::vehicle)
            val got = Inv.check(frame(c["frame"]!!.jsonObject), emptyList(), used, shown, vehicle)
            val want = c["want"]!!.jsonObject
            assertEquals("$name: violations", J.strings(want["violations"]), got.violations.map { it.inv })
            val rep = want["repaired"]!!.jsonObject
            val ride = got.frame.ride?.let(TravelCanon::ride)
            assertTrue("$name: repaired $ride", TravelCanon.same(rep["ride"], ride))
            val ws = J.obj(rep["shown"])?.let { o -> o.mapValues { J.long(it.value) } }
            assertEquals("$name: shown", ws, got.shown)
        }
    }

    @Test fun inv01() = rideInv("INV-01", 3)
    @Test fun inv02() = rideInv("INV-02", 3)
    @Test fun inv03() = rideInv("INV-03", 4)
    @Test fun inv04() = rideInv("INV-04", 4)
    @Test fun inv06() = rideInv("INV-06", 4)
    @Test fun inv07() = rideInv("INV-07", 7)
    @Test fun inv08() = rideInv("INV-08", 3)

    // ------------------------------------------------------------------ S4: TCAlong, INV-19..21, the LA stop marks

    private val alongFile: JsonObject by lazy { TravelFiles.json("tc-along-vectors.json") }

    /** One along case's run: its events through a fresh State (ride, ridePatch with null removing a field, clock). */
    private fun alongRun(c: JsonObject): Pair<State, List<Step>> {
        val s = State()
        var last: JsonObject? = null
        var tz = 3600
        val out = mutableListOf<Step>()
        for (e in J.arr(c["in"]!!.jsonObject["events"]).map { it.jsonObject }) {
            val t = J.num(e["t"])!!
            val ev: Event = when {
                e.containsKey("ride") || e.containsKey("ridePatch") -> {
                    val r = J.obj(e["ride"]) ?: nl.haltewekker.TravelRunner.mergePatch(last, e["ridePatch"]!!) as JsonObject
                    last = r
                    tz = J.int(r["tz"]) ?: tz
                    Event.Ride(TravelDecode.rideIn(JsonObject(r + ("t" to JsonPrimitive(t)))))
                }
                e.containsKey("clock") -> Event.Clock(t, tz)
                else -> error("${J.str(c["name"])}: event ${e.keys}")
            }
            out += TC.step(s, ev)
        }
        return s to out
    }

    private fun alongSection(section: String, min: Int, check: (String?, JsonObject, State, List<Step>) -> Unit) {
        val cs = J.cases(alongFile, section)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            val (s, steps) = alongRun(c)
            val w = c["want"]!!.jsonObject
            assertEquals("$name: violations", J.strings(w["violations"]), steps.flatMap { st -> st.violations.map { it.inv } })
            check(name, w, s, steps)
        }
    }

    private fun lastRide(steps: List<Step>): RideFrame = steps.last().frame.ride!!

    @Test fun vehicleIndex() = alongSection("vehicleIndex", 9) { name, w, _, steps ->
        val got = TravelCanon.ride(lastRide(steps))["along"]
        assertTrue("$name: along $got want ${w["along"]}", TravelCanon.same(w["along"], got))
    }

    @Test fun passed() = alongSection("passed", 5) { name, w, _, steps ->
        assertEquals("$name: passed", J.arr(w["passed"]).map { J.int(it) }, steps.map { it.frame.ride?.along?.passed })
    }

    @Test fun rows() = alongSection("rows", 6) { name, w, _, steps ->
        val got = TravelCanon.ride(lastRide(steps))["stops"]
        assertTrue("$name: stops $got want ${w["stops"]}", TravelCanon.same(w["stops"], got))
    }

    @Test fun alongNextStop() = alongSection("nextStop", 5) { name, w, _, steps ->
        val got = TravelCanon.ride(lastRide(steps))["nextStop"]
        assertTrue("$name: nextStop $got want ${w["nextStop"]}", TravelCanon.same(w["nextStop"], got))
    }

    @Test fun samples() = alongSection("samples", 8) { name, w, s, steps ->
        val want = J.arr(w["samples"]).map { p -> J.arr(p).let { J.long(it[0])!! to J.long(it[1])!! } }
        assertEquals("$name: samples", want, s.ride.samples.map { Num.round(it.t) to Num.round(it.remaining) })
        val r = lastRide(steps)
        assertEquals("$name: metres", J.long(w["metres"]), r.metres)
        assertEquals("$name: metresBy", J.str(w["metresBy"]), r.metresBy)
        val logs = steps.flatMap { st -> st.effects.filterIsInstance<Effect.Log>().map { it.line } }.filter { it.startsWith("ride guard · INV-20") }
        assertEquals("$name: logs", J.strings(w["logs"]), logs)
    }

    @Test fun observedLate() = alongSection("observedLate", 3) { name, w, _, steps ->
        assertEquals("$name: sources", J.arr(w["sources"]).map { J.str(it) }, steps.map { it.frame.ride?.arrival?.source?.key })
        val r = lastRide(steps)
        val got = r.arrival?.let(TravelCanon::time)
        assertTrue("$name: arrival $got want ${w["arrival"]}", TravelCanon.same(w["arrival"], got))
        assertEquals("$name: words", J.str(w["words"]), r.words)
    }

    /** INV-19..21 over one frame: the kept passed index, the Trust's series and the lateness at the last two stops passed. */
    private fun alongInv(id: String, min: Int) {
        val cs = J.cases(inv, id)
        assertTrue(cs.size >= min)
        for (c in cs) {
            val name = J.str(c["name"])
            val f = c["frame"]!!.jsonObject
            val r = TravelDecode.rideFrame(f["ride"]!!.jsonObject)
            val prev = J.obj(c["prevAlong"])
            val samples = J.arr(c["samples"]).map { it.jsonObject.let { o -> Along.Sample(J.num(o["t"])!!, J.num(o["m"])!!, J.str(o["by"]) ?: "road") } }
            val cross = J.arr(c["cross"]).map { J.num(it)!! }
            val got = Along.check(r, prev?.let { J.str(it["key"]) }, prev?.let { J.int(it["passed"]) }, samples, r.vehicle.kind == "train", cross)
            val want = c["want"]!!.jsonObject
            assertEquals("$name: violations", J.strings(want["violations"]), got.violations.map { it.inv })
            val rep = want["repaired"]!!.jsonObject
            val ride = TravelCanon.ride(got.ride)
            assertTrue("$name: repaired $ride", TravelCanon.same(rep["ride"], ride))
            val ws = J.arr(want["samples"]).map { it.jsonObject.let { o -> Triple(J.long(o["t"]), J.long(o["m"]), J.str(o["by"]) ?: "road") } }
            assertEquals("$name: samples", ws, got.samples.map { Triple(Num.round(it.t), Num.round(it.m), it.by) })
        }
    }

    @Test fun inv19() = alongInv("INV-19", 6)
    @Test fun inv20() = alongInv("INV-20", 3)
    @Test fun inv21() = alongInv("INV-21", 3)

    @Test fun activityS4() {
        val cs = J.cases(project, "activityS4")
        assertTrue(cs.size >= 5)
        for (c in cs) {
            val (f, _) = projected(c)
            val want = J.arr(c["want"]!!.jsonObject["stops"]).map { J.num(it)!! }
            assertEquals("${J.str(c["name"])}", want, Along.activity(f))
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
        }, J.obj(o["ride"])?.let(TravelDecode::rideFrame), change = J.obj(o["change"])?.let(TravelDecode::changeFrame),
            trip = J.obj(o["trip"])?.let(TravelDecode::tripFrame))

        fun effect(o: JsonObject): Effect = when (val k = J.str(o["kind"])) {
            "stopWatching" -> Effect.StopWatching(J.str(o["why"])!!)
            "log" -> Effect.Log(LogKind.entries.single { it.key == J.str(o["logKind"]) }, J.str(o["line"])!!)
            else -> throw AssertionError("unknown effect $k")
        }

        fun timeIn(o: JsonObject) = TravelDecode.timeIn(o)
    }
}
