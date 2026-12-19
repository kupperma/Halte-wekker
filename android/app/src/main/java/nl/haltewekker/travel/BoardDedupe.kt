package nl.haltewekker.travel

import nl.haltewekker.core.StopRail
import nl.haltewekker.data.LineLabel

/**
 * (Improve wave 1, B16; iOS `BoardDedupe`) A German board lists some trains twice: the same RE comes from the VBB feed
 * and from DELFI, with the train number written "3739" and "003739". Shown once: a DELFI row goes when a row of another
 * German feed has the same German station (`StopRail.germanStation`, both known), the same line, the same planned time
 * and the same train number (as a number, both known); the row with live times stays, and with both or neither live the
 * other feed's row stays. A field missing, a Dutch or Belgian row: always shown. Display only: never in parsing, the
 * change list, the matchers or Plan. Pure; docs/improve1-vectors.json `boardDedupe`.
 *
 * (review) A row of your own trip (`prefer`: the planned ride's trip id, and the other ways' first rides where the screen
 * offers them) is never the one dropped: its twin goes instead, live or not, so "Your trip" stays marked and a tap finds
 * its way. Both twins yours: both shown.
 */
object BoardDedupe {
    data class Row(val tripId: String, val stationId: String, val line: String, val scheduled: Double, val tripShort: String?, val realTime: Boolean)

    private const val DELFI = "de-DELFI"

    private fun number(s: String?): Long? = s?.trim()?.takeIf { it.isNotEmpty() && it.length <= 12 && it.all { c -> c in '0'..'9' } }?.toLongOrNull()

    private fun same(a: Row, b: Row): Boolean {
        val sa = StopRail.germanStation(a.stationId) ?: return false
        val sb = StopRail.germanStation(b.stationId) ?: return false
        if (sa != sb) return false
        val la = a.line.trim().lowercase(); val lb = b.line.trim().lowercase()
        if (la.isEmpty() || la != lb) return false
        if (!a.scheduled.isFinite() || a.scheduled != b.scheduled) return false
        val na = number(a.tripShort) ?: return false
        return na == number(b.tripShort)
    }

    /** The rows to show, as their indices in `rows`, in order; a row whose trip is in `prefer` is never dropped. */
    fun keep(rows: List<Row>, prefer: Set<String> = emptySet()): List<Int> {
        val gone = BooleanArray(rows.size)
        for ((i, d) in rows.withIndex()) {
            if (gone[i] || LineLabel.feed(d.tripId) != DELFI) continue
            val j = rows.indices.firstOrNull { j ->
                val o = rows[j]
                val f = LineLabel.feed(o.tripId)
                j != i && !gone[j] && f != null && f.startsWith("de-") && f != DELFI && same(d, o)
            } ?: continue
            val mine = d.tripId in prefer; val twinMine = rows[j].tripId in prefer
            when {
                mine && twinMine -> continue
                mine -> gone[j] = true
                twinMine -> gone[i] = true
                d.realTime && !rows[j].realTime -> gone[j] = true
                else -> gone[i] = true
            }
        }
        return rows.indices.filter { !gone[it] }
    }

    /** A stop board's departures as listed on screen (its rows' own stop ids are the stops asked); `prefer` as in [keep]. */
    fun departures(list: List<nl.haltewekker.data.BoardDeparture>, prefer: Set<String> = emptySet()): List<nl.haltewekker.data.BoardDeparture> =
        shown(list, prefer) { Row(it.tripId, it.stopId, it.line, it.scheduled, it.num.ifEmpty { null }, it.live) }

    /** The items to show, deduplicated by [keep] through `row` (null: never dropped); `prefer` as in [keep]. */
    fun <T> shown(items: List<T>, prefer: Set<String> = emptySet(), row: (T) -> Row?): List<T> {
        val rows = items.map(row)
        if (rows.none { it != null && LineLabel.feed(it.tripId) == DELFI }) return items
        val idx = rows.withIndex().filter { it.value != null }
        val kept = keep(idx.map { it.value!! }, prefer).map { idx[it].index }.toSet()
        return items.filterIndexed { i, _ -> rows[i] == null || i in kept }
    }
}
