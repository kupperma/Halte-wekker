package nl.haltewekker.ui

import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.ride.TravelHost
import nl.haltewekker.travel.TripKeys
import nl.haltewekker.travelcore.AskPlanIn
import nl.haltewekker.travelcore.DockIn
import nl.haltewekker.travelcore.Event
import nl.haltewekker.travelcore.UserIn

/**
 * (travel S5, SPEC 3.4, plan-18) What Plan tells the travel core: the question (`ask`), each answer with its suggestion
 * (`dock`, source "plan"), a row tapped (`select`) and a chip on the chosen page (`chip`). The core writes the `ride plan ·`
 * lines (the ask, an answer when its count or suggestion changed); a tap and a chip write none. The Take itself is
 * `TripDockStore`'s record. Events only: Plan decides nothing here. (travel S8a) The rows on screen (`judge`, `plan`):
 * the core judges them and keeps the ones you can still take; Plan closed (`close`).
 */
object PlanCore {
    /** A question to the planner: now, leave at `at`, or arrive by `at`. */
    fun ask(at: Double?, arriveBy: Boolean, now: Double = Iso.now()) {
        val a = when { at == null -> AskPlanIn("now"); arriveBy -> AskPlanIn("arrive", at); else -> AskPlanIn("leave", at) }
        TravelHost.send(Event.User(UserIn(now, ask = a, tz = TravelHost.tz(now))))
    }

    /** An answer that came (empty: no trips) and the card's suggestion (`WayWords.suggested`, by id). */
    fun answer(trips: List<DoorTrip>, suggested: String?, now: Double = Iso.now()) {
        val best = trips.indexOfFirst { it.id == suggested }.takeIf { it >= 0 }
        TravelHost.send(Event.Dock(DockIn(now, trips.map(TripKeys::trip), best, source = "plan", tz = TravelHost.tz(now))))
    }

    /** A row tapped (a pick on the Plan page). */
    fun select(t: DoorTrip?, now: Double = Iso.now()) {
        if (t == null) return
        TravelHost.send(Event.User(UserIn(now, select = TripKeys.of(t), tz = TravelHost.tz(now))))
    }

    /**
     * (travel S8a, SPEC 4.14) Plan's rows to the core (`plan`): judged by Reach, the door start and the Arrive-by time
     * (`frame.plan`, which the chart draws); the frame back, its states and kept ids (null: the core is out, SPEC 2.5).
     * `failed`: the ask failed (with no rows: Plan has nothing to show and no "No trips"). (travel S8b) `page`: rows from a
     * later page or the other ways, which never move the main ask's time (`lastMainAsk`).
     */
    fun judge(rows: List<DoorTrip>, at: Double?, arriveBy: Boolean, here: nl.haltewekker.core.GeoPoint?, failed: Boolean = false,
              now: Double = Iso.now(), page: Boolean = false): nl.haltewekker.travelcore.PlanFrame? {
        val walk = nl.haltewekker.travel.DockLooks.walkIn(nl.haltewekker.travel.HabitStore.book.value)
        TravelHost.send(Event.Plan(nl.haltewekker.travel.PlanRows.event(now, at, arriveBy, rows, failed, here, walk, TravelHost.tz(now), page)))
        return TravelHost.frame.value.plan
    }

    /** (travel S8a) A look at the rows on screen at `now` (a re-read: no new answer, the rows judged again). */
    fun reread(at: Double?, arriveBy: Boolean, now: Double = Iso.now()) {
        val walk = nl.haltewekker.travel.DockLooks.walkIn(nl.haltewekker.travel.HabitStore.book.value)
        TravelHost.send(Event.Plan(nl.haltewekker.travelcore.PlanIn(now, nl.haltewekker.travel.PlanRows.mode(at, arriveBy), at, walk = walk, tz = TravelHost.tz(now))))
    }

    /** (travel S8a) Plan closed: the core lets its rows go (they are never kept). */
    fun close(now: Double = Iso.now()) {
        TravelHost.send(Event.Plan(nl.haltewekker.travelcore.PlanIn(now, closed = true)))
    }

    /** A chip on the chosen page: the page only, never the watch (dock-9). */
    fun chip(t: DoorTrip?, now: Double = Iso.now()) {
        if (t == null) return
        TravelHost.send(Event.User(UserIn(now, chip = TripKeys.of(t), tz = TravelHost.tz(now))))
    }
}
