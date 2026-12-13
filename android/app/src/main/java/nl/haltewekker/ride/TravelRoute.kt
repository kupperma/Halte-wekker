package nl.haltewekker.ride

import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Memo

/**
 * (travel S5, SPEC 3.2) Where `TravelHost` sends each of the core's effects: log lines to the field log (their kind as
 * exported today), the Memo to `TravelMemoStore`, a `want` to the dock's own refresh; the rest back to the code that
 * sent the event. Plain values (tested: `TravelHostTest`). The iOS twin is `TravelRoute`.
 * (travel S6b, SPEC 4.12, dock-16) The dock's notices (Time to go, cancelled, has left, too late, late, early, on time
 * again: ids `dock.…`) go to `RideService.tell`, whichever event brought them: the core marks them told as it emits
 * them, so the step that emits one is the one that must post it. Another notice (the way on's) goes back as before.
 */
object TravelRoute {
    data class Out(val logs: List<Effect.Log>, val memo: Memo?, val wants: List<Effect.Want>, val rest: List<Effect>,
                   val notices: List<Effect.Notice> = emptyList())

    /** (S6b) The dock's notice ids (`Dock.notices`: `dock.timeToGo|<RideKey>`, `dock.late|<RideKey>|<d>`, …). */
    fun dockNotice(n: Effect.Notice): Boolean = n.id.startsWith("dock.")

    /** The effects of one step, by where they go (in order; the last Memo of the step wins). */
    fun split(fx: List<Effect>): Out {
        val logs = mutableListOf<Effect.Log>()
        val wants = mutableListOf<Effect.Want>()
        val rest = mutableListOf<Effect>()
        val notices = mutableListOf<Effect.Notice>()
        var memo: Memo? = null
        for (x in fx) when (x) {
            is Effect.Log -> logs += x
            is Effect.Memo -> memo = x.memo
            is Effect.Want -> wants += x
            is Effect.Notice -> if (dockNotice(x)) notices += x else rest += x
            else -> rest += x
        }
        return Out(logs, memo, wants, rest, notices)
    }
}
