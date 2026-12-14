package nl.haltewekker.travel

import nl.haltewekker.data.IRail
import nl.haltewekker.data.NSLiveMerge
import nl.haltewekker.data.Net
import nl.haltewekker.ride.PlatformWatch
import nl.haltewekker.travelcore.NsBoard
import kotlin.math.abs

/**
 * (travel S8b, dock-5, SPEC 4.12) A docked train is asked about on NS's board before you board it: from [BEFORE] before
 * it leaves, at most once a [EVERY], through the relay (`/ns/departures`; in Belgium iRail's `/be/liveboard`). Its row
 * gives NS's live time, which goes to the core's look as an `ns` time with the board's own fetch time (`TC.Feeds.nsMerge`,
 * aged by the core), whether it is cancelled, and the live platform the dock shows. Before this a docked train kept the
 * planner's time and platform until you were on it (`PlatformWatch` runs only while riding).
 */
object DockBoard {
    /** s: asked from this long before it leaves. */
    const val BEFORE = 30 * 60.0
    /** s: at most this often. */
    const val EVERY = 60.0
    /** s: a row with no train number is the train when its planned time is this close. */
    const val SAME_TIME = 60.0

    /** One row of the board: train number, planned and live time, the platform (live, else planned), cancelled. */
    data class Row(val num: String, val planned: Double?, val actual: Double?, val platform: String, val cancelled: Boolean)

    /** What the board said of the docked train: its time for the core, and the platform to show (null: none given). */
    data class Heard(val board: NsBoard, val platform: String?)

    /** Ask now: a train, from [BEFORE] before it leaves until it leaves, and the last ask [EVERY] ago or never. */
    fun due(lastAsk: Double?, isTrain: Boolean, departure: Double, now: Double): Boolean =
        isTrain && departure - now <= BEFORE && now < departure && (lastAsk == null || now - lastAsk >= EVERY)

    /** NS's departures answer as rows (both readers walk the same `payload.departures`, row by row). Null: not one. */
    fun rows(text: String?): List<Row>? {
        val deps = PlatformWatch.parse(text) ?: return null
        val times = NSLiveMerge.parse(text)?.takeIf { it.size == deps.size }
        return deps.mapIndexed { k, d ->
            Row(d.num, d.planned, times?.get(k)?.takeIf { it.num == d.num }?.actual, d.actualTrack.ifEmpty { d.plannedTrack }, d.cancelled)
        }
    }

    /** iRail's liveboard as rows. */
    fun rowsBelgian(text: String?): List<Row>? =
        IRail.departures(text)?.map { Row(it.num, it.planned, it.actual, it.track.ifEmpty { it.plannedTrack }, it.cancelled) }

    /** The docked train on the board: by its number (the one planned nearest its time), else by its planned time. */
    fun match(rows: List<Row>, num: String, scheduled: Double): Row? =
        if (num.isNotEmpty()) rows.filter { it.num == num }.minByOrNull { abs((it.planned ?: scheduled) - scheduled) }
        else rows.firstOrNull { r -> r.planned?.let { abs(it - scheduled) < SAME_TIME } ?: false }

    /** The row as the core's board time, stamped with when the board was fetched (`asOf`), never later. */
    fun heard(r: Row, scheduled: Double, asOf: Double): Heard =
        Heard(NsBoard(planned = r.planned ?: scheduled, actual = r.actual, cancelled = r.cancelled, asOf = asOf),
            r.platform.takeIf { it.isNotEmpty() })

    /** One ask of station `code`'s board for train `num` planned at `scheduled`, at `now`. Null: no answer, or the train
     *  is not on it. (S8b review) NS's board comes through [NsBoardText], shared with the train notices, stamped with when
     *  it was fetched. */
    suspend fun ask(code: String, num: String, scheduled: Double, now: Double): Heard? {
        val be = nl.haltewekker.core.Country.liveboardParams(code)
        var fetchedAt = now
        val rows = if (be != null) {
            val a = Net.get(nl.haltewekker.friends.FriendRelay.BASE + "/be/liveboard", be)
            if (a.status == 200) rowsBelgian(a.text) else null
        } else {
            val (at, text) = nl.haltewekker.data.NsBoardText.get(code, now) ?: return null
            fetchedAt = at
            rows(text)
        } ?: return null
        return match(rows, num, scheduled)?.let { heard(it, scheduled, fetchedAt) }
    }
}
