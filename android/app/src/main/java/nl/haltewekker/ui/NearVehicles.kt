package nl.haltewekker.ui

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import nl.haltewekker.travel.BoardAsk

/**
 * (0.19.8, iOS 0.52.3 `DockNearby`) The buses and trains the home map has around you just now, how far each is from you
 * and its next stop, and whether your phone moves like a bus or train: what the dock's "On the 306 now?" and its short
 * list read (`BoardAsk`), and the map's card. Only what the home map already has; nothing is fetched for it.
 */
object NearVehicles {
    data class Seen(val vehicles: List<BoardAsk.Vehicle>, val nextStops: Map<String, String>, val moving: Boolean, val at: Double)

    /** s: older than this, it says nothing (the map went off screen). */
    const val FRESH = 90.0

    private val _seen = MutableStateFlow<Seen?>(null)
    val seen: StateFlow<Seen?> = _seen

    fun set(s: Seen) { _seen.value = s }

    /** Fresh at `now`, else null. */
    fun fresh(now: Double): Seen? = _seen.value?.takeIf { now - it.at <= FRESH }
}
