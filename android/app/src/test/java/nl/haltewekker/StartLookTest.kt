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
import nl.haltewekker.travelcore.LookIn
import nl.haltewekker.travelcore.Start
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
        assertEquals("The bus 157 and the bus 305 both fit where you are. Open Haltewekker and pick yours so your trip starts on the right one.",
            StartLook.askWords(listOf("bus 157", "bus 305")))
        assertTrue(StartLook.askWords(listOf("bus 1", "bus 2", "Intercity")).startsWith("The bus 1, the bus 2 and the Intercity all fit"))
        assertEquals("bus 157", StartLook.name("157", false))
        assertEquals("Intercity", StartLook.name("Intercity", true))
    }

    /** `ready` only when the place's rule names the gate's best or one tied with it (the bunched 370 and 375). */
    @Test fun readyForTheBest() {
        fun c(k: String, cost: Double, gps: Double? = null) = LookIn.Candidate(key = k, line = k, kind = "bus",
            evidence = if (gps != null) LookIn.Evidence.GPS else LookIn.Evidence.LIVE, costS = cost, gpsAgeS = gps, movesWithYou = gps != null, onYourRoad = true)
        val l = LookIn(t = 0.0, place = "board", candidates = listOf(c("370", 1.0), c("375", 30.0), c("2", 39.0)))
        assertTrue(StartLook.ready("370", l))
        assertFalse(StartLook.ready("375", l))
        assertFalse(StartLook.ready(null, l))
        val tied = l.copy(candidates = listOf(c("370", 1.0), c("375", 15.0)))
        assertTrue(StartLook.ready("375", tied))
        val gps = l.copy(candidates = listOf(c("370", 1.0), c("375", 30.0, gps = 11.0)))
        assertTrue(StartLook.ready("375", gps))
        assertFalse(StartLook.ready("370", gps))
        assertFalse(StartLook.ready("x", l.copy(candidates = emptyList())))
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
}
