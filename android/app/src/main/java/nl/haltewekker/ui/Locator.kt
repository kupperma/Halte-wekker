package nl.haltewekker.ui

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Looper
import androidx.core.content.ContextCompat
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import nl.haltewekker.core.GeoPoint

/**
 * Where you are, for the screens: only while a screen collects it (it stops in the background), from the phone's own
 * location service (GPS and network; no Google Play services needed).
 */
object Locator {
    fun granted(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    fun last(context: Context): GeoPoint? = lastFix(context)?.let { GeoPoint(it.latitude, it.longitude) }

    /** The phone's newest known fix (no new location asked). */
    @SuppressLint("MissingPermission")
    fun lastFix(context: Context): Location? {
        if (!granted(context)) return null
        val lm = context.getSystemService(LocationManager::class.java)
        return listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)
            .mapNotNull { try { lm.getLastKnownLocation(it) } catch (_: Exception) { null } }
            .maxByOrNull { it.time }
    }

    /** (0.21.11) The fixes the phone gets anyway (other requests, the ride's GPS): the passive provider, which never
     *  turns the GPS on by itself. For the dock's walker. */
    @SuppressLint("MissingPermission")
    fun passive(context: Context): Flow<Location> = callbackFlow {
        val lm = context.getSystemService(LocationManager::class.java)
        val l = LocationListener { trySend(it) }
        if (granted(context)) {
            try { lm.requestLocationUpdates(LocationManager.PASSIVE_PROVIDER, 1000L, 0f, l, Looper.getMainLooper()) } catch (_: Exception) {}
        }
        awaitClose { lm.removeUpdates(l) }
    }

    /** (0.23.2, P3) The home's GPS asks fixes 25 m apart: walking, one comes about every 18 s, so the network waits 45 s
     *  without a good one (not the ride's 15 s), else it would be asked again between two of them. */
    const val NET_QUIET = 45.0

    /** Fixes every `ms` (at least 25 m apart), GPS and network. (0.23.2, power P3, and-gps-L5) `netBackup`: the network
     *  only as the GPS's backup, as on a ride (`RideThrift`): on until a GPS fix of 60 m or better, then resting, and on
     *  again [NET_QUIET] s after the last such fix (indoors, with no good GPS fix, it stays on as before). */
    @SuppressLint("MissingPermission")
    fun updates(context: Context, ms: Long = 5000, metres: Float = 25f, netBackup: Boolean = false): Flow<Location> = callbackFlow {
        val lm = context.getSystemService(LocationManager::class.java)
        val l = LocationListener { trySend(it) }
        val net = LocationListener { trySend(it) }
        var netOn = false
        var back: kotlinx.coroutines.Job? = null
        fun netStart() {
            if (netOn) return
            try { if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) { lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, ms, metres, net, Looper.getMainLooper()); netOn = true } } catch (_: Exception) {}
        }
        val gpsL = if (!netBackup) l else LocationListener { loc ->
            trySend(loc)
            if (!nl.haltewekker.ride.RideThrift.goodGps(if (loc.hasAccuracy()) loc.accuracy.toDouble() else -1.0)) return@LocationListener
            if (netOn) { try { lm.removeUpdates(net) } catch (_: Exception) {}; netOn = false }
            // the network again once NET_QUIET s pass without another good fix (one wait, started again by each good fix)
            back?.cancel()
            back = launch { delay((NET_QUIET * 1000).toLong()); netStart() }
        }
        if (granted(context)) {
            try { if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, ms, metres, gpsL, Looper.getMainLooper()) } catch (_: Exception) {}
            netStart()
            // (iOS 0.20.7) the battery and data log: the home screen's GPS
            nl.haltewekker.logs.BatteryLogStore.gps("home", nl.haltewekker.logs.GPSMode.BEST, nl.haltewekker.logs.GPSReason.HOME)
        }
        awaitClose { back?.cancel(); lm.removeUpdates(gpsL); lm.removeUpdates(l); lm.removeUpdates(net); nl.haltewekker.logs.BatteryLogStore.gps("home", null, null) }
    }
}
