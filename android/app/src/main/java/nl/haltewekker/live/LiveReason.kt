package nl.haltewekker.live

/**
 * (0.21.18, iOS 0.54.16 `LiveReason`) Why the bus or train you wait for has no live position, in a few words on its
 * stop's pin (it said only "No live position"): whether the trip can be in a positions feed at all, whether that feed
 * answers, and whether its run has begun. Plain values, tested in `LiveReasonTest` against docs/live-reason-vectors.json.
 */
enum class LiveReason(val raw: String, val logText: String) {
    OFF("off", "positions off"),
    NOT_GPS("notGPS", "not a gps vehicle"),
    FEED_DOWN("feedDown", "feed down"),
    NOT_STARTED("notStarted", "not started"),
    NO_GPS("noGPS", "no gps");

    data class Input(val on: Boolean, val inFeed: Boolean, val failures: Int, val lastOKAge: Double?, val feedAge: Double?,
                     val firstDeparture: Double?, val now: Double)

    /** The pin's words. */
    fun text(train: Boolean): String = when (this) {
        OFF -> "Live positions off"
        NOT_GPS -> if (train) "Not a GPS train" else "Not a GPS bus"
        FEED_DOWN -> "Live feed down"
        NOT_STARTED -> "Not on the road yet · live once it leaves"
        NO_GPS -> if (train) "No GPS from this train" else "No GPS from this bus"
    }

    companion object {
        /** s: a failing feed counts as down once its last good answer is this old (it's asked every 30 s)… */
        const val DOWN_AFTER = 90.0
        /** …and a feed whose own time is this old is stale. */
        const val STALE_AFTER = 300.0

        /** The reason to show (only asked while it isn't drawn by its own GPS). */
        fun pick(x: Input): LiveReason {
            if (!x.on) return OFF
            if (!x.inFeed) return NOT_GPS
            val failing = x.failures > 0 && (x.lastOKAge?.let { it > DOWN_AFTER } ?: true)
            val stale = x.feedAge?.let { it > STALE_AFTER } ?: false
            if (failing || stale) return FEED_DOWN
            val d = x.firstDeparture
            if (d != null && d > x.now) return NOT_STARTED
            return NO_GPS
        }
    }
}
