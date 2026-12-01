package nl.haltewekker.ride

import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint

/**
 * (0.10.26, iOS 0.43.5 `StandingWith`) The bus standing at the stop with you: its own fresh fix within 40 m of you, at its
 * stop and not past its departure, for 45 s: "probably the one you're on" (Yes / No). Once it leaves and you move with
 * it, the ride starts at once. While you stand next to a way leaving soon its GPS is fetched every 45 s. From the field
 * log of 1 December ("no candidates · held by standing" for 20 minutes next to the 305). docs/standing-with-vectors.json.
 */
object StandingWith {
    const val NEAR = 40.0
    const val HOLD_FOR = 45.0
    const val FRESH = 90.0
    const val AT_STOP = 80.0
    const val LATE_BY = 120.0
    const val MOVING_NEAR = 80.0
    const val FETCH_EVERY = 45.0
    const val FETCH_AHEAD = 20 * 60.0

    data class Ride(val id: String, val line: String, val departure: Double, val stop: GeoPoint? = null)
    data class Look(val now: Double, val you: GeoPoint, val bus: GeoPoint? = null, val busAt: Double? = null, val moving: Boolean = false)
    data class State(val id: String? = null, val since: Double? = null, val probable: Boolean = false, val declined: Set<String> = emptySet())

    sealed class Call {
        data object None : Call()
        data class Probably(val id: String) : Call()
        data class Start(val id: String) : Call()
        val key: String get() = when (this) { is None -> "none"; is Probably -> "probably"; is Start -> "start" }
    }

    fun fetchDue(departures: List<Double>, now: Double, lastFetch: Double?): Boolean {
        if (departures.none { it >= now - LATE_BY && it - now <= FETCH_AHEAD }) return false
        return lastFetch == null || now - lastFetch >= FETCH_EVERY
    }

    fun step(s: State, r: Ride, l: Look): Pair<State, Call> {
        var st = if (s.id != r.id) State(r.id, null, false, s.declined) else s
        if (r.id in st.declined) return st to Call.None
        val fix = if (l.bus != null && l.busAt != null && l.now - l.busAt <= FRESH) l.bus else null
        if (l.moving) {
            if (st.probable && fix != null && Geo.metres(fix, l.you) <= MOVING_NEAR) return st to Call.Start(r.id)
            return st.copy(since = null) to Call.None
        }
        if (fix == null || Geo.metres(fix, l.you) > NEAR || l.now > r.departure + LATE_BY ||
            (r.stop != null && Geo.metres(fix, r.stop) > AT_STOP)) return st.copy(since = null, probable = false) to Call.None
        val since = st.since ?: l.now
        st = st.copy(since = since)
        if (st.probable || l.now - since >= HOLD_FOR) return st.copy(probable = true) to Call.Probably(r.id)
        return st to Call.None
    }

    fun question(line: String, leaves: String): String = "Looks like you’re on the $line (leaves $leaves)"
}

/** (0.10.26, iOS 0.43.5 `BackgroundLook`) Keep looking with the screen off: until a ride, Stop, the watching's end, or 45 min. */
object BackgroundLook {
    const val LIMIT = 45 * 60.0
    enum class Outcome(val key: String) { KEEP("keep"), RIDE("ride"), STOPPED("stopped"), ENDED("ended"), TIMED_OUT("timedOut") }

    fun outcome(since: Double, now: Double, riding: Boolean, stopTapped: Boolean, watching: Boolean): Outcome = when {
        riding -> Outcome.RIDE
        stopTapped -> Outcome.STOPPED
        !watching -> Outcome.ENDED
        now - since >= LIMIT -> Outcome.TIMED_OUT
        else -> Outcome.KEEP
    }

    fun offers(watching: Boolean, riding: Boolean, looking: Boolean): Boolean = watching && !riding && !looking

    const val BUTTON = "Keep looking with the screen off"
    const val LOOKING = "Looking in the background"
    const val TIMEOUT = "Stopped looking: nothing found"
}
