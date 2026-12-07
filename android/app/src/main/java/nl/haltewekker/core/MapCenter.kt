package nl.haltewekker.core

import kotlin.math.floor
import kotlin.math.min

/**
 * (0.21.18, iOS 0.54.16 `MapCenter.swift`) "When UI elements cover the bottom, the 'you' centre moves up": the home map
 * fills the screen, but the search bar and place chips cover its top and the card sheet, the dock and the tab bar its
 * bottom. Follow-me, recenter and framing centre in the part left free between them: the map's padding, from where the
 * overlays are measured. Plain values, tested in `MapCenterTest` against docs/map-center-vectors.json.
 */
object MapCenter {
    /** A little room between an overlay and what's centred (dp, pt on iOS). */
    const val GAP = 8.0
    /** The free part never gets smaller than this share of the map: the insets give way, each by its share. */
    const val MIN_FREE = 0.2

    data class Insets(val top: Double, val bottom: Double) { companion object { val ZERO = Insets(0.0, 0.0) } }

    /** All in the same units, y down: the map's own edges, the lowest edge of what covers the top and the highest of what
     *  covers the bottom (null: nothing there). `gap` in those units. */
    fun insets(mapTop: Double, mapBottom: Double, topCover: Double?, bottomCover: Double?, gap: Double = GAP): Insets {
        val h = mapBottom - mapTop
        if (!(h > 0) || !h.isFinite()) return Insets.ZERO
        var top = 0.0
        if (topCover != null && topCover.isFinite() && topCover > mapTop) top = min(h, topCover - mapTop + gap)
        var bottom = 0.0
        if (bottomCover != null && bottomCover.isFinite() && bottomCover < mapBottom) bottom = min(h, mapBottom - bottomCover + gap)
        val most = h * (1 - MIN_FREE)
        val sum = top + bottom
        if (sum > most && sum > 0) { val k = most / sum; top *= k; bottom *= k }
        return Insets(floor(top + 0.5), floor(bottom + 0.5))
    }
}
