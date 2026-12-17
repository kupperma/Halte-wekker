package nl.haltewekker.ride

import android.content.Context
import android.os.PowerManager
import nl.haltewekker.core.QuietExtras

/**
 * (0.23.2, power P3 2.7, DECISIONS D1) The host's read of `QuietExtras.quiet`: Battery Saver on, and no trip docked (a
 * docked trip, a watch or a watch asked for), starting (the look after leaving a place) or riding. Only the extras on
 * `QuietExtras.What` read it (widgets, Friends, the map's dots); the dock, boarding, the ride, the alarm and the ride
 * notification never do.
 */
object QuietNow {
    /** The look after leaving a place runs (`RideService.startLook`, until it ends). */
    @Volatile var looking = false

    fun saver(c: Context): Boolean =
        try { c.getSystemService(PowerManager::class.java)?.isPowerSaveMode == true } catch (_: Exception) { false }

    fun quiet(c: Context, now: Double = System.currentTimeMillis() / 1000.0): Boolean {
        if (!saver(c)) return false
        val docked = nl.haltewekker.ui.TripDockStore.docked.value != null || nl.haltewekker.widget.DockWidget.read(c, now) != null ||
            WaitStore.watching.value || WaitStore.request.value != null
        return QuietExtras.quiet(saver = true, docked = docked, starting = looking, riding = RideStore.state.value != null)
    }
}
