package nl.haltewekker.ride

/**
 * (0.23.2, power P3 2.2: and-gps-L3, and-gps-L4) A trip nobody is on ends by itself, with a visible "Trip ended" notice.
 * Each rule ends a trip only while you stand still by your own fixes, never near a listed departure, and never while a
 * vehicle is found for the leg (the host's part): nothing is on its way to ring.
 * docs/power-wave2-vectors.json `tripEnd`.
 */
object TripEnd {
    const val GIVE_UP_AFTER = 3600.0
    const val STAND_FOR = 600.0
    const val GRACE_BEFORE = 60.0
    const val GRACE_AFTER = 180.0
    const val NEAR_START = 500.0
    const val ALARM_STAND_FOR = 20 * 60.0
    const val OFF_ROAD_METRES = 1000.0
    const val STOP_ROOM = 2000.0

    /**
     * At a change (iOS `TransferPolicy.giveUp`): stood still since `standingSince` (the change anchor) for 10 minutes, not
     * from a minute before to 3 minutes after one listed for the next leg (you may be sitting on it), and an hour after
     * the later of getting there (`since`) and the first known departure for the next leg (`firstKnown`).
     */
    fun giveUp(since: Double, firstKnown: Double?, standingSince: Double?, listed: List<Double>, now: Double): Boolean {
        val s = standingSince?.takeIf { it.isFinite() } ?: return false
        if (now - s < STAND_FOR) return false
        if (listed.any { now >= it - GRACE_BEFORE && now <= it + GRACE_AFTER }) return false
        val from = maxOf(since, firstKnown?.takeIf { it.isFinite() } ?: since)
        return now - from >= GIVE_UP_AFTER
    }

    /**
     * The first leg never boarded: within 500 m of where the trip began (or the leg's first stop, the nearer: `fromStart`)
     * and [giveUp] from its departure (live, else planned).
     */
    fun notBoarded(departure: Double, standingSince: Double?, fromStart: Double?, listed: List<Double>, now: Double): Boolean {
        val m = fromStart?.takeIf { it.isFinite() } ?: return false
        if (m > NEAR_START) return false
        return giveUp(departure, null, standingSince, listed, now)
    }

    /**
     * The leg's alarm rang and you stopped it (`awake`), you stood still 20 minutes, the leg's stop is more than the wake
     * distance and 2 km away, and you are clearly not on it: more than 1 km from the leg's road (null: not known), or
     * within 500 m of where the trip began. Standing on the leg's road (a train held up) never ends it.
     */
    fun afterAlarm(awake: Boolean, standingFor: Double?, metresToStop: Double?, wakeMetres: Double?, offRoad: Double?, fromStart: Double?): Boolean {
        if (!awake) return false
        val st = standingFor?.takeIf { it.isFinite() } ?: return false
        if (st < ALARM_STAND_FOR) return false
        val m = metresToStop?.takeIf { it.isFinite() } ?: return false
        val w = wakeMetres?.takeIf { it.isFinite() } ?: return false
        if (m <= w + STOP_ROOM) return false
        val off = offRoad?.takeIf { it.isFinite() }?.let { it > OFF_ROAD_METRES } == true
        val home = fromStart?.takeIf { it.isFinite() }?.let { it <= NEAR_START } == true
        return off || home
    }

    /** The field log's reasons (`FieldFormat.rideEnd`). */
    const val WHY_CHANGE = "no ride an hour after the change"
    const val WHY_FIRST = "not on board an hour after it left"
    const val WHY_ALARM = "the alarm rang, and you stood still 20 minutes away from the ride"
}
