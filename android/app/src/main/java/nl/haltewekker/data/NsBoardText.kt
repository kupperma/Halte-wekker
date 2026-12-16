package nl.haltewekker.data

import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * (travel S8b review) NS's departures board of one station through the relay (`/ns/departures`), shared by the dock's
 * board ask (`DockBoard.ask`, a docked train) and the train notices (`TrainNoticeStore.board`): an answer fetched under
 * [KEEP] ago is handed to both with its own fetch time, so the two readers no longer ask NS for the same board twice.
 * A failed fetch is not kept; each reader keeps its own gate.
 */
object NsBoardText {
    /** s: an answer is shared this long. */
    const val KEEP = 55.0

    private val last = ConcurrentHashMap<String, Pair<Double, String>>()
    /** (0.23.1, power P2 and-ui-L7) One ask per station at a time: a second reader waits for the first's answer. */
    private val asking = ConcurrentHashMap<String, Mutex>()

    /** True: an answer fetched at `at` is shared at `now`. */
    fun fresh(at: Double?, now: Double): Boolean = at != null && now >= at && now - at < KEEP

    /** Station `code`'s board text with when it was fetched (never later than that), or null: no answer. */
    suspend fun get(code: String, now: Double): Pair<Double, String>? {
        last[code]?.takeIf { fresh(it.first, now) }?.let { return it }
        if (asking.size > 40) asking.clear()
        return asking.getOrPut(code) { Mutex() }.withLock {
            last[code]?.takeIf { fresh(it.first, now) }?.let { return@withLock it }
            val a = Net.get(nl.haltewekker.friends.FriendRelay.BASE + "/ns/departures", listOf("station" to code))
            if (a.status != 200 || a.body == null) return@withLock null
            if (last.size > 20) last.clear()
            val got = now to a.text
            last[code] = got
            got
        }
    }
}
