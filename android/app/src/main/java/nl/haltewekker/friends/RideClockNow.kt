package nl.haltewekker.friends

import android.content.Context
import android.os.PowerManager
import nl.haltewekker.App
import nl.haltewekker.ride.Phase
import nl.haltewekker.ride.RideState

/**
 * (0.23.2, power P3 2.9, D2) The host's read of `RideClock`: the screen on (`PowerManager.isInteractive`; not known: on),
 * and near the stop by `RideClock.near` with the GPS wake distance (`WakeRule.gpsWakeMetres`: by time, its reach) and the
 * leg's arrival. No ride or no leg: near (as before). Only Friends, the song and the ride notification's times read it.
 */
object RideClockNow {
    fun screenOn(c: Context): Boolean =
        try { c.getSystemService(PowerManager::class.java)?.isInteractive ?: true } catch (_: Exception) { true }

    fun near(c: Context, s: RideState?, now: Double): Boolean {
        if (s == null) return true
        val leg = s.leg ?: return true
        val wake = try {
            nl.haltewekker.ride.WakeRule.gpsWakeMetres(s.wakeMetres,
                nl.haltewekker.ride.WakeBookStore.effective((c.applicationContext as App).store.settings.value.wake), leg.isTrain)
        } catch (_: Exception) { s.wakeMetres }
        return RideClock.near(s.distance, wake, s.legArrival?.let { it - now }, s.phase != Phase.SLEEPING)
    }
}
