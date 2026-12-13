package nl.haltewekker

import nl.haltewekker.S5Trips.T0
import nl.haltewekker.S5Trips.ride
import nl.haltewekker.S5Trips.trip
import nl.haltewekker.travel.PlanPick
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travel.WayWords
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * (travel S5, plan-12, SPEC 4.11) The same ride never shows twice after a live move: the chosen trip page (and Plan)
 * keep the trip taken from the dock or Go by its TripKey, not by its id (the live departures). The page's own steps:
 * `PlanPick.replan` (the list after an answer), `PlanPick.afterReplan` (the pick), the docked row found by key (the
 * anchor), as `PlanScreen` runs them.
 */
class PlanReplanTest {
    private fun w(t: nl.haltewekker.data.DoorTrip) = PlanPick.way(t, "")

    /** The morning 305 is taken, the chosen trip page opens on the Take-time copy, then the bus is reported +3 min. */
    @Test fun oneCopyAfterLiveMove() {
        val taken = trip(ride("T305a", T0 + 600, line = "305"))                              // the copy the dock holds
        val moved = trip(ride("T305a", T0 + 780, sched = T0 + 600, line = "305").copy(live = true))
        val later = trip(ride("T305b", T0 + 2400, line = "305"))
        assertNotEquals("the real case: a live move changes the id", taken.id, moved.id)
        assertEquals("but not the TripKey", TripKeys.of(taken), TripKeys.of(moved))

        // the replan: one row for the ride, the new time, and the copy kept from now on is the new one
        val r = PlanPick.replan(taken, listOf(moved, later), T0 + 60)
        assertEquals(listOf(moved.id, later.id), r.trips.map { it.id })
        assertEquals(1, r.trips.count { TripKeys.same(it, taken) })
        assertEquals(T0 + 780, r.trips.first { TripKeys.same(it, taken) }.first.departure, 0.0)
        assertEquals(moved.id, r.go?.id)

        // the pick (it was on the Take-time copy) stays on the ride, now its new copy, with no note
        val k = PlanPick.afterReplan(w(taken), r.trips.map(::w), WayWords.suggested(r.trips) ?: r.trips.first().id)
        assertEquals(moved.id, k.id)
        assertNull(k.note)

        // the chosen page: the docked trip is added only when no copy of it is there, and its row (the anchor) is the new one
        val all = listOf(taken).fold(r.trips) { acc, m -> if (acc.none { PlanPick.sameDeparture(w(it), w(m)) }) acc + m else acc }
        assertEquals(r.trips.map { it.id }, all.map { it.id })
        assertEquals(moved.id, all.first { PlanPick.sameDeparture(w(it), w(taken)) }.id)

        // a later answer without it: the newest copy stays first (not the Take-time time), still once
        val r2 = PlanPick.replan(r.go, listOf(later), T0 + 120)
        assertEquals(listOf(moved.id, later.id), r2.trips.map { it.id })
        assertEquals(moved.id, r2.go?.id)

        // gone a minute after it left: not kept; no taken trip: the answer as it is (each trip once)
        assertEquals(listOf(later.id), PlanPick.replan(moved, listOf(later), T0 + 780 + 61).trips.map { it.id })
        assertEquals(listOf(moved.id, later.id), PlanPick.replan(null, listOf(moved, later, moved), T0).trips.map { it.id })
        // another itinerary with the same first ride is another trip (plan-7): both stay
        val via = trip(ride("T305a", T0 + 780, sched = T0 + 600, line = "305"), ride("TIC1", T0 + 2000, line = "IC", from = "S2"))
        assertEquals(2, PlanPick.replan(taken, listOf(moved, via), T0).trips.size)

        // a way put first (Go, a switch): every other copy of it out
        assertEquals(listOf(moved.id, later.id), PlanPick.first(moved, listOf(taken, later)).map { it.id })

        // PlanScreen runs these: the answer through replan (no match by id), the reorders through first
        val plan = SourceRules.source("android/app/src/main/java/nl/haltewekker/ui/screens/PlanScreen.kt")
        assertEquals(emptyList<String>(), SourceRules.problems(plan, null,
            listOf("val re = PlanPick\\.replan\\(goTrip, got, n\\)\\s*goTrip = re\\.go", "trips = re\\.trips",
                "onGo = \\{ t -> goTrip = t; trips = PlanPick\\.first\\(t, trips\\)", "onSwitch = \\{ sw -> trips = PlanPick\\.first\\(sw, trips\\)"),
            listOf("got\\.none \\{ it\\.id == g\\.id \\}", "listOfNotNull\\(kept\\) \\+ got", "trips = listOf\\((sw|t)\\) \\+ trips\\.filter")))
    }
}
