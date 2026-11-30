package nl.haltewekker.logs

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.Request
import okhttp3.Response
import java.io.File
import java.io.IOException

/**
 * (iOS 0.20.7 `BatteryLog.shared`, `BatteryMeter`) The app's battery and data log on this phone (`no_backup/
 * batterylog.json`): every request of the app's HTTP clients (`listener`: the bytes really read and written, headers
 * included, and whether over a mobile network), GPS on a ride (best or rough, ride or change), the ride notification's
 * updates, matcher checks, the CPU time of the process, time in front and (while a ride runs) behind, and the battery
 * level around each ride. Written at most every 30 s. No places, no coordinates.
 */
object BatteryLogStore {
    @Volatile private var ctx: Context? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var flushing = false
    @Volatile private var mobileAt = 0.0
    @Volatile private var mobileNow = false
    @Volatile var front = false
        private set

    private fun now() = System.currentTimeMillis() / 1000.0

    val log: BatteryLog by lazy {
        val f = ctx?.let { File(it.noBackupFilesDir, "batterylog.json") }
        BatteryLog({ try { f?.takeIf { it.exists() }?.readText() } catch (_: Exception) { null } },
            { t -> try { f?.let { file -> val tmp = File(file.path + ".tmp"); tmp.writeText(t); tmp.renameTo(file) } } catch (_: Exception) {} })
            .also { it.cpuReader = { android.os.Process.getElapsedCpuTime() / 1000.0 } }
    }

    fun init(c: Context) {
        if (ctx != null) return
        ctx = c.applicationContext
        log.cpu(android.os.Process.getElapsedCpuTime() / 1000.0, now())
    }

    private fun changed() {
        if (flushing || ctx == null) return
        flushing = true
        scope.launch { try { delay(30_000); log.flush(now()) } finally { flushing = false } }
    }

    fun flush() { if (ctx != null) scope.launch { log.flush(now()) } }

    // MARK: the hooks

    fun gps(channel: String, mode: GPSMode?, reason: GPSReason?) { if (ctx == null) return; log.gps(channel, mode, reason, now()); changed() }

    /** The app's screen in front, or gone (counted behind only while a ride runs). */
    fun scene(foreground: Boolean, riding: Boolean) {
        if (ctx == null) return
        front = foreground
        log.scene(if (foreground) true else if (riding) false else null, now())
        changed()
    }

    /** A ride runs (or not) with the screen away: counted behind (or not at all). */
    fun riding(on: Boolean) { if (ctx == null || front) return; log.scene(if (on) false else null, now()); changed() }

    fun check() { if (ctx == null) return; log.check(now()); changed() }

    fun update() { if (ctx == null) return; log.activityUpdate(now()); changed() }

    /** The battery now (0…1, or −1) and whether it's unplugged; counted. */
    fun sample(): Pair<Double, Boolean> {
        val c = ctx ?: return -1.0 to true
        val i: Intent? = try { c.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) } catch (_: Exception) { null }
        val level = i?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = i?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val plugged = (i?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
        val l = if (level >= 0 && scale > 0) level.toDouble() / scale else -1.0
        log.battery(l, !plugged, now())
        changed()
        return l to !plugged
    }

    @Volatile private var rideKey: Double? = null
    @Volatile private var rideLegs = 1

    /** A ride began (`key`: its start; the same ride again, after the service came back, isn't a new one). */
    fun rideStart(key: Double, legs: Int) {
        if (ctx == null) return
        rideLegs = legs
        if (rideKey == key) return
        rideKey = key
        val (l, u) = sample()
        log.rideStart(now(), l, u)
        riding(true)
        changed()
    }

    /** The ride ended: its cost in the field log. */
    fun rideEnd() {
        if (ctx == null || rideKey == null) return
        rideKey = null
        val (l, u) = sample()
        log.rideEnd(now(), l, u, rideLegs)?.let { FieldLog.ride(BatteryReport.fieldLine(it)) }
        riding(false)
        flush()
    }

    private fun mobile(): Boolean {
        val c = ctx ?: return false
        val n = now()
        if (n - mobileAt < 10) return mobileNow
        mobileAt = n
        mobileNow = try {
            val cm = c.getSystemService(ConnectivityManager::class.java)
            cm?.getNetworkCapabilities(cm.activeNetwork)?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true
        } catch (_: Exception) { false }
        return mobileNow
    }

    /** For each HTTP client of the app: one request counted when it ends, with its bytes. */
    val listener: EventListener.Factory = EventListener.Factory { call -> Counter(call.request()) }

    private class Counter(private val req: Request) : EventListener() {
        private var sent = 0L
        private var got = 0L
        private var headers = 0L
        private var done = false

        override fun requestHeadersEnd(call: Call, request: Request) { headers += request.headers.byteCount() + request.url.toString().length + 16 }
        override fun requestBodyEnd(call: Call, byteCount: Long) { sent += byteCount }
        override fun responseHeadersEnd(call: Call, response: Response) { headers += response.headers.byteCount() + 16 }
        override fun responseBodyEnd(call: Call, byteCount: Long) { got += byteCount }
        override fun callEnd(call: Call) = count()
        override fun callFailed(call: Call, ioe: IOException) = count()

        private fun count() {
            if (done || ctx == null) return
            done = true
            val kind = CostKind.of(req.url.encodedPath, req.url.host)
            val m = mobile()
            val t = now()
            log.request(kind, got.toInt(), t, m)
            if (headers > 0) log.wire(kind, (headers + sent + got).toInt(), m, t)
            changed()
        }
    }
}
