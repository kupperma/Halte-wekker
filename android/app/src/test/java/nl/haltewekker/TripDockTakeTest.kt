package nl.haltewekker

import nl.haltewekker.S5Trips.T0
import nl.haltewekker.S5Trips.ride
import nl.haltewekker.S5Trips.trip
import nl.haltewekker.travel.ByTrain
import nl.haltewekker.travel.TripDock
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travelcore.DockIn
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.Keys
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import nl.haltewekker.travelcore.TakeIn
import nl.haltewekker.travelcore.UserIn
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * (travel S5, plan-10, INV-22) Take goes through `TripDockStore.plan`: more than 3 h ahead the trip is docked as planned
 * and watched from 20 minutes before you leave (`due`), never as a watch that stops after three hours. The phone's rule
 * and the core's agree on both edges.
 */
class TripDockTakeTest {
    @Test fun farAheadDocksPlanned() {
        for (ahead in listOf(Keys.DOCK_FAR - 1, Keys.DOCK_FAR, Keys.DOCK_FAR + 1, Keys.DOCK_FAR + 3600)) {
            val t = trip(ride("F", T0 + ahead))
            val planned = !TripDock.canDock(t.first.departure, T0)
            val s = State()
            val f = TC.step(s, Event.User(UserIn(T0, take = TakeIn("take", TripKeys.trip(t)), tz = 0))).frame.dock!!
            assertEquals("$ahead s ahead: the phone and the core agree", if (planned) "planned" else "watching", f.state)
            assertEquals(ahead > Keys.DOCK_FAR, planned)
            assertEquals(TripKeys.of(t), f.tripKey)
        }
        // planned: watched from 20 minutes before you leave (the door start), by the phone and by the core alike
        val far = trip(ride("F", T0 + 4 * 3600))
        val s = State()
        TC.step(s, Event.User(UserIn(T0, take = TakeIn("take", TripKeys.trip(far)), tz = 0)))
        for (at in listOf(far.start - Keys.WATCH_LEAD - 1, far.start - Keys.WATCH_LEAD, far.start - Keys.WATCH_LEAD + 1)) {
            val state = TC.step(s, Event.Dock(DockIn(at, listOf(TripKeys.trip(far)), source = "dock", tz = 0))).frame.dock!!.state
            assertEquals("at start ${at - far.start} s", ByTrain.watchesNow(far.start, far.first.departure, at), state == "watching")
        }
        assertEquals(ByTrain.WATCH_LEAD, Keys.WATCH_LEAD, 0.0)

        // every Take docks through TripDockStore.plan (By train's too), none straight through `dock`
        val ui = "android/app/src/main/java/nl/haltewekker/ui/"
        val store = SourceRules.source(ui + "TripDockUi.kt")
        assertEquals(emptyList<String>(), SourceRules.problems(store, "fun plan\\(context: Context",
            listOf("TripDock\\.canDock\\(t\\.first\\.departure, Iso\\.now\\(\\)\\)", "planned = true", "sync\\(verb, \"planned\"\\)",
                "return dock\\(context, t, to, ways, place, verb\\)")))
        assertEquals(emptyList<String>(), SourceRules.problems(store, "fun due\\(context: Context",
            listOf("ByTrain\\.watchesNow\\(d\\.trip\\.start, d\\.trip\\.first\\.departure, now\\)")))
        for (f in listOf("screens/PlanScreen.kt", "screens/HomeScreen.kt", "screens/SchoolScreens.kt", "friends/FriendChatScreen.kt")) {
            val src = SourceRules.source(ui + f)
            assertEquals(f, emptyList<String>(), SourceRules.problems(src, null, listOf("TripDockStore\\.plan\\("), listOf("TripDockStore\\.dock\\(")))
        }
        val plan = SourceRules.source(ui + "screens/PlanScreen.kt")
        assertEquals("Plan's three Takes pass the tapped trip with verb take", 3,
            Regex("TripDockStore\\.plan\\(context, pick, d[c2]\\.name, d[c2], (all|trips), verb = \"take\"\\)").findAll(plan).count())
        assertTrue(Regex("TripDockStore\\.plan\\(context, t, d\\.name, d\\)").containsMatchIn(plan))       // By train
        assertFalse("ways by key, not by the live id", Regex("it\\.id != t\\.id").containsMatchIn(store))
    }
}
