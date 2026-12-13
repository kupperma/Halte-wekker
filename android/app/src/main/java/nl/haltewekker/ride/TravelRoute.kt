package nl.haltewekker.ride

import nl.haltewekker.travelcore.Effect
import nl.haltewekker.travelcore.Memo

/**
 * (travel S5, SPEC 3.2) Where `TravelHost` sends each of the core's effects: log lines to the field log (their kind as
 * exported today), the Memo to `TravelMemoStore`, a `want` to the dock's own refresh; the rest back to the code that
 * sent the event. Plain values (tested: `TravelHostTest`). The iOS twin is `TravelRoute`.
 */
object TravelRoute {
    data class Out(val logs: List<Effect.Log>, val memo: Memo?, val wants: List<Effect.Want>, val rest: List<Effect>)

    /** The effects of one step, by where they go (in order; the last Memo of the step wins). */
    fun split(fx: List<Effect>): Out {
        val logs = mutableListOf<Effect.Log>()
        val wants = mutableListOf<Effect.Want>()
        val rest = mutableListOf<Effect>()
        var memo: Memo? = null
        for (x in fx) when (x) {
            is Effect.Log -> logs += x
            is Effect.Memo -> memo = x.memo
            is Effect.Want -> wants += x
            else -> rest += x
        }
        return Out(logs, memo, wants, rest)
    }
}
