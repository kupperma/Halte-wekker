package nl.haltewekker

import android.app.Application
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import nl.haltewekker.auto.ColdStart
import nl.haltewekker.auto.Regions
import nl.haltewekker.profile.School
import nl.haltewekker.profile.SchoolCatalog
import nl.haltewekker.profile.Store
import nl.haltewekker.profile.TestSetup
import nl.haltewekker.ride.Notifications
import nl.haltewekker.ride.RideStore
import nl.haltewekker.school.SchoolAlarm
import nl.haltewekker.work.Works

class App : Application() {
    lateinit var store: Store
        private set

    /** Work that outlives a screen (planning the school week after a setting changed). */
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    fun launch(block: suspend () -> Unit): Job = scope.launch { try { block() } catch (_: Exception) {} }

    /** The bundled schools (read once, when first needed). */
    val schools: List<School> by lazy {
        SchoolCatalog.decode(try { assets.open("Schools.json").bufferedReader().use { it.readText() } } catch (_: Exception) { null })
    }

    override fun onCreate() {
        super.onCreate()
        store = Store(this)
        // (0.21.4) a school's short name in a search is written out too ("KW1C Veghel"); the list is read when first searched
        nl.haltewekker.data.Transit.schoolAliases = { schools.map { listOf(it.name, it.short) + it.aliases } }
        nl.haltewekker.data.Transit.homeSpot = { store.profile.value.home?.point }
        nl.haltewekker.logs.BatteryLogStore.init(this)    // (iOS 0.20.7) the battery and data log
        TestSetup.atLaunch(this)           // a test of the setup that never went live: your own setup back first
        Notifications.channels(this)
        RideStore.load(this)
        SchoolAlarm.load(this)
        // (0.23.3, power wave P4, PLAN 3.2) a light start: the background work once per phone start, app version, day and
        // change of what it depends on; the home circles kept when nothing can be missing (`ColdStart`), else set again
        // as before. A restart, an update and every settings change set both again whatever this says (`BootReceiver`)
        setUpOnce("works", Works.inputs(this)) { Works.update(this) }
        val circles = Regions.atStart(this)
        Notifications.sweep(this)
        // (0.10.1) the check-out reminder is off unless turned on again: none left from before
        if (!store.settings.value.checkOut) Notifications.cancelTag(this, "checkout", Notifications.NEWS_ID + 1)
        // A3: Friends (what's on this phone; the relay only at the app's checks)
        nl.haltewekker.friends.FriendStore.init(this)
        nl.haltewekker.friends.FriendTravelShare.attach(this)
        setUpOnce("friends", nl.haltewekker.friends.FriendWork.inputs()) { nl.haltewekker.friends.FriendWork.update(this) }
        // A4: the live link (works without a friends account) and "Share ride logs" (off unless turned on)
        nl.haltewekker.logs.FieldLog.init(this)
        // (travel S5, SPEC 3.8) the travel core's Memo back, before any other event to it (a relaunch keeps the docked trip)
        nl.haltewekker.ride.TravelHost.restore(this)
        nl.haltewekker.friends.LiveLinkStore.attach(this)
        nl.haltewekker.logs.LogShareStore.attach(this)
        // (listening now) the switches for sharing what you listen to (off unless turned on)
        nl.haltewekker.friends.MusicShareStore.load(this)
        logCircles(circles.first, circles.second)          // (power P4 3.2) the field log is read by now
    }

    /** (0.23.3, power P4 3.2) What a start keeps: the background work's keys and the circles' last field log line. */
    private val cold by lazy { getSharedPreferences("coldstart", MODE_PRIVATE) }

    /** (0.23.3, power P4 3.2) [setUp] at this start only when its key changed (`ColdStart.workKey`: the phone's start,
     *  the app's version, [inputs], the day); no boot count: every start, as before. Never throws. */
    private fun setUpOnce(name: String, inputs: String, setUp: () -> Boolean) {
        try {
            val boot = try { android.provider.Settings.Global.getInt(contentResolver, android.provider.Settings.Global.BOOT_COUNT, -1) } catch (_: Exception) { -1 }
            val key = ColdStart.workKey(boot, BuildConfig.VERSION_CODE, inputs, java.time.LocalDate.now().toString())
            if (!ColdStart.workDue(cold.getString("work.$name", null), key)) return
            if (setUp() && key != null) cold.edit().putString("work.$name", key).apply()
        } catch (_: Exception) {}
    }

    /** (0.23.3, power P4 3.2) The field log's line for this start's circles (kept or set again, how many; no places),
     *  the same line at most once a day (`ColdStart.logNow`). */
    private fun logCircles(c: ColdStart.Circles, count: Int) {
        try {
            val line = ColdStart.line(c, count)
            val now = System.currentTimeMillis() / 1000.0
            val lastAt = cold.getLong("circles.at", -1L).takeIf { it >= 0 }?.let { it / 1000.0 }
            if (!ColdStart.logNow(line, cold.getString("circles.line", null), lastAt, now)) return
            nl.haltewekker.logs.FieldLog.ride(line)
            cold.edit().putString("circles.line", line).putLong("circles.at", (now * 1000).toLong()).apply()
        } catch (_: Exception) {}
    }
}
