package nl.haltewekker.ride

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip

/**
 * (0.10.3, iOS 0.42.4 "the look belongs to the watching, not to a screen") Fastest trip's watching, as plain state:
 * it starts when Fastest trip has a way to watch, and from then on the look at what you get on runs in `RideService`
 * (a foreground service with location, started while the app is in front) whatever is on screen: the cards, the stops
 * around you, the walk, another screen, the home screen of the phone, the phone locked. It stops when you go back from
 * Fastest trip, a trip starts (by itself or "I'm on it"), you're there, or after 3 hours. (travel S1a, dock-6) When the
 * trip you waited for has gone is the travel core's call (`travelcore/Watch.kt`, asked by `RideService.watchLook` on
 * every look): the ride docked now has left, nothing holds it, 20 minutes after its own departure, and you didn't move.
 * It went by the departure it watched first (`watchedFirst`), which never moved, so it stopped while the late or the
 * next bus you waited for still came. Tested in `WaitWatchTest`.
 */
object WaitWatch {
    const val MAX_HOURS = 3.0
    /** s between looks: every 6 s… */
    const val EVERY = 6.0
    /** …for the first 3 minutes at bus speed (and while one is on its way to starting); after that `BACKOFF`. */
    const val QUICK_FOR = 180.0
    /** s: iOS `LookBackoff.steps` (the looks in a row that saw the same best). */
    val BACKOFF = listOf(4.0, 8.0, 15.0, 30.0)
    /** m: you're there (iOS: within 400 m of the destination, a fix better than 200 m). */
    const val THERE = 400.0

    /** What Fastest trip watches: where to, and the ways on screen (the one it watches first). */
    data class Request(val destName: String, val destId: String, val dest: GeoPoint, val ways: List<DoorTrip>) {
        val watched: DoorTrip? get() = ways.firstOrNull()
    }

    data class State(
        val watching: Boolean = false,
        val since: Double = 0.0,
        val openedFrom: GeoPoint? = null,
        val movedMax: Double = 0.0,
        val fastSince: Double? = null,           // at bus speed since (the pace of the looks)
        val sameLooks: Int = 0,                  // looks in a row with the same best (the back-off)
        val sameKey: String? = null,
        val logged: Pair<String, Double>? = null, // the last look's call in the field log, and when
        val wait: WaitStart.State = WaitStart.State(),
    )

    /** It begins (or begins again, for another destination): the state and the log line. */
    fun begin(s: State, now: Double, inFront: Boolean): Pair<State, String> =
        State(watching = true, since = now) to WaitStart.onLine(again = s.watching, inFront = inFront)

    /** It stops, and why: the log line only when it was watching. */
    fun end(s: State, why: String): Pair<State, String?> = State() to (if (s.watching) WaitStart.offLine(why) else null)

    /** A fix (≤ 200 m): how far you've been from where it began. */
    fun moved(s: State, p: GeoPoint, accuracy: Double): State {
        if (accuracy < 0 || accuracy >= 200) return s
        val o = s.openedFrom ?: return s.copy(openedFrom = p)
        return s.copy(movedMax = maxOf(s.movedMax, Geo.metres(o, p)))
    }

    /**
     * It stops by itself (the reason), else null: after [MAX_HOURS], or you're there. Nothing about the screen. (travel
     * S1a) "The trip you waited for has gone" is the travel core's (`TC.step` with the look, `travelcore/Watch.kt`).
     */
    fun autoStop(s: State, here: GeoPoint?, accuracy: Double, dest: GeoPoint?, now: Double): String? {
        if (!s.watching) return null
        if (now - s.since > MAX_HOURS * 3600) return "after ${MAX_HOURS.toInt()} hours"
        if (here != null && dest != null && accuracy >= 0 && accuracy < 200 && Geo.metres(here, dest) < THERE) return "you're there"
        return null
    }

    /** One look's pace: at bus speed since (kept while any step was at speed), and the back-off's count by what it saw. */
    fun paced(s: State, fast: Boolean, moving: WaitStart.Moving, key: String?, now: Double): State {
        val since = if (fast) (s.fastSince ?: now) else if (moving.seconds <= 0) null else s.fastSince
        val same = if (key != null && key == s.sameKey) s.sameLooks + 1 else 1
        return s.copy(fastSince = since, sameLooks = same, sameKey = key)
    }

    /** s to the next look: 6, after 3 minutes at bus speed with nothing on its way to starting 4/8/15/30 (never under 6). */
    fun nextLook(s: State, fast: Boolean, progress: Int, now: Double): Double {
        val early = s.fastSince?.let { now - it < QUICK_FOR } ?: true
        if (!fast || early || progress > 0) return EVERY
        return maxOf(EVERY, BACKOFF[(s.sameLooks - 1).coerceIn(0, BACKOFF.size - 1)])
    }

    /** Where a ride may take you on to: the destination, and of each way the stop its first ride gets you to and where each later ride leaves. */
    fun targets(r: Request): List<GeoPoint> {
        val out = mutableListOf(r.dest)
        for (t in r.ways) {
            // (0.10.17) where its first ride leaves too: a train to the station you'd walk to
            t.first.from?.let { out.add(it) }
            t.first.to?.let { out.add(it) }
            for (ride in t.rides.drop(1)) ride.from?.let { out.add(it) }
        }
        return out
    }

    /** m: a leg whose stop is this near you (450 m and the fix's accuracy, at least 150) would end at once (iOS `RideGuards.startsAtItsStop`). */
    fun atItsStop(metres: Double?, accuracy: Double): Boolean {
        val d = metres ?: return false
        if (!d.isFinite() || d < 0) return false
        val acc = if (accuracy.isFinite() && accuracy > 0) accuracy else 0.0
        return d <= 450 + maxOf(150.0, acc)
    }

    /** The stops around you search only while you're not at bus speed (iOS: the overview closes on the bus). */
    fun nearbySearches(atVehicleSpeed: Boolean): Boolean = !atVehicleSpeed

    /** The way on screen that rides `tripId` (the watched one first). */
    fun wayOn(r: Request?, tripId: String): DoorTrip? = r?.ways?.firstOrNull { it.first.tripId == tripId }

    /** Another line a long way round (more than 30 min later than the watched way) is probably not one you're on. */
    fun longWayRound(watched: DoorTrip?, line: String, end: Double): Boolean {
        val w = watched ?: return false
        return !WaitStart.sameLine(w.first.line, line) && end > w.end + 30 * 60
    }
}

/**
 * (0.10.3) Between Fastest trip and `RideService`: what to watch (the screen puts its ways here and asks the service
 * once), whether it watches, and whether you move at bus speed (the stops around you stop searching then).
 */
object WaitStore {
    private val _request = MutableStateFlow<WaitWatch.Request?>(null)
    val request: StateFlow<WaitWatch.Request?> = _request
    internal val _watching = MutableStateFlow(false)
    val watching: StateFlow<Boolean> = _watching
    internal val _atVehicleSpeed = MutableStateFlow(false)
    val atVehicleSpeed: StateFlow<Boolean> = _atVehicleSpeed
    /**
     * (travel S2b rule 7, dock-11) The vehicle the start gate says you are boarding (E2 or better, at your stop), from the
     * watching's last look; null: none. The dock is BOARDING only on it, never on [atVehicleSpeed] alone.
     */
    internal val _boarding = MutableStateFlow<nl.haltewekker.travelcore.BoardingVehicle?>(null)
    val boarding: StateFlow<nl.haltewekker.travelcore.BoardingVehicle?> = _boarding
    /**
     * (travel S2b, carried over from S2a) The rows of the start gate's open "Which one?" from the watching's last look
     * (rule 4's order); empty: no ask. The dock lists them, and a tap is the gate's `user pick`.
     */
    internal val _asked = MutableStateFlow<List<nl.haltewekker.travel.BoardAsk.Vehicle>>(emptyList())
    val asked: StateFlow<List<nl.haltewekker.travel.BoardAsk.Vehicle>> = _asked

    /**
     * (travel S1a, SPEC 4.4) The ways' live departures as `RideService` last heard them while it watches, also with the
     * phone locked (`WatchedRide.key` → `DockFresh.Live`): its asks moved here from the dock's own loops
     * (`rememberDockDue`), which only read this now. Kept for the request's ways only.
     */
    private val _live = MutableStateFlow<Map<String, nl.haltewekker.travel.DockFresh.Live>>(emptyMap())
    val live: StateFlow<Map<String, nl.haltewekker.travel.DockFresh.Live>> = _live
    internal fun heard(key: String, f: (nl.haltewekker.travel.DockFresh.Live) -> nl.haltewekker.travel.DockFresh.Live) =
        _live.update { it + (key to f(it[key] ?: nl.haltewekker.travel.DockFresh.Live())) }
    internal fun keepLive(keys: Set<String>) { if (!keys.containsAll(_live.value.keys)) _live.update { m -> m.filterKeys { it in keys } } }
    /** It stopped by itself (you're there, the trip has gone, 3 hours, a trip started): not again until Fastest trip opens again. */
    @Volatile private var stoppedFor: String? = null

    /** Fastest trip opened: it may watch again. */
    fun opened() { stoppedFor = null }

    // (0.10.26, iOS 0.43.5) the bus standing at the stop with you (`StandingWith`): asked Yes / No
    internal val _standing = MutableStateFlow<nl.haltewekker.data.DoorTrip?>(null)
    val standing: StateFlow<nl.haltewekker.data.DoorTrip?> = _standing
    @Volatile var declined: Set<String> = emptySet(); private set
    /** No: not that one (not asked again while it watches). */
    fun standingNo() { _standing.value?.let { declined = declined + it.first.tripId }; _standing.value = null }

    // (0.10.26) "Keep looking with the screen off": since when (null: not); the watching's notification keeps it going
    private val _lookingOff = MutableStateFlow<Double?>(null)
    val lookingOff: StateFlow<Double?> = _lookingOff
    fun keepLookingOff() { if (_watching.value || _request.value != null) _lookingOff.value = nl.haltewekker.core.Iso.now() }
    fun stopLookingOff() { _lookingOff.value = null }

    /**
     * (travel S6a, dock-10, INV-28) No location permission: nothing can be watched, and that is said as such. The watch
     * asked for is not started (it was a silent return, so the dock said "Stopped watching" at once); [needsLocation] is
     * set and the dock's look carries `permission: denied`, so the core's dock is `needsLocation` ("Allow location"),
     * never `ended`. Once allowed, the dock's button watches again (`TripDockStore.rewatch`).
     */
    private val _needsLocation = MutableStateFlow(false)
    val needsLocation: StateFlow<Boolean> = _needsLocation

    /** Fastest trip has `r` on screen: watch it (the service starts once; later calls only change what it watches). */
    fun watch(context: Context, r: WaitWatch.Request) {
        if (ContextCompat.checkSelfPermission(context, android.Manifest.permission.ACCESS_FINE_LOCATION) != android.content.pm.PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(context, android.Manifest.permission.ACCESS_COARSE_LOCATION) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            _needsLocation.value = true
            nl.haltewekker.ui.DockFeed.send(context, force = true)
            return
        }
        _needsLocation.value = false
        if (r.destId == stoppedFor) return
        val was = _request.value
        _request.value = r
        if (was != null && was.destId == r.destId && _watching.value) return
        try {
            ContextCompat.startForegroundService(context, Intent(context, RideService::class.java).setAction(RideService.ACTION_WATCH))
        } catch (_: Exception) {}
    }

    /** Back from Fastest trip ("closed"), or the notification's Stop watching. */
    fun stop(context: Context, why: String) {
        val was = _request.value != null || _watching.value
        _request.value = null
        if (!was) return
        try { context.startService(Intent(context, RideService::class.java).setAction(RideService.ACTION_UNWATCH).putExtra(RideService.EXTRA_WHAT, why)) } catch (_: Exception) {}
    }

    /** The service let go of it (a trip started, you're there, …). */
    internal fun ended(stopped: String? = null) {
        if (stopped != null) stoppedFor = stopped
        _request.value = null; _watching.value = false; _atVehicleSpeed.value = false; _boarding.value = null; _asked.value = emptyList()
        _standing.value = null; declined = emptySet(); _lookingOff.value = null
    }
}
