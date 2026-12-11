package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint

/**
 * (0.21.3, iOS 0.54.3 `WayOn`) Field, 2 December, f925c2b0: the 170 docked (9722), you on the 170 before it (9723), at
 * bus speed and fitting it look after look, and three times "not started: no way on from it": the planner, asked from
 * its next stop, didn't give a way that rides 9723. And 4 December, the 157 the same. When the planner has nothing, the
 * bus you're on is still a way on when it is the line of a planned leg going that leg's way, or it calls at a planned
 * exit stop or near where you're going, or it gets you a good deal nearer there. Where to get off: the stop of ITS
 * trip with the shortest walk to the planned exit (the destination on the last leg), `RideStops.nearest`. Refused
 * only when it can't get you nearer at all. Only this "way on"; PickRules, VehicleMatch and the thresholds that find
 * you on board stay as they are. Plain values, tested against docs/way-on-vectors.json (iOS checks the same).
 */
object WayOn {
    /**
     * (travel S1u, U7) The wake distances once a better stop or way on is taken ("Do this", or by itself, U3): the legs so
     * far keep theirs (`kept`, up to `index`), each new ride gets the one your settings give its kind (`WakeRules.wakeKm`),
     * as at the trip's start and in a switched change. Before, a new train ride took the current leg's distance (a bus's
     * on a bus leg) and a new bus ride the default, whatever the settings said (change-19).
     */
    fun takenKms(kept: List<Double>, index: Int, isTrain: List<Boolean>, busKm: Double, trainKm: Double): List<Double> =
        kept.subList(0, minOf(index + 1, kept.size)) + isTrain.map { WakeRules.wakeKm(it, busKm, trainKm) }

    /** A stop of its trip this near a planned exit (or where you're going) calls there. */
    const val NEAR_STOP = 500.0
    /** Toward a place: its stop ahead nearest that place is this much nearer it than you are now. */
    const val CLOSER_BY = 500.0

    /** A leg of a planned way: its line and kind, and where you get off it. */
    data class Leg(val line: String, val isTrain: Boolean, val to: GeoPoint?)

    enum class Kind(val raw: String) { SAME_LINE("same line"), PLANNED_EXIT("planned exit"), DESTINATION("destination"), TOWARD("toward") }

    /** On it from `from` (a call index), off at `exit`; `leg` of way `way` it rides (-1: none), and whether the legs after it stay. */
    data class Pick(val kind: Kind, val way: Int, val leg: Int, val from: Int, val exit: Int, val keepsRest: Boolean)

    /** The call nearest to you: the stop you're at or have just passed (the exit is one after it). -1: no calls. */
    fun from(calls: List<RideStops.Call>, here: GeoPoint): Int = calls.indices.minByOrNull { Geo.metres(calls[it].point, here) } ?: -1

    private fun ahead(calls: List<RideStops.Call>, from: Int) = (from + 1 until calls.size).filter { calls[it].arrival != null }

    private fun nearestAhead(calls: List<RideStops.Call>, from: Int, p: GeoPoint): Double =
        ahead(calls, from).minOfOrNull { Geo.metres(calls[it].point, p) } ?: Double.MAX_VALUE

    /** It calls within `NEAR_STOP` of `p` after `from`. */
    fun serves(calls: List<RideStops.Call>, from: Int, p: GeoPoint): Boolean = nearestAhead(calls, from, p) <= NEAR_STOP

    /** Its stops ahead get you `CLOSER_BY` nearer `p` than you are. */
    fun toward(calls: List<RideStops.Call>, from: Int, here: GeoPoint, p: GeoPoint): Boolean =
        nearestAhead(calls, from, p) <= Geo.metres(here, p) - CLOSER_BY

    /**
     * The way on, from the bus or train `line` (`isTrain`) with its trip's `calls`, you at `here`, going to `dest`;
     * `ways`: the planned ways (each its legs). In this order: a planned leg's own line going its way, a planned exit
     * it calls at, where you're going, nearer where you're going. Null: it can't get you there.
     */
    fun pick(ways: List<List<Leg>>, line: String, isTrain: Boolean, calls: List<RideStops.Call>, here: GeoPoint, dest: GeoPoint,
             speed: Double): Pick? {
        val f = from(calls, here)
        if (f < 0 || ahead(calls, f).isEmpty()) return null
        fun onLeg(kind: Kind, w: Int, k: Int): Pick? {
            val legs = ways[w]
            val to = legs[k].to ?: return null
            val last = k == legs.size - 1
            if (!last) {
                val i = RideStops.nearest(calls, f, -1, to, speed)
                if (i != null && Geo.metres(calls[i].point, to) <= NEAR_STOP) return Pick(kind, w, k, f, i, true)
            }
            val i = RideStops.nearest(calls, f, -1, dest, speed) ?: return null
            return Pick(kind, w, k, f, i, last)
        }
        for ((w, legs) in ways.withIndex()) for ((k, leg) in legs.withIndex()) {
            val to = leg.to ?: continue
            if (leg.isTrain == isTrain && WaitStart.sameLine(leg.line, line) && (serves(calls, f, to) || toward(calls, f, here, to)))
                onLeg(Kind.SAME_LINE, w, k)?.let { return it }
        }
        for ((w, legs) in ways.withIndex()) for ((k, leg) in legs.withIndex()) {
            val to = leg.to ?: continue
            if (serves(calls, f, to)) onLeg(Kind.PLANNED_EXIT, w, k)?.let { return it }
        }
        val kind = when {
            serves(calls, f, dest) -> Kind.DESTINATION
            toward(calls, f, here, dest) -> Kind.TOWARD
            else -> return null
        }
        val i = RideStops.nearest(calls, f, -1, dest, speed) ?: return null
        return Pick(kind, -1, -1, f, i, false)
    }

    /** "same line as the planned 170, off at Eindhoven, Centraal Station" */
    fun logWords(p: Pick, plannedLine: String?, exitName: String): String = when (p.kind) {
        Kind.SAME_LINE -> "same line as the planned ${plannedLine ?: "?"}"
        Kind.PLANNED_EXIT -> "it calls at a planned stop"
        Kind.DESTINATION -> "it calls near where you're going"
        Kind.TOWARD -> "it gets you nearer where you're going"
    } + ", off at $exitName"
}
