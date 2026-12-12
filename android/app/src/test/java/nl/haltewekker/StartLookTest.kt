package nl.haltewekker

import nl.haltewekker.match.Evidence
import nl.haltewekker.match.Judgement
import nl.haltewekker.match.Verdict
import nl.haltewekker.ride.OnBoardLook
import nl.haltewekker.ride.RideChoice
import nl.haltewekker.ride.StartLook
import nl.haltewekker.ride.WaitLook
import nl.haltewekker.ride.WaitStart
import nl.haltewekker.travel.DockHold
import nl.haltewekker.travel.DueLeft
import nl.haltewekker.travelcore.Calls
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.LookIn
import nl.haltewekker.travelcore.Start
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import nl.haltewekker.travelcore.WatchFrame
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S2a, SPEC 4.6 rule 9; match-15, live-14) The host's look for the start gate: each candidate on its own
 * evidence from its own judgement, an NS train's position never E3, the watched ride and its verdict from the core's
 * watch frame, and the loud ask's words.
 */
class StartLookTest {
    private fun cand(id: String, gpsAge: Double? = null, reaches: Boolean? = true, toward: Boolean? = null, planned: Boolean = false, byRoute: Boolean = false) =
        WaitStart.Candidate(id = id, label = id, line = "305", cost = 12.0, gpsAge = gpsAge, reaches = reaches, planned = planned, toward = toward, byRoute = byRoute)

    private fun seen(live: Set<String> = emptySet(), ns: Set<String> = emptySet(), trains: Map<String, Boolean> = emptyMap()) =
        WaitLook.Seen(emptyList(), emptyList(), emptyMap(), trains, live = live, noOwnAge = ns)

    @Test fun evidenceOwnGpsLiveTimetable() {
        val gps = StartLook.candidate(cand("a", gpsAge = 20.0), seen(), null)
        assertEquals(LookIn.Evidence.GPS, gps.evidence)
        assertEquals(20.0, gps.gpsAgeS!!, 0.0)
        assertTrue(gps.movesWithYou && gps.onYourRoad)
        assertEquals(3, Start.level(gps))
        assertEquals("ovapi", gps.source)
        val live = StartLook.candidate(cand("b"), seen(live = setOf("b")), null)
        assertEquals(LookIn.Evidence.LIVE, live.evidence)
        assertEquals(2, Start.level(live))
        val timetable = StartLook.candidate(cand("c"), seen(), null)
        assertEquals(LookIn.Evidence.TIMETABLE, timetable.evidence)
        assertEquals(1, Start.level(timetable))
        assertEquals("transitous", timetable.source)
        val route = StartLook.candidate(cand("d", gpsAge = 10.0, planned = true, byRoute = true), seen(live = setOf("d")), null)
        assertEquals(LookIn.Evidence.TIMETABLE, route.evidence)
        assertTrue(route.planned)
        assertNull(route.gpsAgeS)
    }

    /** live-14: NS's positions are stamped when fetched, so a train by them has no age of its own: E2 at most. */
    @Test fun nsTrainNeverE3() {
        val c = StartLook.candidate(cand("t", gpsAge = 5.0), seen(ns = setOf("t"), trains = mapOf("t" to true)), null)
        assertEquals("train", c.kind)
        assertEquals(LookIn.Evidence.GPS, c.evidence)
        assertNull(c.gpsAgeS)
        assertEquals(2, Start.level(c))
        assertEquals("ns", c.source)
    }

    @Test fun failsAndCalls() {
        assertEquals("not your way", StartLook.candidate(cand("a", reaches = false), seen(), null).fail)
        assertNull(StartLook.candidate(cand("a", reaches = false, toward = true), seen(), null).fail)
        assertNull(StartLook.candidate(cand("a", reaches = null), seen(), null).fail)
        assertEquals(Calls.YES, StartLook.calls(true))
        assertEquals(Calls.NO, StartLook.calls(false))
        assertEquals(Calls.UNKNOWN, StartLook.calls(null))
        // the night fix of 9 December: another kind than planned starts only by a sure fix of its own
        val other = WaitStart.Candidate(id = "o", label = "o", line = "142", cost = 3.0, gpsAge = 80.0, reaches = true, otherKind = true)
        assertEquals(StartLook.OTHER_KIND, StartLook.candidate(other, seen(), null).fail)
        assertNull(StartLook.candidate(other.copy(gpsAge = 10.0), seen(), null).fail)
        assertTrue(StartLook.candidate(cand("a"), seen(), "a").docked)
        assertFalse(StartLook.candidate(cand("a"), seen(), "b").docked)
    }

    @Test fun watchedFromTheFrame() {
        val w = WatchFrame(watching = true, idle = true, dockedKey = "trip-1|1000", anchor = 1000, verdict = DueLeft.Verdict.MAY_BE_LATE,
            hold = DockHold.Why.NONE, moved = false, deadline = null, mayStop = false)
        assertEquals("trip-1", StartLook.dockedTrip(w))
        val x = StartLook.watched(w, "305")!!
        assertEquals("trip-1|1000", x.rideKey)
        assertEquals("mayBeLate", x.verdict)
        assertNull(StartLook.watched(w.copy(dockedKey = null), "305"))
        assertNull(StartLook.dockedTrip(null))
    }

    @Test fun roughEndedWords() {
        assertNull(StartLook.roughAcc(null))
        assertNull(StartLook.roughAcc(150.0))
        assertEquals(320.0, StartLook.roughAcc(320.0)!!, 0.0)
        assertNull(StartLook.roughAcc(Double.NaN))
        assertEquals(listOf("B", "a", "b"), StartLook.ended(setOf("b", "a", "B")))
        // iOS's words (StartLook.askWords): the notification's buttons are the pick
        assertEquals("The bus 157 and the bus 305 both fit where you are. Pick yours so your trip starts on the right one.",
            StartLook.askWords(listOf("bus 157", "bus 305")))
        assertEquals("Bus 157", StartLook.button("157", false))
        assertEquals("Intercity", StartLook.button("Intercity", true))
        assertTrue(StartLook.askWords(listOf("bus 1", "bus 2", "Intercity")).startsWith("The bus 1, the bus 2 and the Intercity all fit"))
        assertEquals("bus 157", StartLook.name("157", false))
        assertEquals("Intercity", StartLook.name("Intercity", true))
    }

    /** One look of the watching through the host's pieces: `WaitStart`'s call is the gate's `ready` for its own `pick`. */
    private fun watchLooks(cs: List<WaitStart.Candidate>, sn: WaitLook.Seen, n: Int): Pair<Int?, List<String>> {
        val core = State()
        var ws = WaitStart.State()
        for (k in 0 until n) {
            val out = WaitStart.step(ws, WaitStart.Moving(40.0 + 6 * k, 9.0), WaitStart.Hint.NONE, cs, WaitStart.RULES)
            ws = out.state
            val pick = (out.call as? WaitStart.Call.Start)?.id
            val l = LookIn(t = 1000.0 + 6 * k, place = "board", movingMps = 9.0, movingS = 40.0 + 6 * k, ready = pick != null, pick = pick,
                candidates = cs.map { StartLook.candidate(it, sn, null) })
            val step = TC.step(core, Event.Look(l))
            assertTrue("look ${k + 1}: ${step.violations}", step.violations.isEmpty())
            val started = step.effects.filterIsInstance<Effect.StartRide>().map { it.vehicleKey }
            if (started.isNotEmpty()) return k + 1 to started
        }
        return null to emptyList()
    }

    /**
     * The S2a review's blocker, end to end on the host's pieces: `WaitStart` picks the planned 375 (its live times 30 s
     * off) while the 370 fits its live times 1 s off and ranks first at the gate. The place's yes is for its own pick, so
     * the gate runs the two as one tie: asked at the 2nd and 3rd looks, the planned 375 started at the 4th (its 3rd
     * counted look, U4). Never the 370, never a silent wait (the branch's `StartLook.ready` said not ready every look).
     */
    @Test fun plannedPickBehindTheBestStarts() {
        val o = WaitStart.Candidate(id = "T370", label = "370", line = "370", cost = 1.0, reaches = true)
        val p = WaitStart.Candidate(id = "T375", label = "375", line = "375", cost = 30.0, reaches = true, planned = true, plannedLine = true)
        assertEquals(4 to listOf("T375"), watchLooks(listOf(o, p), seen(live = setOf("T370", "T375")), 8))
    }

    /** The planned 305 by its live times beside another by its own GPS 12 s old (E3): rule 2 keeps the place's pick. */
    @Test fun plannedPickUnderAnE3Starts() {
        val e3 = WaitStart.Candidate(id = "T306", label = "306", line = "306", cost = 4.0, gpsAge = 12.0, reaches = true)
        val p = WaitStart.Candidate(id = "T305", label = "305", line = "305", cost = 9.0, reaches = true, planned = true, plannedLine = true)
        val (at, started) = watchLooks(listOf(e3, p), seen(live = setOf("T305")), 8)
        assertEquals(listOf("T305"), started)
        assertTrue("by the 3rd counted look: $at", at != null && at <= 4)
    }

    /** The place and the gate agree: the best starts on its evidence as soon as the place's rule says so. */
    @Test fun pickIsTheBestStartsAtOnce() {
        val p = WaitStart.Candidate(id = "T305", label = "305", line = "305", cost = 3.0, reaches = true, planned = true, plannedLine = true)
        assertEquals(1 to listOf("T305"), watchLooks(listOf(p), seen(live = setOf("T305")), 4))
    }

    /** (S2a fix, the region's callsAtTarget) Each row's way to the other place against the find's own. */
    @Test fun regionRowsFromTheWays() {
        fun c(k: String) = LookIn.Candidate(key = k, line = k, kind = "bus", evidence = LookIn.Evidence.LIVE, costS = 5.0, onYourRoad = true)
        val cs = listOf(c("a"), c("b"), c("m"), c("x"), c("n"), c("q"))
        val ways = mapOf("a" to StartLook.Alight("Centraal", 51.0, 5.0), "b" to StartLook.Alight("centraal ", null, null),
            "m" to StartLook.Alight("Centraal, perron B", 51.0005, 5.0), "x" to StartLook.Alight("Elsewhere", 51.1, 5.1), "n" to null)
        val r = StartLook.regionRows(cs, "a", ways, "School")
        assertEquals(listOf(Calls.YES, Calls.YES, Calls.YES, Calls.NO, Calls.UNKNOWN, Calls.UNKNOWN), r.map { it.callsAtTarget })
        assertEquals("no way to School on it", r[4].fail)
        assertEquals(c("q"), r[5])
        // the find with no way of its own: nothing to compare with, the rows stay unknown (a loud ask, never a guess)
        assertTrue(StartLook.regionRows(cs, "n", ways, "School").all { it.callsAtTarget == Calls.UNKNOWN })
        assertTrue(StartLook.regionRows(cs, null, ways, "School").all { it.callsAtTarget == Calls.UNKNOWN })
    }

    /** The region's rows through the gate: both off where the find gets off start the first row at the 3rd look (5.2). */
    @Test fun regionTieSameStopStarts() {
        fun c(k: String, cost: Double) = LookIn.Candidate(key = k, line = k, kind = "bus", evidence = LookIn.Evidence.LIVE, costS = cost, onYourRoad = true)
        val ways = mapOf("a" to StartLook.Alight("Centraal"), "b" to StartLook.Alight("Centraal"))
        fun run(w: Map<String, StartLook.Alight?>): List<Effect> {
            val core = State()
            val out = mutableListOf<Effect>()
            for (k in 0 until 3) {
                val l0 = LookIn(t = 1000.0 + 35 * k, place = "region", movingMps = 9.0, movingS = 60.0 + 35 * k, ready = true, pick = "b",
                    candidates = listOf(c("a", 4.0), c("b", 30.0)))
                val l = l0.copy(candidates = StartLook.regionRows(l0.candidates, "b", w, "School"))
                out += TC.step(core, Event.Look(l)).effects
            }
            return out
        }
        assertEquals(listOf("a"), run(ways).filterIsInstance<Effect.StartRide>().map { it.vehicleKey })
        val diff = run(ways + ("a" to StartLook.Alight("Elsewhere")))
        assertTrue(diff.none { it is Effect.StartRide })
        assertTrue(diff.any { it is Effect.Ask && it.ask.loud })
    }

    @Test fun regionJudgedAndFound() {
        val ev = Evidence(fixes = 6, span = 60.0, crossTrack = 10.0, accuracy = 20.0, shaped = true, progress = 1.0, offset = 0.0, drift = 0.0,
            yourSpeed = 9.0, itsSpeed = 9.0, steady = true, gps = true, gpsAge = 30.0)
        val j = Judgement("x", "12", false, true, ev, Verdict.Pass(8.0))
        val c = StartLook.judged(j)
        assertEquals(LookIn.Evidence.GPS, c.evidence)
        assertEquals(30.0, c.gpsAgeS!!, 0.0)
        assertEquals(8.0, c.costS!!, 0.0)
        assertEquals(3, Start.level(c))
        val t = StartLook.judged(Judgement("y", "12", false, false, null, Verdict.Pass(4.0)))
        assertEquals(LookIn.Evidence.TIMETABLE, t.evidence)
        val f = OnBoardLook.Found("x", "12", false, true, listOf(RideChoice.Cand("y", "13", false)), true)
        assertEquals(f, StartLook.foundFor(f, "x", listOf(j)))
        val other = StartLook.foundFor(f, "y", emptyList())!!
        assertEquals("y", other.tripId)
        assertEquals("13", other.line)
        assertFalse(other.byGPS)
        assertNull(StartLook.foundFor(f, "z", emptyList()))
        assertEquals(LookIn.Evidence.GPS, StartLook.found(f).evidence)
    }

    /** (travel S2b rule 7) At your stop: by its own GPS next to you, or you within 300 m of the ride's first stop; never by speed. */
    @Test fun nearStop() {
        val gps = LookIn.Candidate(key = "a", line = "1", kind = "bus", evidence = LookIn.Evidence.GPS, movesWithYou = true, onYourRoad = true)
        val tt = gps.copy(key = "b", evidence = LookIn.Evidence.TIMETABLE, movesWithYou = false)
        assertTrue(StartLook.nearStop(gps, null))
        assertFalse(StartLook.nearStop(tt, null))
        assertTrue(StartLook.nearStop(tt, 300.0))
        assertFalse(StartLook.nearStop(tt, 301.0))
        assertFalse(StartLook.nearStop(tt, Double.NaN))
        assertFalse(StartLook.nearStop(gps.copy(movesWithYou = false), 900.0))
        assertEquals(listOf(true, true), StartLook.withNearStop(listOf(gps, tt), 120.0).map { it.nearStop })
    }

    private fun live(key: String, line: String, cost: Double, docked: Boolean = false, calls: Calls = Calls.UNKNOWN) =
        LookIn.Candidate(key = key, line = line, kind = "bus", evidence = LookIn.Evidence.LIVE, costS = cost, onYourRoad = true,
            docked = docked, callsAtTarget = calls)

    private fun lookAt(t: Double, cs: List<LookIn.Candidate>, pick: String?, moving: Double = 9.0) =
        LookIn(t = t, place = "board", movingMps = moving, movingS = if (moving >= 6) 60.0 else 0.0, ready = true, pick = pick, candidates = cs)

    /**
     * (travel S2b, carried over from S2a; iOS test_line2AgainstTheDocked370, field case F18) The dock held the 370 and the
     * look found the 2 by its live times: the docked ride is the look's pick (`StartLook.held`, its row by its timetable,
     * `StartLook.dockedRow`), so the gate asks "Which one?" with the 370 first and starts the 370 at the 3rd look, never
     * the 2 by itself. Standing at the stop it asks on every look and starts nothing.
     */
    @Test fun line2AgainstTheDocked370() {
        val two = live("T2", "2", 10.0, calls = Calls.YES)
        val row = StartLook.dockedRow("T370", "370", isTrain = false, planned = false)
        assertEquals(1, Start.level(row))
        assertTrue(row.docked && row.onYourRoad && !row.planned)
        assertEquals("bus", row.kind)
        assertEquals("train", StartLook.dockedRow("IC", "Intercity", isTrain = true, planned = true).kind)
        val core = State()
        val started = mutableListOf<Effect.StartRide>()
        for (k in 0 until 3) {
            var l = lookAt(100.0 + 5 * k, listOf(two, row), pick = "T2")
            val held = StartLook.held(l, "T370", held = true)
            assertEquals("T370", held)
            l = l.copy(pick = held)
            val step = TC.step(core, Event.Look(l))
            assertTrue("look ${k + 1}: ${step.violations}", step.violations.isEmpty())
            if (k < 2) assertEquals(listOf(listOf("T370", "T2")), step.effects.filterIsInstance<Effect.Ask>().map { it.ask.rows })
            started += step.effects.filterIsInstance<Effect.StartRide>()
        }
        assertEquals("never the 2 by itself", listOf("T370"), started.map { it.vehicleKey })
        assertEquals(listOf("tie unanswered · the docked ride"), started.map { it.why })
        val standing = State()
        for (k in 0 until 4) {
            val step = TC.step(standing, Event.Look(lookAt(100.0 + 5 * k, listOf(two, row), pick = "T370", moving = 0.0)))
            assertTrue(step.violations.isEmpty())
            assertTrue(step.effects.none { it is Effect.StartRide })
            assertEquals(nl.haltewekker.travelcore.StartFrame.Decision.ASK, step.frame.start?.decision)
        }
    }

    /**
     * (iOS test_heldOnlyAgainstAnotherLineBelowE3) Not held: nothing held; no docked ride or not a row; the docked ride is
     * the best itself; the best moves with you by its own GPS (E3); another run of the same line; the docked row does
     * not fit or was just ended.
     */
    @Test fun heldOnlyAgainstAnotherLineBelowE3() {
        val two = live("T2", "2", 10.0)
        val row = StartLook.dockedRow("T370", "370", isTrain = false, planned = false)
        val l = lookAt(0.0, listOf(two, row), pick = "T2")
        assertNull(StartLook.held(l, "T370", held = false))
        assertNull(StartLook.held(l, null, held = true))
        assertNull("not a row of the look", StartLook.held(l, "T379", held = true))
        assertNull("the docked ride is the best", StartLook.held(lookAt(0.0, listOf(live("T370", "370", 3.0, docked = true), two), null), "T370", held = true))
        val gps2 = LookIn.Candidate(key = "T2", line = "2", kind = "bus", evidence = LookIn.Evidence.GPS, costS = 10.0, gpsAgeS = 8.0,
            movesWithYou = true, onYourRoad = true)
        assertNull("the 2 by its own GPS moving with you", StartLook.held(lookAt(0.0, listOf(gps2, row), null), "T370", held = true))
        assertNull("another run of the same line", StartLook.held(lookAt(0.0, listOf(live("T370b", "370", 4.0), row), null), "T370", held = true))
        assertNull(StartLook.held(lookAt(0.0, listOf(two, row.copy(fail = "not your way")), null), "T370", held = true))
        assertNull(StartLook.held(l.copy(justEnded = listOf("T370")), "T370", held = true))
        assertEquals("T370", StartLook.held(l, "T370", held = true))
    }

    /**
     * (S2b review, live-14) An NS train's position in an in-ride look (detect, nextLeg, away, region) has no age of its
     * own (stamped when fetched): never E3, so rule 2 does not drop the planned E1 train under it (INV-09).
     */
    @Test fun nsPositionInRideLookNotE3() {
        val ev = Evidence(fixes = 6, span = 60.0, crossTrack = 10.0, accuracy = 20.0, shaped = true, progress = 1.0, offset = 0.0, drift = 0.0,
            yourSpeed = 30.0, itsSpeed = 30.0, steady = true, gps = true, gpsAge = 5.0)
        val j = Judgement("ns-train", "SPR", true, true, ev, Verdict.Pass(6.0))
        val ns = StartLook.judged(j, noOwnAge = true)
        assertNull(ns.gpsAgeS)
        assertEquals(LookIn.Evidence.GPS, ns.evidence)
        assertEquals(2, Start.level(ns))
        assertEquals("ns", ns.source)
        val own = StartLook.judged(j)
        assertEquals(3, Start.level(own))
        assertEquals("ovapi", own.source)
        // the planned IC (E1, in its timetable window) stays among the rows beside the NS train: not dropped by rule 2
        val ic = LookIn.Candidate(key = "IC-1", line = "IC", kind = "train", evidence = LookIn.Evidence.TIMETABLE, costS = 40.0, onYourRoad = true, planned = true)
        val l = LookIn(t = 100.0, place = "detect", movingMps = 30.0, movingS = 60.0, ready = true, pick = "IC-1", timetableAllowed = true, candidates = listOf(ns, ic))
        assertTrue(Start.filter(l).any { it.key == "IC-1" })
        assertFalse(Start.filter(l.copy(candidates = listOf(own, ic))).any { it.key == "IC-1" })
    }

    private val g0 = nl.haltewekker.core.GeoPoint(51.700, 5.300)
    private val g1 = nl.haltewekker.core.GeoPoint(51.710, 5.320)
    private val g2 = nl.haltewekker.core.GeoPoint(51.720, 5.340)
    private fun call(p: nl.haltewekker.core.GeoPoint, t: Double?) = nl.haltewekker.match.TrainRules.Call(p, t)

    /** (S2b review, iOS `goesAhead`) Whether a trip's own calls take you to the leg's stop, from its kept calls. */
    @Test fun callsAtTheLegStop() {
        val calls = listOf(call(g0, 1000.0), call(g1, 1300.0), call(g2, 1600.0))
        val target = nl.haltewekker.core.GeoPoint(51.7201, 5.3401)
        assertEquals(Calls.YES, StartLook.callsAt(calls, target, g0, 1100.0))
        // the target 10 km from every call
        assertEquals(Calls.NO, StartLook.callsAt(calls, nl.haltewekker.core.GeoPoint(51.80, 5.30), g0, 1100.0))
        // its call there passed more than 2 minutes ago
        assertEquals(Calls.NO, StartLook.callsAt(calls, target, g0, 1600.0 + 121.0))
        assertEquals(Calls.YES, StartLook.callsAt(calls, target, g0, 1600.0 + 119.0))
        // you are past it already (the call nearest you comes after the target's)
        assertEquals(Calls.NO, StartLook.callsAt(calls, g1, g2, 1100.0))
        // not known: no target, fewer than two calls
        assertEquals(Calls.UNKNOWN, StartLook.callsAt(calls, null, g0, 1100.0))
        assertEquals(Calls.UNKNOWN, StartLook.callsAt(calls.take(1), target, g0, 1100.0))
        assertEquals(Calls.UNKNOWN, StartLook.callsAt(emptyList(), target, g0, 1100.0))
        // calls with no times: trusted
        assertEquals(Calls.YES, StartLook.callsAt(calls.map { it.copy(arrival = null) }, target, g0, 1100.0))
        // no fix of yours: by the target alone
        assertEquals(Calls.YES, StartLook.callsAt(calls, target, null, 1100.0))
    }

    /** (S2b review) Rows that do not call at the leg's stop are "not your way", except the host's own pick (K15). */
    @Test fun withCallsAndNextLegRows() {
        val a = live("A", "305", 10.0)
        val b = live("B", "305", 12.0)
        val c = live("C", "306", 14.0)
        val calls = mapOf("A" to Calls.YES, "B" to Calls.NO, "C" to Calls.NO)
        val out = StartLook.withCalls(listOf(a, b, c), pick = "C") { calls[it] ?: Calls.UNKNOWN }
        assertEquals(listOf(Calls.YES, Calls.NO, Calls.NO), out.map { it.callsAtTarget })
        assertEquals(listOf(null, StartLook.NOT_YOUR_WAY, null), out.map { it.fail })
        assertEquals(Calls.UNKNOWN, StartLook.withCalls(listOf(a), null) { Calls.UNKNOWN }.single().callsAtTarget)
        // a fail it already had stays
        assertEquals("x", StartLook.withCalls(listOf(b.copy(fail = "x")), null) { Calls.NO }.single().fail)
        val p = live("P", "306", 30.0).copy(planned = true)
        val rows = StartLook.nextLegRows(listOf(a, p), "P")
        assertEquals(listOf(StartLook.NOT_PLANNED_NEXT, null), rows.map { it.fail })
        assertEquals(listOf(a, b), StartLook.nextLegRows(listOf(a, b), "P"))
    }

    private fun rideLookAt(t: Double, place: String, cs: List<LookIn.Candidate>, pick: String?) =
        LookIn(t = t, place = place, movingMps = 9.0, movingS = 60.0, ready = pick != null, pick = pick, candidates = cs)

    /**
     * (S2b review, the review's case) A detect look on a 305 ride, the planned trip not in it, two bunched 305s tied:
     * with their kept calls both reaching your stop, rule 5.2 starts the first at the 3rd look (as iOS); with no calls
     * known, the loud ask (the old gap).
     */
    @Test fun detectTieAllCallingStartsTheFirst() {
        val one = live("R1", "305", 10.0)
        val two = live("R2", "305", 15.0)
        fun run(callsOf: (String) -> Calls): List<Effect> {
            val core = State()
            val out = mutableListOf<Effect>()
            for (k in 0 until 3) {
                val cs = StartLook.withCalls(listOf(one, two), "R1", callsOf)
                val step = TC.step(core, Event.Look(rideLookAt(100.0 + 5 * k, "detect", cs, "R1")))
                assertTrue(step.violations.isEmpty())
                out += step.effects
            }
            return out
        }
        val calling = run { Calls.YES }
        assertEquals(listOf("R1"), calling.filterIsInstance<Effect.StartRide>().map { it.vehicleKey })
        assertEquals(listOf(Start.WHY_SAME), calling.filterIsInstance<Effect.StartRide>().map { it.why })
        val unknown = run { Calls.UNKNOWN }
        assertTrue(unknown.none { it is Effect.StartRide })
        assertTrue(unknown.filterIsInstance<Effect.Ask>().any { it.ask.loud })
        // the second 305 skips your stop: not your way, the first starts on the first look
        val skips = TC.step(State(), Event.Look(rideLookAt(100.0, "detect",
            StartLook.withCalls(listOf(one, two), "R1") { if (it == "R2") Calls.NO else Calls.YES }, "R1"))).effects
        assertEquals(listOf("R1"), skips.filterIsInstance<Effect.StartRide>().map { it.vehicleKey })
    }

    /**
     * (S2b review) The next leg found by `awayLook` (the planned 306 on your road) beside a better-ranked other bus: its
     * row comes first and the 306 starts on the first look, never after two more away looks (~800 m each).
     */
    @Test fun nextLegPlannedStartsOnTheFirstLook() {
        val other = live("X", "300", 5.0)
        val planned = live("P306", "306", 30.0).copy(planned = true)
        val before = TC.step(State(), Event.Look(rideLookAt(100.0, "nextLeg", listOf(other, planned), "P306"))).effects
        assertTrue("the old gap: a tie that waits", before.none { it is Effect.StartRide })
        val now = TC.step(State(), Event.Look(rideLookAt(100.0, "nextLeg", StartLook.nextLegRows(listOf(other, planned), "P306"), "P306"))).effects
        assertEquals(listOf("P306"), now.filterIsInstance<Effect.StartRide>().map { it.vehicleKey })
        // the planned ride by its timetable (E1, in its window) beside a bus by its own GPS (E3): rule 10 on the first look
        val e3 = LookIn.Candidate(key = "X", line = "300", kind = "bus", evidence = LookIn.Evidence.GPS, gpsAgeS = 10.0, movesWithYou = true,
            costS = 5.0, onYourRoad = true)
        val tt = planned.copy(evidence = LookIn.Evidence.TIMETABLE)
        val l = rideLookAt(100.0, "nextLeg", StartLook.nextLegRows(listOf(e3, tt), "P306"), "P306").copy(timetableAllowed = true)
        val step = TC.step(State(), Event.Look(l))
        assertEquals(Start.NEXT_LEG_TT, step.frame.start?.why)
        assertEquals(1, step.effects.filterIsInstance<Effect.StartRide>().size)
    }
}
