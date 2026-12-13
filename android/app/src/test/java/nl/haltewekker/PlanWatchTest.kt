package nl.haltewekker

import nl.haltewekker.S5Trips.T0
import nl.haltewekker.S5Trips.ride
import nl.haltewekker.S5Trips.trip
import nl.haltewekker.travel.PlanWatch
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travelcore.DockIn
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import nl.haltewekker.travelcore.TakeIn
import nl.haltewekker.travelcore.UserIn
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * (travel S5, SPEC 4.11 "chips", INV-22) Plan's watch and Time to go: never moved by a chip while a trip is docked
 * (dock-9), and before a tap about the card's suggestion, not simply the earliest trip (plan-11). `PlanWatch` on the
 * phone, the core's `watchKey` beside it, and the PlanScreen sites that use them.
 */
class PlanWatchTest {
    private val plan = SourceRules.source("android/app/src/main/java/nl/haltewekker/ui/screens/PlanScreen.kt")

    /** dock-9: with a trip docked, a chip on another time builds no watch request; the watch stays the docked trip's. */
    @Test fun chipNeverWatchesWhileDocked() {
        val a = trip(ride("A", T0 + 600))
        val b = trip(ride("B", T0 + 1200))
        val docked = trip(ride("A", T0 + 660, sched = T0 + 600))          // the docked one, its live time moved since
        assertNull("no watch request of Plan's own while docked", PlanWatch.watch(listOf(a, b), docked, tapped = b.id, suggested = b.id))
        assertEquals("about the docked trip, found again by its key", a.id, PlanWatch.about(listOf(a, b), docked, b.id, b.id)?.id)
        assertEquals("docked and not in the list: the docked trip itself", docked.id, PlanWatch.about(listOf(b), docked, b.id, null)?.id)

        // the core agrees: a chip moves the page (selected), never the watch key or the docked key
        val s = State()
        TC.step(s, Event.User(UserIn(T0, take = TakeIn("take", TripKeys.trip(docked)), tz = 0)))
        val f = TC.step(s, Event.User(UserIn(T0 + 5, chip = TripKeys.of(b), tz = 0))).frame.dock!!
        assertEquals(TripKeys.of(a), f.tripKey)
        assertEquals(TripKeys.of(a), f.watchKey)
        assertEquals(TripKeys.of(b), f.selected)

        // PlanScreen: its watch goes through PlanWatch with the docked trip; the chosen page's pick is a chip only
        assertEquals(emptyList<String>(), SourceRules.problems(plan, "LaunchedEffect\\(dest, trips, selected, canStart, trainDay, dockedNow\\)",
            listOf("val held = nl\\.haltewekker\\.travel\\.PlanWatch\\.counted\\(dockedNow\\?\\.trip, dockedNow\\?\\.planned == true\\)",
                "PlanWatch\\.watch\\(live, held, selected, nl\\.haltewekker\\.travel\\.WayWords\\.suggested\\(live\\)\\) \\?: return@LaunchedEffect",
                "WaitStore\\.watch\\(context, nl\\.haltewekker\\.ride\\.WaitWatch\\.Request\\(d\\.name, d\\.planId, d\\.point, ways\\)\\)"),
            listOf("live\\.firstOrNull\\(\\)", "it\\.id == selected")))
        assertEquals(emptyList<String>(), SourceRules.problems(plan, null,
            listOf("onPick = \\{ selected = it\\.id; pickNote = null; nl\\.haltewekker\\.ui\\.PlanCore\\.chip\\(it\\) \\}")))
        assertEquals("WaitStore.watch is called from Plan's watch effect only", 1, Regex("WaitStore\\.watch\\(").findAll(plan).count())
    }

    /**
     * plan-10 with dock-9: a trip docked as planned for later (more than 3 h ahead, not watched until 20 min before you
     * leave) does not stop Plan watching the ways on screen now, and Time to go is about them; once that trip is watched
     * (or any trip docked to watch now), Plan builds no watch of its own.
     */
    @Test fun plannedDockDoesNotHoldPlanWatch() {
        val now1 = trip(ride("H1", T0 + 600))
        val now2 = trip(ride("H2", T0 + 1500))
        val tomorrow = trip(ride("M1", T0 + 14 * 3600))
        val trips = listOf(now1, now2)
        val held = PlanWatch.counted(tomorrow, planned = true)
        assertNull("planned: not the docked one for Plan", held)
        assertEquals("Plan watches tonight's ways, the suggestion first", listOf(now2.id, now1.id),
            PlanWatch.watch(trips, held, tapped = null, suggested = now2.id)?.map { it.id })
        assertEquals("Time to go: about the way on screen, not tomorrow's trip", now2.id, PlanWatch.about(trips, held, null, now2.id)?.id)
        assertEquals("a tap still wins", now1.id, PlanWatch.about(trips, held, now1.id, now2.id)?.id)
        // once watched (planned false), the dock has it: no watch of Plan's own, Time to go about the docked trip
        val watched = PlanWatch.counted(tomorrow, planned = false)
        assertEquals(tomorrow.id, watched?.id)
        assertNull(PlanWatch.watch(trips, watched, null, now2.id))
        assertEquals(tomorrow.id, PlanWatch.about(trips, watched, now1.id, now2.id)?.id)
        assertNull(PlanWatch.counted(null, planned = false))
    }

    /** plan-11: before a tap the suggestion (`WayWords.suggested`) is watched first and is what Time to go is about. */
    @Test fun suggestedBeforeTap() {
        val early = trip(ride("E", T0 + 300))
        val best = trip(ride("B", T0 + 900))
        val trips = listOf(early, best)
        assertEquals("before a tap: the suggestion first", listOf(best.id, early.id), PlanWatch.watch(trips, null, null, best.id)?.map { it.id })
        assertEquals(best.id, PlanWatch.about(trips, null, null, best.id)?.id)
        assertEquals("a tap wins", early.id, PlanWatch.about(trips, null, early.id, best.id)?.id)
        assertEquals("no suggestion: the first", early.id, PlanWatch.about(trips, null, null, null)?.id)

        // the core: before a tap its watch key is the answer's best; after a tap the tapped row
        val s = State()
        var f = TC.step(s, Event.Dock(DockIn(T0, trips.map(TripKeys::trip), best = 1, source = "plan", tz = 0))).frame.dock!!
        assertEquals(TripKeys.of(best), f.watchKey)
        f = TC.step(s, Event.User(UserIn(T0 + 5, select = TripKeys.of(early), tz = 0))).frame.dock!!
        assertEquals(TripKeys.of(early), f.watchKey)

        // PlanScreen: Time to go is about the docked trip, else the tapped row, else the suggestion (never trips.first)
        assertEquals(emptyList<String>(), SourceRules.problems(plan, null,
            listOf("val dockNow = nl\\.haltewekker\\.ui\\.TripDockStore\\.docked\\.value",
                "TimeToGo\\.check\\(context, nl\\.haltewekker\\.travel\\.PlanWatch\\.about\\(trips,\\s*nl\\.haltewekker\\.travel\\.PlanWatch\\.counted\\(dockNow\\?\\.trip, dockNow\\?\\.planned == true\\), selected, nl\\.haltewekker\\.travel\\.WayWords\\.suggested\\(trips\\)\\), now\\)"),
            listOf("TimeToGo\\.check\\(context, trips\\.firstOrNull\\(\\)")))
    }
}
