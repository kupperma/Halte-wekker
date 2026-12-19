package nl.haltewekker.ride

/**
 * (improve wave 1, A3; iOS `NextLegNudge`) An underground change (the U-Bahn to the U-Bahn in Germany): no GPS, so
 * nothing tells the app you got off and on again, and the next leg never starts by itself. It does not start it by time
 * either (that would be a new write of the trip's leg, Berlin D16). Instead it asks once, with a notification whose
 * "Start next leg" action does exactly what ending the leg by hand does (`RideService.legDone`).
 *
 * Only at a plainly German change stop with a next leg; only after the leg's alarm rang and was stopped ("awake"), or the
 * leg ended ("transfer", iOS only); never while a by-time ring of the leg is still to come (`ringPending`); 2 minutes
 * after the later of the leg's arrival (the one its rings use) and the next ride's departure, with no fix better than
 * 100 m for 2 minutes; once per leg. A stale tap (another leg, another trip, the ring still to come) does nothing.
 * Dutch and Belgian changes: as before. Pure; both apps check docs/improve1-vectors.json `nextLegNudge`, `nextLegAct`,
 * `nextLegSince` and `nextLegWords`.
 */
object NextLegNudge {
    /** How long after the next ride should have left, and how long without a good fix, before it asks. */
    const val WAIT = 120.0
    const val NO_FIX = 120.0
    const val AWAKE = "awake"
    const val TRANSFER = "transfer"
    const val OTHER = "other"

    private fun waiting(state: String) = state == AWAKE || state == TRANSFER

    /** It asks now. */
    fun due(german: Boolean, hasNext: Boolean, state: String, since: Double?, lastFix: Double?, now: Double, told: Boolean, ringPending: Boolean): Boolean {
        if (!german || !hasNext || told || ringPending || !waiting(state)) return false
        val s = since?.takeIf { it.isFinite() } ?: return false
        if (now - s < WAIT) return false
        val f = lastFix?.takeIf { it.isFinite() } ?: return true
        return now - f >= NO_FIX
    }

    /**
     * From when it waits: awake, the leg's arrival (the one its backup and time ring use); in transfer, when the leg
     * ended; then the later of that and the next ride's departure (live, else planned) when known. Null: not waiting.
     */
    fun since(state: String, arrival: Double?, ended: Double?, nextDeparture: Double?): Double? {
        val base = when (state) {
            AWAKE -> arrival
            TRANSFER -> ended
            else -> null
        }?.takeIf { it.isFinite() } ?: return null
        val d = nextDeparture?.takeIf { it.isFinite() } ?: return base
        return maxOf(base, d)
    }

    /** The notification's action does something: the same leg of the same trip, still waiting, a next leg, no ring to come. */
    fun acts(nudgeLeg: Int, nudgeTrip: Double, currentLeg: Int, currentTrip: Double, state: String, hasNext: Boolean, ringPending: Boolean): Boolean =
        nudgeLeg == currentLeg && nudgeTrip.isFinite() && currentTrip.isFinite() && kotlin.math.abs(nudgeTrip - currentTrip) < 1.0 &&
            waiting(state) && hasNext && !ringPending

    data class Words(val title: String, val body: String, val action: String)

    /** The notification's words: a plain question, what to do, and the action that says what it does. */
    fun words(line: String): Words {
        val l = line.trim()
        val ride = if (l.isEmpty()) "the next ride" else "the $l"
        return Words("On your next ride?", "No GPS here. Once you're on $ride, tap Start next leg.", ACTION)
    }

    const val ACTION = "Start next leg"
    /** The `legDone` reason (the field log; never the wake learning, which runs at Stop alarm on Android). */
    const val WHY = "next leg from the notification"
}
