package nl.haltewekker.live

/**
 * (0.21.17, iOS 0.54.15) The bus or train the home follows while you wait, and when its positions are fetched for it.
 * Field case 7 Dec 2026: waiting at Veghel Busstation for the 305 of 22:49, OVapi had its fix (trip 404337374, near
 * Uden, 42 s old) but the stop's pin said "No live position": the feed was fetched only by the map's own vehicles (not
 * zoomed out), and the trip in the dock wasn't the one followed. Plain values, tested in `FocusPickTest`.
 */
object FocusPick {
    /** The ride to follow: the docked trip's first ride (watched, not a trip planned for later), else the next trip's
     *  first ride while it leaves within the hour (not cancelled, not gone more than a minute). */
    fun <R> waitingFor(docked: R?, next: R?, departure: (R) -> Double, cancelled: (R) -> Boolean, now: Double): R? {
        if (docked != null && !cancelled(docked) && departure(docked) >= now - 60) return docked
        val f = next ?: return null
        if (cancelled(f) || departure(f) < now - 60 || departure(f) > now + 3600) return null
        return f
    }

    /** Fetch the positions feed for it (at most every 30 s, `LiveFeeds`), whatever the map's zoom: while there's one to
     *  follow, the switch is on and Low Power Mode is off. */
    fun fetchFeed(realPositions: Boolean, hasFocus: Boolean, lowPower: Boolean): Boolean = realPositions && hasFocus && !lowPower
}
