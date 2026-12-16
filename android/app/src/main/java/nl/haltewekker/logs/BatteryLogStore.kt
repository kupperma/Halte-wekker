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
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.Request
import okhttp3.Response
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/**
 * (iOS 0.20.7 `BatteryLog.shared`, `BatteryMeter`) The app's battery and data log on this phone (`no_backup/
 * batterylog.json`): every request of the app's HTTP clients (`listener`: the bytes really read and written, headers
 * included, and whether over a mobile network), GPS on a ride (best or rough, ride or change), the ride notification's
 * updates, matcher checks, the CPU time of the process, time in front and (while a ride runs) behind, and the battery
 * level around each ride. Written at most every 30 s. No places, no coordinates.
 *
 * (0.23.0, power P1 "measure first") Also each watch's cost (before a trip, the look after leaving a place), the
 * background wakes by reason, the app's starts and how often the home circles were set, the ride notification's updates
 * by cause, the charge counter around each ride, the phone's own meters (`OsMeters`), the app version, and the day line
 * of each finished day in the field log. Only counts: nothing here changes how often GPS, requests, timers, widgets or
 * the ride notification run, and every hook is safe to call from anywhere (a failure counts nothing).
 */
object BatteryLogStore {
    @Volatile private var ctx: Context? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var flushing = false
    @Volatile private var mobileAt = 0.0
    @Volatile private var mobileNow = false
    @Volatile var front = false
        private set
    /** (0.23.0) The ride, watch and meter bookkeeping, one at a time and in order, off the main thread (the phone's meters can be slow). */
    private val exec = Executors.newSingleThreadExecutor { r -> Thread(r, "batterylog").apply { isDaemon = true } }
    private val serial = exec.asCoroutineDispatcher()
    /** (0.23.0) The watch on now (`PowerReport.watchKinds`), as the hooks said. */
    @Volatile private var watchKind: String? = null
    /** (0.23.0) The day the phone's meters were last read. */
    @Volatile private var osDay: String? = null

    private fun now() = System.currentTimeMillis() / 1000.0

    /** (0.23.0) The app version each day, ride and watch is counted with ("0.23.0 (111)"). */
    val version = "${nl.haltewekker.BuildConfig.VERSION_NAME} (${nl.haltewekker.BuildConfig.VERSION_CODE})"

    val log: BatteryLog by lazy {
        val f = ctx?.let { File(it.noBackupFilesDir, "batterylog.json") }
        BatteryLog({ try { f?.takeIf { it.exists() }?.readText() } catch (_: Exception) { null } },
            { t -> try { f?.let { file -> val tmp = File(file.path + ".tmp"); tmp.writeText(t); tmp.renameTo(file) } } catch (_: Exception) {} },
            app = version)
            .also { it.cpuReader = { android.os.Process.getElapsedCpuTime() / 1000.0 } }
    }

    fun init(c: Context) {
        if (ctx != null) return
        ctx = c.applicationContext
        log.cpu(android.os.Process.getElapsedCpuTime() / 1000.0, now())
        // (0.23.0) the start counted off this thread; the phone's meters and the day lines only at the first flush,
        // 30 s on (not while an alarm that started the app begins to ring)
        val t = now()
        later { log.start(t) }
        changed()
    }

    /** `body` on the bookkeeping thread, in order; a failure counts nothing. */
    private fun later(body: () -> Unit) { scope.launch(serial) { try { body() } catch (_: Throwable) {} } }

    /**
     * Something changed: written 30 s on with the app on screen, 2 minutes on with it away (`LogWrite.wait`; (0.23.1,
     * power P2 measure-L11) was 30 s either way); a ride's or a watch's end, a worker's end and going behind the screen
     * write at once. A write with nothing new writes nothing (`BatteryLog.flush`).
     */
    private fun changed() {
        if (flushing || ctx == null) return
        flushing = true
        scope.launch {
            try {
                // (review fix) the planned write asks the shared rule (`LogWrite.due`, not urgent); an event it holds (a
                // write just before) is tried again when due
                var wait: Double? = LogWrite.wait(front)
                while (wait != null) {
                    delay((wait * 1000).toLong())
                    wait = withContext(serial) { try { daily() } catch (_: Throwable) {}; log.flush(now(), front, urgent = false) }
                }
            } finally {
                flushing = false
                if (log.dirty) changed()            // an event between the write and here: planned again
            }
        }
    }

    fun flush() { if (ctx != null) later { daily(); log.flush(now()) } }

    /**
     * (0.23.0) Written now (a worker's end: its process may go soon after): after what the bookkeeping thread has queued
     * (the wake counted at the worker's start), back once written or after 3 s. Not on the main thread.
     */
    fun flushNow() {
        if (ctx == null) return
        try { exec.submit { try { log.flush(now()) } catch (_: Throwable) {} }.get(3, java.util.concurrent.TimeUnit.SECONDS) } catch (_: Throwable) {}
    }

    /**
     * (0.23.0, power P1 M5 M7) Once a day (and once in each run of the app): the phone's meters read (what's new since
     * the reading before goes to the day that ended when that reading was then: `BatteryLog.os`), and then the day lines
     * of the finished days into the field log (once it's read from the phone), written to the phone before the log marks
     * them written.
     */
    private fun daily() {
        val c = ctx ?: return
        val t = now()
        val today = log.dayKey(t)
        if (osDay != today) {
            meters(c, t)
            osDay = today
        }
        if (!FieldLog.ready) return
        val longRides = try { (c as nl.haltewekker.App).store.settings.value.roughGPSOnLongRides } catch (_: Throwable) { return }
        val due = log.dayLinesPending(t, longRides)
        if (due.lines.isEmpty()) return
        for (line in due.lines) FieldLog.ride(line)
        FieldLog.flushNow()
        due.through?.let { log.dayLinesKept(it) }
    }

    /** (0.23.0) The phone's own meters now, counted to the day of `at` (and the ride on). On the bookkeeping thread only. */
    private fun meters(c: Context, at: Double) {
        val m = OsMeters.read(c)
        if (m.isNotEmpty()) log.os(m, at)
    }

    /** (0.23.0) The phone's meters read now (the Battery & data page opens), then back. */
    suspend fun meters() {
        val c = ctx ?: return
        try { withContext(serial) { try { meters(c, now()) } catch (_: Throwable) {} } } catch (_: Throwable) {}
    }

    /** (0.23.0) The battery's charge counter now (µAh; null when the phone doesn't say). */
    private fun charge(c: Context): Int? = try {
        c.getSystemService(BatteryManager::class.java)?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER)?.takeIf { it > 0 && it != Int.MIN_VALUE }
    } catch (_: Throwable) { null }

    // MARK: the hooks

    fun gps(channel: String, mode: GPSMode?, reason: GPSReason?) { if (ctx == null) return; log.gps(channel, mode, reason, now()); changed() }

    /** A ride, a watch or a look runs: the app really runs behind the screen then (`BehindRule`). */
    private val running: Boolean get() = rideKey != null || watchKind != null

    /** The app's screen in front, or gone (counted behind only while a ride, a watch or a look runs: `BehindRule`). */
    fun scene(foreground: Boolean, riding: Boolean) {
        if (ctx == null) return
        front = foreground
        log.scene(BehindRule.scene(foreground, riding || running), now())
        later { sample() }              // (0.23.0) a battery reading at each, for the drop outside rides
        // (0.23.1, power P2) going behind the screen: written at once (the app may not run long), then 2 minutes apart
        if (!foreground) later { log.flush(now()) }
        changed()
    }

    /** A ride, a watch or a look began or ended with the screen away: counted behind (or not at all). */
    private fun restate() { if (ctx == null || front) return; log.scene(BehindRule.scene(false, running), now()); changed() }

    fun check() { if (ctx == null) return; log.check(now()); changed() }

    /** The ride notification went; `cause`: why (`PowerReport.updateCauses`). */
    fun update(cause: String? = null) { if (ctx == null) return; log.activityUpdate(now(), cause); changed() }

    /**
     * (0.23.0, power P1 M4) The app woke behind the screen for `reason` (`PowerReport.wakeReasons`; one while it's on
     * screen isn't counted; (0.23.1) nor one while a ride, a watch or a look keeps the app running: `WakeCount`). `soon`: written soon (a wake whose process may not stay long). On the calling thread only
     * the time and whether the screen is on are taken (an alarm's receiver: its ring starts right after); the count, the
     * battery reading and the write on the bookkeeping thread. Never throws.
     */
    fun wake(reason: String, soon: Boolean = false) {
        try {
            if (ctx == null) return
            val t = now()
            val f = front
            val r = running                 // (0.23.1, power P2) a ride, a watch or a look on: nothing woke the app (`WakeCount`)
            later { log.wake(reason, f, t, r); sample(); if (soon) log.flush(now()) }
        } catch (_: Throwable) {}
    }

    /** (0.23.0, power P1 M8) The home circles were set again: `n` of them (none: not counted). */
    fun circles(n: Int) { try { if (ctx == null) return; val t = now(); later { log.circles(n, t); changed() } } catch (_: Throwable) {} }

    /** (0.23.0, power P1 M8) A home circle told of leaving or reaching it (on screen or not). */
    fun circleFired() { try { if (ctx == null) return; val t = now(); later { log.circleFired(t); changed() } } catch (_: Throwable) {} }

    /**
     * (0.23.0, power P1 M2) A watch began: `kind` (`PowerReport.watchKinds`). Its cost goes into the field log when it
     * ends (a watch on ends first, there).
     */
    fun watchStart(kind: String) {
        try {
            if (ctx == null) return
            watchKind = kind
            val t = now()
            restate()
            later { val (l, u) = sample(); log.watchStart(kind, t, l, u)?.let { FieldLog.ride(PowerReport.watchLine(it)) } }
        } catch (_: Throwable) {}
    }

    /** (0.23.0) The watch of `kind` ended (another one on goes on): its cost in the field log. */
    fun watchEnd(kind: String) {
        try {
            if (ctx == null) return
            if (watchKind == kind) watchKind = null
            val t = now()
            restate()
            later { val (l, u) = sample(); log.watchEnd(t, l, u, kind)?.let { FieldLog.ride(PowerReport.watchLine(it)) }; log.flush(now()) }
        } catch (_: Throwable) {}
    }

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

    /**
     * A ride began (`key`: its start; the same ride again, after the service came back, isn't a new one). (0.23.0) A
     * watch on ends there (its cost in the field log); the phone's meters and the charge counter are read at its start.
     */
    fun rideStart(key: Double, legs: Int) {
        val c = ctx ?: return
        rideLegs = legs
        if (rideKey == key) return
        rideKey = key
        watchKind = null
        val t = now()
        restate()
        later {
            meters(c, t)                // what the phone's meters counted up to here isn't the ride's
            val (l, u) = sample()
            log.rideStart(t, l, u, charge(c))?.let { FieldLog.ride(PowerReport.watchLine(it)) }
        }
        changed()
    }

    /** The ride ended: its cost in the field log (with the phone's meters and the charge counter since its start). */
    fun rideEnd() {
        val c = ctx ?: return
        if (rideKey == null) return
        rideKey = null
        val t = now()
        val legs = rideLegs
        restate()
        later {
            meters(c, t)
            val (l, u) = sample()
            log.rideEnd(t, l, u, legs, charge(c))?.let { FieldLog.ride(BatteryReport.fieldLine(it)) }
            log.flush(now())
        }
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

    /** (0.23.0) For a client whose requests are all one kind (the calendar links: any address), counted as `kind`. */
    fun listenerFor(kind: CostKind): EventListener.Factory = EventListener.Factory { call -> Counter(call.request(), kind) }

    private class Counter(private val req: Request, private val fixed: CostKind? = null) : EventListener() {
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
            val kind = fixed ?: CostKind.of(req.url.encodedPath, req.url.host)
            val m = mobile()
            val t = now()
            log.request(kind, got.toInt(), t, m)
            if (headers > 0) log.wire(kind, (headers + sent + got).toInt(), m, t)
            changed()
        }
    }
}
