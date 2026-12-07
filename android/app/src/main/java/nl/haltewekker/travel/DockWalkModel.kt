package nl.haltewekker.travel

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import kotlin.math.max

/**
 * (0.21.11, iOS 0.54.9 `DockWalkModel`) The dock's walker as a view model. Field, 7 Dec: the walker didn't move. The
 * dock read the phone's last fix only on its 15 s clock, so a new position didn't redraw it. Every fix the dock hears (a
 * passive listener: no position of its own is asked for, the GPS stays `GPSPolicy`'s) goes to `seen`, which publishes it
 * once it says something new; the dock collects `fix` and redraws, and the walker glides to its new place. It also keeps
 * where the walk started, per trip (`DockLine.walkStart`), so every dock and every way into it agree. Plain values:
 * tested in `DockWalkModelTest`.
 */
class DockWalkModel {
    /** A position: where, and when (seconds since 1970). */
    data class Fix(val point: GeoPoint, val time: Double)

    private val _fix = MutableStateFlow<Fix?>(null)
    val fix: StateFlow<Fix?> = _fix
    private val starts = mutableMapOf<String, Double>()

    /** A fix heard. Published (the dock redraws) when it is newer and has moved, or is a good while newer. */
    fun seen(f: Fix) {
        val old = _fix.value
        if (old == null) { _fix.value = f; return }
        if (f.time <= old.time) return
        if (Geo.metres(old.point, f.point) >= MOVED || f.time - old.time >= NEWER) _fix.value = f
    }

    /** Where the walker is for a trip whose first ride leaves `departure` from `stop` (null: not known), leaving `leave`. */
    fun walk(trip: String, stop: GeoPoint?, now: Double, leave: Double, departure: Double): DockLine.Walk {
        val f = _fix.value
        val metres = if (stop != null && f != null) Geo.metres(f.point, stop) else null
        val age = if (stop != null && f != null) max(0.0, now - f.time) else null
        val fresh = if ((age ?: Double.POSITIVE_INFINITY) <= DockLine.FRESH_FIX) metres else null
        val timeWalked = if (now < leave) 0.0 else DockLine.walked(now, leave, departure)
        val start = DockLine.walkStart(starts[trip], fresh, timeWalked)
        if (start != null && starts[trip] != start) { if (starts.size > 8) starts.clear(); starts[trip] = start }
        return DockLine.walk(now, leave, departure, start, metres, age)
    }

    /** A fresh fix within `DockLine.AT_STOP_METRES` of `stop` (for `BoardAsk`'s "at its stop"). */
    fun near(stop: GeoPoint?, now: Double): Boolean {
        val f = _fix.value ?: return false
        if (stop == null || now - f.time > DockLine.FRESH_FIX) return false
        return Geo.metres(f.point, stop) <= DockLine.AT_STOP_METRES
    }

    companion object {
        /** A new fix counts once it is this far from the last one… */
        const val MOVED = 3.0
        /** …or this much newer (a fix that stays put keeps the walk "fresh"). */
        const val NEWER = 20.0
        val shared = DockWalkModel()
    }
}
