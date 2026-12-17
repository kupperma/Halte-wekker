package nl.haltewekker.friends

import nl.haltewekker.ride.ActivityCadence

/**
 * (0.23.2, power P3 2.9: miss-L3, and-net-L16, and-ui-L10; iOS ios-net-L5, ios-net-L6, ios-ui-L7, ios-ui-L8; DECISIONS
 * D2) Music, Friends and the lock screen on the ride's clock: with the screen off and far from the stop, a friend's card
 * may be up to 150 s old as your friend sees it, a song up to 30 s late, and the ride notification's times and distance go a little less often
 * (what it says, at once, always). Near the stop ([near]: within the wake distance and 2 km, the last 5 minutes, awake, or
 * not known) nothing slows. Never a wake input. docs/power-wave2-vectors.json `rideClock`.
 */
object RideClock {
    const val NEAR_EXTRA = 2000.0
    const val CADENCE_NEAR = 300.0
    const val TRAVEL_EVERY = 55.0
    /** (Review fix: was 110) So a friend's card, as your friend sees it, stays fresh: [TRAVEL_EVERY_OFF] + [TICK_MOST] +
     *  [FRIENDS_POLL] at most [FRESH_FOR]. */
    const val TRAVEL_EVERY_OFF = 80.0
    const val FRESH_FOR = 150.0
    const val TICK_MOST = 30.0
    /** s: how often a friend's Friends screen reads your card (`FriendsScreen`'s poll). */
    const val FRIENDS_POLL = 30.0
    const val MUSIC_FRONT = 15.0
    const val MUSIC_BEHIND = 30.0
    const val LOCK_FAR_OFF = 180.0

    fun near(metresToStop: Double?, wakeMetres: Double?, secondsToStop: Double?, awake: Boolean): Boolean {
        if (awake) return true
        val s = secondsToStop?.takeIf { it.isFinite() }
        if (s != null && s <= CADENCE_NEAR) return true
        val m = metresToStop?.takeIf { it.isFinite() } ?: return true
        val w = wakeMetres?.takeIf { it.isFinite() } ?: return true
        return m <= w + NEAR_EXTRA
    }

    /** The friends trip put and the friends' trips read: every 55 s with the screen on or near, else 80 s (the Friends
     *  inbox on the ride's tick stays at 55 s: `FriendTravelShare.tick`). */
    fun travelEvery(screenOn: Boolean, near: Boolean): Double = if (screenOn || near) TRAVEL_EVERY else TRAVEL_EVERY_OFF

    /** A Spotify or Last.fm look: every 15 s with the screen on or near, else 30 s. */
    fun musicEvery(screenOn: Boolean, near: Boolean): Double = if (screenOn || near) MUSIC_FRONT else MUSIC_BEHIND

    /** The ride notification's gap for a change: `ActivityCadence.gap` with the screen on, near, or (review fix) in the
     *  notification's own last 5 minutes (`cadenceNear`, which may run ahead of [near]'s inputs: never fewer near the
     *  stop); far with the screen off, the times and the distance every 3 minutes, what it says at once. */
    fun lockGap(c: ActivityCadence.Change, cadenceNear: Boolean, near: Boolean, screenOn: Boolean): Double? {
        if (screenOn || near || cadenceNear) return ActivityCadence.gap(c, cadenceNear)
        return when (c) {
            ActivityCadence.Change.NONE -> null
            ActivityCadence.Change.SAY -> 0.0
            ActivityCadence.Change.MEANINGFUL, ActivityCadence.Change.LOOK -> LOCK_FAR_OFF
        }
    }
}
