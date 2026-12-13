package nl.haltewekker

import android.app.Application
import android.content.Context
import nl.haltewekker.S5Trips.T0
import nl.haltewekker.S5Trips.ride
import nl.haltewekker.S5Trips.trip
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.ride.WaitStore
import nl.haltewekker.ride.WaitWatch
import nl.haltewekker.ride.TravelHost
import nl.haltewekker.travel.DockLooks
import nl.haltewekker.travel.TripDock
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travelcore.Dock
import nl.haltewekker.travelcore.DockIn
import nl.haltewekker.travelcore.DockLook
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.State
import nl.haltewekker.travelcore.TC
import nl.haltewekker.travelcore.TakeIn
import nl.haltewekker.travelcore.UserIn
import nl.haltewekker.ui.DockFeed
import nl.haltewekker.ui.TripDockStore
import nl.haltewekker.core.Iso
import nl.haltewekker.profile.SavedPlace
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * (travel S6a, dock-10, INV-28) With no location permission, `WaitStore.watch` no longer returns in silence (the dock
 * then said "Stopped watching" at once): nothing is watched, [WaitStore.needsLocation] is set, the dock's look says
 * `permission: denied`, and the core's dock is `needsLocation` with "Allow location", never `ended`. Allowed, the same
 * call watches.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class WaitStoreTest {
    private val ctx: Context get() = RuntimeEnvironment.getApplication()

    @After fun reset() { WaitStore.ended() }

    @Test fun noPermissionNeedsLocation() {
        val t = trip(ride("A", T0 + 1200))
        val r = WaitWatch.Request("School", "school", GeoPoint(51.5, 5.5), listOf(t))
        val app = shadowOf(RuntimeEnvironment.getApplication())
        app.denyPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION)
        WaitStore.watch(ctx, r)
        assertTrue("no permission: said, not silent", WaitStore.needsLocation.value)
        assertNull("nothing is watched", WaitStore.request.value)
        assertNull("the watch service is not started", app.nextStartedService)
        assertEquals(Dock.DENIED, DockFeed.permission(ctx))

        // the core: a docked trip with the look's permission denied is needsLocation, "Allow location", never ended
        val s = State()
        TC.step(s, Event.User(UserIn(T0, take = TakeIn("take", TripKeys.trip(t)), tz = 0)))
        for (watching in listOf(true, false)) {
            val f = TC.step(s, Event.Dock(DockIn(T0 + 10, null, tz = 0, look = DockLook(permission = Dock.DENIED, watching = watching)))).frame.dock!!
            assertEquals("watching $watching", Dock.NEEDS_LOCATION, f.state)
            assertEquals(Dock.ALLOW_LOCATION, f.primary)
            assertNotEquals(Dock.ENDED, f.state)
        }
        // allowed: the same request is watched
        app.grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION)
        WaitStore.watch(ctx, r)
        assertFalse(WaitStore.needsLocation.value)
        assertEquals(r, WaitStore.request.value)
        assertNotNull("the watch service starts", app.nextStartedService)
        assertNotEquals(Dock.DENIED, DockFeed.permission(ctx))
        val f = TC.step(s, Event.Dock(DockIn(T0 + 20, null, tz = 0, look = DockLook(permission = Dock.IN_USE)))).frame.dock!!
        assertNotEquals(Dock.NEEDS_LOCATION, f.state)
    }
    /**
     * (S6a review) The half that replaced the silent return, through the app's own path: with a trip docked and the
     * permission gone, `WaitStore.watch` sends the dock's look at once (`DockFeed.send(force)`), and the frame the dock
     * bar and chosen page draw (`TravelHost.frame`) is needsLocation with "Allow location", not the plain watch.
     */
    @Test fun noPermissionReachesTheDocksFrame() {
        val app = shadowOf(RuntimeEnvironment.getApplication())
        app.grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION)
        val place = SavedPlace("School", 51.5, 5.5)
        try {
            val now = Iso.now()
            val t = trip(ride("N", now + 1500))
            assertTrue(TripDockStore.dock(ctx, t, "School", place = place))
            DockFeed.send(ctx, force = true)
            val before = TravelHost.frame.value.dock
            assertEquals(TripKeys.of(t), before?.tripKey)
            assertNotEquals("allowed: watched, no ask for location", Dock.NEEDS_LOCATION, before?.state)

            app.denyPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION)
            WaitStore.watch(ctx, WaitWatch.Request(place.name, place.planId, GeoPoint(place.lat, place.lon), listOf(t)))
            assertTrue(WaitStore.needsLocation.value)
            val d = TravelHost.frame.value.dock!!
            assertEquals(TripKeys.of(t), d.tripKey)
            assertEquals(Dock.NEEDS_LOCATION, d.state)
            assertEquals(Dock.ALLOW_LOCATION, d.primary)
            assertEquals(Dock.DENIED, d.permission)
            val v = DockLooks.view(t, false, d, riding = false, ended = false, now = Iso.now(), departure = t.first.departure, canWalk = false)
            assertTrue("the dock says Allow location", v.needsLocation)
            assertNotEquals(TripDock.State.ENDED, v.state)
        } finally {
            TripDockStore.clear(ctx, stopWatching = false)
        }
    }

    /** A new run of the app: nothing docked in memory, the kept dock not restored yet (the store's own run flags). */
    private fun relaunch() {
        WaitStore.ended()
        val docked = TripDockStore::class.java.getDeclaredField("_docked").apply { isAccessible = true }
        @Suppress("UNCHECKED_CAST")
        (docked.get(TripDockStore) as kotlinx.coroutines.flow.MutableStateFlow<TripDockStore.Docked?>).value = null
        TripDockStore::class.java.getDeclaredField("restored").apply { isAccessible = true }.setBoolean(TripDockStore, false)
    }

    /**
     * (S6a review) The re-watch on restart (`TripDockStore.restore`): a watched dock kept on the phone comes back docked
     * and watched (the watch request set); one whose first ride has gone is forgotten, nothing docked or watched.
     */
    @Test fun restoreWatchesTheKeptDockAgain() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION)
        val place = SavedPlace("School", 51.5, 5.5)
        try {
            val now = Iso.now()
            val soon = trip(ride("R", now + 1200))
            assertTrue(TripDockStore.dock(ctx, soon, "School", place = place))
            relaunch()
            assertNull(TripDockStore.docked.value)
            assertNull(WaitStore.request.value)
            TripDockStore.restore(ctx)
            val back = TripDockStore.docked.value
            assertNotNull("docked again after the restart", back)
            assertEquals(TripKeys.of(soon), TripKeys.of(back!!.trip))
            assertFalse(back.planned)
            val r = WaitStore.request.value
            assertNotNull("and watched again", r)
            assertEquals(TripKeys.of(soon), TripKeys.of(r!!.ways.first()))

            val gone = trip(ride("G", now - 3600))
            assertTrue(TripDockStore.dock(ctx, gone, "School", place = place))
            assertNotNull(TripDockStore.saved(ctx))
            relaunch()
            TripDockStore.restore(ctx)
            assertNull("a departed trip is not docked again", TripDockStore.docked.value)
            assertNull("nor watched", WaitStore.request.value)
            assertNull("and forgotten", TripDockStore.saved(ctx))
        } finally {
            TripDockStore.clear(ctx, stopWatching = false)
        }
    }

    /**
     * (travel S6a, carried over from S5) A watched dock is kept on the phone (a restart docks and watches it again,
     * `TripDockStore.restore`), until its watching ends (`RideService.stopWatch` -> `watchEnded`): then it is let go, so
     * a restart never watches again what had stopped. A planned one stays through an ended watch.
     */
    @Test fun watchedDockKeptUntilEnded() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION)
        val place = SavedPlace("School", 51.5, 5.5)
        try {
            val now = Iso.now()
            val soon = trip(ride("W", now + 1200))
            assertTrue(TripDockStore.dock(ctx, soon, "School", place = place))
            val kept = TripDockStore.saved(ctx)
            assertNotNull("a watched dock is kept", kept)
            assertFalse(kept!!.planned)
            assertEquals(TripKeys.of(soon), TripKeys.of(kept.trip))
            TripDockStore.watchEnded(ctx)
            assertNull("its watching ended: let go", TripDockStore.saved(ctx))

            val far = trip(ride("P", now + 5 * 3600))
            assertTrue(TripDockStore.plan(ctx, far, "School", place))
            assertEquals(true, TripDockStore.saved(ctx)?.planned)
            TripDockStore.watchEnded(ctx)
            assertEquals("one for later stays", true, TripDockStore.saved(ctx)?.planned)
        } finally {
            TripDockStore.clear(ctx, stopWatching = false)
        }
    }
}
