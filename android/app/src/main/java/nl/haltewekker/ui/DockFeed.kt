package nl.haltewekker.ui

import android.content.Context
import android.location.Location
import nl.haltewekker.App
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Transit
import nl.haltewekker.logs.FieldLog
import nl.haltewekker.ride.TravelHost
import nl.haltewekker.ride.WaitStore
import nl.haltewekker.travel.DockFresh
import nl.haltewekker.travel.DockLooks
import nl.haltewekker.travel.HabitStore
import nl.haltewekker.travel.Habits
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travel.WatchedRide
import nl.haltewekker.travelcore.Dock
import nl.haltewekker.travelcore.DockIn
import nl.haltewekker.travelcore.DockLook
import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.Keys
import nl.haltewekker.travelcore.NearIn
import nl.haltewekker.travelcore.WalkIn

/**
 * (travel S6a, SPEC 3.4, 4.12) What the dock tells the travel core about you and the docked trip: the dock event's look
 * (`DockLook`), sent when the docked trip changes (`TripDockStore`), on each fix the watching hears (`RideService`, at
 * most every [EVERY] s), each watching look and each answer it gets about the docked trip, and the dock's own redraw.
 * No new location, timer or network ask: the fixes are the ones the phone already has (the watching's, the passive
 * provider's, the last known one), and the one ask here is the core's `want` (the docked trip's own trip, through
 * `Transit.trip`'s limiter and cache, as the watching asks it). The screens read what the core makes of it
 * (`frame.dock`, `DockLooks.view`). The iOS twin is `DockFeed.swift`.
 */
object DockFeed {
    /** Fix-driven looks at most this often (a change of the docked trip, a watching look or an answer: at once). */
    const val EVERY = 5.0

    @Volatile private var heard: List<DockLooks.Heard> = emptyList()
    private var sentAt = Double.NEGATIVE_INFINITY

    /** A fix the phone heard (the watching's GPS, the passive provider, the last known one). */
    fun hear(l: Location) =
        hear(DockLooks.Heard(GeoPoint(l.latitude, l.longitude), if (l.hasAccuracy()) l.accuracy.toDouble() else -1.0, l.time / 1000.0))

    @Synchronized fun hear(h: DockLooks.Heard) { heard = DockLooks.keep(heard, h) }

    /** The fixes heard and the phone's newest known one (no location asked), for `Reach.best`. */
    fun known(context: Context): List<DockLooks.Heard> {
        val l = Locator.lastFix(context) ?: return heard
        return DockLooks.keep(heard, DockLooks.Heard(GeoPoint(l.latitude, l.longitude), if (l.hasAccuracy()) l.accuracy.toDouble() else -1.0,
            l.time / 1000.0))
    }

    /** Where you are by the core's one best-fix rule (`Reach.best`); null: no fix good and new enough. */
    fun here(context: Context, now: Double = Iso.now()): GeoPoint? = DockLooks.best(known(context), now)?.p

    /** always | inUse | denied (INV-28: denied is `needsLocation`, never "Stopped watching"). */
    fun permission(c: Context): String = when {
        !Locator.granted(c) -> Dock.DENIED
        nl.haltewekker.ui.screens.Perms.background(c) -> Dock.ALWAYS
        else -> Dock.IN_USE
    }

    /** The look at `now` for the docked trip `d`. */
    fun look(context: Context, d: TripDockStore.Docked, now: Double): DockLook {
        val t = d.trip
        val f = t.first
        val hs = known(context)
        val stop = f.from
        val l = if (f.fromId == "onboard") null else WaitStore.live.value[WatchedRide.key(t)]
        val standing = WaitStore.standing.value != null
        val fast = WaitStore.atVehicleSpeed.value
        // the buses and trains around you as the dock's ask has them (`NearVehicles`, its own train by its number)
        val around = boardAskInput(t, docked = true, riding = false, standing = standing, atStop = false, stopMetres = null, seen = false,
            now = now, fast = fast)
        val book = HabitStore.book.value
        return DockLook(
            fixes = DockLooks.fixes(hs, stop, now), movingToward = DockLooks.toward(hs, stop, now), fast = fast, standing = standing,
            moving = around.moving, near = around.vehicles.map { NearIn(it.tripId, it.line, it.isTrain, it.headsign, it.metres) },
            times = DockLooks.times(t, l), cancelled = DockLooks.cancelled(t, l), seen = null,
            walk = WalkIn(Habits.walkSpeed(book), book.walks.size, HabitStore.pedestrianSpeed() ?: Habits.PLANNER_WALK),
            permission = permission(context), watching = d.planned || WaitStore.request.value != null, leaveAt = t.start,
            canWalk = stop != null && f.walkBefore > 0 && !standing, next = TripDockStore.next(d, now)?.let(TripKeys::trip),
            // (travel S6b, SPEC 4.7, 4.12) the planner's walk, the stop and the ride's name: the core's one leave clock
            // (`leaveAt` over your walk and the best fix's metres) and its notices; none for a trip you're already on
            walkBefore = f.walkBefore.takeIf { f.fromId != "onboard" }, stop = f.fromStop, what = what(f),
        )
    }

    /** (travel S6b) The ride as the dock's notices name it: "bus 5", or the train's own label (as Time to go said it). */
    fun what(f: nl.haltewekker.data.Ride): String =
        if (f.isTrain) nl.haltewekker.data.TransitParse.trainLabel(f.name.ifEmpty { f.line }) else "bus ${f.line}"

    /**
     * One dock event with the look (no answer: `trips` null), while a trip is docked. `force`: at once (the docked trip
     * changed, a watching look, an answer); else at most every [EVERY] s. `context` null: the app's.
     */
    fun send(context: Context? = null, now: Double = Iso.now(), force: Boolean = false) {
        val c = context?.applicationContext ?: TravelHost.appContext ?: return
        val d = TripDockStore.docked.value ?: return
        synchronized(this) {
            if (!force && now >= sentAt && now - sentAt < EVERY) return
            sentAt = now
        }
        val look = TravelHost.guard("dock look") { look(c, d, now) } ?: return
        TravelHost.send(Event.Dock(DockIn(now, null, tz = TravelHost.tz(now), look = look)))
    }

    /**
     * (SPEC 3.4, 4.11) The core's `want(tripAnswer, docked first ride)`: an answer came without the docked trip (a via trip
     * the planner never asks), so its own trip is asked, through `Transit.trip`'s limiter and cache (the watching's own
     * ask, [askTrip]); what it says goes to `WaitStore.live` and the next look. Another ride's want (the docked trip
     * changed since): nothing.
     */
    fun want(context: Context, w: Effect.Want) {
        if (w.what != Keys.WANT_TRIP) return
        val d = TripDockStore.docked.value ?: return
        val first = Keys.norm(TripKeys.trip(d.trip)).rides.firstOrNull() ?: return
        if (Keys.rideKey(first) != w.rideKey || d.trip.first.fromId == "onboard") return
        val app = context.applicationContext as? App ?: return
        app.launch { if (askTrip(d.trip, WatchedRide.key(d.trip)) != null) send(app, force = true) }
    }

    /**
     * One ask about a way's own trip (`Transit.trip`, its limiter and cache): its time at your stop, live or not,
     * cancelled, into `WaitStore.live` (with the `ride fresh ·` line); null: no answer.
     */
    suspend fun askTrip(w: DoorTrip, k: String): DockFresh.Seen? {
        val f = w.first
        val lt = Transit.trip(f.tripId, maxAge = DockFresh.EVERY / 2) ?: return null
        val stops = lt.stops.map { DockFresh.Stop(it.stopId, it.point, it.departure, it.scheduledDeparture, it.cancelled) }
        val at = DockFresh.at(stops, f.fromId, f.scheduledDeparture, f.from) ?: return null
        val st = lt.stops[at]
        val seen = DockFresh.Seen(st.departure, lt.live, st.cancelled)
        val now = Iso.now()
        WaitStore.heard(k) { it.copy(seen = seen, seenAt = now) }
        FieldLog.ride(nl.haltewekker.travelcore.Log.fresh(WatchedRide.label(w), st.departure ?: f.departure, TravelHost.tz(now),
            seen.cancelled, seen.live))
        return seen
    }
}
