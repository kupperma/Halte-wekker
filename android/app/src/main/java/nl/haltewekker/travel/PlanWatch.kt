package nl.haltewekker.travel

import nl.haltewekker.data.DoorTrip

/**
 * (travel S5, SPEC 4.11 "chips", dock-9, plan-11; INV-22) Which trip Plan's watch and Time to go are about: the core's
 * `watchKey` rule on the phone. A trip docked is the one (the dock's own watching has it: Plan builds no watch request
 * then, so a chip on the chosen page only moves the page, never `WaitStore.watch`); else the row you tapped; else the
 * card's suggestion (`WayWords.suggested`, bestId), never simply the earliest; else the first. Plain values (tested:
 * `PlanWatchTest`). A trip docked as planned for later (more than 3 h ahead, plan-10) is not watched until 20 min before
 * you leave, so it does not count as docked here ([counted]): Plan keeps watching the ways on screen now (you may board
 * one without Take, as before S5) and Time to go is about them, not about tomorrow's trip. (The core's `watchKey` still
 * names the planned trip: it is what the dock will follow; S6a puts the dock's own state on the frame.)
 */
object PlanWatch {
    /** The docked trip as Plan's watch and Time to go count it: a watched one; one planned for later is none. */
    fun counted(docked: DoorTrip?, planned: Boolean): DoorTrip? = if (planned) null else docked

    /** The trip the watch and Time to go are about: the docked one (refreshed by key from `trips`), the tapped row, the suggestion, the first. */
    fun about(trips: List<DoorTrip>, docked: DoorTrip?, tapped: String?, suggested: String?): DoorTrip? {
        if (docked != null) return trips.firstOrNull { TripKeys.same(it, docked) } ?: docked
        return trips.firstOrNull { it.id == tapped } ?: trips.firstOrNull { it.id == suggested } ?: trips.firstOrNull()
    }

    /** Plan's own watch request, first way first: none while a trip is docked (dock-9); else [about] first, then the rest. */
    fun watch(trips: List<DoorTrip>, docked: DoorTrip?, tapped: String?, suggested: String?): List<DoorTrip>? {
        if (docked != null) return null
        val first = about(trips, null, tapped, suggested) ?: return null
        return listOf(first) + trips.filter { it.id != first.id }
    }
}
