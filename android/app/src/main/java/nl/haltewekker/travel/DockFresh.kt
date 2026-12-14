package nl.haltewekker.travel

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * (night fix, dock-4) The docked first ride, kept up to date after you docked it. The dock kept the time it had when you
 * took it: a 306 docked at 18:40 "18:59 (+1)" that became +6 read "Your 18:59 has left · next 19:29" at 19:00 while it
 * still came at 19:04, and a bus cancelled after you docked was counted down to. Now its own trip is asked again about
 * once a minute while it's close ([asks]), and its time at your stop goes by the freshest source ([live]): that answer's
 * live time, else OVapi's trip updates, else the one it had when docked. Cancelled there: it's gone now ([departure]),
 * and the dock says so ([cancelledWords]) with the next one. Plain values (tested; docs/dock-fresh-vectors.json).
 */
object DockFresh {
    /** s: its trip asked again this often. */
    const val EVERY = 60.0
    /** s: from this long before it leaves (the dock's "watching" window, `TripDock.WATCH_WINDOW` and some). */
    const val ASK_BEFORE = 20 * 60.0
    /** s: a stop of its trip counts as yours with a planned departure this close to the docked one's. */
    const val SAME_TIME = 60.0
    /** m: …and this close to where the docked ride leaves. */
    const val SAME_PLACE = 400.0

    /** One stop of its trip, as the fresh answer has it. */
    data class Stop(val stopId: String, val point: GeoPoint, val departure: Double?, val scheduled: Double?, val cancelled: Boolean)

    /** What the fresh answer says of your stop: its departure there, live or not, and whether it's cancelled there. */
    data class Seen(val departure: Double?, val live: Boolean, val cancelled: Boolean)

    /**
     * (travel S1a) What `RideService` last heard of one watched way (`WaitStore.live`, keyed by `WatchedRide.key`): its own
     * trip's answer ([Seen], asked at `seenAt`) and OVapi's trip updates (`fed`, asked at `fedAt`). The service asks while
     * it watches, also with the phone locked; the dock only reads it. (travel S8b, dock-5) For a train, NS's board too
     * (`ns`, with its own fetch time, `DockBoard`) and the live platform it gave (`nsPlatform`).
     */
    data class Live(val seen: Seen? = null, val seenAt: Double? = null, val fed: Double? = null, val fedAt: Double? = null,
                    val ns: nl.haltewekker.travelcore.NsBoard? = null, val nsPlatform: String? = null)

    /** Ask its trip again: from [ASK_BEFORE] before it leaves until the grace after it (`DueLeft`) has run out. */
    fun asks(departure: Double, scheduled: Double, now: Double): Boolean =
        min(departure, scheduled) - now <= ASK_BEFORE && now - max(departure, scheduled) <= DueLeft.GRACE + DueLeft.PASS_GRACE

    /** Your stop among its stops: the same stop id, else the one with the docked planned departure nearest where it
     *  leaves. Null: not found. */
    fun at(stops: List<Stop>, stopId: String, scheduled: Double, from: GeoPoint?): Int? {
        if (stopId.isNotEmpty()) stops.indexOfFirst { it.stopId == stopId }.takeIf { it >= 0 }?.let { return it }
        val p = from ?: return null
        return stops.indices.filter { k -> stops[k].scheduled?.let { abs(it - scheduled) <= SAME_TIME } == true && Geo.metres(stops[k].point, p) <= SAME_PLACE }
            .minByOrNull { Geo.metres(stops[it].point, p) }
    }

    /** The live departure to go by: the fresh answer's live time, else OVapi's ([fed]), else the docked one's live time. */
    fun live(seen: Seen?, fed: Double?, docked: Double?): Double? = seen?.takeIf { it.live }?.departure ?: fed ?: docked

    /** The departure the dock's state goes by: a cancelled one is gone now. */
    fun departure(departure: Double, cancelled: Boolean, now: Double): Double =
        if (cancelled) min(departure, now - TripDock.GONE_AFTER - 1) else departure

    /** The dock's words for a cancelled one: "Your 18:59 is cancelled · next 19:29". */
    fun cancelledWords(departed: String, next: String?): String =
        if (next != null) "Your $departed is cancelled · next $next" else "Your $departed is cancelled"
}
