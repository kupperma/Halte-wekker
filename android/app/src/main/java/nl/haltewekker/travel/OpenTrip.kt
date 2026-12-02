package nl.haltewekker.travel

/**
 * (0.15.0, iOS 0.48.0 `OpenTrip`, overhaul 3.2) Fastest trip is the trip dock, open: a sheet over the tabs (the dock and
 * the tab bar stay under it), no longer a page of its own; Plan is only for planning. Closing it (a swipe down, its
 * chevron, back) puts the trip back in the dock, still watched; once you're there it closes. × in the dock clears the
 * trip with Undo for a few seconds. docs/open-trip-vectors.json. Nothing here decides the watching, GPS or the alarm.
 */
object OpenTrip {
    enum class Shown(val key: String) { NONE("none"), DOCK("dock"), SHEET("sheet"), FULL("full") }

    data class Input(val newLook: Boolean, val open: Boolean, val docked: Boolean, val idle: Boolean, val firstRun: Boolean)

    fun shown(i: Input): Shown = when {
        !i.open || !i.idle || i.firstRun -> Shown.NONE
        !i.newLook -> Shown.FULL
        i.docked -> Shown.DOCK
        else -> Shown.SHEET
    }

    enum class Close(val key: String) { DOCK("dock"), CLOSE("close") }

    /** (0.16.0, iOS 0.49.0) `browsing`: opened from the home's "Stops around you" to look, nothing taken: it closes. */
    fun onClose(arrived: Boolean, browsing: Boolean = false): Close = if (arrived || browsing) Close.CLOSE else Close.DOCK

    /** A sheet the root puts up and the sheets already up that keep the dock: those close first (never a sheet over a sheet). */
    enum class Step(val key: String) { NONE("none"), CLOSE_OTHERS("closeOthers"), SHOW("show"), HIDE("hide") }

    fun step(wanted: Boolean, shown: Boolean, others: Int): Step = when {
        !wanted -> if (shown) Step.HIDE else Step.NONE
        shown -> Step.NONE
        others > 0 -> Step.CLOSE_OTHERS
        else -> Step.SHOW
    }

    /** "Fastest way to Breda", "Fastest way home", "For your 09:00 class", "The one you chose · to Eindhoven". */
    fun heading(dest: String, home: Boolean, chosen: Boolean, label: String?): String {
        val to = if (home) "home" else "to $dest"
        if (chosen) return "The one you chose · " + (label?.let { "for $it" } ?: to)
        if (label != null) return "For $label"
        return "Fastest way $to"
    }

    /** × in the dock offers Undo while there is still a trip to watch (not once you're there, never for a ride). */
    fun undoOnClear(s: TripDock.State): Boolean = when (s) {
        TripDock.State.PICKED, TripDock.State.WATCHING, TripDock.State.LEAVE_SOON, TripDock.State.AT_STOP,
        TripDock.State.BOARDING, TripDock.State.GONE -> true
        TripDock.State.EMPTY, TripDock.State.ENDED, TripDock.State.RIDING, TripDock.State.CHANGE -> false
    }

    const val UNDO_SECONDS = 5.0

    fun clearedWords(time: String?): String = if (time.isNullOrEmpty()) "Trip cleared" else "$time trip cleared"

    fun checkedWords(time: String): String = "Checked at $time. Swipe this down and it keeps watching, in the dock."
}
