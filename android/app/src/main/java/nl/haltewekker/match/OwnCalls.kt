package nl.haltewekker.match

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint

/**
 * (0.21.30, iOS 0.54.28 `OwnCalls.swift`) The bus or train you're on, by its own calls. Field, 9 December 2026, 17:25,
 * going home from Breda: on the Intercity to Zwolle the ride said "Get off at Eindhoven" with the plan's time and stop.
 * When it doesn't call at the leg's stop it says so ("This train doesn't stop at Eindhoven"), the screen goes by its own
 * calls (its next one, its last stop) and the way on is planned from its calls still to come (`picks`, `BetterStop`'s
 * limits): "Get off at 's-Hertogenbosch 17:50 · bus 306 17:58 · home 18:33". When it does call there but isn't the
 * planned ride, the way on from that stop is looked at too. A leg before the current one whose ride hasn't left isn't
 * "done" (`legDone`), and a trip ends where it was going (`reaches`). Pure, against docs/own-calls-vectors.json.
 */
object OwnCalls {
    /** m: a trip's last stop this near where it was going gets you there (the rest is a walk). */
    const val REACH_NEAR = 2000.0
    /** s: a leg whose ride leaves later than this from now isn't done. */
    const val DONE_GRACE = 60.0

    /** Its call at a stop, at any time: within `TrainRules.STAY_NEAR`, or `STAY_NAME_NEAR` with the same station name. -1: none. */
    fun at(p: GeoPoint, name: String, calls: List<TrainRules.Call>, from: Int = 0): Int {
        val key = TrainRules.stationKey(name)
        for (i in maxOf(0, from) until calls.size) {
            val m = Geo.metres(calls[i].p, p)
            if (m <= TrainRules.STAY_NEAR) return i
            if (key.isNotEmpty() && m <= TrainRules.STAY_NAME_NEAR && TrainRules.stationKey(calls[i].name) == key) return i
        }
        return -1
    }

    /** It doesn't stop there: its own calls are known (two at least) and none of them is that stop. */
    fun doesntStop(p: GeoPoint, name: String, calls: List<TrainRules.Call>): Boolean = calls.size >= 2 && at(p, name, calls) < 0

    /** "This train doesn't stop at Eindhoven". */
    fun words(isTrain: Boolean, stop: String): String = "This ${if (isTrain) "train" else "bus"} doesn’t stop at $stop"

    /** "Intercity to Zwolle · doesn't stop at Eindhoven". */
    fun lockHeadline(vehicle: String, headsign: String, stop: String): String {
        val sign = headsign.trim()
        return (if (sign.isEmpty()) vehicle else "$vehicle to $sign") + " · doesn’t stop at $stop"
    }

    /** The leg card's footer instead of the change: "No change at Eindhoven: this train doesn't stop there". */
    fun footer(isTrain: Boolean, stop: String): String = "No change at $stop: this ${if (isTrain) "train" else "bus"} doesn’t stop there"

    /** The first of its calls still to come. -1: none. */
    fun next(calls: List<TrainRules.Call>, now: Double): Int = calls.indexOfFirst { (it.arrival ?: Double.NEGATIVE_INFINITY) > now }

    /**
     * The calls to plan the way on from (`BetterStop.MAX_CANDIDATES` at most, within `BetterStop.HORIZON`). `stop`: its call
     * at the leg's stop (-1: it doesn't call there); `offPlan`: not the planned ride. Calling there: the leg's stop itself
     * first when off the plan, then its later calls nearest `dest`. Not calling there: its calls still to come, nearest first.
     */
    fun picks(calls: List<TrainRules.Call>, stop: Int, offPlan: Boolean, dest: GeoPoint, now: Double): List<Int> {
        if (stop >= 0) {
            val own = if (offPlan && (calls[stop].arrival ?: Double.NEGATIVE_INFINITY) > now) listOf(stop) else emptyList()
            return (own + BetterStop.candidates(calls, stop, dest, now)).take(BetterStop.MAX_CANDIDATES)
        }
        val until = now + BetterStop.HORIZON
        return calls.indices.filter { i -> calls[i].arrival.let { it != null && it > now && it <= until } }
            .sortedWith(compareBy<Int>({ Geo.metres(calls[it].p, dest) }, { it }))
            .take(BetterStop.MAX_CANDIDATES)
    }

    /** "Get off at 's-Hertogenbosch 17:50 · bus 306 17:58 · home 18:33". */
    fun offerText(stop: String, at: String, then: String?, dest: String, destAt: String): String =
        listOfNotNull("Get off at $stop $at", then, "$dest $destAt").joinToString(" · ")

    /** "bus 306 17:58", "Intercity 18:04". */
    fun rideWords(line: String, isTrain: Boolean, at: String): String {
        if (!isTrain) return "bus $line $at"
        val name = when (line) { "IC" -> "Intercity"; "SPR" -> "Sprinter"; else -> line }
        return "$name $at"
    }

    /** "own calls · IC·0517 doesn't stop at Eindhoven · next Tilburg 17:32 · last Zwolle". */
    fun log(vehicle: String, stop: String, next: String?, last: String?): String =
        "own calls · $vehicle doesn’t stop at $stop" + (next?.let { " · next $it" } ?: "") + (last?.let { " · last $it" } ?: "")

    /** (iOS's own two routes) the hub its own calls go to; Android has no fixed routes, kept for the shared vectors. */
    fun hub(current: String, listed: String?, hubs: List<String>, calls: List<String>): String? {
        if (calls.size < 2) return listed ?: current
        val names = calls.map { it.lowercase() }
        fun goes(k: String) = names.any { it.contains(k) }
        if (goes(current)) return current
        if (listed != null && goes(listed)) return listed
        return hubs.firstOrNull { goes(it) }
    }

    /** A leg before the current one is done only once its ride has left (or it has no time). */
    fun legDone(index: Int, current: Int, departure: Double?, now: Double?): Boolean {
        if (index >= current) return false
        if (departure == null || now == null) return true
        return departure <= now + DONE_GRACE
    }

    /** The trip's last stop gets you where it was going (within `REACH_NEAR`); unknown places count as reached. */
    fun reaches(last: GeoPoint?, dest: GeoPoint?): Boolean {
        if (last == null || dest == null) return true
        return Geo.metres(last, dest) <= REACH_NEAR
    }

    /**
     * (travel S7, K16) The way on to offer from the planner's ways (each way's last stop, in its order): the first that
     * [reaches] where you go, else the first; null: no ways (tc-itinerary-vectors.json onwardPlan).
     */
    fun reaching(lasts: List<GeoPoint?>, dest: GeoPoint?): Int? =
        if (lasts.isEmpty()) null else lasts.indexOfFirst { reaches(it, dest) }.takeIf { it >= 0 } ?: 0
}
