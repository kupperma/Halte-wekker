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
    /** (review fix) m from the leg's first stop (beyond the fix's accuracy) within which the first leg never ends: you may
     *  be waiting there for a later one. */
    const val AT_STOP = 200.0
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
     * and [giveUp] from its departure (live, else planned). (Review fix) Never within [AT_STOP] of the leg's first stop
     * (`fromStop`, less the fix's accuracy; null: not known, so never): standing there, you may be waiting for a later one
     * (an hourly line, a missed bus), and only the trip running sees it and wakes you on it.
     */
    fun notBoarded(departure: Double, standingSince: Double?, fromStart: Double?, fromStop: Double?, listed: List<Double>, now: Double): Boolean {
        val m = fromStart?.takeIf { it.isFinite() } ?: return false
        if (m > NEAR_START) return false
        val stop = fromStop?.takeIf { it.isFinite() } ?: return false
        if (stop <= AT_STOP) return false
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

    /** Which rule looks at the leg now (the host's part of docs/power-wave2-vectors.json `tripEnd`). */
    enum class Where { CHANGE, FIRST, ALARM }

    /**
     * (Review fix) A leg after the trip's first one (`firstLeg`: the leg the trip started on), asleep with no vehicle: at a
     * change ([giveUp]), whatever the change walk learned since you got there (it clears `changeArrived` once you reach
     * the next stop); the first leg asleep with no vehicle: [notBoarded]; awake (the alarm rang and you stopped it):
     * [afterAlarm]. A vehicle found for the leg: none (null).
     */
    fun where(index: Int, firstLeg: Int, vehicleFound: Boolean, asleep: Boolean, awake: Boolean): Where? = when {
        vehicleFound -> null
        asleep && index > firstLeg -> Where.CHANGE
        asleep && index == firstLeg -> Where.FIRST
        awake -> Where.ALARM
        else -> null
    }

    /**
     * What the host knows on a fresh good fix (2 minutes, better than 150 m): `legStart` when this leg began (at a change,
     * when you got there), `departure` the leg's (the later of live and planned), `standingSince` the change anchor,
     * `listed` the departures listed for the leg at its stop, `toStart` m to where the trip began, `toFirstStop` m to the
     * leg's first stop, `accuracy` the fix's, and for [afterAlarm] the leg's stop, the wake distance and the leg's road.
     */
    data class Look(
        val index: Int, val firstLeg: Int, val vehicleFound: Boolean, val asleep: Boolean, val awake: Boolean,
        val legStart: Double, val departure: Double, val standingSince: Double?, val listed: List<Double>,
        val toStart: Double?, val toFirstStop: Double?, val accuracy: Double,
        val metresToStop: Double?, val wakeMetres: Double?, val offRoad: Double?, val now: Double,
    )

    /** The trip ends now, and why (the field log's words); null: it goes on. */
    fun decide(l: Look): String? = when (where(l.index, l.firstLeg, l.vehicleFound, l.asleep, l.awake)) {
        Where.CHANGE -> WHY_CHANGE.takeIf { giveUp(l.legStart, l.departure, l.standingSince, l.listed, l.now) }
        Where.FIRST -> {
            val fromStart = listOfNotNull(l.toStart, l.toFirstStop).minOrNull()
            val fromStop = l.toFirstStop?.let { maxOf(0.0, it - maxOf(0.0, l.accuracy)) }
            WHY_FIRST.takeIf { notBoarded(l.departure, l.standingSince, fromStart, fromStop, l.listed, l.now) }
        }
        // where the trip began only: the leg's first stop is on its road
        Where.ALARM -> WHY_ALARM.takeIf { afterAlarm(true, l.standingSince?.let { l.now - it }, l.metresToStop, l.wakeMetres, l.offRoad, l.toStart) }
        null -> null
    }

    /** The field log's reasons (`FieldFormat.rideEnd`). */
    const val WHY_CHANGE = "no ride an hour after the change"
    const val WHY_FIRST = "not on board an hour after it left"
    const val WHY_ALARM = "the alarm rang, and you stood still 20 minutes away from the ride"
}
