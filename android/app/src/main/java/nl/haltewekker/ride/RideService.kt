package nl.haltewekker.ride

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.IBinder
import android.os.Looper
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import nl.haltewekker.App
import nl.haltewekker.friends.RideClock
import nl.haltewekker.auto.AutoRules
import nl.haltewekker.auto.AutoStart
import nl.haltewekker.auto.Regions
import nl.haltewekker.auto.ResumeOffer
import nl.haltewekker.auto.ResumeStore
import nl.haltewekker.auto.TripResume
import nl.haltewekker.data.Transit
import nl.haltewekker.core.Geo
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.logs.FieldFormat
import nl.haltewekker.logs.FieldLog
import nl.haltewekker.match.Fix
import nl.haltewekker.match.OnBoardRules
import nl.haltewekker.match.ChooseGPS
import nl.haltewekker.data.TransitParse
import nl.haltewekker.live.LiveFeeds
import nl.haltewekker.live.LiveNeed
import nl.haltewekker.live.RealPositions
import kotlin.math.abs

/**
 * Runs a ride (iOS `TripManager`, the core of it): a foreground service with location, so GPS keeps coming with the
 * phone locked. It rings before the last stop of each leg (distance-based), says when you're there, goes on to the
 * next leg, finds the vehicle you're on, keeps the arrival time up to date and drives the ongoing notification. A
 * backup alarm by time (AlarmManager, exact and allowed while idle) rings if GPS never gets you within the wake
 * distance. It runs only during a ride: nothing polls otherwise.
 */
class RideService : Service() {
    companion object {
        /**
         * (0.21.31, iOS 0.54.29) The vehicles of rides that ended (trip id → when) and when the last one ended, kept for the
         * process (the service stops itself at the end): Go's watch doesn't start on one again by itself
         * (`WaitStart.ended`), and counts your moving from then (`WaitStart.since`).
         */
        @Volatile private var endedRides: Map<String, Double> = emptyMap()
        @Volatile private var rideEndedAt: Double? = null
        private var kindLogged = 0.0
        const val ACTION_START = "nl.haltewekker.ride.START"
        const val ACTION_STOP_ALARM = "nl.haltewekker.ride.STOP_ALARM"
        const val ACTION_END = "nl.haltewekker.ride.END"
        const val ACTION_BACKUP = "nl.haltewekker.ride.BACKUP"
        const val ACTION_ON_IT = "nl.haltewekker.ride.ON_IT"
        const val ACTION_WAKE = "nl.haltewekker.ride.WAKE"
        const val ACTION_LOOK = "nl.haltewekker.ride.LOOK"
        /** (0.10.3, iOS 0.42.4) Fastest trip watches (`WaitStore.request`): the look at what you get on, whatever is on screen. */
        const val ACTION_WATCH = "nl.haltewekker.ride.WATCH"
        const val ACTION_UNWATCH = "nl.haltewekker.ride.UNWATCH"
        const val EXTRA_KM = "km"
        const val EXTRA_REGION = "region"
        const val EXTRA_BY_HAND = "byHand"
        /** (A7) the answer to "305 or 306?" (`EXTRA_TRIP`), a card closed (`EXTRA_WHAT`: wrong, other), look again. */
        const val ACTION_ANSWER = "nl.haltewekker.ride.ANSWER"
        const val ACTION_DISMISS = "nl.haltewekker.ride.DISMISS"
        const val ACTION_PICK_AGAIN = "nl.haltewekker.ride.PICK_AGAIN"
        const val ACTION_SWITCH_CHANGE = "nl.haltewekker.ride.SWITCH_CHANGE"
        /** (0.10.7) the faster stop offered: "Do this", "Keep my plan". */
        const val ACTION_BETTER_TAKE = "nl.haltewekker.ride.BETTER_TAKE"
        const val ACTION_BETTER_KEEP = "nl.haltewekker.ride.BETTER_KEEP"
        /** (0.10.25, iOS 0.43.4) "Out loud this ride": no headphones, and you want to hear it on this ride. */
        const val ACTION_LOUD_RIDE = "nl.haltewekker.ride.LOUD_RIDE"
        /** (0.13.1, iOS 0.46.1) "Take the 158": the next leg expects the faster one offered at the change. */
        const val ACTION_TAKE_FASTER = "nl.haltewekker.ride.TAKE_FASTER"
        /** (Improve wave 1, A3) "Start next leg" on the notification at an underground German change (`NextLegNudge`):
         *  the leg it was posted for (`EXTRA_LEG`) and its trip's start (`EXTRA_STARTED_AT`), so a stale tap does nothing. */
        const val ACTION_NEXT_LEG = "nl.haltewekker.ride.NEXT_LEG"
        const val EXTRA_LEG = "leg"
        const val EXTRA_STARTED_AT = "startedAt"
        /** (travel S2a) A row of the start gate's loud "Which one?" picked (`EXTRA_TRIP`): the gate's `user pick`. */
        const val ACTION_GATE_PICK = "nl.haltewekker.ride.GATE_PICK"
        const val EXTRA_TRIP = "trip"
        const val EXTRA_WHAT = "what"
        /** (0.19.9, iOS 0.52.5) "I'm on this one" (the dock's short list, the map's card, "I'm actually on…"): that bus or
         *  train, picked by hand for this leg, as the answer to "305 or 306?" is (`handPicked`). */
        const val ACTION_PICK = "nl.haltewekker.ride.PICK"
        const val EXTRA_LINE = "line"
        const val EXTRA_TRAIN = "train"
        /** (0.19.9, iOS 0.52.5) a stop ahead tapped: your stop now (last leg), and Undo. */
        const val ACTION_SET_STOP = "nl.haltewekker.ride.SET_STOP"
        const val ACTION_UNDO_STOP = "nl.haltewekker.ride.UNDO_STOP"
        const val EXTRA_LAT = "lat"
        const val EXTRA_LON = "lon"
        const val EXTRA_AT = "at"

        fun setStop(context: Context, name: String, lat: Double, lon: Double, at: Double) {
            val i = Intent(context, RideService::class.java).setAction(ACTION_SET_STOP).putExtra(EXTRA_WHAT, name)
                .putExtra(EXTRA_LAT, lat).putExtra(EXTRA_LON, lon).putExtra(EXTRA_AT, at)
            try { context.startService(i) } catch (_: Exception) {}
        }

        /** "I'm on this one": `tripId` (`line`, a train or not) is the one you're on, for the rest of this leg. */
        fun pick(context: Context, tripId: String, line: String, train: Boolean) {
            val i = Intent(context, RideService::class.java).setAction(ACTION_PICK).putExtra(EXTRA_TRIP, tripId)
                .putExtra(EXTRA_LINE, line).putExtra(EXTRA_TRAIN, train)
            try { context.startService(i) } catch (_: Exception) { try { ContextCompat.startForegroundService(context, i) } catch (_: Exception) {} }
        }

        /** (travel S2b) A row of the start gate's "Which one?" picked on the dock: the gate's `user pick` (as the loud ask's buttons). */
        fun gatePick(context: Context, tripId: String) {
            val i = Intent(context, RideService::class.java).setAction(ACTION_GATE_PICK).putExtra(EXTRA_TRIP, tripId)
            try { context.startService(i) } catch (_: Exception) {}
        }

        private fun newState(context: Context, trip: DoorTrip, destination: String, index: Int): RideState {
            val st = (context.applicationContext as App).store.settings.value
            val now = Iso.now()
            val i = index.coerceIn(0, maxOf(0, trip.rides.size - 1))
            return RideState(trip = trip, destination = destination, index = i, firstLeg = i,
                startedAt = now, legStart = now, wakeKm = trip.rides.map { WakeRules.wakeKm(it.isTrain, st.busKm, st.trainKm) })
        }

        /** Starts a ride on `trip` ("I'm on it"), at leg `index`: asleep, each leg's wake distance from the settings. */
        fun start(context: Context, trip: DoorTrip, destination: String, index: Int = 0, resumed: ResumeOffer? = null) {
            var st = newState(context, trip, destination, index)
            // (A6, iOS 0.35) going on with a trip ended by hand is still that trip: its start stays
            if (resumed?.startedAt != null) st = st.copy(startedAt = resumed.startedAt, firstLeg = resumed.firstLeg ?: st.firstLeg,
                startLat = resumed.startLat, startLon = resumed.startLon, startFixAt = resumed.startFixAt)
            RideStore.set(context, st)
            nl.haltewekker.auto.ResumeStore.set(context, null)
            ContextCompat.startForegroundService(context, Intent(context, RideService::class.java).setAction(ACTION_START))
        }

        /**
         * You left a home stop or School (auto-start): GPS on for a few minutes, to find the bus or train you're on
         * and start the trip by itself. Android may not let it start from the background (battery limits): then a
         * notification asks you to open the app.
         */
        fun look(context: Context, region: String) {
            try {
                ContextCompat.startForegroundService(context, Intent(context, RideService::class.java).setAction(ACTION_LOOK).putExtra(EXTRA_REGION, region))
            } catch (_: Exception) {
                Notifications.news(context, "autostart-ask", "On your way?", "Open Haltewekker to start your trip: Android didn't let it look for your bus by itself.")
            }
        }

        /**
         * (travel S6b, SPEC 4.12, dock-16, INV-27) The core's dock notice, posted: Time to go for the docked trip, at its
         * one leave clock (`frame.dock.leaveAt`), and the dock's others (cancelled, has left, too late, late, early, on
         * time again). The core emits each once per ride (its told set, kept over a restart), on any event: while watching,
         * the service's own clock and fixes bring them with the phone locked. One notification per ride for Time to go
         * (`go-<RideKey>`), one for the rest (`dock-<RideKey>`, the newest in its place). Run from `TravelHost.send`; the
         * screens post none of their own.
         */
        fun tell(context: Context, n: nl.haltewekker.travelcore.Effect.Notice) {
            val rk = n.id.substringAfter('|').let { if (n.kind == "late") it.substringBeforeLast('|') else it }
            // (S6b fix, as iOS `TC.DockRules.quietKinds`) "on time again" is good news: posted without a sound
            Notifications.news(context, if (n.kind == "timeToGo") "go-$rk" else "dock-$rk", n.title, n.body,
                silent = n.kind in nl.haltewekker.travelcore.Dock.QUIET_KINDS)
        }

        fun send(context: Context, action: String, km: Double? = null, trip: String? = null, what: String? = null) {
            val i = Intent(context, RideService::class.java).setAction(action)
            km?.let { i.putExtra(EXTRA_KM, it) }
            trip?.let { i.putExtra(EXTRA_TRIP, it) }
            what?.let { i.putExtra(EXTRA_WHAT, it) }
            try { context.startService(i) } catch (_: Exception) { ContextCompat.startForegroundService(context, i) }
        }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val lm by lazy { getSystemService(LocationManager::class.java) }
    private val app get() = application as App
    private val fixes = ArrayDeque<Fix>()
    private var intervalMs = 0L
    private val look = OnBoardLook()
    private var tick: Job? = null
    private var lastNotify = 0.0
    private var lastPhase: Phase? = null
    // (0.10.9, iOS 0.42.12 `RideSaver`) the notification's cadence: what it said, its meaningful part, the distance
    private var shownSay = ""
    private var shownKey = ""
    private var shownLook = ""
    private var notifyLater: Job? = null
    /** Where you've stood since when, waiting for the next ride (iOS `TransferPolicy.Anchor`). */
    private var waitAnchor: Pair<GeoPoint, Double>? = null
    private var foundTrip: String? = null
    private var foundAt = 0.0
    private var backupScheduledFor: Double? = null
    /** (Improve wave 1, A2) The ride (`QuietRing.rideKey`: trip start, leg, planned ride) the backup now scheduled is the
     *  one before the arrival for (`RingRule.keepBefore` keeps it in its last 30 s); cleared with it (`cancelBackup`), so
     *  it never crosses into the next leg, and (review) another ride put on the leg at a change starts from nothing. In
     *  memory only. */
    private var backupBeforeFor: String? = null
    private var etaAt = 0.0

    private val listener = LocationListener { onLocation(it) }
    /** (second review) When the newest fix kept came in, by the phone's clock (`GoGPS.trusted`: the network gone quiet?). */
    private var heardAt: Double? = null
    // (0.23.1, power P2 and-gps-L5) the network provider beside the best GPS, as its backup only (`RideThrift.networkWanted`):
    // a listener of its own, whether it's asked now, may be asked (the best tier with a network provider), its pace and
    // filter, whether the GPS chip is asked, the last GPS fix of 60 m or better, and the wait for 15 s without one
    private val netListener = LocationListener { onLocation(it) }
    private var netOn = false
    private var netBackup = false
    private var netMs = 10_000L
    private var netMetres = 0f
    private var netGps = false
    private var netQuiet = RideThrift.NET_QUIET
    private var goodGpsAt: Double? = null
    private var netJob: Job? = null
    private var lookJob: Job? = null
    private var lookRegion: String? = null
    private var lookFrom = 0.0
    private val autoLook = OnBoardLook()

    // (A6, iOS 0.33) wake by time: your smoothed speed, the vehicle's road from where you got on to your stop and your
    // stop's live arrival (from the vehicle's own trip answer)
    private val smoother = SpeedSmoother()
    private var lastSpeedFix: Fix? = null
    private var wakeRoute: List<GeoPoint> = emptyList()
    private var wakeLive: Pair<Double, Double>? = null          // (arrival, asked at)
    // (0.21.23, iOS 0.54.21 `RideEta`) the time at your stop against the distance left: its steady state, the samples of
    // the distance along the road (for its recent moving speed), whose leg they are; the stops of its trip
    private var etaTrust = RideEta.Trust()
    private var etaLate = RideEta.Late()
    private var etaSamples = ArrayList<RideEta.Sample>()
    private var etaKey = ""
    private var etaStops: List<GeoPoint> = emptyList()
    // (0.21.27, iOS 0.54.25 `RideEta.Trust`) this leg of its own trip: its stops along its road with their timetable
    // times (`RideEta.Late`), the timetable's time at your stop, your stop's id; OVapi's trip update for it (no live
    // time from Transitous) and when it was asked
    private var etaTripStops: List<RideEta.Stop> = emptyList()
    private var etaSchedAt: Double? = null
    private var etaStopId = ""
    private var etaTripLive = false
    private var ovLive: Pair<Double, Double>? = null            // (arrival, asked at)
    private var ovAskedAt = 0.0
    private var etaTripId: String? = null                       // whose trip these are
    private fun etaTripReset() { etaTripStops = emptyList(); etaSchedAt = null; etaStopId = ""; etaTripLive = false; ovLive = null; ovAskedAt = 0.0; etaTripId = null; etaTripOwnersReset() }
    private fun etaTripOwnersReset() { etaMine = null; etaTripSaved = false; ownCalls = null }
    // (travel S1b, SPEC 3.4) beside the legacy values, whose they are and how old, for the core's snapshot
    // (`TravelSnapshot`): whose trip answer `wakeLive`, `wakeRoute` and the next stop came from and when that answer was
    // fetched, whose OVapi time `ovLive` is, your stop's call in the answer (`etaMine`) and whether it was the saved copy,
    // the vehicle's own calls, the road left at the last reconcile, and how often the trip's rides were rewritten
    // (`routeVersion`, never part of the core's key). Each is written on a line of its own beside the legacy write.
    private var wakeLiveOwner: String? = null
    private var wakeLiveAsOf: Double? = null
    private var wakeLiveCached = false                          // (travel S1c, live-7) that answer was a kept one
    private var wakeRouteOwner: String? = null
    private var nextStopOwner: String? = null
    private var ovLiveOwner: String? = null
    private var etaMine: Int? = null
    private var etaTripSaved = false
    private var ownCalls: nl.haltewekker.travelcore.CallsIn? = null
    private var travelRoad: TravelSnapshot.Road? = null
    private var routeVersion = 0
    private var travelSent: String? = null
    private var travelLast: nl.haltewekker.travelcore.RideIn? = null

    /**
     * (travel S1c, SPEC 3.7, A.3) The one place the vehicle you're on is written: its trip, its line, its own kind (a
     * train or not, `vehicleIsTrain`, match-12; null: not known) and how it was found; `id` null for none. Every
     * site goes through here (`LegacyDeciderTest.vehicleWritesOnlyInSetVehicle`).
     * (U1, SPEC 7.3, ride-3) A real change (another trip owns the leg's wake inputs after it, `VehicleChange.real`) also
     * lets go of the old one's times, as iOS's `vehicle` didSet does: its live arrival at your stop (`wakeLive`), its
     * road (`wakeRoute`), its stops (`etaStops`), its trip's stop times and live flag (`etaTripReset`: `etaTripLive`), and
     * the state's `eta`, `nextStop` and `delayMin` (`VehicleChange.cleared`). Until the new one's own answer (the next
     * trip look, no extra ask) the wake-up goes by the plan and the distance, as at a leg's start.
     */
    private fun setVehicle(s: RideState, id: String?, line: String?, isTrain: Boolean?, source: VehicleSource): RideState {
        // TC: setVehicle S1c
        val out = s.copy(vehicleTripId = id, vehicleLine = line, vehicleIsTrain = isTrain.takeIf { id != null }, vehicleSource = source)
        if (!VehicleChange.real(s, id)) return out
        wakeLive = null; wakeRoute = emptyList(); etaStops = emptyList(); etaTripReset()
        return VehicleChange.cleared(out)
    }

    // (0.21.23, iOS 0.54.21 `ArrivalAlert`) the gentle wake-up's watch (every 5 s)
    private var alertJob: Job? = null
    // (A6, iOS 0.34) dead reckoning: the newest good fix (≤ 100 m), and where the reckoning started on the route
    private var lastGood: Fix? = null
    private var reckonFrom: Pair<Double, Double>? = null        // (metres along, at)
    private var reckonJob: Job? = null
    // (A7) choosing between vehicles that fit about as well, the moment you left the stop, how long each one's own GPS
    // has fitted you (the wrong bus), the rivals look on a train, another line's bus at your stop
    private val choice = RideChoice()
    private var chooseJob: Job? = null
    private var departure: nl.haltewekker.match.Departure? = null
    private var gpsRuns: Map<String, WrongBus.Run> = emptyMap()
    /** (0.12.1, iOS 0.45.1 `OffRoute`) the looks at how far you are from the followed one's road, per leg and vehicle. */
    private var offKey = ""
    private var offLooks: List<OffRoute.Look> = emptyList()
    private var offTold = false
    private var offLookAt = 0.0
    private var rivalAt = 0.0
    private var waitLogged = 0.0
    private var otherAt = 0.0
    private var otherBoard: Pair<String, List<nl.haltewekker.data.BoardDeparture>>? = null
    private var otherBoardAt = 0.0
    private val otherTold = HashSet<String>()
    private val otherClosed = HashSet<String>()
    // (0.10.3, iOS 0.42.4) Fastest trip's watching: owned here, not by a screen (`WaitWatch`, `WaitStart`)
    private var watch = WaitWatch.State()
    private var watchJob: Job? = null
    private var watchDest: String? = null
    private val waitLook = WaitLook()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        Notifications.channels(this)
        RideStore.load(this)
        FieldLog.init(this)
        // (0.21.3 `WatchTrace`) stopped while it watched last time (the 158 of 3 December): one line, when
        WatchTrace.endedUnseen(FieldLog.entries.filter { it.kind != nl.haltewekker.logs.FieldEntry.Kind.NET }.take(400).map { it.at to it.text })
            ?.let { FieldLog.ride(WatchTrace.unseenLine(Notifications.time(it))) }
        // (0.23.1, power P2 and-ui-L11) the speech engine only for a ride with its stop announced (`begin`, the tick)
        WakeBookStore.load(this)
        RideCacheStore.load(this, RideStore.state.value?.startedAt)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // (travel S5, SPEC 3.4) the core's Memo back before any event (once per process; `App.onCreate` mostly did it)
        TravelHost.restore(this)
        if (intent?.action == ACTION_WATCH) {
            if (RideStore.state.value != null) { WaitStore.ended(); return START_STICKY }      // a ride runs: nothing to watch
            if (!goForeground(watching = true)) { WaitStore.ended(); if (lookJob?.isActive != true) stopSelf(); return START_NOT_STICKY }
            startWatch()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_UNWATCH) {
            stopWatch(intent.getStringExtra(EXTRA_WHAT) ?: "stopped from the notification")
            if (RideStore.state.value == null && lookJob?.isActive != true) stopRide()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_GATE_PICK) {
            // (travel S2a) only while the watching or the region look that asked still runs; else nothing to answer
            val key = intent.getStringExtra(EXTRA_TRIP)
            if (key != null && RideStore.state.value == null && (watch.watching || lookJob?.isActive == true)) scope.launch { gatePick(key) }
            else {
                Notifications.cancelGateAsk(this)
                if (RideStore.state.value == null && !watch.watching && lookJob?.isActive != true) stopSelf()
            }
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_LOOK) {
            if (RideStore.state.value != null) return START_STICKY                 // a ride runs: nothing to look for
            if (watch.watching) return START_STICKY                               // Fastest trip watches already
            if (!goForeground(looking = true)) { stopSelf(); return START_NOT_STICKY }
            startLook(intent.getStringExtra(EXTRA_REGION) ?: "")
            return START_NOT_STICKY
        }
        if (!goForeground()) {
            // Not allowed to follow location now (started from the background without "all the time"): the backup
            // alarm still rings, from here, and the alarm screen brings the app to the front.
            if (intent?.action == ACTION_BACKUP) backupDue()
            stopSelf()
            return START_NOT_STICKY
        }
        if (RideStore.state.value == null) {
            // (0.10.3) nothing for a ride: the watching goes on as it was
            if (watch.watching) { goForeground(watching = true); return START_NOT_STICKY }
            lookJob?.cancel(); stopRide(); return START_NOT_STICKY
        }
        lookJob?.cancel(); lookJob = null
        if (watch.watching) stopWatch("the trip started")
        if (intent?.action == ACTION_START) logStart(if (RideStore.state.value?.auto == true) "auto (station left)" else "hand")
        val nextLegTap = if (intent?.action == ACTION_NEXT_LEG) intent.getIntExtra(EXTRA_LEG, -1) to intent.getDoubleExtra(EXTRA_STARTED_AT, Double.NaN) else null
        when (intent?.action) {
            ACTION_STOP_ALARM -> stopAlarm()
            ACTION_END -> { end(byHand = intent.getBooleanExtra(EXTRA_BY_HAND, true)); return START_NOT_STICKY }
            ACTION_BACKUP -> backupDue()
            ACTION_ON_IT -> onIt()
            ACTION_WAKE -> intent.getDoubleExtra(EXTRA_KM, -1.0).takeIf { it > 0 }?.let(::setWakeKm)
            ACTION_ANSWER -> intent.getStringExtra(EXTRA_TRIP)?.let(::answer)
            ACTION_SET_STOP -> intent.getStringExtra(EXTRA_WHAT)?.let { setYourStop(it, intent.getDoubleExtra(EXTRA_LAT, 0.0), intent.getDoubleExtra(EXTRA_LON, 0.0), intent.getDoubleExtra(EXTRA_AT, 0.0)) }
            ACTION_UNDO_STOP -> undoYourStop()
            ACTION_PICK -> intent.getStringExtra(EXTRA_TRIP)?.let { pickByHand(it, intent.getStringExtra(EXTRA_LINE) ?: "", intent.getBooleanExtra(EXTRA_TRAIN, false)) }
            ACTION_DISMISS -> RideStore.update(this) { if (intent.getStringExtra(EXTRA_WHAT) == "other") { it.otherAtStop?.let { a -> otherClosed.add(a.tripId) }; it.copy(otherAtStop = null) } else it.copy(wrongBus = null) }
            // (travel S2b) "Pick again" starts nothing: it lets the vehicle go and the next detect look goes through the gate
            ACTION_PICK_AGAIN -> pickAgain() // TC: hand S2b
            ACTION_SWITCH_CHANGE -> scope.launch { switchChange() }
            ACTION_BETTER_TAKE -> takeBetterStop()
            ACTION_BETTER_KEEP -> keepPlan()
            ACTION_LOUD_RIDE -> loudThisRide()
            ACTION_TAKE_FASTER -> takeFaster()
        }
        begin()
        // (Improve wave 1, A3 review) "Start next leg" once the service is up: `begin` has set the leg's backup time again
        // (`scheduleBackup`), so a tap that starts the service still sees a by-time ring of the leg that is to come
        nextLegTap?.let { (l, t) -> nextLegFromNotice(l, t) }
        return START_STICKY
    }

    // MARK: (A4) the field log's ride lines (only "Share ride logs" reads them, when on)

    private fun vehicleText(s: RideState): String? {
        val leg = s.leg ?: return null
        val id = s.vehicleTripId ?: return null
        return FieldFormat.vehicle(s.vehicleLine ?: leg.line, id, leg.isTrain)
    }

    private fun logStart(how: String) {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val fix = fixes.lastOrNull()
        val loc = if (fix == null) nl.haltewekker.ui.Locator.lastFix(this) else null
        val here = fix?.p ?: loc?.let { GeoPoint(it.latitude, it.longitude) }
        val m = if (here != null && leg.from != null) Geo.metres(here, leg.from!!) else null
        // (A6) where you were when it started, for the leaderboard (a stale fix falls back to the first stop)
        if (here != null && s.startLat == null) {
            val at = fix?.t ?: (loc!!.time / 1000.0)
            RideStore.update(this) { it.copy(startLat = here.lat, startLon = here.lon, startFixAt = at) }
        }
        FieldLog.ride(FieldFormat.rideStart(how, vehicleText(s), m, s.index + 1, s.trip.rides.size))
        // (0.21.29) where you get off, and how far that is from School or Home (the stop's name and metres only)
        s.trip.last.to?.let { end ->
            val prof = app.store.profile.value
            val places = listOfNotNull(prof.school?.let { "School" to it.point }, prof.home?.let { "Home" to it.point })
            FieldLog.ride(nl.haltewekker.data.MyStop.logLine(s.trip.last.toStop, end, places))
        }
        // (A6, iOS 0.34) the stop the trip was planned from, for "stops you prefer"
        if (s.index == 0) { nl.haltewekker.travel.HabitStore.load(this); nl.haltewekker.travel.HabitStore.update { it.plannedFrom(leg.fromStop) } }
    }

    private fun goForeground(looking: Boolean = false, watching: Boolean = false): Boolean {
        val n = if (watching) Notifications.watching(this, WaitStore.request.value?.destName)
            else if (looking) Notifications.looking(this) else RideStore.state.value.let { Notifications.ride(this, it, travelFrame(), nextLeg = nextLegOffered(it)) }
        return try {
            if (Build.VERSION.SDK_INT >= 29) startForeground(Notifications.RIDE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            else startForeground(Notifications.RIDE_ID, n)
            true
        } catch (e: Exception) {
            // no location permission (Android 14 needs it for a location service), or not allowed from the background
            RideStore.update(this) { it.copy(note = "Couldn't follow your ride: location isn't allowed.") }
            false
        }
    }

    private fun begin() {
        // (iOS 0.20.7) the battery and data log: what this ride costs
        RideStore.state.value?.let { nl.haltewekker.logs.BatteryLogStore.rideStart(it.startedAt, it.trip.rides.size) }
        // (0.23.1, power P2 and-gps-L9) a new trip started in the last one's 90 s after its last stop asks its GPS at once
        if (intervalMs == 0L || (intervalMs == RideThrift.FINISHED_MS && RideStore.state.value?.finished != true)) requestLocation(RideGPS.intervalMs(false))
        if (app.store.settings.value.motion) nl.haltewekker.motion.StepMotion.start(this)
        warmSpeech()
        nl.haltewekker.travel.HabitStore.load(this)
        nl.haltewekker.travel.TravelLogStore.load(this)
        if (tick?.isActive != true) tick = scope.launch { tickLoop() }
        watchHeadphones()
        watchScreen()
        scheduleBackup()
        notifyRide(force = true)
    }

    /**
     * (0.23.1, power P2 and-ui-L11) The speech engine for the stop's announcement: only on a ride with it on (also when
     * it's switched on mid-ride: the tick asks again). Not ready when it rings: the alarm rings at once, unsaid.
     */
    private fun warmSpeech() {
        if (nl.haltewekker.core.PowerKeep.speech(RideStore.state.value != null, app.store.settings.value.announce)) AlarmPlayer.warmUp(this)
    }

    // MARK: (0.10.25, iOS 0.43.4) headphones, and "Out loud this ride"

    private var audioCallback: android.media.AudioDeviceCallback? = null

    /** Headphones in or out: the ride screen's and the notification's "it will only buzz" follow. */
    private fun watchHeadphones() {
        noteHeadphones()
        if (audioCallback != null) return
        val am = getSystemService(android.media.AudioManager::class.java) ?: return
        val cb = object : android.media.AudioDeviceCallback() {
            override fun onAudioDevicesAdded(added: Array<out android.media.AudioDeviceInfo>?) = noteHeadphones()
            override fun onAudioDevicesRemoved(removed: Array<out android.media.AudioDeviceInfo>?) = noteHeadphones()
        }
        am.registerAudioDeviceCallback(cb, android.os.Handler(android.os.Looper.getMainLooper()))
        audioCallback = cb
    }

    private fun unwatchHeadphones() {
        val cb = audioCallback ?: return
        audioCallback = null
        getSystemService(android.media.AudioManager::class.java)?.unregisterAudioDeviceCallback(cb)
    }

    /** (0.23.2, power P3 2.9, D2) The screen turned on: the ride notification's held-back times go at once (`RideClock.lockGap`). */
    private var screenReceiver: android.content.BroadcastReceiver? = null

    private fun watchScreen() {
        if (screenReceiver != null) return
        val r = object : android.content.BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                if (i.action != Intent.ACTION_SCREEN_ON || RideStore.state.value == null) return
                notifyLater?.cancel(); notifyLater = null
                notifyRide(force = false)
            }
        }
        try {
            androidx.core.content.ContextCompat.registerReceiver(this, r, android.content.IntentFilter(Intent.ACTION_SCREEN_ON),
                androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED)
            screenReceiver = r
        } catch (_: Exception) {}
    }

    private fun unwatchScreen() {
        val r = screenReceiver ?: return
        screenReceiver = null
        try { unregisterReceiver(r) } catch (_: Exception) {}
    }

    private fun noteHeadphones() {
        val s = RideStore.state.value ?: return
        val now = AudioRoute.privateOutput(this)
        if (s.headphonesIn == now) return
        RideStore.update(this) { it.copy(headphonesIn = now) }
        FieldLog.ride("ring · headphones ${if (now) "in" else "out"}")
        notifyRide(force = true)
    }

    private fun loudThisRide() {
        val s = RideStore.state.value ?: return
        if (s.loudThisRide) return
        RideStore.update(this) { it.copy(loudThisRide = true) }
        FieldLog.ride("ring · out loud this ride: on")
        notifyRide(force = true)
    }

    private fun hasLocation() = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    // (0.23.0, power P1 M3) what the battery and data log last heard this service's GPS run as, and the providers on
    private var gpsLabel: Pair<nl.haltewekker.logs.GPSMode?, nl.haltewekker.logs.GPSReason>? = null
    private var gpsProviders: Pair<Boolean, Boolean>? = null
    private var gpsProvidersAt = 0.0

    /**
     * (0.23.0, power P1 M3) The log's label of the GPS this ask of `ms` really runs (`GpsLabel`: which provider and
     * tier) and what for (a ride or a change, the watch before a trip, the look after leaving a place); told again
     * whenever it changes, also when the ask itself stays the same. Only the log: the GPS asked is as before.
     */
    private fun logGps(ms: Long, fresh: Boolean) {
        val now = Iso.now()
        val p = gpsProviders?.takeIf { !fresh && now - gpsProvidersAt < 60 } ?: (try {
            lm.isProviderEnabled(LocationManager.GPS_PROVIDER) to lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        } catch (_: Exception) { true to false }).also { gpsProviders = it; gpsProvidersAt = now }
        val rs = RideStore.state.value
        val label = nl.haltewekker.logs.GpsLabel.mode(ms, p.first, p.second) to
            // (0.23.2, P3 2.1) the first stop's rough wait is a ride's (cheap) GPS, not a change's
            nl.haltewekker.logs.GpsLabel.reason(rs != null, rs?.changeLowGPS == true && rs.index > (rs.firstLeg ?: 0), watch.watching)
        if (label == gpsLabel) return
        gpsLabel = label
        nl.haltewekker.logs.BatteryLogStore.gps("trip", label.first, label.second)
    }

    /** (0.23.0) The service's GPS is off: so in the log too. */
    private fun logGpsOff() { gpsLabel = null; nl.haltewekker.logs.BatteryLogStore.gps("trip", null, null) }

    @SuppressLint("MissingPermission")
    private fun requestLocation(ms: Long) {
        if (!hasLocation()) return
        logGps(ms, fresh = ms != intervalMs)
        if (ms == intervalMs) { applyNet(Iso.now()); return }
        intervalMs = ms
        lm.removeUpdates(listener)
        netOff()
        // (0.10.9, iOS 0.42.12 `RideAccuracy`) the rough tier: the network provider every 20 s (300 m), and the fixes
        // others ask for; the GPS chip only when there's no network provider (then once a minute)
        val reduced = ms == RideAccuracy.REDUCED_MS
        // (0.23.1, power P2 and-gps-L1) the watch's rough tier while you stand with more than 3 min (P3; P2: 12) to go (`GoGPS`): the
        // network provider every 20 s (50 m) and the fixes others ask for; the GPS chip only without a network provider
        val rough = ms == GoGPS.ROUGH_MS
        // (0.23.2, power P3 2.3, review fix) the look after leaving, on foot: the GPS chip every 10 s with no distance
        // filter (`RegionSlim.GPS_MS`), so each fix still has its own speed; the network its backup as on the best tier
        val slow = ms == nl.haltewekker.auto.RegionSlim.GPS_MS
        val minMetres = if (reduced) RideAccuracy.REDUCED_FILTER.toFloat() else if (rough) GoGPS.FILTER.toFloat() else if (slow) 0f else if (ms > 5000) 75f else 0f
        try {
            val network = lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            val gps = lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
            if (gps && (!(reduced || rough) || !network))
                lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, ms, minMetres, listener, Looper.getMainLooper())
            // (second review) the watch's rough tier hears the network with no distance filter: a standing phone still
            // gets a fix every 20 s, so its silence can tell (`GoGPS.trusted`)
            if (network && (reduced || rough))
                lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, if (reduced) 20_000L else GoGPS.NETWORK_MS,
                    if (rough) GoGPS.NETWORK_FILTER else minMetres, listener, Looper.getMainLooper())
            if (reduced || rough) lm.requestLocationUpdates(LocationManager.PASSIVE_PROVIDER, 10_000L, 0f, listener, Looper.getMainLooper())
            // (0.23.1, power P2 and-gps-L5) the best tier: the network provider as the GPS's backup (`applyNet`)
            netBackup = network && !(reduced || rough)
            netMs = maxOf(ms, 10_000L); netMetres = minMetres; netGps = gps
            netQuiet = RideThrift.netQuiet(ms)          // (review fix) the far tier's 25 s fixes: 35 s, not 15 s
        } catch (_: Exception) {}
        applyNet(Iso.now())
    }

    /**
     * (0.23.1, power P2 and-gps-L5) The network provider beside the best GPS as it should be now (`RideThrift.networkWanted`):
     * near the stop, without the GPS chip, before the first GPS fix of 60 m or better and 15 s after the last one, as
     * before (every 10 s); else off (its fixes would be dropped: `onLocation`).
     */
    @SuppressLint("MissingPermission")
    private fun applyNet(now: Double) {
        val want = netBackup && RideThrift.networkWanted(netGps, goodGpsAt?.let { now - it }, netNear(now), netQuiet)
        if (want != netOn) try {
            if (want) lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, netMs, netMetres, netListener, Looper.getMainLooper())
            else lm.removeUpdates(netListener)
            netOn = want
        } catch (_: Exception) {}
        // (second review) resting for a recent good GPS fix: the wait that asks it again (`RideThrift.netWait`), also after
        // a change of pace dropped the last one (`netOff`)
        if (RideThrift.netWait(netBackup, netOn, goodGpsAt?.let { now - it }, netQuiet) != null) startNetWait()
    }

    /** The network backup's one wait: asked again once `netQuiet` s pass without a good GPS fix (no loop of looks). */
    private fun startNetWait() {
        if (netJob?.isActive == true) return
        netJob = scope.launch {
            while (isActive) {
                val wait = (goodGpsAt ?: break) + netQuiet - Iso.now()
                if (wait > 0) delay((wait * 1000).toLong() + 250) else { applyNet(Iso.now()); break }
            }
        }
    }

    private fun netOff() {
        netJob?.cancel(); netJob = null
        if (netOn) try { lm.removeUpdates(netListener) } catch (_: Exception) {}
        netOn = false; netBackup = false
    }

    /** Near the stop by the ride's own rule (`RideNet.near`, the time rule's reach within it), or awake: the network as before. */
    private fun netNear(now: Double): Boolean {
        val cur = RideStore.state.value ?: return false
        val leg = cur.leg ?: return true
        val wake = WakeRule.gpsWakeMetres(cur.wakeMetres, WakeBookStore.effective(app.store.settings.value.wake), leg.isTrain)
        return RideNet.near(cur.legArrival?.let { it - now }, cur.distance, wake, cur.phase != Phase.SLEEPING)
    }

    /** A good GPS fix: the network off, and asked again once 15 s pass without another (`applyNet` starts the wait). */
    private fun heardGoodGps(t: Double) {
        goodGpsAt = t
        applyNet(Iso.now())
    }

    private fun onLocation(loc: Location) {
        val now = Iso.now()
        val fix = Fix(loc.time / 1000.0, GeoPoint(loc.latitude, loc.longitude),
            if (loc.hasAccuracy()) loc.accuracy.toDouble() else -1.0,
            if (loc.hasSpeed()) loc.speed.toDouble() else -1.0,
            if (loc.hasBearing()) loc.bearing.toDouble() else -1.0)
        // a network fix while GPS gives good ones adds nothing. (review fix) Not on the watch's rough tier: there the GPS
        // chip is off, and the network's first fix is what tells whether it can show a move (`GoGPS.trusted`)
        if (loc.provider == LocationManager.NETWORK_PROVIDER && intervalMs != GoGPS.ROUGH_MS &&
            fixes.lastOrNull()?.let { now - it.t < 15 && it.accuracy in 0.0..60.0 } == true) return
        // (0.23.1, power P2 and-gps-L5) a good GPS fix: the network provider rests for 15 s
        if (loc.provider == LocationManager.GPS_PROVIDER && RideThrift.goodGps(fix.accuracy)) heardGoodGps(now)   // (the phone's clock, not the fix's)
        fixes.addLast(fix)
        heardAt = now
        // (A7) 4 minutes kept: the moment you left the stop and the stopping patterns look that far back
        while (fixes.isNotEmpty() && now - fixes.first().t > 240) fixes.removeFirst()
        // (travel S6a, SPEC 3.4) the docked trip's look for the core on each fix (at most every 5 s): `Reach.best` reads these
        nl.haltewekker.ui.DockFeed.hear(loc)
        nl.haltewekker.ui.DockFeed.send(this, now)
        nl.haltewekker.match.DepartMatch.moment(fixes.toList())?.let { d -> if (d.t > (departure?.t ?: 0.0)) departure = d }
        if (fix.speed >= 0) nl.haltewekker.travel.TravelNotes.heardSpeed(fix.t, fix.speed)
        noteChangeWalk(fix)
        // (0.23.2, power P3 2.3) the look after leaving on its slow tier: a fix at 2.5 m/s or more (review fix, as iOS's
        // `RegionLookGPS.fast`) or a bus or train's speed brings the best at once, on this fix
        if (regionSlim.slim && RideStore.state.value == null && lookJob?.isActive == true &&
            fixes.toList().let { nl.haltewekker.auto.RegionSlim.fast(it, now) || VehicleSpeed.suspect(it, now) }) {
            regionSlim = nl.haltewekker.auto.RegionSlim.wake(regionSlim)
            FieldLog.ride(nl.haltewekker.auto.RegionSlim.line(false) + " (faster than walking)")
            if (!watch.watching) requestLocation(3_000)
        }
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val to = leg.to ?: return
        val d = Geo.metres(fix.p, to)
        RideStore.update(this) { it.copy(distance = d, accuracy = fix.accuracy, speed = fix.speed.takeIf { v -> v >= 0 }, lastFixAt = now,
            lastLat = Math.round(fix.p.lat * 100_000) / 100_000.0, lastLon = Math.round(fix.p.lon * 100_000) / 100_000.0) }
        // (A6) a good fix: where you are, and the end of any reckoning
        // (Improve wave 1, A3) the last fix better than 100 m, for the next-leg notification at an underground change
        if (fix.accuracy.isFinite() && fix.accuracy >= 0 && fix.accuracy < 100) nudgeFixAt = now
        if (DeadReckon.good(fix.accuracy)) {
            lastGood = fix
            if (reckonFrom != null || s.reckoning) {
                reckonFrom = null
                RideStore.update(this) { it.copy(reckoning = false) }
                FieldLog.ride("reckon · good GPS again: where you are")
            }
        }
        noteSpeed(fix)
        if (fix.accuracy >= 0 && fix.accuracy < WakeRules.GOOD_ACCURACY) reconcileEta(fix.p, now)   // (0.21.23) the time shown
        // (0.21.23) a gentle wake-up not acknowledged by the final distance rings as usual (`ArrivalAlert`)
        if (s.phase == Phase.ALARM && s.alert.gentle) checkAlert()
        // (A6, iOS 0.33) the distance rule as it always was; by time also the time rule, whichever comes first
        // (`WakeRule`). (0.9.1, iOS 0.42.3 `ShortLeg`) within 20 s of the leg's start either one wakes it silently; a
        // short leg never rings (a quiet "Get off at the next stop" instead); nothing rings in a leg's first minute, a
        // normal leg rings at the next fix after it (`LegAlarm.fix`).
        val good = fix.accuracy >= 0 && fix.accuracy < WakeRules.GOOD_ACCURACY
        val age = now - s.legStart
        val fire = if (s.phase == Phase.SLEEPING && good) wakeFire(fix, d, s) else null
        val step = LegAlarm.fix(legOf(s), age, d, fix.accuracy, fire != null, legIsShort(s))
        if (step.leg.startedMetres != s.legStartMetres) RideStore.update(this) { it.copy(legStartMetres = step.leg.startedMetres) }
        when (step.act) {
            LegAlarm.Do.RING -> ring(WakeRule.log(fire!!), fire)
            LegAlarm.Do.WAKE_SHORT -> wakeQuietly(short = true, metres = d, after = age)
            LegAlarm.Do.WAKE_EARLY -> wakeQuietly(short = false, metres = d, after = age)
            LegAlarm.Do.HOLD -> rideLogOnce("ring-held|${s.index}", 120.0, FieldFormat.rideRingHeld(age, d))
            LegAlarm.Do.ARRIVE -> arrive()
            LegAlarm.Do.NOT_YET -> rideLogOnce("arrive-early|${s.index}", 60.0, "arrive · not yet: ${Math.round(d)} m from the stop of a short leg")
            else -> {}
        }
        RideStore.state.value?.let { if (it.phase == Phase.AWAKE && it.quietLeg) checkShortNotice(d, now) }
        // (0.9.1, iOS 0.42.3 `RideGuards.plannedNextAmong`) going away from this leg's stop: on the ride the next leg was
        // planned with? Then this leg is done and the next one starts on it.
        val cur0 = RideStore.state.value
        if (fix.accuracy >= 0 && fix.accuracy < 150 && cur0 != null && cur0.index == s.index) {
            legClosest = minOf(legClosest ?: d, d)
            val cur = cur0
            if (!awayLooked && cur.index + 1 < cur.trip.rides.size && cur.vehicleSource != VehicleSource.BY_HAND &&
                (cur.phase == Phase.SLEEPING || cur.phase == Phase.AWAKE) && LegAlarm.goingAway(legClosest, d) && LegAlarm.moving(fix.speed, fix.accuracy)) {
                awayLooked = true
                scope.launch { awayLook(cur.index) }
            }
        }
        // (A8, iOS 0.39) still ringing within 450 m of the stop: it got there before you reacted
        if (s.phase == Phase.ALARM && good && d <= 450) noteWakeOutcome(s, stopped = false)
        // (A6, iOS 0.32) Share GPS points during rides (when on): the trip's own fixes, nothing asked for
        nl.haltewekker.logs.LogShareStore.heard(fix.t, fix.p.lat, fix.p.lon, fix.accuracy, fix.speed, fix.course,
            nl.haltewekker.logs.GPSShareRules.leg(s.index, s.trip.rides.size), vehicleText(s))
        if (s.vehicleTripId != null) startReckon()
        noteWaitAnchor(fix)
        gpsTier(now)
        notifyRide(force = false)
    }

    /** (0.23.2, power P3 2.2) When the trip's end was last looked at (`tripEndLook`, every 30 s at most). */
    private var tripEndAt = 0.0
    /** (review fix) The next ride's stop's board the trip end asked at a change, and when it last asked. */
    private var endBoard: Triple<String, Double, List<nl.haltewekker.data.BoardDeparture>>? = null
    private var endBoardAsked = 0.0

    /**
     * (0.23.2, power P3 2.2: and-gps-L3, and-gps-L4) A trip nobody is on ends by itself, with a visible "Trip ended"
     * notice: at a change an hour after the last one you could take (iOS `TransferPolicy.giveUp`), the first leg never
     * boarded an hour after it left while you stand where the trip began (never at its first stop, where you may wait for
     * a later one), or after the leg's alarm rang and you stopped it
     * while you stand 20 minutes clearly away from the ride (`TripEnd`). Only with no vehicle found for the leg, only on a
     * fresh good fix (2 minutes, better than 150 m) and while you stood still by your own fixes (the change anchor), never
     * near a listed departure. True: it ended.
     */
    private suspend fun tripEndLook(s: RideState, leg: nl.haltewekker.data.Ride, now: Double): Boolean {
        if (now - tripEndAt < 30) return false
        tripEndAt = now
        if (s.vehicleTripId != null || s.vehicleSource != VehicleSource.NONE) return false
        val f = fixes.lastOrNull()?.takeIf { it.accuracy >= 0 && it.accuracy < 150 && now - it.t <= 120 } ?: return false
        val start = if (s.startLat != null && s.startLon != null) GeoPoint(s.startLat, s.startLon) else null
        val wake = WakeRule.gpsWakeMetres(s.wakeMetres, WakeBookStore.effective(app.store.settings.value.wake), leg.isTrain)
        val road = wakeRoute.takeIf { it.size >= 2 && wakeRouteOwner == leg.tripId }
        // (review fix) which rule looks is `TripEnd.where`: at a change keyed on the leg (a leg after the first, asleep, no
        // vehicle) from when you got there (`legStart`), not on `changeArrived`, which the change walk clears once you
        // reach the next stop; after the alarm, near where the trip began only (the leg's first stop is on its road); the
        // first leg never at its first stop (you may wait there for a later one)
        val look = TripEnd.Look(s.index, firstLeg = s.firstLeg ?: 0, vehicleFound = false,
            asleep = s.phase == Phase.SLEEPING, awake = s.phase == Phase.AWAKE, legStart = s.legStart,
            departure = maxOf(leg.departure, leg.scheduledDeparture), standingSince = waitAnchor?.second,
            listed = changeBoard?.takeIf { it.first == leg.fromId }?.third?.map { it.time }.orEmpty() + leg.departure,
            toStart = start?.let { Geo.metres(f.p, it) }, toFirstStop = leg.from?.let { Geo.metres(f.p, it) }, accuracy = f.accuracy,
            metresToStop = leg.to?.let { Geo.metres(f.p, it) }, wakeMetres = wake,
            offRoad = road?.let { Geo.project(f.p, it)?.crossTrack }?.let { Math.abs(it) }, now = now)
        var why = TripEnd.decide(look) ?: return false
        // (review fix) at a change: never near a departure listed at the next ride's stop now (iOS `changeListed`). The
        // change guide stops asking this stop's board once the change walk is done, so the end asks it itself (kept 2
        // minutes, at most every 2 minutes); not read: not now
        if (why == TripEnd.WHY_CHANGE) {
            var board = listOfNotNull(endBoard, changeBoard).firstOrNull { it.first == leg.fromId && now - it.second < 120 }?.third
            if (board == null && now - endBoardAsked >= 120) {
                endBoardAsked = now
                board = try { Transit.board(listOf(leg.fromId), n = 20, keep = 0.0) } catch (e: kotlinx.coroutines.CancellationException) { throw e }
                    catch (_: Exception) { null }
                board?.let { endBoard = Triple(leg.fromId, now, it) }
            }
            if (board == null) return false
            if (RideStore.state.value?.let { it.index != s.index || it.vehicleTripId != null } != false) return false
            why = TripEnd.decide(look.copy(listed = board.filter { !it.cancelled }.map { it.time } + leg.departure)) ?: return false
        }
        Notifications.news(this, "trip-ended", "Trip ended",
            "You didn't seem to be on it, so the trip has ended to save battery. Start it again when you go on.")
        endWhy = why
        end(byHand = false)
        return true
    }

    /** (0.10.9, iOS 0.42.12) Where you stand, waiting for the next ride: a new spot once you move (iOS `TransferPolicy.update`). */
    private fun noteWaitAnchor(f: Fix) {
        if (!f.accuracy.isFinite() || f.accuracy < 0 || f.accuracy >= 150) return
        val a = waitAnchor
        val moving = f.speed.isFinite() && f.speed > 2.0 / 3.6
        if (a == null || moving || Geo.metres(a.first, f.p) > 60 + maxOf(0.0, f.accuracy - 50)) waitAnchor = f.p to f.t
    }

    /**
     * The GPS the ride asks for now, on each fix and on the ride's tick: rough far from the stop on a confirmed vehicle
     * (`RideAccuracy`: the network provider; else iOS RideGPS's fix every 25 s), or waiting for the next ride at a
     * change (`ChangeWait`); the best otherwise, at once.
     */
    private fun gpsTier(now: Double) {
        val cur = RideStore.state.value ?: return
        if (!RideThrift.ownGps(cur.finished)) return        // (0.23.1, power P2 and-gps-L9) after the last stop: none (`gpsFinished`)
        val leg = cur.leg ?: return
        val to = leg.to ?: return
        val fix = fixes.lastOrNull() ?: return
        val d = Geo.metres(fix.p, to)
        val st = app.store.settings.value
        val wakeMetres = WakeRule.gpsWakeMetres(cur.wakeMetres, WakeBookStore.effective(st.wake), leg.isTrain)
        val asleep = cur.phase == Phase.SLEEPING
        val byGPS = cur.vehicleSource == VehicleSource.BY_GPS
        // (the leg's age for the rough tier: from when the vehicle was found, so getting on keeps the best 2 minutes)
        if (cur.vehicleTripId != foundTrip) { foundTrip = cur.vehicleTripId; foundAt = now }
        val boardedAt = maxOf(cur.legStart, foundAt)
        val reduced = RideAccuracy.tier(RideAccuracy.Input(
            enabled = st.roughGPSOnLongRides, asleep = asleep, confirmed = byGPS && cur.choosing.isEmpty() && cur.wrongBus == null,
            // (Android has no "still the same one?" look that passes again and again: found by GPS counts as fresh)
            confirmedAge = if (byGPS) 0.0 else null, isTrain = leg.isTrain, metresToStop = d, accuracy = fix.accuracy,
            fixAge = now - fix.t, speed = fix.speed.takeIf { it >= 0 }, wakeMetres = wakeMetres,
            secondsToStop = cur.legArrival?.let { it - now }, legAge = now - boardedAt, wasReduced = cur.reducedGPS)) == RideAccuracy.Tier.REDUCED
        val far = !reduced && fix.accuracy >= 0 && fix.accuracy < RideGPS.GOOD_ACCURACY && RideGPS.far(RideGPS.Input(
            enabled = st.roughGPSOnLongRides, asleep = asleep,
            confirmed = byGPS || cur.vehicleSource == VehicleSource.BY_HAND,
            metresToStop = d, accuracy = fix.accuracy, fixAge = now - fix.t,
            // (A6) by time, the far tier keeps clear of the time rule's reach
            wakeMetres = wakeMetres, isTrain = leg.isTrain,
            speed = fix.speed.takeIf { it >= 0 }, secondsToStop = cur.legArrival?.let { it - now }, wasFar = cur.roughGPS))
        // waiting at a change for the next ride (no vehicle yet, after a leg): rough once you've stood 3 minutes
        val atChange = st.roughGPSOnLongRides && cur.index > (cur.firstLeg ?: 0) && cur.vehicleTripId == null && asleep
        val changeWait = atChange && !ChangeWait.nearDeparture(listOf(leg.departure), now) && ChangeWait.low(waitAnchor?.let { now - it.second }, leg.departure - now,
            moving = fix.speed >= 2.0 && fix.accuracy in 0.0..150.0, inVehicle = false)
        // (0.23.3, power P4, carry-over from P3) the change's rough wait with the first stop's guard (`GoGPS.changeStep`):
        // the network every 20 s with no distance filter (`GoGPS.ROUGH_MS`), only while its fixes can show a move (a fix
        // heard within 40 s, better than 200 m); a quiet network holds the best 5 minutes, doubling; without a network
        // provider the best. Only adds GPS to the change's wait (0.10.9: the network every 300 m, silence not checked)
        if (changeHoldFor != cur.startedAt) { changeHold = GoGPS.Hold(); changeHoldFor = cur.startedAt }      // a new trip: none held
        val changeStep = GoGPS.changeStep(wasLow = atChange && cur.changeLowGPS, hold = changeHold, low = changeWait,
            network = changeWait && try { lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) } catch (_: Exception) { false },
            trusted = GoGPS.trusted(fix, heardAt?.let { now - it }, network = true), now = now)
        changeHold = changeStep.hold
        val changeLow = atChange && changeStep.rough
        if (changeStep.untrusted) rideLogOnce("change-untrusted", 600.0, "gps · the best again at the change: the network's fixes can't tell you stand")
        // (0.23.2, power P3 2.1, and-gps-L6) waiting at the FIRST stop (the first leg, no vehicle found, nothing picked by
        // hand): a rough wait, while the leg's stop is more than the wake distance and 2 km away (`GoGPS.firstStop`); the
        // best again at once on a move, walking (the step detector), a bus or train's speed, and from 3 minutes before it
        // leaves. (Review fix) Any good fix may ring the leg's alarm here (no vehicle needed), so the rough tier is the
        // network every 20 s with no distance filter (`GoGPS.ROUGH_MS`: its fixes show a move), and only while it can show
        // one (`GoGPS.firstStopStep`: a fix heard within 40 s, better than 200 m, so `d` is fresh; a quiet network holds the
        // best 5 minutes, doubling); without a network provider the best, as before. The backup alarm is as before.
        val atFirst = st.roughGPSOnLongRides && cur.index == (cur.firstLeg ?: 0) && cur.vehicleTripId == null &&
            cur.vehicleSource == VehicleSource.NONE && asleep
        val firstWait = atFirst && GoGPS.firstStop(waitAnchor?.let { now - it.second }, leg.departure - now,
            moving = (fix.speed >= 2.0 && fix.accuracy in 0.0..150.0) ||
                (st.motion && nl.haltewekker.motion.StepMotion.now(now) != null),
            inVehicle = VehicleSpeed.suspect(fixes.toList(), now), metresToStop = d, wakeMetres = wakeMetres)
        if (firstHoldFor != cur.startedAt) { firstHold = GoGPS.Hold(); firstHoldFor = cur.startedAt }      // a new trip: none held
        val firstStep = GoGPS.firstStopStep(wasLow = atFirst && cur.changeLowGPS, hold = firstHold, wait = firstWait,
            network = firstWait && try { lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) } catch (_: Exception) { false },
            trusted = GoGPS.trusted(fix, heardAt?.let { now - it }, network = true), now = now)
        firstHold = firstStep.hold
        val firstLow = atFirst && firstStep.rough
        if (firstStep.untrusted) rideLogOnce("first-untrusted", 600.0, "gps · the best again at the first stop: the network's fixes can't tell you stand")
        val low = changeLow || firstLow
        if (reduced != cur.reducedGPS) FieldLog.ride(if (reduced) "gps · rough on a long ride, the vehicle confirmed: network location, every 300 m (${Math.round(d)} m from the stop)"
            else "gps · rough off: the best again (${Math.round(d)} m from the stop)")
        if (low != cur.changeLowGPS) FieldLog.ride(if (atFirst) GoGPS.firstStopLine(low) else GoGPS.changeLine(low))
        if (far != cur.roughGPS || reduced != cur.reducedGPS || low != cur.changeLowGPS)
            RideStore.update(this) { it.copy(roughGPS = far, reducedGPS = reduced, changeLowGPS = low) }
        requestLocation(if (reduced) RideAccuracy.REDUCED_MS else if (changeLow || firstLow) GoGPS.ROUGH_MS else RideGPS.intervalMs(far))
    }

    /** (0.23.2, power P3 2.1, review fix) The first stop's rough wait held on the best GPS after the network went quiet
     *  (`GoGPS.firstStopStep`), for this trip. */
    private var firstHold = GoGPS.Hold()
    private var firstHoldFor: Double? = null
    /** (0.23.3, power P4, carry-over) The same for the change's rough wait (`GoGPS.changeStep`), for this trip. */
    private var changeHold = GoGPS.Hold()
    private var changeHoldFor: Double? = null

    /** The ride's network on one clock: a look for the vehicle while it isn't known, the arrival once it is. */
    private suspend fun tickLoop() {
        while (scope.isActive) {
            val s = RideStore.state.value ?: break
            val leg = s.leg
            val now = Iso.now()
            // (0.23.2, power P3 2.2) a trip nobody is on ends by itself, with a notice (`TripEnd`)
            if (leg != null && !s.finished && tripEndLook(s, leg, now)) break
            if (leg != null && !s.finished) {
                warmSpeech()
                homeRecheck(s)
                exitRecheck(s)
                if (s.vehicleTripId == null && s.phase == Phase.SLEEPING) {
                    // (A6, iOS 0.33) walking (the step detector) under 43 km/h isn't a vehicle, whatever the fixes say
                    val moving = nl.haltewekker.motion.MotionRules.movingLikeVehicle(OnBoardRules.movingByTrack(fixes.toList(), now),
                        if (app.store.settings.value.motion) nl.haltewekker.motion.StepMotion.now(now) else null, fixes.lastOrNull()?.speed?.takeIf { it >= 0 })
                    // (0.23.1, power P2 miss-L1, iOS `guard speed > 2.5`) no search while your good fixes say you stand
                    if (RideThrift.looks(moving, fixes.size, fixes.toList(), now)) {
                        val mine = fixes.toList()
                        val real = app.store.settings.value.realPositions
                        val dep = nl.haltewekker.match.DepartMatch.usable(departure, now)
                        val lines = nl.haltewekker.travel.HabitStore.book.value.lines
                        // (0.21.31) after a change: not the one you got off, and another kind only by its own GPS (`ChangeLook`)
                        val leftOut = ChangeLook.excluded(s.changeFromVehicle, leg.tripId, s.index)
                        var f = withContext(Dispatchers.Default) { look.look(mine, leg, now, real, dep, lines, excluding = leftOut) }
                        nl.haltewekker.logs.BatteryLogStore.check()
                        noteGPSRuns(look.lastJudged)
                        val found0 = f
                        if (found0 != null && !ChangeLook.accepts(found0.isTrain, found0.byGPS, leg.isTrain, s.index)) {
                            if (now - kindLogged >= 60) {
                                kindLogged = now
                                FieldLog.match("detect · ${FieldFormat.vehicle(found0.line, found0.tripId, found0.isTrain)} by its times: not the leg's kind · still looking")
                            }
                            f = null
                        }
                        // (A7, iOS 0.39.1) never the planned one by its timetable alone long before (or long after) it leaves
                        if (f != null && !f.live && f.tripId == leg.tripId && !TimetableStart.allowed(now, leg.departure)) {
                            if (now - waitLogged >= 60) {
                                waitLogged = now
                                FieldLog.match(TimetableStart.waitLine(FieldFormat.vehicle(leg.line, leg.tripId, leg.isTrain), Notifications.time(leg.departure), ((leg.departure - now) / 60).toInt()))
                            }
                            f = null
                        }
                        // (0.9.1, iOS 0.42.3) the next leg's planned ride, with you by its own GPS: you're on the next leg.
                        // (travel S2b, SPEC 4.6) the find goes through the start gate: a `nextLeg` look for that, else a
                        // `detect` look for this leg (nothing found: the gate's run of looks ends). The vehicle is set, or
                        // the next leg started, only on the gate's start (`runRide`); an equal fit asks the chooser.
                        val found = f
                        // (travel S3b, change-8) the ride you move with by its own GPS: the change call says made, never
                        // "maybe missing", while the gate is still on its run of looks. (S3b review) At a change also one
                        // found by its live times or its timetable while you move like a vehicle, as iOS (`RideTick.movesWith`)
                        val atChange = RideTick.atChange(s.index, s.vehicleTripId, s.changeArrived, true)
                        if (found != null && RideTick.movesWith(found.byGPS, atChange, moving)) movingWith = found.tripId to now
                        // (travel S4, carried over from S3b, as iOS) nothing found, but clearly away at speed from the stop
                        // while the planned ride may start by its timetable: you move with the planned ride
                        else if (RideTick.movesWithPlanned(found != null, atChange, RideTick.leftAtSpeed(mine, leg.from, now),
                                TimetableStart.allowed(now, RideTick.liveDeparture(TravelHost.frame.value.change?.ride,
                                    TravelSnapshot.rideKey(leg.tripId, leg.scheduledDeparture, leg.fromId), leg.departure))))
                            movingWith = leg.tripId to now
                        val nextRide = s.trip.rides.getOrNull(s.index + 1)
                        val toNext = found != null && found.byGPS && nextRide != null &&
                            LegAlarm.onRoad(listOf(found.tripId), null, nextRide.tripId, leg.tripId) is LegAlarm.Road.NextLeg
                        val rl = RideLook(s.index, toNext, if (toNext && nextRide != null) nextRide else leg, found?.let { findCands(it, look.lastJudged, look.lastNoOwnAge) } ?: emptyList(),
                            found?.tripId, found, look.lastJudged, "found on board", mine, moving)
                        runRide(TravelHost.send(nl.haltewekker.travelcore.Event.Look(rideLook(rl, now))), rl)
                    }
                }
                // (A7) on a confirmed train: the other trains on your track, by their own NS positions, every 2 minutes
                rivalsLook(now)
                // (A7) waiting for a bus: another line's bus at your stop
                checkOtherAtStop(now)
                // (A7, iOS 0.39.1) on another line than planned: is its own GPS with you (the wrong bus)?
                wrongBusLook(now)
                // (0.12.1, iOS 0.45.1) off the followed one's road a minute, nothing else fitting: a quiet word
                offRouteLook(now)
                // (Improve wave 1, A3) an underground German change: no GPS, so ask once to start the next leg
                nextLegNudgeLook(now)
                val v = RideStore.state.value?.vehicleTripId ?: leg.tripId
                // (0.10.9, iOS 0.42.12 `RideNet`) its live times every 2 minutes far from the stop, every 45 s near it
                val tripEvery = RideStore.state.value?.let { cur ->
                    RideNet.tripEvery(RideNet.near(cur.legArrival?.let { it - now }, cur.distance,
                        WakeRule.gpsWakeMetres(cur.wakeMetres, WakeBookStore.effective(app.store.settings.value.wake), leg.isTrain), cur.phase != Phase.SLEEPING))
                } ?: 60.0
                if (RideTick.tripDue(now, etaAt, tripEvery, leg.to != null)) {
                    etaAt = now
                    // (0.10.7, iOS 0.42.9) a new answer of its stops: on past the change after all? a faster stop further on?
                    RideStore.state.value?.vehicleTripId?.let { id -> scope.launch { try { stayOnIfItGoes(id); betterStopLook(id) } catch (_: Exception) {} } }
                    val cur0 = RideStore.state.value
                    // (A8, iOS 0.39 `RideCache`) no answer: the stops and times saved on the phone when the trip started
                    val w = look.wakeTrip(v, leg.from, leg.to!!, fixes.lastOrNull()?.p, now) { id -> RideCacheStore.live(id, cur0?.startedAt, now) }
                    // (0.21.30) no answer for this leg's stop because the one you're on doesn't stop there isn't offline
                    val offline = (w == null && cur0?.offWords == null) || w?.saved == true
                    if (cur0 != null && cur0.offline != offline) {
                        FieldLog.ride(if (offline) "offline · going by the stops and times saved on the phone" else "online · asking again")
                        RideStore.update(this) { it.copy(offline = offline) }
                    }
                    // (U1) the vehicle, the leg or its stop changed while this was asked (a pick, a switch, the leg's
                    // end, a stay-on, a better or home stop): the answer is for the old one, and none of it is written,
                    // its calls neither; the new one's comes with the next look
                    val fresh = VehicleChange.answerFor(RideStore.state.value, v, s.index, leg.to!!)
                    if (w != null && fresh) {
                        wakeRoute = w.route
                        wakeRouteOwner = v                              // (travel S1b) whose road
                        etaStops = w.trip?.stops?.map { it.point } ?: etaStops
                        noteEtaTrip(w, v)                               // (0.21.27) its stops' times, your stop's id
                        w.trip?.let { ownCalls = TravelSnapshot.calls(v, it, w.saved, w.asOf) }   // (travel S1b) its calls, whose
                        askTripUpdate(now)
                        wakeLive = w.arrival?.takeIf { w.live && !w.saved }?.let { it to Iso.now() }
                        wakeLiveOwner = v; wakeLiveAsOf = w.asOf        // (travel S1b) whose answer, fetched when
                        wakeLiveCached = w.cached                       // (travel S1c, live-7) a kept answer keeps its age
                        // (0.10.20, iOS 0.42.25) a stop passed: "started by itself" and the like are old
                        val was = RideStore.state.value?.nextStop
                        if (was != null && w.nextStop != null && w.nextStop != was) Notifications.drop(this, NoticeExpiry.Moment.STOP_PASSED)
                        RideStore.update(this) { it.copy(eta = w.arrival ?: it.eta, nextStop = w.nextStop, delayMin = w.delayMin) }
                        nextStopOwner = v                               // (travel S1b) whose next stop
                        reconcileEta(fixes.lastOrNull()?.p, now)        // (0.21.23) a new prediction against the distance left
                        wakeBeforeAt = w.beforeAt
                        if (!w.saved && w.trip != null) doorLook(w.trip, leg)
                        checkGetReady(w, now)
                        if (!w.saved && w.trip != null) RideStore.state.value?.let { st -> if (RideCacheStore.due(v, now)) RideCacheStore.put(this, v, w.trip, st.startedAt, now) }
                    } else if (fresh) keptOwnCalls(v, cur0, now)        // (travel S1b review, K15) it may not call near your stop
                    saveRidesAhead(now)
                    // (0.10.1) every train of the trip: a new platform or a cancelled train, told at once
                    scope.launch { platformLook(now) }
                    scheduleBackup()
                }
                // (travel S1b, SPEC 3.4/3.5) the core's ride: a new snapshot when the leg, its vehicle or the phase moved
                // without one, else its clock (no samples: nothing new was measured)
                if (!travelSync()) travelOutcomes(TravelHost.send(nl.haltewekker.travelcore.Event.Clock(now, TravelHost.tz(now))))
                // (travel S3a, change-18) the change guide and the core's change on every pass, outside the trip-fetch
                // gate: its board is kept 120 s, so no new ask (`RideTick`)
                RideStore.state.value?.let { cs ->
                    val at = RideTick.atChange(cs.index, cs.vehicleTripId, cs.changeArrived, cs.phase == Phase.SLEEPING)
                    if (RideTick.changeDue(cs.index, cs.trip.rides.size, at)) updateChangeGuide(now, tripEvery)
                }
                gpsTier(now)                    // (0.10.9: time brings the stop, or the next ride, near without a fix)
                notifyRide(force = false)
                // (A3) the ride's network tick: friends get your trip (and their trips and lines come in), no loop of its own
                nl.haltewekker.friends.FriendTravelShare.tick(applicationContext)
            }
            delay(if (RideStore.state.value?.vehicleTripId == null) 15_000 else 30_000)
        }
    }

    private fun ring(why: String, fire: WakeRule.Fire? = null, fromQuiet: Boolean = false) {
        val s = RideStore.state.value ?: return
        // (Berlin, 0.24.0) `fromQuiet`: the backup on a quiet leg to a stop in Germany (`backupDue`), awake but not rung
        if (s.phase != Phase.SLEEPING && !(fromQuiet && s.phase == Phase.AWAKE)) return
        // (0.21.23, iOS 0.54.21 `ArrivalAlert`) a stop you acknowledged never rings again on this trip
        val key = s.leg?.to?.let { ArrivalAlert.stopKey(it.lat, it.lon) }
        if (key != null && key in s.ackedStops) {
            rideLogOnce("acked|$key", 120.0, "alert · not again: acknowledged for this stop · $why")
            RideStore.update(this) { it.copy(phase = Phase.AWAKE) }
            sendTravel()                                    // (travel S1b) a phase change
            notifyRide(force = true)
            return
        }
        // how loud by whether you're clearly awake: the app in front, the card; unlocked, a notification; locked, the alarm
        val a = ArrivalAlert.Input(alertScreen(), gentleWhenAwake = true, acked = false, metres = s.distance, startedMetres = s.distance)
        val level = ArrivalAlert.decide(a)
        FieldLog.ride(ArrivalAlert.why(a, level) + " · " + why)
        alertJob?.cancel(); alertJob = null
        if (level.gentle) { gentleRing(why, fire, level); return }
        val st = app.store.settings.value
        // (0.10.25, iOS 0.43.4 `RingRule`) no headphones: vibration only, unless "Out loud this ride"
        val quiet = RingRule.quiet(st.headphonesOnly, AudioRoute.privateOutput(this), s.loudThisRide)
        val leg = s.leg
        FieldLog.ride(FieldFormat.rideRing(why, s.distance, Iso.now() - s.legStart, s.legStartMetres ?: startMetres(s)))
        val minutes = (fire as? WakeRule.Fire.Time)?.minutes
        RideStore.update(this) { it.copy(phase = Phase.ALARM, quiet = quiet, note = null, roughGPS = false, reducedGPS = false, changeLowGPS = false, ringMinutes = minutes, rangAt = Iso.now(), againSent = false, wakeNoted = false,
            alertLevel = ArrivalAlert.Level.FULL.raw, alertSince = null) }
        stopReckon()
        cancelBackup()
        requestLocation(RideGPS.intervalMs(false))
        // (0.10.7, iOS 0.42.9) every ring rings the same way (the alarm's notification, full screen, Stop alarm); without
        // headphones it stays vibration only, out loud after a minute only with "Out loud if I don't stop it" on
        AlarmPlayer.ring(this, if (st.announce && leg != null) WakeRules.announcement(leg.toStop, leg.isTrain, true) else null, quiet,
            loudLater = WakeRules.loudLater(quiet, st.outLoudLater))
        RideStore.state.value?.let { Notifications.post(this, Notifications.ALARM_ID, Notifications.alarm(this, it, backup = why.startsWith("backup")), WristNotice.ALARM_ID) }
        scope.launch { delay((WristNotice.AGAIN_AFTER * 1000).toLong() + 500); ringAgain() }
        sendTravel()                                        // (travel S1b) a phase change, once the alarm rings (S1b review)
        notifyRide(force = true)
    }

    /**
     * (0.21.23, iOS 0.54.21 `ArrivalAlert`) You're clearly awake: no alarm. The app in front, a strong buzz and the card
     * ("Get off at … · next stop", Got it); unlocked with the app behind, a notification with its normal sound. Watched
     * every 5 s (and on each fix): not acknowledged in time, by the final distance, or locked meanwhile, it rings as usual.
     */
    private fun gentleRing(why: String, fire: WakeRule.Fire?, level: ArrivalAlert.Level) {
        val s = RideStore.state.value ?: return
        val st = app.store.settings.value
        val quiet = RingRule.quiet(st.headphonesOnly, AudioRoute.privateOutput(this), s.loudThisRide)
        FieldLog.ride(FieldFormat.rideRing("$why, ${level.title}: no alarm, as usual if not acknowledged in ${ArrivalAlert.ESCALATE_AFTER.toInt()} s",
            s.distance, Iso.now() - s.legStart, s.legStartMetres ?: startMetres(s)))
        val minutes = (fire as? WakeRule.Fire.Time)?.minutes
        RideStore.update(this) { it.copy(phase = Phase.ALARM, quiet = quiet, note = null, roughGPS = false, reducedGPS = false, changeLowGPS = false, ringMinutes = minutes,
            rangAt = Iso.now(), againSent = true, wakeNoted = false, alertLevel = level.raw, alertSince = Iso.now(), alertStartMetres = s.distance) }
        stopReckon()
        cancelBackup()
        requestLocation(RideGPS.intervalMs(false))
        if (level == ArrivalAlert.Level.IN_APP) strongBuzz() else RideStore.state.value?.let { Notifications.post(this, Notifications.ALARM_ID, Notifications.gentle(this, it), WristNotice.ALARM_ID) }
        alertJob = scope.launch { while (isActive) { delay(5_000); if (!checkAlert()) break } }
        sendTravel()                                        // (travel S1b) a phase change, once the wake-up is out (S1b review)
        notifyRide(force = true)
    }

    /** (0.21.23) The gentle wake-up as things are now (`ArrivalAlert.decide`). False: nothing to watch any more. */
    private fun checkAlert(): Boolean {
        val s = RideStore.state.value ?: return false
        val cur = s.alert
        if (!cur.gentle || s.phase != Phase.ALARM) return false
        val a = ArrivalAlert.Input(alertScreen(), true, false, cur, s.alertSince?.let { Iso.now() - it }, s.distance, s.alertStartMetres)
        val next = ArrivalAlert.decide(a)
        if (next == cur) return true
        FieldLog.ride(ArrivalAlert.why(a, next) + " (was ${cur.title})")
        if (next == ArrivalAlert.Level.FULL) { escalate(); return false }
        RideStore.update(this) { it.copy(alertLevel = next.raw) }
        if (next == ArrivalAlert.Level.NOTIFY) RideStore.state.value?.let { Notifications.post(this, Notifications.ALARM_ID, Notifications.gentle(this, it), WristNotice.ALARM_ID) }
        notifyRide(force = true)
        return true
    }

    /** (0.21.23) The gentle one wasn't acknowledged: the alarm as usual (the sound by the headphone rules), its repeat after 30 s. */
    private fun escalate() {
        alertJob = null
        val s = RideStore.state.value ?: return
        val st = app.store.settings.value
        val leg = s.leg
        val quiet = RingRule.quiet(st.headphonesOnly, AudioRoute.privateOutput(this), s.loudThisRide)
        FieldLog.ride(FieldFormat.rideRing("not acknowledged: rings as usual" + if (quiet) ", no headphones: vibration only" else "",
            s.distance, Iso.now() - s.legStart, s.legStartMetres ?: startMetres(s)))
        RideStore.update(this) { it.copy(alertLevel = ArrivalAlert.Level.FULL.raw, quiet = quiet, rangAt = Iso.now(), againSent = false) }
        AlarmPlayer.ring(this, if (st.announce && leg != null) WakeRules.announcement(leg.toStop, leg.isTrain, true) else null, quiet,
            loudLater = WakeRules.loudLater(quiet, st.outLoudLater))
        RideStore.state.value?.let { Notifications.post(this, Notifications.ALARM_ID, Notifications.alarm(this, it), WristNotice.ALARM_ID) }
        scope.launch { delay((WristNotice.AGAIN_AFTER * 1000).toLong() + 500); ringAgain() }
        notifyRide(force = true)
    }

    /** (0.21.23) The app in front; the screen on and unlocked with it behind; or locked (or the screen off). */
    private fun alertScreen(): ArrivalAlert.Screen {
        val pm = getSystemService(android.os.PowerManager::class.java)
        val km = getSystemService(android.app.KeyguardManager::class.java)
        val unlocked = (pm?.isInteractive ?: false) && !(km?.isKeyguardLocked ?: true)
        return when {
            !unlocked -> ArrivalAlert.Screen.LOCKED
            RideStore.appInFront -> ArrivalAlert.Screen.FOREGROUND
            else -> ArrivalAlert.Screen.UNLOCKED
        }
    }

    /** (0.21.23) A strong buzz in the app, three pulses. */
    private fun strongBuzz() {
        try {
            val v = if (Build.VERSION.SDK_INT >= 31) getSystemService(android.os.VibratorManager::class.java)?.defaultVibrator
                else @Suppress("DEPRECATION") getSystemService(android.os.Vibrator::class.java)
            v?.vibrate(android.os.VibrationEffect.createWaveform(longArrayOf(0, 220, 120, 220, 120, 320), -1))
        } catch (_: Exception) {}
    }

    /**
     * (0.21.23, 0.21.27, iOS 0.54.21/0.54.25 `RideEta.Trust`) The time at your stop the screens show, from `here`, by the
     * order of trust: a live time for this trip at your stop (Transitous's, else OVapi's trip updates), else the
     * timetable later by how late it passed its last stops (`RideEta.Late`); the distance left moves it only when it
     * can't be (`RideEta.impossible`). 9 December the 30 km/h floor made iOS's 158 "+11 · 09:44" against the bus's 09:35.
     * The prediction (`eta`) stays as it came; the wake rule goes by its own live time. Also how far along by the road.
     */
    private fun reconcileEta(here: GeoPoint?, now: Double) {
        val s = RideStore.state.value ?: return
        val key = "${s.index}|${s.vehicleTripId ?: ""}"
        if (key != etaKey) { etaKey = key; etaTrust = RideEta.Trust(); etaLate = RideEta.Late(); etaSamples.clear() }
        val to = s.leg?.to
        if (s.vehicleTripId == null || to == null || !(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE || s.phase == Phase.ALARM)) {
            if (s.shownEta != null || s.routeProgress != null || s.etaSource != null)
                RideStore.update(this) { it.copy(shownEta = null, routeProgress = null, etaSource = null, etaDelay = null, etaSched = null) }
            travelRoad = null; sendTravel()                 // (travel S1b) no vehicle yet, or not riding
            return
        }
        val route = wakeRoute.takeIf { it.size >= 2 }
        val pr = if (route != null && here != null) Geo.project(here, route)?.takeIf { it.crossTrack <= RouteLeft.OFF_ROUTE } else null
        val total = route?.let { Geo.length(it) }
        val along = if (pr != null && total != null) maxOf(0.0, total - pr.along) else null
        val remaining = along ?: s.distance
        val progress = RideEta.progress(along, total)
        if (remaining != null) {
            if (etaSamples.lastOrNull()?.let { now - it.t >= 5 } != false) etaSamples.add(RideEta.Sample(now, remaining))
            etaSamples.removeAll { now - it.t > RideEta.SPEED_WINDOW + 60 }
        }
        // how late it passed its stops: only along its road (the stops are measured along it), only this trip's
        val own = etaTripId == s.vehicleTripId
        val stops = if (own) etaTripStops else emptyList()
        if (along != null && stops.isNotEmpty()) etaLate.note(RideEta.Sample(now, along), stops)
        val late = if (along != null && stops.isNotEmpty()) etaLate.lateness(stops, now) else null
        val predicted = s.legArrival
        val ov = ovLive?.takeIf { own && now - it.second <= RideEta.OV_FRESH }?.first
        val live = wakeLive?.first ?: ov
        // the timetable at your stop: its own trip's, else (no live time anywhere) the prediction, which is it then
        val sched = (if (own) etaSchedAt else null) ?: if (live == null && !(own && etaTripLive)) predicted else null
        val gps = s.speed?.takeIf { it > RideEta.MOVING_FROM }
        val speed = RideEta.speed(etaSamples, now) ?: gps
        val left = if (route != null && pr != null && total != null) etaStops.count { p ->
            val q = Geo.project(p, route)
            q != null && q.crossTrack <= 100 && q.along > pr.along + 30 && q.along < total - 50
        } else 0
        val pick = etaTrust.update(now, live, sched, late, remaining, speed, left, s.leg?.isTrain == true)
        val next = pick?.eta
        val was = s.shownEta
        val wasSource = s.etaSource
        val source = pick?.source?.raw
        if (next != was || progress != s.routeProgress || source != wasSource || pick?.delay != s.etaDelay || sched != s.etaSched)
            RideStore.update(this) { it.copy(shownEta = next, routeProgress = progress, etaSource = source, etaDelay = pick?.delay, etaSched = sched) }
        if (pick != null && source != wasSource) {
            val wasEnum = RideEta.Source.entries.firstOrNull { it.raw == wasSource }
            FieldLog.ride(RideEta.sourceLog(pick, Notifications.time(pick.eta), wasEnum, was?.let { Notifications.time(it) }))
            if (pick.source == RideEta.Source.PHYSICS && predicted != null && remaining != null)
                FieldLog.ride(RideEta.log(Notifications.time(pick.eta), Notifications.time(predicted), remaining, speed, left))
            notifyRide(force = true)
        }
        if (next != was && (next == null || was == null || abs(next - was) >= 30)) scheduleBackup()
        travelRoad = TravelSnapshot.Road(along, total, wakeRouteOwner.takeIf { route != null }, left)   // (travel S1b)
        sendTravel()
    }

    /** (0.21.27, iOS 0.54.25) This leg of its own trip: its stops from where you got on to yours, by the metres along its
     *  road to your stop and their timetable times; the timetable's time at your stop; your stop's id. */
    private fun noteEtaTrip(w: OnBoardLook.WakeTrip, tripId: String) {
        val t = w.trip ?: return
        if (etaTripId != tripId) { etaTripReset(); etaTripId = tripId }
        val mine = w.mine
        val route = w.route.takeIf { it.size >= 2 }
        if (mine < 0 || mine >= t.stops.size || w.board > mine || route == null) { etaTripReset(); return }
        val total = Geo.length(route)
        val out = ArrayList<RideEta.Stop>()
        for (i in w.board..mine) {
            val st = t.stops[i]
            val at = if (i == mine) st.scheduledArrival ?: st.scheduledDeparture else st.scheduledDeparture ?: st.scheduledArrival
            if (at == null) continue
            val rem = if (i == mine) 0.0 else Geo.project(st.point, route)?.takeIf { it.crossTrack <= 150 }?.let { maxOf(0.0, total - it.along) } ?: continue
            out.add(RideEta.Stop(rem, at))
        }
        etaTripStops = out
        etaSchedAt = t.stops[mine].scheduledArrival ?: t.stops[mine].scheduledDeparture
        etaStopId = t.stops[mine].stopId
        etaTripLive = t.live && !w.saved
        etaMine = mine; etaTripSaved = w.saved              // (travel S1b) your stop's call in it
        if (etaTripLive) ovLive = null
    }

    /** (0.21.27, iOS 0.54.25) No live time from Transitous for the bus you're on: OVapi's trip updates for your stop
     *  (`TripUpdatesFeed`, the dock's: at most once a minute for everyone), asked every [RideEta.OV_EVERY]. */
    private fun askTripUpdate(now: Double) {
        val s = RideStore.state.value ?: return
        val id = s.vehicleTripId ?: return
        val sch = etaSchedAt ?: return
        if (etaTripId != id || s.leg?.isTrain == true || etaTripLive || etaStopId.isEmpty() || now - ovAskedAt < RideEta.OV_EVERY) return
        ovAskedAt = now
        val line = s.vehicleLine ?: s.leg?.line ?: ""
        val stopId = etaStopId
        scope.launch {
            // (0.23.3, power P4) asked first from the relay for your line (at most RELAY_WAIT s), then OVapi's whole feed
            // with the 8 s it always had: the limit grows by the relay's own
            val limit = 8_000L + (nl.haltewekker.live.TripLines.RELAY_WAIT * 1000).toLong()
            val a = try { kotlinx.coroutines.withTimeoutOrNull(limit) { nl.haltewekker.live.TripUpdatesFeed.arrival(id, stopId, sch, line) } } catch (_: Exception) { null }
            if (RideStore.state.value?.vehicleTripId != id || etaTripId != id) return@launch
            if (a != null) ovLive = a to Iso.now()
            if (a != null) ovLiveOwner = id                 // (travel S1b) whose time it is
            reconcileEta(fixes.lastOrNull()?.p, Iso.now())
        }
    }

    /** (A7, iOS 0.37.1) the one repeat, 30 s after it rang while it still rings ("Still ringing: …"). */
    private fun ringAgain() {
        val s = RideStore.state.value ?: return
        val at = s.rangAt ?: return
        if (!WristNotice.againDue(at, Iso.now(), s.phase == Phase.ALARM, s.againSent)) return
        RideStore.update(this) { it.copy(againSent = true) }
        Notifications.post(this, Notifications.ALARM_ID, Notifications.alarm(this, s.copy(ringMinutes = WristNotice.secsAtAgain(s.ringMinutes?.times(60.0))?.let { kotlin.math.ceil(it / 60).toInt() }), again = true), WristNotice.AGAIN_ID)
    }

    private fun stopAlarm() {
        AlarmPlayer.stop(this)
        Notifications.cancel(this, Notifications.ALARM_ID)
        Notifications.cancelTag(this, WristNotice.ALARM_ID, Notifications.ALARM_ID)
        Notifications.cancelTag(this, WristNotice.AGAIN_ID, Notifications.ALARM_ID)
        val s = RideStore.state.value ?: return
        if (s.phase != Phase.ALARM) return
        // (0.21.23, iOS 0.54.21) acknowledged (Got it, Stop alarm, the notification opened or swiped away): nothing rings
        // again for this stop
        alertJob?.cancel(); alertJob = null
        val key = s.leg?.to?.let { ArrivalAlert.stopKey(it.lat, it.lon) }
        FieldLog.ride("alert · acknowledged (${s.alert.title}): nothing rings again for this stop")
        RideStore.update(this) { it.copy(alertLevel = ArrivalAlert.Level.NONE.raw, alertSince = null,
            ackedStops = if (key == null || key in it.ackedStops) it.ackedStops else it.ackedStops + key) }
        noteWakeOutcome(s, stopped = true)
        if (app.store.settings.value.ringAtStop) RideStore.update(this) { it.copy(phase = Phase.AWAKE) } else legDone("alarm stopped")
        sendTravel()                                        // (travel S1b) a phase change
        notifyRide(force = true)
    }

    private fun arrive() {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val st = app.store.settings.value
        val next = s.trip.rides.getOrNull(s.index + 1)
        FieldLog.ride(FieldFormat.rideArrive(if (s.quietLeg) "by GPS, quietly" else "by GPS", s.distance, s.accuracy, Iso.now() - s.legStart, s.legStartMetres))
        legDone(if (s.quietLeg) "by GPS, quietly" else "by GPS")
        val quiet = RingRule.quiet(st.headphonesOnly, AudioRoute.privateOutput(this), s.loudThisRide)
        AlarmPlayer.chime(this, if (st.announce) WakeRules.announcement(leg.toStop, leg.isTrain, false) else null, quiet)
        Notifications.arrived(this, leg.toStop, s = s, then = next?.let {
            "Next: ${if (it.isTrain) it.line else "bus ${it.line}"} at ${Notifications.time(it.departure)} from ${it.fromStop}" +
                (it.platform?.let { p -> ", platform $p" } ?: "")
        } ?: "Get off here: your trip is done.")
    }

    /** (0.10.26, iOS 0.43.5) "Was it full?" held back until the leg has really ended (or the trip is over). */
    private var pendingBusy: Triple<String, String, Double>? = null

    private fun legDone(why: String = "by hand") {
        val s0 = RideStore.state.value ?: return
        val now = Iso.now()
        // (A6, iOS 0.35) how late this ride got you to its stop, for the leaderboard's "the 305 was 18 min late"
        s0.leg?.let { l -> noteLegDone(s0, l, now) }
        s0.leg?.let { l ->
            val lateMin = (minOf(now, s0.legArrival ?: now) - l.scheduledArrival) / 60
            if (lateMin >= 1 && lateMin <= 600) {
                val line = if (l.isTrain) nl.haltewekker.friends.TransitLabel.train(s0.vehicleLine ?: l.line, l.name) else (s0.vehicleLine ?: l.line)
                val had = s0.lateLine?.let { ln -> s0.lateMins?.let { ln to it } }
                val w = nl.haltewekker.friends.ScoreRules.worse(had, line to Math.round(lateMin * 10) / 10.0)
                RideStore.update(this) { it.copy(lateLine = w.first, lateMins = w.second) }
            }
        }
        // (A7, iOS 0.38/0.39.1) a ride it found by itself, ridden to the leg's end: your usual line, only the planned line
        // (travel S7 fix, match-5) the line of the ride you meant, never the guess the app started on or switched the leg to
        s0.leg?.let { l ->
            val line = s0.vehicleLine ?: l.line
            val m = meantRide(s0, s0.index)
            if (s0.vehicleTripId != null && (s0.vehicleSource == VehicleSource.BY_GPS || s0.vehicleSource == VehicleSource.BY_TIMES) &&
                now - s0.legStart >= 120 && nl.haltewekker.match.UsualLine.learnsFound(line, l.isTrain, m?.line, m?.isTrain)) learnLine(line, l.isTrain, l.departure, nl.haltewekker.match.UsualLine.CONFIRMED)
        }
        // (0.10.14, iOS 0.42.18) off a bus after a real ride: the quiet "Was it full?" (the busy-bus warning learns from it)
        // (0.10.26, iOS 0.43.5) only once the leg has really ended (`BusyAsk`): a wake-up stopped before the stop waits
        val busyNow = nl.haltewekker.travel.BusyAsk.timing(why, s0.phase == Phase.ALARM, null) == nl.haltewekker.travel.BusyAsk.Timing.NOW
        if (busyNow) pendingBusy?.let { p -> pendingBusy = null; try { nl.haltewekker.travel.BusyStore.ask(this, p.first, p.second, p.third) } catch (_: Exception) {} }
        s0.leg?.let { l ->
            if (!l.isTrain && now - s0.legStart >= 180) {
                if (busyNow) try {
                    nl.haltewekker.travel.BusyStore.ask(this, s0.vehicleLine ?: l.line, l.fromStop, l.scheduledDeparture)
                } catch (_: Exception) {}
                else { pendingBusy = Triple(s0.vehicleLine ?: l.line, l.fromStop, l.scheduledDeparture); FieldLog.ride("busy ask · later ($why)") }
            }
        }
        choice.clear(); chooseJob?.cancel(); chooseJob = null
        Notifications.cancelTag(this, Notifications.ASK_TAG, Notifications.NEWS_ID + 3)
        gpsRuns = emptyMap(); rivalAt = 0.0; departure = null
        RideStore.update(this) { it.copy(choosing = emptyList(), ask = null, otherAtStop = null, wrongBus = null, readyTold = false, nextStop = null, delayMin = null,
            doorSide = null, doorKey = null) }
        val s = RideStore.state.value ?: return
        look.reset()
        etaAt = 0.0
        resetLegWake()
        // (0.10.20, iOS 0.42.25) the last leg's notices are old now (the arrival posted after this stays)
        Notifications.drop(this, if (s.index + 1 < s.trip.rides.size) NoticeExpiry.Moment.LEG_STARTED else NoticeExpiry.Moment.STOP_PASSED)
        Notifications.cancelNextLeg(this)                   // (Improve wave 1, A3) the leg it asked about is over
        if (s.index + 1 < s.trip.rides.size) {
            RideStore.update(this) {
                // (travel S1c) the leg's end clears the vehicle through its one write (`setVehicle`)
                setVehicle(it.copy(index = it.index + 1, phase = Phase.SLEEPING, legStart = now,
                    eta = null, shownEta = null, routeProgress = null, etaSource = null, etaDelay = null, etaSched = null, alertLevel = "none", alertSince = null, distance = null, quiet = false, note = null, roughGPS = false, reducedGPS = false, changeLowGPS = false,
                    ringMinutes = null, reckoning = false, changeArrived = now, changeFromVehicle = s.vehicleTripId, quietLeg = false, legStartMetres = null,
                    headsign = null, stayOnTo = null, better = null, offWords = null, offLooking = false, offNone = false), null, null, null, VehicleSource.NONE)
            }
            requestLocation(RideGPS.intervalMs(false))
            waitAnchor = null                   // (0.10.9) standing at the change counts from here
            // (Improve wave 1, A2) the next leg's backup from nothing: the last leg's "armed before the arrival" stays there
            cancelBackup(); scheduleBackup()
            sendTravel()                                    // (travel S1b) the next leg, asleep, once its backup is set (S1b review)
        } else {
            RideStore.update(this) { it.copy(phase = Phase.FINISHED) }
            gpsFinished()                                   // (0.23.1, power P2 and-gps-L9) no GPS of its own for the last 90 s
            // (A4) a trip from Home to School (or back) on your own board, for the leaderboard with friends
            RideStore.state.value?.let { nl.haltewekker.friends.ScoreLog.finished(this, it, now); delayClaim(it) }
            cancelBackup()
            scope.launch { delay(90_000); if (RideStore.state.value?.finished == true) end(byHand = false) }
            sendTravel()                                    // (travel S1b) a phase change, after the backup is off (S1b review)
        }
        notifyRide(force = true)
    }

    /**
     * (0.23.1, power P2 and-gps-L9, iOS `GPSPolicy` .finished -> .off) After the last stop: the trip's GPS off, only the
     * fixes others ask for (the passive provider), until the ride ends 90 s later. No alarm is due; the arrival fix stays.
     */
    @SuppressLint("MissingPermission")
    private fun gpsFinished() {
        stopReckon()
        try { lm.removeUpdates(listener) } catch (_: Exception) {}
        netOff()
        intervalMs = RideThrift.FINISHED_MS
        logGpsOff()
        if (hasLocation()) try { lm.requestLocationUpdates(LocationManager.PASSIVE_PROVIDER, 10_000L, 0f, listener, Looper.getMainLooper()) } catch (_: Exception) {}
        FieldLog.ride("gps · after the last stop: off (only fixes others ask for)")
    }

    private fun onIt() {
        val s0 = RideStore.state.value ?: return
        val leg = s0.leg ?: return
        FieldLog.ride(FieldFormat.handPick(FieldFormat.vehicle(leg.line, leg.tripId, leg.isTrain), vehicleText(s0), s0.distance, null))
        handPicked(leg.tripId, leg.line, leg.isTrain) // TC: hand S2b
        notifyRide(force = true)
    }

    private fun setWakeKm(km: Double) {
        RideStore.update(this) { s ->
            val l = s.wakeKm.toMutableList()
            if (s.index < l.size) l[s.index] = km
            s.copy(wakeKm = l)
        }
        backupScheduledFor = null
        scheduleBackup()
        notifyRide(force = true)
    }

    /** (0.23.2, power P3 2.2) Why the next [end] ends the trip, for its log line (`TripEnd`); null: by hand, by itself or
     *  after the last stop, as before. */
    private var endWhy: String? = null

    private fun end(byHand: Boolean) {
        val why = endWhy; endWhy = null
        pendingBusy?.let { p -> pendingBusy = null; try { nl.haltewekker.travel.BusyStore.ask(this, p.first, p.second, p.third) } catch (_: Exception) {} }
        RideStore.state.value?.let { s -> FieldLog.ride(FieldFormat.rideEnd(why ?: if (s.finished) "after the last stop" else if (byHand) "by hand" else "by itself")) }
        FieldLog.flush()
        RideStore.state.value?.let { s ->
            // (0.21.31, iOS 0.54.29) the one you rode, at a change the one the leg before rode: not again by itself
            val now = Iso.now()
            val left = s.vehicleTripId ?: s.changeFromVehicle.takeIf { s.index > 0 }
            if (left != null) endedRides = endedRides.filter { now - it.value < WaitStart.ENDED_FOR } + (left to now)
            rideEndedAt = now
            AutoStart.noteEnd(this, fixes.lastOrNull()?.p ?: if (s.finished) s.trip.last.to else null)
            if (byHand && !s.finished) {
                // not started again by itself; offered to go on with while you're on the way (TripResume)
                AutoStart.block(this, listOfNotNull(s.vehicleTripId, s.leg?.tripId, left))      // (0.21.31) at a change: the one you got off
                val atChange = s.index > 0 && s.vehicleSource == VehicleSource.NONE && s.phase == Phase.SLEEPING
                // (travel S6b, logs-13) only after a leg you were on: the core's rule (`Project.resume`: a confirmed vehicle,
                // or more than 500 m from its first stop), never one ended at its first stop before you got on. (S6b fix, as
                // iOS `phase == .transfer || ...`) At a change the leg before was ridden: the next leg is offered there too,
                // though the frame's ride is the next leg's, with no vehicle yet, at its first stop.
                val mayGoOn = atChange || nl.haltewekker.travelcore.Project.resume(TravelHost.frame.value.ride) == true
                if (mayGoOn) TripResume.leg(atChange, false, if (atChange) s.index - 1 else s.index, s.trip.rides.size)?.let {
                    ResumeStore.set(this, ResumeOffer(s.trip, s.destination, it, Iso.now(), s.startedAt, s.firstLeg, s.startLat, s.startLon, s.startFixAt))
                }
            }
        }
        AlarmPlayer.stop(this)
        cancelBackup()
        Notifications.drop(this, NoticeExpiry.Moment.RIDE_ENDED)      // (0.10.20, iOS 0.42.25)
        Notifications.cancelNextLeg(this)                             // (Improve wave 1, A3)
        Notifications.cancel(this, Notifications.ALARM_ID)
        Notifications.cancelTag(this, WristNotice.ALARM_ID, Notifications.ALARM_ID)
        Notifications.cancelTag(this, WristNotice.AGAIN_ID, Notifications.ALARM_ID)
        Notifications.cancelTag(this, Notifications.ASK_TAG, Notifications.NEWS_ID + 3)
        choice.clear(); chooseJob?.cancel()
        RideCacheStore.clear(this)
        RideStore.set(this, null)
        travelEnd()                                         // (travel S1b) the core's ride ends with it
        movingWith = null; choicePool = null      // (travel S3b) the change's memory goes with the ride (`switchedLegs` with its state)
        stopRide()
    }

    private fun stopRide() {
        if (watch.watching) stopWatch("stopped")
        unwatchHeadphones()
        unwatchScreen()
        tick?.cancel()
        PlatformWatch.clear()
        stopReckon()
        nl.haltewekker.motion.StepMotion.stop()
        try { lm.removeUpdates(listener) } catch (_: Exception) {}
        netOff()
        intervalMs = 0
        logGpsOff()
        AlarmPlayer.release()               // (0.23.1, power P2 and-ui-L11) no ride: the speech engine goes (never while it rings)
        nl.haltewekker.logs.BatteryLogStore.rideEnd()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    /** (0.10.1) `PlatformWatch`: quiet while you sleep on the ride, with sound when you're awake; the trip gets the new platform. */
    private suspend fun platformLook(now: Double) {
        val s = RideStore.state.value ?: return
        // (0.19.1) NS says a train still to come ends before your stop: told once (`TrainNoticeStore`), beside the ride
        scope.launch { try { TrainNoticeStore.look(this@RideService, s.trip.rides.drop(s.index)) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) {} }
        val codes = nl.haltewekker.friends.NSCodes.get(this)
        PlatformWatch.tick(s, now, { r -> codes.railCode(r.fromId, r.fromStop, r.fromLat, r.fromLon) }, { Notifications.time(it) }) { a ->
            val sleeping = RideStore.state.value?.phase == Phase.SLEEPING
            PlatformWatch.post(this, a, quiet = sleeping)
            FieldLog.ride(if (a.cancelled) "a train of the trip is cancelled · told" else "a train's platform changed · told" + if (sleeping) " quietly" else "")
            RideStore.update(this) { it.copy(trip = PlatformWatch.applied(it.trip, a), platformNote = "${a.title}: ${a.body}") }
            notifyRide(force = true)
        }
    }

    /**
     * (travel S1b, SPEC 3.4) The leg as the core reads it, sent as a `ride` event (`TravelSnapshot`): after each
     * `reconcileEta` (each good fix, each trip answer, each OVapi answer), on every phase change, when the vehicle's own
     * calls come in, and from the tick or the notification when the leg, its vehicle or the phase moved without one
     * ([travelSync]). Nothing it sends changes an alarm or wake input; the frame it gets back feeds the dock and the
     * notification.
     */
    private fun sendTravel() {
        val s = RideStore.state.value ?: return
        val now = Iso.now()
        seedItinerary(s, now)                               // (travel S7) the core holds this trip's rides
        val road = travelRoad
        val kept = TravelSnapshot.Kept(wakeLive, wakeLiveOwner, wakeLiveAsOf, etaTripId, etaTripSaved, etaSchedAt, etaMine, etaTripStops,
            ovLive, ovLiveOwner, callsAlong(), road?.along, road?.total, road?.owner, road?.left, nextStopOwner, routeVersion,
            liveCached = wakeLiveCached,
            // (travel S1c, rules 2 and 11) iRail laid its times over the vehicle's answer; NS's "ends early" for the
            // leg's planned train, from its board as already read (no new ask)
            overlaid = s.vehicleTripId?.let(Transit::overlaid) ?: false,
            cutAt = travelCutAt(s),
            anchor = travelAnchor(s, now))
        // (S1b review) an error building the snapshot never stops the caller (a ring, the next leg's backup): logged once
        val i = TravelHost.guard("snapshot") { TravelSnapshot.build(s, kept, now, TravelHost.tz(now)) } ?: return
        travelLast = i
        travelSent = travelSig(s)
        travelEffects(TravelHost.send(nl.haltewekker.travelcore.Event.Ride(i)))
    }

    /** (travel S4) The vehicle's calls placed on its road, kept while neither changes (projecting is not free). */
    private var alongMemo: Triple<nl.haltewekker.travelcore.CallsIn, List<GeoPoint>, nl.haltewekker.travelcore.CallsIn?>? = null
    private var alongMine: Int? = null

    /**
     * (travel S4, SPEC 4.10) The vehicle's calls with their metres along its road (`TravelSnapshot.alongCalls`), so the
     * core puts its stop rows by where the vehicle is; worked out again only when the calls or the road change.
     */
    private fun callsAlong(): nl.haltewekker.travelcore.CallsIn? {
        val c = ownCalls ?: return null
        val road = wakeRoute
        val mine = etaMine
        alongMemo?.let { (mc, mr, out) -> if (mc === c && mr === road && alongMine == mine) return out }
        val out = TravelSnapshot.alongCalls(c, road, wakeRouteOwner, mine)
        alongMemo = Triple(c, road, out)
        alongMine = mine
        return out
    }

    /**
     * (travel S4, SPEC 4.10) The vehicle's own GPS on its road (`TravelSnapshot.anchor`), from OVapi's or NS's positions
     * as last read (`LiveFeeds`: no new ask), only with real positions on; null without one.
     */
    private fun travelAnchor(s: RideState, now: Double): nl.haltewekker.travelcore.AnchorIn? {
        val v = s.vehicleTripId ?: return null
        val leg = s.leg ?: return null
        if (!app.store.settings.value.realPositions) return null
        return try {
            // a train by its number: the planned one's, else the one the trip look found for it
            val f = if (s.vehicleIsTrain ?: leg.isTrain) ((if (v == leg.tripId) RealPositions.trainNumber(leg.num) else null) ?: look.trainNumbers[v])
                ?.let { n -> LiveFeeds.trains[n] }?.let { RealPositions.usable(it, v, now, RealPositions.MATCH_FRESH, LiveNeed.stops(leg)) }
                else RealPositions.usable(LiveFeeds.buses.fixes, v, now, RealPositions.MATCH_FRESH)
            TravelSnapshot.anchor(v, f, wakeRoute, wakeRouteOwner)
        } catch (_: Exception) { null }
    }

    /**
     * (travel S1c, rule 2) NS's "ends early" for this leg's planned train (`TrainNotice.early` on its departure board, as
     * [platformLook]'s `TrainNoticeStore.look` last read it; no new ask), owned by the planned trip: the core cuts the
     * calls only while that trip is the one you're on. Null for a bus leg, a Belgian station or no such notice. (S1c
     * review) Kept for the leg while its train is off the board ([travelCut], `TravelSnapshot.keepCut`): NS drops a train
     * once it has left, so an empty read is not a lifted notice; a row without one is.
     */
    private fun travelCutAt(s: RideState): nl.haltewekker.travelcore.CutAtIn? {
        val leg = s.leg ?: return null
        val code = TrainNoticeStore.code(this, leg) ?: return null
        val row = TrainNoticeStore.row(TrainNoticeStore.rows.value, code, leg.num, leg.scheduledDeparture)
        val kept = TravelSnapshot.keepCut(travelCut, "${s.index}|${leg.tripId}|${leg.scheduledDeparture}", row, leg.tripId)
        travelCut = kept
        return kept.cut
    }

    /** (S1c review) The last cut read for the leg ([travelCutAt]); in memory only, a restart reads the board again. */
    private var travelCut: TravelSnapshot.KeptCut? = null

    /**
     * (travel S1u, U3) What the core asks of the host after a ride snapshot. `adoptWayOn` runs after the call that sent the
     * snapshot has returned (posted to the main thread, as iOS defers it), never inside it: the callers of [sendTravel]
     * ([notifyRide], the tick, [reconcileEta]) go on with what they read before, so the way on is taken only once they
     * are done ([adoptWayOn]). The next snapshot (its leg now ends there) brings the core's notice, which goes out quietly.
     * Nothing else is run here.
     */
    private fun travelEffects(effects: List<nl.haltewekker.travelcore.Effect>) {
        for (e in effects) when (e) {
            is nl.haltewekker.travelcore.Effect.AdoptWayOn -> {
                wayOnPending = e.id
                scope.launch { adoptWayOn(e) }
            }
            is nl.haltewekker.travelcore.Effect.Notice ->
                if (e.kind == "wayOn") Notifications.quiet(this, "wayon", e.title, e.body, RideStore.state.value)
            is nl.haltewekker.travelcore.Effect.Outcome -> recordOutcome(e)
            else -> {}
        }
    }

    /**
     * (travel S3b, SPEC 4.8, change-22, logs-11) The core's outcome of a change, once its next leg is under way: your
     * change odds (`ChangeOdds`) count it only when you made the planned ride or missed it, never when you took another
     * on purpose (a Switch, Faster, a pick by hand). Nothing else is run here.
     */
    private fun recordOutcome(e: nl.haltewekker.travelcore.Effect.Outcome) {
        if (e.outcome != nl.haltewekker.travelcore.Change.OUT_MADE && e.outcome != nl.haltewekker.travelcore.Change.OUT_MISSED) return
        val s = RideStore.state.value ?: return
        val leg = s.trip.rides.getOrNull(e.toLeg - 1) ?: return
        val prev = s.trip.rides.getOrNull(e.toLeg - 2) ?: return
        nl.haltewekker.travel.HabitStore.recordChange(prev.line, leg.line, leg.fromStop, leg.departure, e.outcome == nl.haltewekker.travelcore.Change.OUT_MADE)
    }

    /** (travel S3b) A clock step's effects: only a change's outcome is run from it (the way on comes with a ride snapshot). */
    private fun travelOutcomes(effects: List<nl.haltewekker.travelcore.Effect>) {
        for (e in effects) if (e is nl.haltewekker.travelcore.Effect.Outcome) recordOutcome(e)
    }

    /** (travel S1u) A way on the core adopted and the host hasn't run yet (its effect id): no offer notice meanwhile. */
    private var wayOnPending: String? = null
    /** (travel S1u) The offer notice's title held back while its way on was about to be taken by itself. */
    private var heldOffer: String? = null

    /**
     * (travel S1u, U3) The core's `adoptWayOn`, run: the off-plan way on is taken through the existing "Do this"
     * (`takeBetterStop`), only while it still fits the ride as it stands (`TravelSnapshot.adoptable`: the same leg and
     * vehicle, asleep or awake, that card, its stop still ahead). Else the card stays a "Do this" (logged once).
     */
    private fun adoptWayOn(e: nl.haltewekker.travelcore.Effect.AdoptWayOn) {
        if (wayOnPending == e.id) wayOnPending = null
        val held = heldOffer.also { heldOffer = null }
        val s = RideStore.state.value ?: return
        if (!TravelSnapshot.adoptable(s, e, Iso.now())) {
            val b = s.better ?: return
            rideLogOnce("wayon-no|${e.id}", 3600.0, "better stop · not taken by itself: the ride moved on, or its stop is " +
                "less than ${TravelSnapshot.WAY_ON_AHEAD.toInt()} s ahead · the card stays")
            if (held != null) Notifications.quiet(this, "betterstop", held, b.text, s)
            return
        }
        takeBetterStop(auto = true)
        sendTravel()
    }

    /**
     * (travel S1b review, K15) The trip look found no call of the vehicle near your stop (`wakeTrip` gave nothing): it
     * may not call there at all, also the planned ride on the trip's last leg, where `betterStopLook` asks nothing. Its
     * calls from the answer that look just kept (no new ask), else from the copy saved on the phone, go to the core, so
     * it says "doesn't stop at X" instead of counting down to it by the plan. Nothing else changes.
     */
    private fun keptOwnCalls(v: String, s: RideState?, now: Double) {
        val c = TravelSnapshot.keptCalls(v, Transit.tripKept(v), RideCacheStore.live(v, s?.startedAt, now)) ?: return
        ownCalls = c
        sendTravel()
    }

    /** What, when it moves without a fix or an answer, needs a new snapshot: the phase, the leg, its vehicle, the route. */
    private fun travelSig(s: RideState): String =
        "${s.startedAt}|${s.phase}|${s.index}|${s.vehicleTripId}|${s.vehicleLine}|${s.vehicleSource}|${s.vehicleOwnGps}|${s.headsign}|${s.stayOnTo}|${s.choosing.size}|$routeVersion" +
            "|${TravelSnapshot.farFromBoard(s)}"      // (travel S6b, logs-13) a new snapshot once you are 500 m from the leg's first stop

    /** A new snapshot when [travelSig] moved since the last one; true when one went. */
    private fun travelSync(): Boolean {
        val s = RideStore.state.value ?: return false
        if (travelSig(s) == travelSent) return false
        sendTravel()
        return true
    }

    /** The core's ride as it stands now (brought up to date first), for the notification. */
    private fun travelFrame(): nl.haltewekker.travelcore.RideFrame? {
        travelSync()
        return TravelHost.frame.value.ride
    }

    /** The ride ended: the core's ride ends with it (the frame has no ride; nothing shows a leg). */
    private fun travelEnd() {
        val last = travelLast ?: return
        travelLast = null; travelSent = null; travelRoad = null
        val now = Iso.now()
        TravelHost.send(nl.haltewekker.travelcore.Event.Ride(last.copy(t = now, tz = TravelHost.tz(now), phase = nl.haltewekker.travelcore.RidePhase.ENDED)))
    }

    /**
     * The ongoing notification, again (0.10.9, iOS 0.42.12 `ActivityCadence`): what it says (the phase, the change
     * miss) at once; a meaningful change (the arrival minute, the next stop, the delay, the vehicle, the change line)
     * at most once a minute far from the stop; the distance alone every 3 minutes; anything every 20 s in the last 5
     * minutes. A change held back goes later by itself.
     */
    private fun notifyRide(force: Boolean) {
        val s = RideStore.state.value
        val now = Iso.now()
        // (travel S1b) the leg's words, arrival and distance come from the core's frame (`Project.notification`): what
        // changes when goes by them too
        val f = travelFrame()
        val n = f?.let { TravelHost.guard("notification") { nl.haltewekker.travelcore.Project.notification(it, now) } }
        val say = "${s?.phase}|${s?.index}|${s?.changeMiss}|${s?.platformNote}|${nextLegOffered(s)}"
        val key = "${ActivityCadence.minute(n?.chronometer?.toDouble())}|${f?.nextStop?.name}|${f?.let { nl.haltewekker.travelcore.Project.delayWords(it.arrival) }}|" +
            "${f?.arrival?.stale}|${n?.title}|${s?.vehicleLine}|${s?.changeLine}|${s?.offline}|${s?.reckoning}|${s?.changeSwitch != null}"
        val look = "${f?.distanceText}"
        // (S1b review) how often it goes: by the frame's arrival, else (none bound yet) by the leg's own, as before
        val near = ActivityCadence.near((n?.chronometer?.toDouble() ?: s?.legArrival)?.let { it - now }, s?.phase != Phase.SLEEPING)
        val change = if (force || s?.phase != lastPhase) ActivityCadence.Change.SAY
            else ActivityCadence.change(say != shownSay, key != shownKey, look != shownLook)
        // (0.23.2, power P3 2.9, D2) with the screen off and far from the stop (`RideClock.near`: outside the wake distance
        // and 2 km, more than 5 minutes off, asleep) its times and distance every 3 minutes; what it says at once, always.
        // The screen on (`watchScreen`) or near: as before (`ActivityCadence.gap`)
        val gap = RideClock.lockGap(change, near, nl.haltewekker.friends.RideClockNow.near(this, s, now), screenOn())
        val since = now - lastNotify
        if (gap == null || (since >= 0 && since < gap)) {
            if (gap != null && notifyLater?.isActive != true) {
                val after = maxOf(1.0, gap - maxOf(0.0, since))
                notifyLater = scope.launch { delay((after * 1000).toLong()); notifyLater = null; notifyRide(force = false) }
            }
            return
        }
        notifyLater?.cancel(); notifyLater = null
        lastNotify = now; lastPhase = s?.phase; shownSay = say; shownKey = key; shownLook = look
        Notifications.post(this, Notifications.RIDE_ID, Notifications.ride(this, s, f, now, nextLeg = nextLegOffered(s)))
        // (0.23.0, power P1 M6) counted with why it went: the status, the times and stops, the distance alone
        nl.haltewekker.logs.BatteryLogStore.update(change.name.lowercase().takeIf { change != ActivityCadence.Change.NONE })
    }

    // MARK: (A6) what a leg leaves behind: the kept ride, the check-out reminder, the habits, money back

    /** Fixes since you got off at a change (for the change time and your walking speed). */
    private val changeFixes = ArrayList<Fix>()

    private fun noteChangeWalk(f: Fix) {
        val s = RideStore.state.value ?: return
        val arrived = s.changeArrived ?: return
        if (s.vehicleTripId != null || changeFixes.size > 600) return
        changeFixes.add(f)
        val from = s.leg?.from ?: return
        nl.haltewekker.travel.Habits.changeMinutes(arrived, changeFixes, from)?.let { m ->
            nl.haltewekker.travel.HabitStore.update { it.addChange(m) }
            RideStore.update(this) { it.copy(changeArrived = null) }
        }
    }

    private fun noteLegDone(s: RideState, l: nl.haltewekker.data.Ride, now: Double) {
        val st = app.store.settings.value
        val lateMin = (minOf(now, s.legArrival ?: now) - l.scheduledArrival) / 60
        // the ride kept for Your year in travel (on this phone only)
        val dep = if (l.departure <= now) l.departure else s.legStart
        val metres = if (l.from != null && l.to != null) Geo.metres(l.from!!, l.to!!) else 0.0
        val label = if (l.isTrain) l.name.ifEmpty { l.line } else "Bus ${s.vehicleLine ?: l.line}"
        val coach = if (l.isTrain) nl.haltewekker.friends.FriendTravelShare.coach.value?.n else null
        nl.haltewekker.travel.TravelLogStore.add(this, nl.haltewekker.travel.RideRecord("${(dep).toLong()}|${s.vehicleTripId ?: l.tripId}",
            s.startedAt, dep, now, l.isTrain, label, l.fromStop, l.toStop, nl.haltewekker.travel.TravelYear.km(metres, l.isTrain),
            lateMin.takeIf { it >= 0 && it <= 600 }?.let { Math.round(it * 10) / 10.0 }, coach))
        // the trains' lateness, for money back
        if (l.isTrain) RideStore.update(this) { it.copy(trainLates = it.trainLates + lateMin, trainEndPlanned = l.scheduledArrival, trainEndActual = now) }
        // "Did you check out?" a minute after getting off, where the card wants it (iOS 0.36)
        // (0.10.13) not where you got off in Belgium: no OV-chipkaart there; (Berlin, 0.24.0) nor in Germany
        val offAbroad = l.to?.let { nl.haltewekker.core.Country.abroad("", it.lat, it.lon) } ?: false
        if (st.checkOut && !offAbroad) {
            val rides = s.trip.rides.map { nl.haltewekker.travel.CheckOut.Ride(it.isTrain, it.agency) }
            if (nl.haltewekker.travel.CheckOut.due(s.index, rides)) {
                val next = s.trip.rides.getOrNull(s.index + 1)
                val off = s.vehicleTripId
                nl.haltewekker.travel.TravelNotes.checkOutLater(this, l.toStop, next?.let { l.isTrain to it.isTrain }) {
                    off != null && RideStore.state.value?.vehicleTripId == off
                }
            }
        }
        changeFixes.clear()
    }

    /** The one you got on, found: where you got on, how fast you walked there. */
    private fun noteBoarding(s: RideState, tripId: String, mine: List<Fix>) {
        val leg = s.leg ?: return
        val here = mine.lastOrNull()?.p
        if (s.index == 0 && here != null && leg.from != null && Geo.metres(here, leg.from!!) <= 300)
            nl.haltewekker.travel.HabitStore.update { it.boarded(leg.fromStop) }
        nl.haltewekker.travel.Habits.walkSpeed(changeFixes.ifEmpty { mine })?.let { v -> nl.haltewekker.travel.HabitStore.update { it.addWalk(v) } }
        // (travel S3b, change-22, logs-11) whether you made the change is the core's outcome ([recordOutcome]), never
        // "missed it" for a ride you took on purpose
    }

    /** Money back for a late train (iOS 0.36), once, after the trip. */
    private fun delayClaim(s: RideState) {
        if (!app.store.settings.value.delayClaim || s.trainLates.isEmpty()) return
        // (0.10.13) trains only in Belgium: NS's money back isn't for them (SNCB's own rules aren't told); (Berlin, 0.24.0)
        // nor trains only in Germany (S-Bahn, U-Bahn and trams count as trains here). Netherlands to Berlin: as before
        val trains = s.trip.rides.filter { it.isTrain }
        if (trains.isNotEmpty() && nl.haltewekker.core.Country.allAbroad(trains.flatMap {
                listOf(nl.haltewekker.core.CountryStop(it.fromId, it.fromLat, it.fromLon), nl.haltewekker.core.CountryStop("", it.toLat, it.toLon)) })) return
        val m = nl.haltewekker.travel.DelayClaim.minutesLate(s.trainEndPlanned, s.trainEndActual, s.trainLates)
        if (!nl.haltewekker.travel.DelayClaim.due(m, told = false) || m == null) return
        val (t, b) = nl.haltewekker.travel.DelayClaim.text(m)
        Notifications.link(this, "delayclaim", t, b, nl.haltewekker.travel.DelayClaim.CLAIM_URL)
    }

    // MARK: (A6, iOS 0.33) wake by time; (iOS 0.34) dead reckoning

    private fun resetLegWake() {
        smoother.reset(); lastSpeedFix = null; wakeLive = null; wakeRoute = emptyList(); etaTripReset()
        lastGood = null; stopReckon()
        legClosest = null; awayLooked = false; wakeBeforeAt = null
    }

    // MARK: (0.9.1, iOS 0.42.3) short legs, the first minute, the next leg's planned ride

    private var legClosest: Double? = null                     // the nearest this leg has been to its stop (150 m fixes)
    private var awayLooked = false                             // going away: looked at what's on your road this stretch
    private var wakeBeforeAt: Double? = null                   // the stop before yours, by its times (the vehicle's trip)
    private val logged = HashMap<String, Double>()

    private fun rideLogOnce(key: String, every: Double, text: String) {
        val now = Iso.now()
        logged[key]?.let { if (now - it < every) return }
        if (logged.size > 60) logged.entries.removeAll { now - it.value >= 600 }
        logged[key] = now
        FieldLog.ride(text)
    }

    private fun legOf(s: RideState) = LegAlarm.Leg(s.phase, s.quietLeg, s.readyTold, s.legStartMetres)

    /** This leg is shorter than its wake distance (or 800 m): it never rings (`ShortLeg.isShort`). */
    private fun legIsShort(s: RideState): Boolean = ShortLeg.isShort(LegAlarm.span(s.leg?.from, s.leg?.to), s.wakeMetres)

    /** Awake without the alarm: a short leg (the quiet word comes later), or one that started inside its wake distance. */
    private fun wakeQuietly(short: Boolean, metres: Double, after: Double?) {
        val s = RideStore.state.value ?: return
        if (s.phase != Phase.SLEEPING) return
        FieldLog.ride(if (short) FieldFormat.rideShort(LegAlarm.span(s.leg?.from, s.leg?.to), s.wakeMetres, after) else FieldFormat.rideWake(metres, after))
        RideStore.update(this) { it.copy(phase = Phase.AWAKE, quietLeg = true,
            note = if (short) "A short ride: a quiet word before your stop, no alarm." else "You started close to your stop: it tells you when you're there.") }
        // (Berlin, 0.24.0, `QuietRing`) to a stop in Germany the backup before the arrival stays: underground (the U-Bahn)
        // no fix brings the quiet word. Dutch and Belgian stops: off, as before
        val to = s.leg?.to
        if (to != null && QuietRing.armed(Phase.AWAKE, true, nl.haltewekker.core.Country.german("", to.lat, to.lon))) {
            scheduleBackup()
            val at = backupScheduledFor
            if (at != null) {
                FieldLog.ride("backup · kept on a quiet leg: ${RideStore.state.value?.shownArrival?.let { Math.round(it - at).toString() + " s before the arrival" } ?: "by time"}")
                RideStore.update(this) { it.copy(note = if (short) "A short ride: a quiet word before your stop; the backup alarm still rings by time."
                    else "You started close to your stop: it tells you when you're there; the backup alarm still rings by time.") }
            }
        } else cancelBackup()
        sendTravel()                                        // (travel S1b) a phase change, after the backup is off (S1b review)
        notifyRide(force = true)
    }

    /**
     * The backup alarm's time (AlarmManager): it rings a sleeping leg as always. (Berlin, 0.24.0, `QuietRing`) A quiet leg
     * to a stop in Germany (a short U-Bahn or tram hop, often underground) rings too, once: from then on it is a leg that
     * rang (no quiet word after it), and no sample for the learned wake minutes (they act on Dutch rides too).
     */
    private fun backupDue() {
        val s = RideStore.state.value ?: return
        if (s.phase == Phase.SLEEPING) { ring("backup alarm by time"); return }
        val to = s.leg?.to ?: return
        if (s.phase != Phase.AWAKE || !s.quietLeg || !QuietRing.armed(s.phase, s.quietLeg, nl.haltewekker.core.Country.german("", to.lat, to.lon))) return
        FieldLog.ride("backup · by time on a quiet leg: the alarm, as on a sleeping leg")
        RideStore.update(this) { it.copy(quietLeg = false, readyTold = true) }
        ring("backup alarm by time, a short leg", fromQuiet = true)
        RideStore.update(this) { it.copy(wakeNoted = true) }
    }

    /** (iOS `checkShortNotice`) a quiet leg's "Get off at the next stop": once a leg, not in its first minute. */
    private fun checkShortNotice(d: Double, now: Double) {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val step = LegAlarm.notice(legOf(s), now - s.legStart, LegAlarm.beforeReached(wakeBeforeAt, now), s.legArrival?.let { it - now }, d)
        if (step.act != LegAlarm.Do.NOTICE) return
        RideStore.update(this) { it.copy(readyTold = true) }
        // (Improve wave 1, A4) honest words: a by-time ring of this leg still to come (a German stop keeps the backup on a
        // quiet leg) says so, never "no alarm"
        val (t, b) = ShortLeg.words(WristNotice.stop(leg.toStop), ringsByTime = ringPending(now))
        rideLogOnce("short-ready|${s.index}", 600.0, "get ready · short leg: get off at the next stop (${Math.round(d)} m, leg ${Math.round(now - s.legStart)} s old)")
        Notifications.quiet(this, GetReady.id(s.startedAt, s.index), t, b, s)
        notifyRide(force = true)
    }

    /**
     * (iOS `wrongWay`'s first checks) going away from this leg's stop: the vehicles on your road. The one you're on
     * among them: carry on. The ride the next leg was planned with: this leg is done, the next starts on it. Else it
     * looks again after another stretch (Android plans nothing again from it).
     */
    private suspend fun awayLook(index: Int) {
        val s = RideStore.state.value ?: return
        if (s.index != index) return
        val next = s.trip.rides.getOrNull(index + 1) ?: return
        val now = Iso.now()
        val l = OnBoardLook()
        try { withContext(Dispatchers.Default) { l.look(fixes.toList(), next, now, app.store.settings.value.realPositions) } } catch (_: Exception) {}
        val found = l.lastJudged.filter { it.cost != null }.map { it.id }
        val cur = RideStore.state.value ?: return
        if (cur.index != index) return
        when (val r = LegAlarm.onRoad(found, cur.vehicleTripId, next.tripId, cur.leg?.tripId)) {
            // (travel S2b, SPEC 4.6) a `nextLeg` look of what is on your road, its planned ride the pick: the next leg starts
            // only on the gate's start (`runRide`); held (a tie asked, its timetable not yet), it looks again later
            is LegAlarm.Road.NextLeg -> {
                val judged = l.lastJudged.filter { it.cost != null }
                val rl = RideLook(index, true, next, judged.map { StartLook.judged(it, it.id in l.lastNoOwnAge) }, r.tripId, null, judged, "on its road", fixes.toList(), true, l.lastLines)
                if (!runRide(TravelHost.send(nl.haltewekker.travelcore.Event.Look(rideLook(rl, now))), rl)) { legClosest = cur.distance; awayLooked = false }
            }
            LegAlarm.Road.CarryOn -> { legClosest = cur.distance; awayLooked = false }
            LegAlarm.Road.Nothing -> {
                rideLogOnce("away|$index", 300.0, "away · going away from this leg's stop · ${found.size} on your road, not the next leg's planned ride: looks again later")
                legClosest = cur.distance; awayLooked = false
            }
        }
    }

    /**
     * (iOS 0.42.3 `boardedPlannedNext`) on the ride the next leg was planned with without this leg ending (a short hop
     * to the station, its stop never reached by GPS): this leg is done and the next one starts on it ("next leg"), its
     * alarm armed, the plan kept, nothing to pick. `ownGps` (travel S1u): its own GPS fitted you in the look that found it.
     */
    private fun boardedPlannedNext(tripId: String, line: String, isTrain: Boolean, why: String, ownGps: Boolean) {
        // (travel S2b) reached only from the start gate's `nextLeg` looks (`runRide`)
        val s = RideStore.state.value ?: return
        if (!(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE) || s.index + 1 >= s.trip.rides.size) return
        val now = Iso.now()
        val label = FieldFormat.vehicle(line, tripId, isTrain)
        rideLogOnce("on-next|${s.index}", 120.0, "arrive · already on the next leg's $label ($why): this leg is done")
        FieldLog.ride(FieldFormat.rideArrive("on the next leg's ride", s.distance, s.accuracy, now - s.legStart, s.legStartMetres))
        legDone("on the next leg's ride")
        val cur = RideStore.state.value ?: return
        if (cur.index != s.index + 1) return
        RideStore.update(this) { setVehicle(it.copy(offWords = null, offLooking = false, offNone = false, better = it.better?.takeIf { b -> !b.offPlan }, changeArrived = null), tripId, line, isTrain, VehicleSource.BY_GPS) }
        RideStore.update(this) { it.copy(vehicleOwnGps = tripId.takeIf { ownGps }) }   // (travel S1u) confirmed only by its own GPS
        val leg = cur.leg
        val here = fixes.lastOrNull()?.p
        FieldLog.ride(FieldFormat.rideStart("next leg (its planned ride, $why)", label, if (here != null && leg?.to != null) Geo.metres(here, leg.to!!) else null,
            cur.index + 1, cur.trip.rides.size))
        RideStore.state.value?.let { noteBoarding(it, tripId, fixes.toList()) }
        etaAt = 0.0
        scope.launch { afterFound(tripId, split = false) }
        notifyRide(force = true)
    }

    private fun startMetres(s: RideState): Double? {
        val here = lastGood?.p ?: fixes.lastOrNull()?.p ?: return null
        return s.leg?.from?.let { Geo.metres(here, it) }
    }

    /** Your speed for the time rule, from a good fix (`SpeedSmoother`). */
    private fun noteSpeed(f: Fix) {
        if (f.accuracy < 0 || f.accuracy >= 100) return
        SpeedSmoother.reading(f, lastSpeedFix)?.let { smoother.add(it, f.t) }
        lastSpeedFix = f
    }

    private fun wakeInput(s: RideState, metres: Double, route: Double?, speed: Double?, now: Double): WakeRule.Input? {
        val leg = s.leg ?: return null
        // (A8, iOS 0.39) your setting with what the adaptive wake-up learned on top (never later than you set it)
        val w = WakeBookStore.effective(app.store.settings.value.wake)
        val here = lastGood?.p ?: fixes.lastOrNull()?.p
        return WakeRule.Input(by = w.by, minutes = w.minutes(leg.isTrain), isTrain = leg.isTrain, metres = metres, routeMetres = route,
            wakeMetres = s.wakeMetres, liveArrival = wakeLive?.first, liveAge = wakeLive?.let { now - it.second }, speed = speed,
            fromStartMetres = if (here != null && leg.from != null) Geo.metres(here, leg.from!!) else null, now = now)
    }

    /** What rings this leg now, from a good fix `d` metres from its stop (`WakeRule.decide`; null: nothing yet). */
    private fun wakeFire(f: Fix, d: Double, s: RideState): WakeRule.Fire? {
        val now = Iso.now()
        val i = wakeInput(s, d, RouteLeft.metres(f.p, wakeRoute), smoother.speed(f.t), now) ?: return null
        return WakeRule.decide(i)
    }

    private fun startReckon() {
        if (reckonJob?.isActive == true) return
        reckonJob = scope.launch {
            while (isActive) {
                delay((DeadReckon.EVERY * 1000).toLong())
                reckonStep()
            }
        }
    }

    private fun stopReckon() {
        reckonJob?.cancel(); reckonJob = null
        reckonFrom = null
    }

    /**
     * No good fix for 15 s on a ride with its vehicle known (a tunnel, a dead zone): the place goes on along the
     * vehicle's route from your last good fix at its pace (the distance left over the time to its arrival, else your
     * last speed). Only the time rule may ring on it (`DeadReckon.mayRing`). A good fix ends it (`onLocation`).
     */
    private suspend fun vehicleFixAlong(tripId: String?, leg: nl.haltewekker.data.Ride, route: List<GeoPoint>, now: Double, pace: Double?): Double? {
        if (tripId == null || !app.store.settings.value.realPositions) return null
        val f = try {
            // (Berlin, 0.24.0) a leg in Germany is in neither feed: no download on every tunnel step
            if (LiveNeed.germanTrip(tripId, LiveNeed.stops(leg))) null
            else if (leg.isTrain) RealPositions.trainNumber(leg.num)?.let { n -> LiveFeeds.trainFixes()[n] }?.let { RealPositions.usable(it, tripId, now, 120.0, LiveNeed.stops(leg)) }
            else RealPositions.usable(LiveFeeds.busFixes(), tripId, now, 120.0)
        } catch (_: Exception) { null } ?: return null
        val pr = Geo.project(f.point, route) ?: return null
        if (pr.crossTrack > 150) return null
        val v = f.speed?.takeIf { it.isFinite() && it >= 0 } ?: pace ?: 0.0
        return pr.along + minOf(WakeRule.top(leg.isTrain), v) * minOf(120.0, maxOf(0.0, now - f.at))
    }

    private suspend fun reckonStep() {
        val s = RideStore.state.value ?: run { stopReckon(); return }
        val leg = s.leg ?: return
        if (s.vehicleTripId == null || !(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE)) { stopReckon(); return }
        // (0.23.1, power P2 and-gps-L8) no place-guessing on the cheap GPS tiers while its time rule could not ring there
        // (review fix: `RideThrift.reckonMayPause`, any wake setting, your minutes); the loop goes on, so the next step
        // after that guesses again from your last good fix, as before
        val now0 = Iso.now()
        val g0 = lastGood
        val to0 = leg.to
        val mayPause = g0 != null && to0 != null && RideThrift.reckonMayPause(s.legArrival?.let { it - now0 }, Geo.metres(g0.p, to0),
            g0.accuracy, now0 - g0.t, g0.speed, WakeBookStore.effective(app.store.settings.value.wake).minutes(leg.isTrain), leg.isTrain)
        if (!RideThrift.reckons(s.roughGPS, s.reducedGPS, s.changeLowGPS, mayPause)) {
            if (reckonFrom != null || s.reckoning) { reckonFrom = null; RideStore.update(this) { it.copy(reckoning = false) } }
            return
        }
        val now = Iso.now()
        val g = lastGood ?: return
        val route = wakeRoute.takeIf { it.size >= 2 } ?: listOfNotNull(leg.from, leg.to).takeIf { it.size == 2 } ?: return
        if (!DeadReckon.needed(g.t, now)) return
        val end = Geo.length(route)
        if (reckonFrom == null) {
            val pr = Geo.project(g.p, route) ?: return
            if (pr.crossTrack > RouteLeft.OFF_ROUTE) return
            reckonFrom = pr.along to g.t
            RideStore.update(this) { it.copy(reckoning = true) }
            FieldLog.ride("reckon · no good GPS for ${(now - g.t).toInt()} s · on along its route")
        }
        val from = reckonFrom ?: return
        val pace = DeadReckon.pace(end - from.first, s.legArrival, from.second, smoother.speed(g.t) ?: g.speed.takeIf { it >= 0 }, leg.isTrain)
        // (A7) the vehicle's own fresh GPS (≤ 2 min old), on its road and moved on at its pace, before your own pace
        val gpsAlong = vehicleFixAlong(s.vehicleTripId, leg, route, now, pace)
        val e = DeadReckon.along(from.first, from.second, now, pace, gpsAlong, null, end, leg.isTrain)
        val at = Geo.pointAtMetres(e.metres, route) ?: return
        val to = leg.to ?: return
        val d = Geo.metres(at, to)
        RideStore.update(this) { it.copy(distance = d) }
        reconcileEta(at, now)                               // (0.21.23)
        // (0.9.1, iOS 0.42.3) not in the leg's first minute; a short leg wakes quietly (`LegAlarm.reckoned`)
        if (s.phase == Phase.SLEEPING && now - s.legStart >= ShortLeg.NO_RING_FOR) {
            val i = wakeInput(s, d, maxOf(0.0, end - e.metres), pace, now) ?: return
            val fire = DeadReckon.decide(i)
            val step = LegAlarm.reckoned(legOf(s), now - s.legStart, DeadReckon.mayRing(fire, deadReckoned = true) && fire != null, legIsShort(s))
            when (step.act) {
                LegAlarm.Do.RING -> { ring("reckoned (${e.source.raw}) · " + WakeRule.log(fire!!), fire); return }
                LegAlarm.Do.WAKE_SHORT -> { wakeQuietly(short = true, metres = d, after = null); return }
                else -> {}
            }
        }
        notifyRide(force = false)
    }

    /** (A8, iOS 0.39 `AdaptiveWake`) one ring before the stop, as it went: ring → Stop alarm, ring → at the stop. Once a leg. */
    private fun noteWakeOutcome(s: RideState, stopped: Boolean) {
        val at = s.rangAt ?: return
        if (s.wakeNoted) return
        val leg = s.leg ?: return
        val now = Iso.now()
        val lead = if (stopped) maxOf(now, s.legArrival ?: now) - at else now - at
        RideStore.update(this) { it.copy(wakeNoted = true) }
        if (!WakeBookStore.book.value.on) return
        val moved = WakeBookStore.add(WakeSample(leg.isTrain, if (stopped) now - at else null, lead, now))
        FieldLog.ride("wake learned · ${if (stopped) "stopped after ${Math.round(now - at)} s" else "still ringing at the stop"} · lead ${Math.round(lead)} s" +
            if (moved) " · now ${WakeBookStore.book.value.extra(leg.isTrain)} min earlier" else "")
    }

    // MARK: (A8, iOS 0.39) get ready, the saved rides, the change guide

    private var doorAsking = false
    private var doorTried: Pair<String, Double>? = null      // a question that got no answer, and when: again after 5 min

    /**
     * (0.10.6) Which side you get out (`DoorSide`, the relay's `/rail/v1/side`): asked once this train leg's trip says
     * the platform at your stop, again only when that (or the stop before) changes; never while the alarm rings.
     */
    private fun doorLook(t: TransitParse.LiveTrip, leg: nl.haltewekker.data.Ride) {
        val s = RideStore.state.value ?: return
        val to = leg.to ?: return
        if (s.phase == Phase.ALARM || s.phase == Phase.FINISHED || doorAsking) return
        val codes = nl.haltewekker.friends.NSCodes.get(this)
        val code = codes.code(leg.toStop) ?: codes.nearest(to, 600.0)?.code
            // (0.10.13) a Belgian station by its name (the relay asks OpenStreetMap; Belgium isn't in its seed)
            ?: leg.toStop.trim().takeIf { it.isNotEmpty() && nl.haltewekker.core.Country.of("", to.lat, to.lon) == nl.haltewekker.core.Country.BE }
        val a = DoorSide.ask(leg.isTrain, t.stops, to, code) ?: return
        if (a.key == s.doorKey) return
        val now = Iso.now()
        doorTried?.let { (k, at) -> if (k == a.key && now - at < 300) return }
        doorTried = a.key to now
        doorAsking = true
        val index = s.index
        scope.launch {
            try {
                val r = nl.haltewekker.data.Net.get("${nl.haltewekker.friends.FriendRelay.BASE}/rail/v1/side?${a.query()}")
                val line = if (r.ok) DoorSide.line(DoorSide.parse(r.text), a.track) else null
                // a busy relay or no network: asked again on a later tick
                if (r.ok || r.status in 400..499) RideStore.update(this@RideService) { cur ->
                    if (cur.index != index) cur else cur.copy(doorSide = line, doorKey = a.key)
                }
                if (r.ok) FieldLog.ride("exit side · ${a.station} platform ${a.track}: ${line ?: "not known"}")
            } finally { doorAsking = false }
        }
    }

    /** The quiet "Get ready" once the vehicle is at the stop before yours, before the alarm rang (`GetReady`). */
    private fun checkGetReady(w: OnBoardLook.WakeTrip, now: Double) {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val wake = WakeBookStore.effective(app.store.settings.value.wake)
        val within = if (wake.by == WakeBy.TIME) wake.minutes(leg.isTrain) * 60.0 else 0.0
        if (!GetReady.due(w.beforeAt, w.arrival, now, within, s.phase == Phase.SLEEPING, s.readyTold)) return
        RideStore.update(this) { it.copy(readyTold = true) }
        val (t, b) = GetReady.words(leg.toStop, w.arrival?.let { it - now })
        FieldLog.ride("get ready · at ${w.before ?: "the stop before yours"} · ${leg.toStop} next")
        Notifications.quiet(this, GetReady.id(s.startedAt, s.index), t, DoorSide.withLine(b, s.doorSide), s)
    }

    /** Each planned ride's trip answer saved on the phone (at most every 2 minutes a ride, 4 rides). */
    private suspend fun saveRidesAhead(now: Double) {
        val s = RideStore.state.value ?: return
        for (r in s.trip.rides.drop(s.index).take(RideCache.MAX_RIDES)) {
            if (!RideCacheStore.due(r.tripId, now)) continue
            val t = try { Transit.trip(r.tripId, maxAge = 60.0) } catch (_: Exception) { null } ?: continue
            RideCacheStore.put(this, r.tripId, t, s.startedAt, now)
        }
    }

    private var changeBoard: Triple<String, Double, List<nl.haltewekker.data.BoardDeparture>>? = null
    /** (travel S3a) the next ride's stop whose board was last asked, and when (`RideTick.boardDue`). */
    private var changeBoardAsked: Pair<String, Double>? = null

    /**
     * The change ahead (`ChangeGuide`, 0.39.1 `MissRule`): "Platform 5 → 7 · 3 min walk", "4 min to change", and when the
     * live times make it too late: "You’ll miss the 08:12 — take the 08:27 from platform 4" with one tap to switch.
     *
     * (travel S3b, SPEC 4.8) The call is the core's (`frame.change.call`): cancelled, made, missed, look out, maybe,
     * tight or pending, from its own fresh data and Reach (change-16: never "fresh" because a vehicle is known), with
     * its minute's hold before a miss is told. The guide gives the words of a counted call (pending, tight); every
     * other call is said in the core's words, with the ride instead the core offers (change-15) and its Switch.
     */
    private suspend fun updateChangeGuide(now: Double, tripEvery: Double) {
        val s = RideStore.state.value ?: return
        // (travel S7, INV-29) the itinerary version this pass reads the trip at: a snapshot built across an edit (the board
        // ask below awaits) is of the old rides, and the core drops it
        val v0 = TravelHost.frame.value.itinerary?.version
        val atChange = RideTick.atChange(s.index, s.vehicleTripId, s.changeArrived, s.phase == Phase.SLEEPING)
        val k = if (atChange) s.index else s.index + 1
        val any = s.trip.rides.getOrNull(k)
        // (0.21.30, iOS 0.54.28) the one you're on doesn't stop at this leg's stop: no change there to count down to
        val next = any?.takeIf { atChange || s.offWords == null } ?: run {
            // (travel S3a) the core still gets the change (its section hidden while the ride doesn't call there; on the
            // last leg none), from the board as last read: no ask here
            travelChange(s, atChange, any?.let { a -> changeBoard?.takeIf { it.first == a.fromId && now - it.second < 120 } }, now, version = v0)
            // (travel S3b, change-17, INV-16) no change section on the last leg, nor while the ride doesn't call there:
            // the guide's words, its Switch, the choices and Faster go with it
            if (s.changeLine != null || s.changeMiss != null || s.changeSwitch != null || s.changeChoices.isNotEmpty() || s.changeFaster != null)
                RideStore.update(this) { it.copy(changeLine = null, changeMiss = null, changeSwitch = null, changeChoices = emptyList(), changeFaster = null) }
            pendingSwitch = null
            return
        }
        val prev = s.trip.rides[k - 1]
        // (travel S3a) the guide runs on every pass now: a kept board for 120 s, and a failed ask not again within the
        // pass's trip gate (120 s far from the stop, 45 s near it), as when the guide ran under that gate
        val kept = changeBoard?.takeIf { it.first == next.fromId }
        val board = if (!RideTick.boardDue(now, kept?.second, changeBoardAsked?.takeIf { it.first == next.fromId }?.second, tripEvery))
                kept?.takeIf { now - it.second < RideTick.BOARD_KEEP }?.third.orEmpty()     // an old one counts as the failed ask
            else { changeBoardAsked = next.fromId to now
                (try { Transit.board(listOf(next.fromId), n = 20, keep = 0.0) } catch (_: Exception) { emptyList() }).also { if (it.isNotEmpty()) changeBoard = Triple(next.fromId, now, it) } }
        // (travel S3a, INV-13, change-2) the next ride's departure is the core's (`frame.change`), rebuilt from this board on
        // every pass: the guide, the tab, the lock screen and friends count down to the same one
        val sent = changeBoard?.takeIf { it.first == next.fromId }
        val learned = nl.haltewekker.travel.Habits.changeMinutes(nl.haltewekker.travel.HabitStore.book.value)
        // (travel S3b) what the call reads beyond the board, from what the ride already has: the next ride's own GPS at the
        // change, your fix, the ride you move with, your walk, the feeding vehicle's own fix, the change's choices
        // (travel S4, carried over from S3b) at a change onto a bus the choices pool is asked before the call reads it, so
        // the first pass at the change has it too: the same ask, at most every 2 minutes, while the core's last call there
        // isn't "made" (this pass's call comes after it)
        val madeBefore = TravelHost.frame.value.change?.call == nl.haltewekker.travelcore.Change.MADE
        val movingWithNext = movingWith?.let { now - it.second <= RideTick.MOVING_KEEP && it.first == next.tripId } == true
        if (RideTick.choicesFirst(atChange, next.isTrain, madeBefore, movingWithNext)) updateChoices(k, next, prev, now)
        val pool = choicePool?.takeIf { it.first == "$k|${next.fromId}" }
        val x = changeExtra(s, next, nextSeen(next, atChange, now), pool, atChange, now)
        // (S3a fix) the time you need at the change, the guide's own (`ChangeGuide.need`: the walk or your learned change
        // time): the core offers instead only a ride you make with it
        val fc = travelChange(s, atChange, sent, now, ChangeGuide.need(next.walkBefore, learned) * 60, x, v0)
        val liveNext = fc?.ride?.dep?.at?.toDouble() ?: board.firstOrNull { it.tripId == next.tripId }?.time ?: next.departure
        // (0.21.27, iOS 0.54.25) by the time the card shows (`shownArrival`): 9 December "8 min to change" under "09:44"
        val arrive = if (atChange) (s.changeArrived ?: now) else (s.shownArrival ?: prev.arrival)
        val nextRide = ChangeGuide.Ride(next.tripId, next.line, next.isTrain, liveNext, next.platform, next.walkBefore, next.from)
        val g = ChangeGuide.guide(arrive, null, prev.isTrain, null, nextRide, emptyList(), learned, now,
            { Notifications.time(it) }, atChange = atChange, call = TravelSnapshot.guideCall(fc), changeAt = listOfNotNull(next.from, prev.to))
        val counted = fc == null || fc.call in nl.haltewekker.travelcore.Change.COUNTED
        val offers = fc != null && fc.call in nl.haltewekker.travelcore.Change.OFFERS
        val said = if (fc != null && !counted) nl.haltewekker.travelcore.Change.words(fc) else null
        // (change-15) the ride instead is the core's first (`frame.change.instead`: it calls at the leg's end, you make
        // it, it has not left; by arrival), with the Switch only when the core offers it (`canSwitch`)
        val first = fc?.takeIf { it.canSwitch == true }?.instead?.firstOrNull()
        val target = first?.let { TravelSnapshot.switchTarget(it.key, sent?.third.orEmpty(), pool?.third.orEmpty(), next) }
        val line = if (counted) listOfNotNull(g.lockLine.takeIf { it.isNotEmpty() }, g.countdown, g.note).joinToString(" · ") else said.takeIf { !offers }
        val miss = said.takeIf { offers }
        if (miss != null && s.changeMiss != miss) FieldLog.ride("change · $miss")
        writeChange(line, miss, target?.tripId)
        pendingSwitch = target
        // (travel S3b, INV-16/18) at a change onto a bus, the choices as the core keeps them; none once you are on it
        if (atChange && !next.isTrain && fc?.call != nl.haltewekker.travelcore.Change.MADE) showChoices(k, next, fc)
        else RideStore.state.value?.takeIf { it.changeChoices.isNotEmpty() || it.changeFaster != null }?.let {
            RideStore.update(this) { it.copy(changeChoices = emptyList(), changeFaster = null) } }
    }

    /**
     * (travel S3a, SPEC 3.4, 4.8) The change as the core reads it, sent as a `change` event (`TravelSnapshot.change`) on
     * every pass of the ride loop; `board` is the next ride's board as the guide last read it (its stop, when, the rides).
     * Returns the frame's change (null: none). Nothing it sends changes an alarm or wake input. (travel S3b) `x`: what
     * the call reads beyond the board ([changeExtra]); the core's outcome of a change comes back here too.
     */
    private fun travelChange(s: RideState, atChange: Boolean, board: Triple<String, Double, List<nl.haltewekker.data.BoardDeparture>>?, now: Double,
                             needS: Double? = null, x: TravelSnapshot.ChangeExtra = TravelSnapshot.ChangeExtra(),
                             version: Int? = null): nl.haltewekker.travelcore.ChangeFrame? {
        // (S7 fix, INV-29) read before an edit or a seed of this pass (the board ask awaits): of the old rides, not sent;
        // the core would drop it all the same (a guard line, and in a debug build a crash)
        if (version != null && (TravelHost.frame.value.itinerary?.version ?: version) > version) return TravelHost.frame.value.change
        val arrive = if (atChange) s.changeArrived else TravelHost.frame.value.ride?.arrival?.at?.toDouble() ?: s.shownArrival
        val i = TravelHost.guard("change") { TravelSnapshot.change(s, atChange, board?.third.orEmpty(), board?.second, arrive, TravelHost.tz(now), needS, x) } ?: return null
        val k = if (atChange) s.index else s.index + 1
        // (travel S3b, change-22) a Switch or Faster rewrote this leg: the core is told the ride was chosen (`switchedTo`)
        val c = (if (!i.isLastLeg && RideTick.switched(s.switchedLegs, k, s.trip.rides.getOrNull(k)?.tripId)) i.copy(switchedTo = i.planned.key) else i)
            .copy(version = version)                        // (travel S7, INV-29) the version it was read at
        travelEffects(TravelHost.send(nl.haltewekker.travelcore.Event.Change(now, c)))
        return TravelHost.frame.value.change
    }

    /**
     * (travel S3b, SPEC 4.7, 4.8) The change's inputs beyond the board ([TravelSnapshot.ChangeExtra]), all from what the
     * ride already has: the next ride's own GPS read (`nextSeen`, at the change), your fix at the change (2 min, 150 m), the trip you
     * move with by its own GPS (the detect look, kept 90 s), your walk as `WalkPlan` reads it, the feeding vehicle's own
     * fix age from the positions feed as last read (no fetch), and the change's choices pool. No new ask.
     */
    private fun changeExtra(s: RideState, next: nl.haltewekker.data.Ride, seen: Pair<MissCall.Seen, Double?>,
                            pool: Triple<String, Double, List<ChangeChoices.Option>>?, atChange: Boolean, now: Double): TravelSnapshot.ChangeExtra {
        // where you are only at the change (on the way you ride: the call goes by your arrival), from a fix at most 2 min
        // old and good to 150 m, as iOS
        val good = s.accuracy?.let { it >= 0 && it < 150 } == true
        val you = if (atChange && good && s.lastFixAt?.let { now - it <= 120 } == true && s.lastLat != null && s.lastLon != null)
            nl.haltewekker.core.GeoPoint(s.lastLat, s.lastLon) else null
        val book = nl.haltewekker.travel.HabitStore.book.value
        val walk = nl.haltewekker.travelcore.WalkIn(nl.haltewekker.travel.Habits.walkSpeed(book), book.walks.size,
            nl.haltewekker.travel.HabitStore.pedestrianSpeed() ?: nl.haltewekker.travel.Habits.PLANNER_WALK)
        val v = s.vehicleTripId?.takeIf { !atChange }
        val leg = s.leg
        val fixAge = if (v == null || leg == null || !app.store.settings.value.realPositions) null else try {
            val f = if (leg.isTrain) RealPositions.trainNumber(leg.num)?.let { n -> LiveFeeds.trains[n] }?.let { RealPositions.usable(it, v, now, MissRule.FIX_FRESH, LiveNeed.stops(leg)) }
                else RealPositions.usable(LiveFeeds.buses.fixes, v, now, MissRule.FIX_FRESH)
            f?.let { now - it.at }
        } catch (_: Exception) { null }
        val left = when (seen.first) { MissCall.Seen.NOT_LEFT -> false; MissCall.Seen.GONE -> true; MissCall.Seen.NONE -> null }
        return TravelSnapshot.ChangeExtra(left, seen.second, you, movingWith?.takeIf { now - it.second <= RideTick.MOVING_KEEP }?.first, walk, fixAge,
            pool?.third.orEmpty(), pool?.second)
    }

    /** (travel S3b, change-8) The trip you move with by its own GPS (the detect look while no vehicle is set), and when. */
    private var movingWith: Pair<String, Double>? = null

    /**
     * (S3a review) The guide's words and switch, written only when one of them changed: the guide runs on every pass
     * (15 or 30 s), and each write is a full prefs write on the main thread.
     */
    private fun writeChange(line: String?, miss: String?, switch: String?) {
        val s = RideStore.state.value ?: return
        if (s.changeLine == line && s.changeMiss == miss && s.changeSwitch == switch) return
        RideStore.update(this) { it.copy(changeLine = line, changeMiss = miss, changeSwitch = switch) }
    }

    private var choicesAt: Pair<String, Double>? = null
    /** (travel S3b) The change's choices pool ("k|fromId", asked when, every ride with its walk; the planned one too). */
    private var choicePool: Triple<String, Double, List<ChangeChoices.Option>>? = null

    /**
     * (0.13.1, iOS 0.46.1 `ChangeChoices`) At a change onto a bus: the station's own board with each bus's next stops,
     * every one that gets to the next stop, earliest there first, with the walk to its stop letter; a quiet "Faster:"
     * when one gets there clearly sooner than the planned one. At most every 2 minutes; nothing switches by itself.
     * (travel S3b) The rides go to the core as the change's options ([choicePool]); the list shown is the core's
     * ([showChoices]).
     */
    private suspend fun updateChoices(k: Int, next: nl.haltewekker.data.Ride, prev: nl.haltewekker.data.Ride, now: Double) {
        val key = "$k|${next.fromId}"
        if (choicesAt?.let { it.first == key && now - it.second < 120 } == true) return
        val dest = next.to ?: return
        if (next.fromId.isEmpty() || next.fromId.contains(",")) return
        val got = try { Transit.reachBoard(next.fromId, now - 120, 20, emptyList(), dest) } catch (_: Exception) { emptyList() }
        choicesAt = key to now
        if (got.isEmpty()) return
        val s = RideStore.state.value ?: return
        if (s.index != k) return
        val fresh = s.lastFixAt?.let { now - it < 120 } == true && s.lastLat != null && s.lastLon != null
        val origin = if (fresh) nl.haltewekker.core.GeoPoint(s.lastLat!!, s.lastLon!!) else prev.to ?: next.from ?: dest
        val speed = nl.haltewekker.travel.Habits.walkSpeed(nl.haltewekker.travel.HabitStore.book.value) ?: 0.0
        // the board's first 20 can end before the planned one: it too (the board's own, live, first)
        val pool = got + ChangeChoices.Option(next.tripId, next.line, next.platform ?: "", next.fromStop, next.departure, next.scheduledDeparture,
            next.live, next.cancelled, next.arrival, 0.0, next.isTrain, next.fromId, next.fromLat, next.fromLon, next.headsign)
        val opts = pool.map { o ->
            val w = if (o.lat != null && o.lon != null) ChangeChoices.walkSeconds(nl.haltewekker.core.Geo.metres(origin, nl.haltewekker.core.GeoPoint(o.lat, o.lon)), speed) else 60.0
            o.copy(walk = w)
        }
        choicePool = Triple(key, now, opts)
        val ranked = ChangeChoices.rank(opts, now)
        val summary = ranked.take(5).joinToString(", ") { "${it.line} ${Notifications.time(it.departure)}${if (it.letter.isEmpty()) "" else " " + it.letter} → ${Notifications.time(it.arrival)}" }
        rideLogOnce("choices|$k|$summary", 300.0, "change · choices: $summary")
        val f = ChangeChoices.faster(opts, next.tripId, next.arrival, now)
        val card = f?.let {
            val o = it.option
            val home = s.destination.equals("home", ignoreCase = true) && k == s.trip.rides.size - 1
            val text = ChangeChoices.text(o.line, o.letter, o.stop, Notifications.time(o.departure), if (home) "home" else next.toStop, Notifications.time(o.arrival))
            FasterCard(o, it.sooner, text, "${it.sooner} min sooner than the ${next.line} · ${Math.round(o.walk / 60)} min walk")
        }
        if (card != null && card != s.changeFaster) rideLogOnce("faster|$k|${card.option.tripId}", 900.0, "change · faster: ${card.option.line} ${Notifications.time(card.option.departure)}" + (if (card.option.letter.isEmpty()) "" else " from ${card.option.letter}") + ", there ${Notifications.time(card.option.arrival)}, ${card.sooner} min before the ${next.line}")
        if (card != s.changeFaster) RideStore.update(this) { it.copy(changeFaster = card) }
    }

    /**
     * (travel S3b, INV-18, change-5, logs-9) The change's choices as the core keeps them (`frame.change.choices`: Reach in
     * place of "leaves after now + walk", the planned one kept while it can still come, "run" when only at a run), each
     * shown by its pool row ([TravelSnapshot.choiceRows]). Written only when they changed.
     */
    private fun showChoices(k: Int, next: nl.haltewekker.data.Ride, fc: nl.haltewekker.travelcore.ChangeFrame?) {
        val pool = choicePool?.takeIf { it.first == "$k|${next.fromId}" }?.third.orEmpty()
        val rows = TravelSnapshot.choiceRows(pool, fc?.choices)
        val s = RideStore.state.value ?: return
        if (rows != s.changeChoices) RideStore.update(this) { it.copy(changeChoices = rows) }
    }

    /** "Take the 158": this leg's ride is that one now (what it looks for to get on, the change line, the times ahead). */
    private fun takeFaster() {
        val s = RideStore.state.value ?: return
        val card = s.changeFaster ?: return
        val atChange = s.index > 0 && s.vehicleTripId == null && s.changeArrived != null
        if (!atChange) return
        val k = s.index
        val next = s.trip.rides.getOrNull(k) ?: return
        val o = card.option
        val ride = next.copy(tripId = o.tripId, line = o.line, name = o.line, isTrain = o.isTrain, departure = o.departure,
            scheduledDeparture = o.scheduled, arrival = o.arrival, scheduledArrival = o.arrival, fromStop = o.stop, fromId = o.stopId,
            platform = o.letter.ifEmpty { null }, live = o.live, cancelled = false, walkBefore = Math.round(o.walk / 60).toInt(), num = "",
            headsign = o.headsign, plannedPlatform = o.letter.ifEmpty { null }, fromLat = o.lat ?: next.fromLat, fromLon = o.lon ?: next.fromLon,
            mode = if (o.isTrain) next.mode else "BUS", walkMetres = null)
        val rides = s.trip.rides.toMutableList().also { it[k] = ride }
        val end = if (k == rides.size - 1) o.arrival + (s.trip.end - next.arrival).coerceAtLeast(0.0) else s.trip.end
        if (!travelEdit("takeFaster", "user", k + 1, rides.subList(k, rides.size))) return     // (travel S7, U9) your tap, an edit
        RideStore.update(this) { it.copy(trip = it.trip.copy(rides = rides, end = end), changeFaster = null, changeMiss = null, changeSwitch = null) }
        // (travel S3b, change-22) chosen: its outcome is "took another" (S4: kept with the ride, `RideState.switchedLegs`)
        RideStore.update(this) { it.copy(switchedLegs = it.switchedLegs + RideTick.switchedKey(k, o.tripId)) }
        routeVersion += 1                                   // (travel S1b) the leg's rides were rewritten
        FieldLog.ride("change · took the faster one: ${FieldFormat.vehicle(o.line, o.tripId, o.isTrain)} at ${Notifications.time(o.departure)}" +
            (if (o.letter.isEmpty()) "" else " from ${o.letter}") + " instead of the ${next.line}")
        pendingSwitch = null
        changeBoard = null; changeBoardAsked = null
        choicesAt = null
        choicePool = null
        etaAt = 0.0
        travelEdited("takeFaster", "user")
        scheduleBackup()
        notifyRide(force = true)
    }

    private var nextTrip: Pair<String, TransitParse.LiveTrip>? = null
    private var nextTripAt = 0.0

    /**
     * (0.9.1, iOS `plannedSeen`) at a change, the next ride's own GPS (OVapi by its trip, NS by its number, ≤ 3 min)
     * against its stop on its road: at or before it (not left), or well past it (gone); else `NONE`. Its trip asked
     * at most every 2 minutes. (travel S3b) With that fix's age: the core reads it only while 90 s fresh.
     */
    private suspend fun nextSeen(next: nl.haltewekker.data.Ride, atChange: Boolean, now: Double): Pair<MissCall.Seen, Double?> {
        val none = MissCall.Seen.NONE to null
        if (!atChange || !app.store.settings.value.realPositions) return none
        val from = next.from ?: return none
        // (Berlin, 0.24.0) a next ride in Germany is in neither feed: no asks, no Dutch train's position by its number
        if (LiveNeed.germanTrip(next.tripId, LiveNeed.stops(next))) return none
        val t = nextTrip?.takeIf { it.first == next.tripId && now - nextTripAt < 120 }?.second
            ?: (try { Transit.trip(next.tripId, maxAge = 60.0) } catch (_: Exception) { null })?.also { nextTrip = next.tripId to it; nextTripAt = now }
            ?: return none
        val f = try {
            if (next.isTrain || RealPositions.isRail(t.mode)) RealPositions.trainNumber(next.num.ifEmpty { t.num })?.let { n -> LiveFeeds.trainFixes()[n] }
                ?.let { RealPositions.usable(it, next.tripId, now, MissRule.FIX_FRESH, LiveNeed.stops(next)) }
            else RealPositions.usable(LiveFeeds.busFixes(), next.tripId, now, MissRule.FIX_FRESH)
        } catch (_: Exception) { null } ?: return none
        val seen = MissCall.seenOnRoad(t.path, t.stops.map { it.point }, from, f.point, now - f.at)
        if (seen != MissCall.Seen.NONE) rideLogOnce("next-seen|${next.tripId}|$seen", 120.0,
            "change · ${FieldFormat.vehicle(next.line, next.tripId, next.isTrain)} by its own GPS (${Math.round(now - f.at)} s): " +
                if (seen == MissCall.Seen.NOT_LEFT) "not left its stop yet" else "well past its stop")
        return seen to (now - f.at)
    }

    private var pendingSwitch: ChangeGuide.Ride? = null

    /** "Switch to the 08:27": the rest planned again from the change, spliced after the current leg. */
    private suspend fun switchChange() {
        val s = RideStore.state.value ?: return
        val instead = pendingSwitch ?: return
        val atChange = s.index > 0 && s.vehicleTripId == null && s.changeArrived != null
        val k = if (atChange) s.index else s.index + 1
        val next = s.trip.rides.getOrNull(k) ?: return
        val from = next.from ?: return
        val end = goingTo(s) ?: return              // (0.21.30) where the trip is going, never only its last stop
        val plans = try { Transit.plan("${from.lat},${from.lon}", "${end.lat},${end.lon}", instead.departure - 60, count = 5, detailed = false) } catch (_: Exception) { emptyList() }
        // (travel S3b, change-15, SPEC 4.8) the plan whose first ride is that one by its RideKey; a departure within a
        // minute only as the fallback, on its line from its stop
        val firsts = plans.map { p -> p.rides.firstOrNull().let { r ->
            ChangeGuide.First(r?.tripId ?: "", r?.departure ?: 0.0, r?.let { TravelSnapshot.rideKey(it.tripId, it.scheduledDeparture, it.fromId) } ?: "",
                r?.line ?: "", r?.fromId ?: "") } }
        val i = ChangeGuide.pickPlanByKey(firsts, instead) ?: run { Notifications.news(this, "switch-none", "No new plan yet", "Couldn't plan again from ${next.fromStop}: try again in a moment."); return }
        val p = plans[i]
        val cur = RideStore.state.value ?: return
        if (cur.index != s.index) return
        val st = app.store.settings.value
        val rides = cur.trip.rides.take(k) + p.rides
        val kms = cur.wakeKm.take(k) + p.rides.map { WakeRules.wakeKm(it.isTrain, st.busKm, st.trainKm) }
        if (!travelEdit("switchChange", "user", k + 1, p.rides)) return       // (travel S7, U9) your tap, an edit
        RideStore.update(this) { it.copy(trip = it.trip.copy(rides = rides, end = p.end), wakeKm = kms, changeMiss = null, changeSwitch = null) }
        // (travel S3b, change-22) chosen: "took another" (S4: kept with the ride, `RideState.switchedLegs`)
        p.rides.firstOrNull()?.let { r -> RideStore.update(this) { it.copy(switchedLegs = it.switchedLegs + RideTick.switchedKey(k, r.tripId)) } }
        routeVersion += 1                                   // (travel S1b) the leg's rides were rewritten
        FieldLog.ride("change · switched to ${FieldFormat.vehicle(instead.line, instead.tripId, instead.isTrain)} at ${Notifications.time(instead.departure)}")
        pendingSwitch = null
        changeBoard = null; changeBoardAsked = null
        etaAt = 0.0
        travelEdited("switchChange", "user")
        scheduleBackup()
        notifyRide(force = true)
    }

    // MARK: (A7) choosing between buses or trains (iOS 0.26.1 – 0.39.1)

    private fun label(c: RideChoice.Cand) = if (c.isTrain) c.line else "Bus ${c.line}"

    /** Choosing between `list` (the one shown first), a look every 12 s until one settles (iOS `beginChoosing`). */
    private fun beginChoosing(list: List<RideChoice.Cand>) {
        val s = RideStore.state.value ?: return
        if (s.vehicleSource == VehicleSource.BY_HAND) return
        if (!choice.begin(list, Iso.now(), nl.haltewekker.match.DepartMatch.usable(departure, Iso.now())?.t)) return
        FieldLog.match("choose · between " + choice.cands.joinToString(", ") { FieldFormat.label(it.tripId, mapOf(it.tripId to it.line)) })
        RideStore.update(this) { it.copy(choosing = choice.cands.map(::label)) }
        requestLocation(RideGPS.intervalMs(false))
        if (chooseJob?.isActive == true) return
        chooseJob = scope.launch {
            delay(8_000)
            while (isActive && choice.active) {
                chooseLook() // TC: D1
                if (!choice.active) break
                delay(12_000)
            }
            RideStore.update(this@RideService) { it.copy(choosing = emptyList()) }
        }
    }

    private suspend fun chooseLook() {
        val s = RideStore.state.value ?: run { choice.clear(); return }
        if (!(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE) || s.vehicleSource == VehicleSource.BY_HAND) { choice.clear(); return }
        val now = Iso.now()
        val names = choice.cands.associate { it.tripId to it }
        var judged: List<nl.haltewekker.match.Judgement> = emptyList()
        val out = try { withContext(Dispatchers.Default) {
            choice.look(fixes.toList(), s.vehicleTripId, now, app.store.settings.value.realPositions, nl.haltewekker.travel.HabitStore.book.value.lines,
                s.leg, nl.haltewekker.match.DepartMatch.usable(departure, now)) { judged = it; noteGPSRuns(it) }
        } } catch (e: Exception) { RideChoice.Outcome.None }
        when (out) {
            is RideChoice.Outcome.Settle -> {
                val c = names[out.id]
                // (travel S1u) settled with its own GPS fitting you in this look: confirmed (else by its times, the route, or the clock)
                val ownGps = judged.any { it.id == out.id && nl.haltewekker.match.ChooseGPS.passedByGPS(it) }
                // (0.9.1, iOS 0.42.3) settled on the ride the next leg was planned with: that's the next leg
                if (c != null && LegAlarm.onRoad(listOf(out.id), null, s.trip.rides.getOrNull(s.index + 1)?.tripId, s.leg?.tripId) is LegAlarm.Road.NextLeg) {
                    choice.clear()
                    RideStore.update(this) { it.copy(choosing = emptyList(), ask = null) }
                    Notifications.cancelTag(this, Notifications.ASK_TAG, Notifications.NEWS_ID + 3)
                    // (travel S2b, SPEC 4.6) the next leg starts only on the start gate's start: a `nextLeg` look of the one it settled on
                    val nextRide = s.trip.rides.getOrNull(s.index + 1) ?: return
                    val f = OnBoardLook.Found(c.tripId, c.line, c.isTrain, ownGps, emptyList(), ownGps || judged.any { it.id == c.tripId && it.realTime })
                    val rl = RideLook(s.index, true, nextRide, findCands(f, judged, choice.noOwnAge), c.tripId, f, judged, "found on board", fixes.toList(), true)
                    runRide(TravelHost.send(nl.haltewekker.travelcore.Event.Look(rideLook(rl, now))), rl)
                    return
                }
                RideStore.update(this) { it.copy(choosing = emptyList(), ask = null) }
                Notifications.cancelTag(this, Notifications.ASK_TAG, Notifications.NEWS_ID + 3)
                val cur = RideStore.state.value ?: return
                if (c != null && out.id != cur.vehicleTripId) {
                    FieldLog.ride("switch · ${vehicleText(cur) ?: "none"} → ${FieldFormat.vehicle(c.line, c.tripId, c.isTrain)}")
                    RideStore.update(this) { setVehicle(it.copy(offWords = null, offLooking = false, offNone = false, better = it.better?.takeIf { b -> !b.offPlan }), c.tripId, c.line, c.isTrain, VehicleSource.BY_GPS) }
                    RideStore.update(this) { it.copy(vehicleOwnGps = c.tripId.takeIf { ownGps }) }
                    etaAt = 0.0
                    wakeRoute = emptyList(); wakeLive = null; etaTripReset()
                    revertAfterSwitch()                     // (travel S7, change-11) the edits made for the one before go
                } else if (ownGps && cur.vehicleTripId == out.id && cur.vehicleOwnGps != out.id) {
                    RideStore.update(this) { it.copy(vehicleOwnGps = out.id) }     // the one it showed, now by its own GPS
                }
                afterFound(out.id, split = out.why == nl.haltewekker.match.ChoiceLook.Why.SPLIT)
            }
            is RideChoice.Outcome.Ask -> {
                val card = AskCard(out.title, nl.haltewekker.match.AskSooner.body(out.train), listOf(out.a.tripId, out.b.tripId), out.answers,
                    listOf(out.a.line, out.b.line), out.train)
                RideStore.update(this) { it.copy(ask = card) }
                FieldLog.ride("which ${if (out.train) "train" else "bus"} · asked: ${out.title}")
                Notifications.ask(this, out.title, card.body, out.answers, card.ids)
            }
            RideChoice.Outcome.None -> RideStore.update(this) { it.copy(choosing = choice.cands.map(::label)) }
        }
        notifyRide(force = false)
    }

    /** The answer to "305 or 306?" (ride screen or notification): that one, as a pick by hand. */
    private fun answer(tripId: String) {
        val s = RideStore.state.value ?: return
        val i = s.ask?.ids?.indexOf(tripId) ?: -1
        val line = if (i >= 0) s.ask!!.lines[i] else s.vehicleLine ?: s.leg?.line ?: ""
        val train = s.ask?.train ?: (s.leg?.isTrain ?: false)
        Notifications.cancelTag(this, Notifications.ASK_TAG, Notifications.NEWS_ID + 3)
        FieldLog.ride("which ${if (train) "train" else "bus"} · ${FieldFormat.vehicle(line, tripId, train)} (answered)")
        handPicked(tripId, line, train) // TC: hand S2b
        scope.launch { stayOnIfItGoes(tripId) }
    }

    /** (0.19.9) "I'm on this one" from a list or the map's card: logged as a pick by hand, then as an answer is. */
    private fun pickByHand(tripId: String, line: String, train: Boolean) {
        val s = RideStore.state.value ?: return
        FieldLog.ride(FieldFormat.handPick(FieldFormat.vehicle(line, tripId, train), vehicleText(s), s.distance, null))
        handPicked(tripId, line, train) // TC: hand S2b
        scope.launch { stayOnIfItGoes(tripId) }
    }

    /**
     * A pick by hand: that one for the rest of this leg; your usual line learns it (+2), and not the one it had (−1).
     * (travel S2b rule 8) Through the core's by-hand rule (the vehicle you are on is near you: it starts, logged, and
     * the gate's next look holds it as your pick).
     */
    private fun handPicked(tripId: String, line: String, train: Boolean) {
        val s0 = RideStore.state.value ?: return
        val leg = s0.leg ?: return
        if (!HandStart.onRide(tripId, line, train)) return
        val had = s0.vehicleLine
        if (s0.vehicleTripId != null && s0.vehicleTripId != tripId && had != null && WrongBus.norm(had) != WrongBus.norm(line))
            learnLine(had, train, leg.departure, nl.haltewekker.match.UsualLine.NOT_THIS)
        learnLine(line, train, leg.departure, nl.haltewekker.match.UsualLine.SAID)
        choice.clear(); chooseJob?.cancel(); chooseJob = null
        RideStore.update(this) { setVehicle(it.copy(offWords = null, offLooking = false, offNone = false, better = it.better?.takeIf { b -> !b.offPlan }, choosing = emptyList(), ask = null, wrongBus = null), tripId, line, train, VehicleSource.BY_HAND) }
        etaAt = 0.0
        notifyRide(force = true)
    }

    /** "Pick again" on the wrong-bus card: forget the one it found and look again. */
    private fun pickAgain() {
        choice.clear(); look.reset()
        // (travel S2b) the start gate's run of looks ends (a detect look that sees nothing): the one you picked by hand
        // is no longer held as your pick, so the next detect look decides afresh
        val now = Iso.now()
        TravelHost.send(nl.haltewekker.travelcore.Event.Look(nl.haltewekker.travelcore.LookIn(t = now, tz = TravelHost.tz(now), place = "detect")))
        RideStore.update(this) { setVehicle(it.copy(offWords = null, offLooking = false, offNone = false, better = it.better?.takeIf { b -> !b.offPlan }, wrongBus = null, choosing = emptyList()), null, null, null, VehicleSource.NONE) }
        etaAt = 0.0
        notifyRide(force = true)
    }

    private fun learnLine(line: String, train: Boolean, at: Double, weight: Int) {
        if (line.isBlank()) return
        val z = RideChoice.ZONE
        nl.haltewekker.travel.HabitStore.update { it.rode(line, train, nl.haltewekker.match.UsualLine.minute(at, z), nl.haltewekker.match.UsualLine.weekend(at, z), weight) }
        FieldLog.ride("usual line · ${if (train) "train" else "bus"} $line ${if (weight > 0) "+" else ""}$weight")
    }

    /** (iOS 0.39.1) this look's fits by each vehicle's own GPS, for how long its GPS has been with you. */
    private fun noteGPSRuns(judged: List<nl.haltewekker.match.Judgement>) {
        val ids = judged.filter { ChooseGPS.passedByGPS(it) }.map { it.id }
        gpsRuns = WrongBus.note(gpsRuns, ids, Iso.now())
    }

    /** Found or settled: the wrong bus (once a ride), and a train that goes on to a later leg's stop. */
    private suspend fun afterFound(tripId: String, split: Boolean) {
        checkWrongBus(tripId, split)
        stayOnIfItGoes(tripId)
    }

    /**
     * (iOS 0.39.1 `WrongBus`) sure you're on another line than the leg was planned with (or the same line to somewhere
     * else) that doesn't go to that leg's stop: a card and once a ride a notification, with the best way on.
     */
    private suspend fun checkWrongBus(tripId: String, split: Boolean) {
        val s = RideStore.state.value ?: return
        if (s.leg == null) return
        // (travel S7 fix, match-5, INV-30) against the ride you meant, never the app's own guess: nothing meant, nothing told
        val m = meantRide(s, s.index) ?: return
        if (s.wrongBusTold || choice.active || s.vehicleSource == VehicleSource.BY_HAND || tripId == m.tripId) return
        if (!(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE)) return
        val now = Iso.now()
        if (!WrongBus.sure(gpsRuns[tripId], split, now)) return
        val t = try { Transit.trip(tripId, maxAge = 60.0) } catch (_: Exception) { null } ?: return
        val to = m.to
        // one that takes you where that leg went anyway is no wrong bus
        if (to != null) {
            val here = fixes.lastOrNull()?.p
            val ahead = here?.let { h -> t.stops.indices.minByOrNull { Geo.metres(t.stops[it].point, h) } } ?: 0
            if (t.stops.drop(ahead).any { Geo.metres(it.point, to) <= 400 }) return
        }
        val line = RideStore.state.value?.vehicleLine ?: t.line
        val dest = nl.haltewekker.ui.Fmt.place(t.headsign)
        val plannedTo = if (WrongBus.norm(line) == WrongBus.norm(m.line)) nl.haltewekker.ui.Fmt.place(m.headsign) else ""
        if (!WrongBus.differs(m.line, plannedTo, line, dest)) return
        val cur = RideStore.state.value ?: return
        if (cur.wrongBusTold || cur.vehicleTripId != tripId || cur.vehicleSource == VehicleSource.BY_HAND) return
        RideStore.update(this) { it.copy(wrongBusTold = true) }
        val next = t.stops.firstOrNull { (it.arrival ?: 0.0) > now }?.let { nl.haltewekker.ui.Fmt.place(it.name) }
        val fix = wrongBusFix(t, next)
        val title = WrongBus.title(line, dest, m.line)
        RideStore.update(this) { it.copy(wrongBus = RideAlert(title, fix, tripId)) }
        FieldLog.ride(WrongBus.logLine(FieldFormat.label(tripId, mapOf(tripId to line)), dest, m.line, fix) + if (split) " · roads split" else "")
        Notifications.rideNote(this, WrongBus.id(s.startedAt), title, fix)
        notifyRide(force = true)
    }

    private suspend fun wrongBusLook(now: Double) {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val v = s.vehicleTripId ?: return
        // (travel S7 fix, match-5) the ride you meant, as [checkWrongBus] reads it
        val m = meantRide(s, s.index) ?: return
        if (s.wrongBusTold || choice.active || v == m.tripId || s.vehicleSource == VehicleSource.BY_HAND || !app.store.settings.value.realPositions) return
        if (!(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE)) return
        if (WrongBus.norm(s.vehicleLine ?: "") == WrongBus.norm(m.line) && m.headsign.isBlank()) return
        val mine = fixes.toList()
        val judged = try { withContext(Dispatchers.Default) { choice.judgeOne(mine, RideChoice.Cand(v, s.vehicleLine ?: leg.line, leg.isTrain), now, true) } } catch (_: Exception) { emptyList() }
        noteGPSRuns(judged)
        checkWrongBus(v, split = false)
    }

    /**
     * (0.12.1, iOS 0.45.1 `OffRoute`) Every 30 s on a ride with a vehicle it follows by itself: how far your newest good
     * fix is from that one's road. Off it a minute or more (a bus 400 m, a train 700 m) with no choice running: once a
     * leg, without sound, the ride screen's card and a notification, with the way on from here to where you're going.
     * Nothing else changes: the trip, the alarm and the GPS go on as they were.
     */
    private suspend fun offRouteLook(now: Double) {
        if (now - offLookAt < 30) return
        offLookAt = now
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        if (!(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE)) return
        val v = s.vehicleTripId ?: leg.tripId
        val key = "${s.index}|$v"
        if (key != offKey) {
            if (key.substringBefore('|') != offKey.substringBefore('|')) offTold = false     // a new leg: may tell again
            offKey = key; offLooks = emptyList()
        }
        val f = fixes.lastOrNull { it.accuracy >= 0 && it.accuracy < 80 && now - it.t <= 45 } ?: return
        if (!(f.speed >= 4)) return
        val t = try { Transit.trip(v, maxAge = 120.0) } catch (_: Exception) { null } ?: return
        if (t.path.size < 2) return
        val m = nl.haltewekker.core.Geo.project(f.p, t.path)?.crossTrack
        offLooks = (offLooks + OffRoute.Look(now, m?.takeIf { it.isFinite() })).filter { now - it.at <= 600 }
        val line = s.vehicleLine ?: leg.line
        if (!OffRoute.due(offLooks, leg.isTrain, choice.active, s.vehicleSource == VehicleSource.BY_HAND, offTold)) return
        offTold = true
        val end = goingTo(s)                        // (0.21.30) where the trip is going
        val plans = if (end == null) emptyList() else try {
            Transit.plan("${f.p.lat},${f.p.lon}", "${end.lat},${end.lon}", Iso.now(), count = 3, detailed = false)
        } catch (_: Exception) { emptyList() }
        val r = plans.firstOrNull()?.rides?.firstOrNull()
        val dest = nl.haltewekker.ui.Fmt.place(s.trip.last.toStop)
        val body = OffRoute.body(dest, r?.line, r?.isTrain ?: false, r?.let { nl.haltewekker.ui.Fmt.place(it.fromStop) }, r?.let { Notifications.time(it.departure) })
        val title = OffRoute.title(line, leg.isTrain)
        val cur = RideStore.state.value ?: return
        if (cur.leg?.tripId != leg.tripId || cur.index != s.index) return
        RideStore.update(this) { it.copy(wrongBus = RideAlert(title, body, v)) }
        FieldLog.ride(OffRoute.logLine(FieldFormat.label(v, mapOf(v to line)), m ?: 0.0, OffRoute.offSeconds(offLooks, leg.isTrain), body))
        Notifications.rideNote(this, "offroute-${s.startedAt.toLong()}-${s.index}", title, body, silent = true)
        notifyRide(force = true)
    }

    /** The best way on from the wrong one, by the planner: from where you are to the trip's end, on this vehicle. */
    private suspend fun wrongBusFix(t: TransitParse.LiveTrip, nextStop: String?): String {
        val here = fixes.lastOrNull()?.p ?: return WrongBus.NO_FIX
        val end = RideStore.state.value?.let { goingTo(it) } ?: return WrongBus.NO_FIX     // (0.21.30) where the trip is going
        val plans = try { Transit.plan("${here.lat},${here.lon}", "${end.lat},${end.lon}", Iso.now(), count = 5, detailed = false) } catch (_: Exception) { emptyList() }
        val mine = RideStore.state.value?.vehicleTripId
        // (travel S7, change-23) only a way that starts on this vehicle and gets off at one of its own calls still ahead
        // (TCItinerary.wrongBusFix): never the planner's first way when it is another ride's plan
        val ahead = t.stops.indices.minByOrNull { Geo.metres(t.stops[it].point, here) } ?: 0
        val calls = t.stops.drop(ahead)
        fun callKey(name: String, at: GeoPoint?): String =
            calls.firstOrNull { c -> at != null && Geo.metres(c.point, at) <= 150 }?.name?.let(nl.haltewekker.ui.Fmt::place) ?: nl.haltewekker.ui.Fmt.place(name)
        val ways = plans.map { w -> nl.haltewekker.travelcore.Itinerary.Way(w.rides.map { r -> r.tripId to callKey(r.toStop, r.to) }) }
        val i = nl.haltewekker.travelcore.Itinerary.wrongBusFix(mine, ways, calls.map { nl.haltewekker.ui.Fmt.place(it.name) }) ?: return WrongBus.NO_FIX
        val p = plans[i]
        val stop = nl.haltewekker.ui.Fmt.place(p.first.toStop)
        val n = p.rides.getOrNull(1) ?: return WrongBus.fix(stop, nextStop == stop, null, null)
        return WrongBus.fix(stop, nextStop == stop, n.line, Notifications.time(n.departure))
    }

    /**
     * (iOS 0.34 / 0.42.9 `stayOnIfItGoes`) the vehicle you're on goes on to a later leg's stop (where it gets off, or
     * where the ride after it gets on) no later than the planned ride (+2 min), or the plan split this very train: the
     * trip follows it (stay on, no change, no ring there). Looked at again with each new answer of its stops.
     */
    private suspend fun stayOnIfItGoes(tripId: String) {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        if (s.index + 1 >= s.trip.rides.size) return
        val t = try { Transit.trip(tripId, maxAge = 60.0) } catch (_: Exception) { null }
        val rides = s.trip.rides
        val legs = rides.map { r ->
            nl.haltewekker.match.TrainRules.StayLeg(r.from ?: return, r.to ?: return, r.fromStop, r.toStop, r.departure, r.arrival,
                r.tripId, if (r.isTrain) r.num else "")
        }
        val stops = t?.stops ?: emptyList()
        val calls = stops.map { nl.haltewekker.match.TrainRules.Call(it.point, it.arrival, it.name) }
        val num = if (leg.isTrain) (t?.num?.takeIf { it.isNotEmpty() } ?: leg.num.takeIf { leg.tripId == tripId } ?: "") else ""
        // (0.10.7, iOS 0.42.9) where it really goes, for the headline: its headsign, else its last stop
        if (t != null) {
            val h = t.headsign.ifEmpty { stops.lastOrNull()?.name ?: "" }
            if (h.isNotEmpty() && RideStore.state.value?.headsign != h) RideStore.update(this) { it.copy(headsign = h) }
        }
        val hit = nl.haltewekker.match.TrainRules.stayOn(s.index, legs, tripId, num, calls, Iso.now()) ?: return
        val k = hit.leg
        val cur = RideStore.state.value ?: return
        if (cur.index != s.index || cur.vehicleTripId != tripId) return
        val skipped = rides.subList(s.index + 1, k + 1).map { it.fromStop }
        val st = hit.call?.let { stops[it] }
        val endName = st?.name ?: rides[k].toStop
        val name = nl.haltewekker.ui.Fmt.place(endName)
        val reaches = st?.arrival ?: rides[k].arrival
        val mine = if (st != null) leg.copy(toStop = st.name, toLat = st.point.lat, toLon = st.point.lon, arrival = reaches)
            else leg.copy(toStop = rides[k].toStop, toLat = rides[k].toLat, toLon = rides[k].toLon, arrival = reaches, scheduledArrival = rides[k].scheduledArrival)
        val newRides = rides.subList(0, s.index) + mine + rides.subList(k + 1, rides.size)
        val kms = s.wakeKm.subList(0, minOf(s.index + 1, s.wakeKm.size)) + s.wakeKm.drop(k + 1)
        // (travel S7, change-11, INV-32) an automatic stay-on is an edit through the RebuildGate: only on a vehicle its own
        // GPS has confirmed for a minute, a leg 2 min old, 1.5 km and 3 min from the stop, no later than the live end
        val now = Iso.now()
        val newEnd = if (k + 1 >= rides.size) reaches else (TravelHost.frame.value.trip?.end?.at?.toDouble() ?: rides.last().arrival)
        if (!travelEdit("stayOn", "engine", s.index + 1, newRides.subList(s.index, newRides.size), gateFor(cur, leg, now, newEnd))) return
        applyStay(newRides, kms, name, if (k + 1 >= rides.size) reaches else null)
        travelEdited("stayOn", "engine")
        val was = rides[s.index + 1]
        val wasLabel = if (was.num.isEmpty()) was.line else "${was.line} ${nl.haltewekker.match.TrainRules.digits(was.num)}"
        val mineLabel = if (num.isEmpty()) FieldFormat.vehicle(cur.vehicleLine ?: leg.line, tripId, leg.isTrain) else "${cur.vehicleLine ?: leg.line} ${nl.haltewekker.match.TrainRules.digits(num)}"
        FieldLog.ride(nl.haltewekker.match.TrainRules.stayLog(mineLabel, name, Notifications.time(reaches), nl.haltewekker.ui.Fmt.place(leg.toStop),
            Notifications.time(leg.arrival), wasLabel, Notifications.time(was.departure), hit.sameTrain))
        val nextRide = rides.getOrNull(k + 1)
        val what = cur.vehicleTitle ?: (cur.vehicleLine ?: leg.line)
        val body = if (nextRide != null) "This $what goes on to $name in time for the same ${if (nextRide.isTrain) nextRide.line else "bus ${nextRide.line}"} at ${Notifications.time(nextRide.departure)}: no change at ${skipped.joinToString(", ")}."
        else "This $what goes all the way to $name: no change at ${skipped.joinToString(", ")}."
        Notifications.news(this, "stayon-${s.startedAt.toLong()}", "Stay on to $name", body)
        notifyRide(force = true)
    }

    /** (0.10.7) The trip now stays on the vehicle to `name`: the wake-up for the new stop; a ring for the change it skips goes. */
    private fun applyStay(newRides: List<nl.haltewekker.data.Ride>, kms: List<Double>, name: String, end: Double?, stay: Boolean = true) {
        val wasRinging = RideStore.state.value?.phase == Phase.ALARM
        if (wasRinging) {
            AlarmPlayer.stop(this)
            Notifications.cancel(this, Notifications.ALARM_ID)
            Notifications.cancelTag(this, WristNotice.ALARM_ID, Notifications.ALARM_ID)
            Notifications.cancelTag(this, WristNotice.AGAIN_ID, Notifications.ALARM_ID)
        }
        RideStore.update(this) { it.copy(trip = it.trip.copy(rides = newRides, end = end ?: it.trip.end),
            wakeKm = kms, eta = null, shownEta = null, routeProgress = null, etaSource = null, etaDelay = null, etaSched = null, alertLevel = "none", alertSince = null, distance = null, stayOnTo = name.takeIf { stay }, better = null, offWords = null, offLooking = false, offNone = false, doorSide = null, doorKey = null,
            phase = if (it.phase == Phase.AWAKE || it.phase == Phase.ALARM) Phase.SLEEPING else it.phase,
            quietLeg = if (it.phase == Phase.AWAKE || it.phase == Phase.ALARM) false else it.quietLeg, legStartMetres = null, rangAt = null) }
        routeVersion += 1                                   // (travel S1b) the leg's rides were rewritten
        etaAt = 0.0; wakeRoute = emptyList(); wakeLive = null; etaTripReset()
        legClosest = null; awayLooked = false; wakeBeforeAt = null
        backupScheduledFor = null; scheduleBackup()
    }

    // MARK: (travel S7, SPEC 4.13, U9) every rebuild of the trip's rides is an edit through the core

    /** (travel S7) Since when the vehicle you are on has been confirmed by its own GPS ([TravelEdits.ownGpsSince]). */
    private var ownGpsSince: Pair<String, Double>? = null
    /** (travel S7) Your plan (the trip you started or last chose by a tap: its rides and wake distances), per trip start; this run only. */
    private var userTrip: Triple<Double, DoorTrip, List<Double>>? = null
    /** (travel S7) The leg an automatic edit for the vehicle you are on was made on ([TravelEdits.VEHICLE_BOUND]); null: none since your plan. */
    private var autoAt: Int? = null
    /** (travel S7 fix, match-5) Your docked plan when the app started this trip by itself: its start time and the plan; this run only. */
    private var autoPlan: Pair<Double, DoorTrip>? = null
    /** (travel S7 fix, match-5) The start time of a trip the app started that is yours all the same: you picked its vehicle, or edited it since. */
    private var yoursAt: Double? = null
    /** (travel S7 fix, match-5) The vehicle you picked on the loud ask, while the start runs that pick ([gatePick]). */
    private var gatePicked: String? = null

    /**
     * (travel S7) The core holds this trip's rides (`frame.itinerary`); else they go to it as a `take`: the trip you
     * started (or went on with), or the first ride on this version. Every later rebuild is an edit ([travelEdit]).
     * (S7 fix, match-5) A trip the app started by itself is not yours ([TravelEdits.seed], iOS `itinStart`): with your
     * docked plan, your plan is your take and the way it started on the engine's switch; with none, your take is of the
     * trip's stops only (no ride meant), then the switch.
     */
    private fun seedItinerary(s: RideState, now: Double) {
        ownGpsSince = TravelEdits.ownGpsSince(ownGpsSince, s.vehicleTripId, s.vehicleOwnGps, s.vehicleSource == VehicleSource.BY_GPS, now)
        val yours = !s.auto || yoursAt == s.startedAt
        if (TravelEdits.inSync(TravelHost.frame.value.itinerary, s.trip.rides)) {
            if (userTrip?.first != s.startedAt) userTrip = if (yours) Triple(s.startedAt, s.trip, s.wakeKm) else null
            return
        }
        val plan = autoPlan?.takeIf { it.first == s.startedAt }?.second
        val started = TravelEdits.legs(s.trip.rides)
        val canSwitch = (TravelHost.frame.value.ride?.legNo ?: 1) <= 1
        val seed = TravelEdits.seed(started, yours, plan?.let { TravelEdits.legs(it.rides) }, canSwitch)
        TravelHost.edit(nl.haltewekker.travelcore.EditIn(now, "take", "user", 1, seed.take, dest = s.destination))
        var asIs = seed.then == null
        seed.then?.let { r ->
            // the way it started on is the engine's; refused (or a failed core): taken again as it is, so the core holds the trip
            val fx = TravelHost.edit(nl.haltewekker.travelcore.EditIn(now, "vehicleSwitch", "engine", 1, r))
            if (fx?.any { it is nl.haltewekker.travelcore.Effect.Edit } != true) {
                TravelHost.edit(nl.haltewekker.travelcore.EditIn(now, "take", "user", 1, started, dest = s.destination))
                asIs = true
            }
        }
        val st = app.store.settings.value
        userTrip = when {
            asIs -> Triple(s.startedAt, s.trip, s.wakeKm)
            plan != null && seed.take == TravelEdits.legs(plan.rides) -> Triple(s.startedAt, plan, plan.rides.map { WakeRules.wakeKm(it.isTrain, st.busKm, st.trainKm) })
            else -> null                                    // your take of the stops only: no plan of yours to go back to
        }
        autoAt = null
    }

    /** (travel S7 fix, match-5, INV-30) The ride you meant for leg `k` ([TravelEdits.meantRide]); null: nothing meant. */
    private fun meantRide(s: RideState, k: Int): nl.haltewekker.data.Ride? =
        TravelEdits.meantRide(TravelHost.frame.value.itinerary, k, s.trip.rides, userTrip?.takeIf { it.first == s.startedAt }?.second?.rides)

    /**
     * (travel S7, U9) One rebuild of the trip's rides through the core: `kind` and `by` as SPEC 4.13, `at` the 1-based leg
     * its first ride takes (this leg: index + 1), `rides` the rides from there on, `gate` for an automatic stay-on or
     * better stop (INV-32). True: the host runs its write of `trip.rides`, unchanged and where it was ([TravelEdits.runs]).
     */
    private fun travelEdit(kind: String, by: String, at: Int, rides: List<nl.haltewekker.data.Ride>,
                           gate: nl.haltewekker.travelcore.GateIn? = null): Boolean {
        val now = Iso.now()
        RideStore.state.value?.let { seedItinerary(it, now) }
        return TravelEdits.runs(TravelHost.edit(nl.haltewekker.travelcore.EditIn(now, kind, by, at, TravelEdits.legs(rides), gate = gate)), by)
    }

    /**
     * (travel S7) After an edit's write: your plan kept (a tap), or the leg of an automatic edit for this vehicle noted;
     * the change's old holds go (INV-29), and the new ride and change snapshots go to the core in the same pass, so the
     * arrival, the next ride and the trip end are never missing in between (change-21).
     */
    private fun travelEdited(kind: String, by: String) {
        val s = RideStore.state.value ?: return
        when {
            kind == "revert" -> autoAt = null
            by == "user" -> { userTrip = Triple(s.startedAt, s.trip, s.wakeKm); autoAt = null; yoursAt = s.startedAt }
            kind in TravelEdits.VEHICLE_BOUND -> autoAt = s.index
        }
        pendingSwitch = null
        choicesAt = null
        choicePool = null
        // (S7 fix, INV-29) what was offered for the version before goes with it, as the core's offer does: the better-stop
        // card and the change's Switch, Faster and choices (a tap on one would write the old rides); the next pass shows
        // them again for this version
        RideStore.update(this) { it.copy(better = null, changeSwitch = null, changeFaster = null, changeChoices = emptyList()) }
        sendTravel()
        val now = Iso.now()
        val cur = RideStore.state.value ?: return
        val atChange = RideTick.atChange(cur.index, cur.vehicleTripId, cur.changeArrived, cur.phase == Phase.SLEEPING)
        val a = cur.trip.rides.getOrNull(if (atChange) cur.index else cur.index + 1)
        travelChange(cur, atChange, a?.let { r -> changeBoard?.takeIf { it.first == r.fromId && now - it.second < 120 } }, now,
            version = TravelHost.frame.value.itinerary?.version)
    }

    /**
     * (travel S7, INV-32) The RebuildGate's inputs for an automatic stay-on or better stop on this leg: its age, the time
     * the vehicle has been confirmed by its own GPS, the metres (the countdown, else your last fix) and seconds (the
     * frame's arrival, else the shown one) to the leg's stop, the new way's end and the trip's planned end.
     */
    private fun gateFor(s: RideState, leg: nl.haltewekker.data.Ride, now: Double, newEnd: Double): nl.haltewekker.travelcore.GateIn {
        val confirmed = ownGpsSince?.takeIf { it.first == s.vehicleTripId }?.let { now - it.second }
        val metres = s.distance ?: leg.to?.let { to -> fixes.lastOrNull()?.let { Geo.metres(it.p, to) } }
        val arrives = TravelHost.frame.value.ride?.arrival?.at?.toDouble() ?: s.shownArrival ?: leg.arrival
        val how = s.vehicleTripId?.let { TravelSnapshot.how(s.vehicleSource, s.vehicleOwnGps == it) }
        // (S7 fix) the leg's age from when you got on it (the vehicle found on this leg), not from the leg's start
        val age = TravelEdits.legAge(now, s.legStart, s.vehicleTripId, foundTrip, foundAt)
        return TravelEdits.gate(age, newEnd, confirmed, metres, arrives - now, s.trip.rides.lastOrNull()?.arrival, how)
    }

    /**
     * (travel S7, SPEC 4.13, change-11) The matcher switched vehicles: an automatic edit made for the one before (stay on,
     * better stop, its own calls' way on) goes back to your plan (the core's `revert`), written through [applyStay] as a
     * stay-on is; the home and exit looks may then look again for the vehicle you are on now.
     */
    private fun revertAfterSwitch() {
        val s = RideStore.state.value ?: return
        val user = userTrip?.takeIf { it.first == s.startedAt } ?: return
        if (autoAt != s.index) return
        val newRides = TravelEdits.revertRides(s.trip.rides, user.second.rides, s.index) ?: return
        if (!travelEdit("revert", "engine", 1, emptyList())) return
        val st = app.store.settings.value
        val kms = TravelEdits.revertKms(s.wakeKm, user.third, s.index, newRides.size) { i -> WakeRules.wakeKm(newRides[i].isTrain, st.busKm, st.trainKm) }
        applyStay(newRides, kms, nl.haltewekker.ui.Fmt.place(newRides[s.index].toStop), user.second.end, stay = false)
        homeLooked = null; exitLooked = null
        FieldLog.ride("edit · back to your plan after the switch: off at ${nl.haltewekker.ui.Fmt.place(newRides[s.index].toStop)}")
        travelEdited("revert", "engine")
        notifyRide(force = true)
    }

    // MARK: (iOS 0.42.13 `HomeAlight`, 0.43.2) a way home already on: off at your own home stop

    private var homeLooked: String? = null

    /**
     * Once per trip (and again after its last ride changed): a way home started anywhere (Fastest trip, by itself, a
     * switch) gets the home screen's look, off at your own home stop when its last ride calls there. Only while that
     * stop is still at least 2 minutes off, never while it rings on the last leg; on the last leg the wake-up goes by
     * the new stop (as "stay on").
     */
    private fun homeRecheck(s: RideState) {
        val last = s.trip.rides.lastOrNull() ?: return
        val key = "${s.startedAt}|${last.tripId}|${s.trip.rides.size}"
        if (homeLooked == key) return
        homeLooked = key
        val prof = app.store.profile.value
        val home = prof.home ?: return
        if (s.destination != "Home" && s.destination != home.name) return
        if (prof.homeStops.isEmpty() || last.tripId.isEmpty() || last.fromId == "onboard") return
        scope.launch {
            val stops = try { nl.haltewekker.data.Transit.trip(last.tripId)?.stops } catch (_: Exception) { null } ?: return@launch
            val own = prof.homeStops.map { nl.haltewekker.data.HomeAlight.Own(it.id, GeoPoint(it.lat, it.lon)) }
            val speed = nl.haltewekker.travel.HabitStore.pedestrianSpeed() ?: nl.haltewekker.data.WalkFirst.PLANNER_SPEED
            val cur = RideStore.state.value ?: return@launch
            if (cur.startedAt != s.startedAt || cur.trip.rides.lastOrNull()?.tripId != last.tripId || cur.finished) return@launch
            val t = nl.haltewekker.data.HomeAlight.apply(cur.trip, stops, own, home.point, speed) ?: return@launch
            val lastLeg = cur.index == cur.trip.rides.size - 1
            if (!nl.haltewekker.data.HomeAlight.runningKeep(t.last.arrival, Iso.now(), lastLeg, cur.phase == Phase.ALARM)) return@launch
            // (travel S7, U9) off at your own home stop by itself: the engine's edit of the last leg
            if (!travelEdit("homeStop", "engine", cur.trip.rides.size, listOf(t.last))) return@launch
            FieldLog.ride("home · off at ${t.last.toStop} ${Notifications.time(t.last.arrival)} (your stop) instead of ${last.toStop} ${Notifications.time(last.arrival)} · on the way")
            if (lastLeg) {
                RideStore.update(this@RideService) { it.copy(trip = it.trip.copy(rides = it.trip.rides.dropLast(1) + t.last, end = t.end),
                    eta = null, shownEta = null, routeProgress = null, etaSource = null, etaDelay = null, etaSched = null, alertLevel = "none", alertSince = null, distance = null, better = null, offWords = null, offLooking = false, offNone = false, doorSide = null, doorKey = null,
                    phase = if (it.phase == Phase.AWAKE) Phase.SLEEPING else it.phase, legStartMetres = null) }
                routeVersion += 1                           // (travel S1b)
                etaAt = 0.0; wakeRoute = emptyList(); wakeLive = null; etaTripReset()
                legClosest = null; awayLooked = false; wakeBeforeAt = null
            } else {
                RideStore.update(this@RideService) { it.copy(trip = it.trip.copy(rides = it.trip.rides.dropLast(1) + t.last, end = t.end)) }
                routeVersion += 1                           // (travel S1b)
            }
            homeLooked = "${s.startedAt}|${t.last.tripId}|${cur.trip.rides.size}"
            travelEdited("homeStop", "engine")
            notifyRide(force = true)
        }
    }

    // MARK: (0.19.9, iOS 0.52.5 `RideStops`) a bus or train you didn't plan: off at its stop nearest where you're going

    private var exitLooked: String? = null
    private var stopUndoRide: nl.haltewekker.data.Ride? = null

    /**
     * The last leg's stop changes to `r` (its time `at`): the wake-up goes by it, as the home stop's look does. (travel S7,
     * U9) An edit of the last leg (`kind` by `by`): the write runs only on the core's answer.
     */
    private fun moveLastStop(r: nl.haltewekker.data.Ride, end: Double, kind: String, by: String): Boolean {
        val n = RideStore.state.value?.trip?.rides?.size ?: return false
        if (!travelEdit(kind, by, n, listOf(r))) return false
        RideStore.update(this) { it.copy(trip = it.trip.copy(rides = it.trip.rides.dropLast(1) + r, end = end),
            eta = null, shownEta = null, routeProgress = null, etaSource = null, etaDelay = null, etaSched = null, alertLevel = "none", alertSince = null, distance = null, better = null, offWords = null, offLooking = false, offNone = false, doorSide = null, doorKey = null,
            phase = if (it.phase == Phase.AWAKE) Phase.SLEEPING else it.phase, legStartMetres = null) }
        routeVersion += 1                                   // (travel S1b)
        etaAt = 0.0; wakeRoute = emptyList(); wakeLive = null; etaTripReset()
        legClosest = null; awayLooked = false; wakeBeforeAt = null
        travelEdited(kind, by)
        notifyRide(force = true)
        return true
    }

    /**
     * Field, 2 December: the 158 to Veghel started by itself and woke you for Veghel, Busstation while Bolkenplein is
     * nearer home. On the last leg, on a bus or train you didn't plan (by itself, or not the planned one), its stop
     * still to come with the shortest walk to Home (or where the trip goes) is your stop; when your own home stop isn't
     * one of them, it says so. Once a ride and vehicle; only the stop, the wake rules as they are.
     */
    private fun exitRecheck(s: RideState) {
        val last = s.trip.rides.lastOrNull() ?: return
        if (s.index != s.trip.rides.size - 1) return
        val vehicle = s.vehicleTripId ?: return
        val unplanned = s.auto || last.fromId == "onboard" || vehicle != last.tripId
        if (!unplanned) return
        val key = "${s.startedAt}|$vehicle|${s.trip.rides.size}"
        if (exitLooked == key) return
        exitLooked = key
        val prof = app.store.profile.value
        val home = prof.home
        val toHome = home != null && (s.destination == "Home" || s.destination == home.name)
        val place = if (toHome) home!!.point else s.trip.last.to ?: return
        val own = if (toHome) prof.homeStops.map { RideStops.Own(it.name.substringAfter(", "), GeoPoint(it.lat, it.lon)) } else emptyList()
        val line = s.vehicleLine ?: last.line
        scope.launch {
            val stops = try { nl.haltewekker.data.Transit.trip(vehicle)?.stops } catch (_: Exception) { null } ?: return@launch
            val cur = RideStore.state.value ?: return@launch
            if (cur.startedAt != s.startedAt || cur.vehicleTripId != vehicle || cur.finished) return@launch
            val calls = stops.map { RideStops.Call(it.name, it.point, it.arrival ?: it.departure) }
            val hc = stops.map { nl.haltewekker.data.HomeAlight.Call("", it.name, it.point, it.arrival ?: it.departure) }
            val r = cur.trip.last
            val fi = nl.haltewekker.data.HomeAlight.index("", r.from, hc) ?: fixes.lastOrNull()?.let { f -> nl.haltewekker.data.HomeAlight.index("", f.p, hc) } ?: return@launch
            val ti = nl.haltewekker.data.HomeAlight.index("", r.to, hc, fi) ?: -1
            val speed = nl.haltewekker.travel.HabitStore.pedestrianSpeed() ?: nl.haltewekker.data.WalkFirst.PLANNER_SPEED
            val pi = RideStops.nearest(calls, fi, ti, place, speed)
            val best = pi ?: ti.takeIf { it >= 0 }
            val note = RideStops.notOn(own, calls, fi, line, r.isTrain, best?.let { calls[it].name })
            if (note != null) FieldLog.ride("exit · $note")
            RideStore.update(this@RideService) { it.copy(exitNote = note) }
            val at = pi?.let { calls[it].arrival }
            if (pi == null || at == null) { FieldLog.ride("exit · ${r.toStop} is already its stop nearest ${if (toHome) "home" else s.destination}"); notifyRide(force = true); return@launch }
            if (!nl.haltewekker.data.HomeAlight.runningKeep(at, Iso.now(), true, cur.phase == Phase.ALARM)) return@launch
            val c = calls[pi]
            val late = r.arrival - r.scheduledArrival
            // (travel S7) its stop nearest where you go, by itself: the engine's edit of the last leg
            if (moveLastStop(r.copy(toStop = c.name, arrival = at, scheduledArrival = at - late, toLat = c.point.lat, toLon = c.point.lon),
                    at + RideStops.walkMinutes(c.point, place, speed) * 60.0, "myStop", "engine"))
                FieldLog.ride("home · off at ${c.name} ${Notifications.time(at)} (nearest ${if (toHome) "home" else s.destination} on it) instead of ${r.toStop} ${Notifications.time(r.arrival)} · on the way")
        }
    }

    /** A stop ahead tapped (last leg): your stop now, with Undo. */
    private fun setYourStop(name: String, lat: Double, lon: Double, at: Double) {
        val s = RideStore.state.value ?: return
        if (s.index != s.trip.rides.size - 1 || at <= Iso.now()) return
        val r = s.trip.last
        stopUndoRide = r
        val late = r.arrival - r.scheduledArrival
        FieldLog.ride("your stop · $name ${Notifications.time(at)} by hand instead of ${r.toStop}")
        moveLastStop(r.copy(toStop = name, arrival = at, scheduledArrival = at - late, toLat = lat, toLon = lon), at + (s.trip.end - r.arrival).coerceAtLeast(0.0), "yourStop", "user")
        RideStore.update(this) { it.copy(stopUndo = r.toStop) }
    }

    private fun undoYourStop() {
        val r = stopUndoRide ?: run { RideStore.update(this) { it.copy(stopUndo = null) }; return }
        stopUndoRide = null
        val s = RideStore.state.value ?: return
        FieldLog.ride("your stop · back to ${r.toStop}")
        moveLastStop(r, s.trip.end - (s.trip.last.arrival - r.arrival), "yourStop", "user")
        RideStore.update(this) { it.copy(stopUndo = null) }
    }

    // MARK: (0.10.7, iOS 0.42.9 `BetterStop`) the best place to get off

    private var betterAt = 0.0
    private var betterBusy = false
    private val betterKept = HashSet<String>()

    /** (0.21.30) Where the trip is going: home or school by the profile, else its last ride's stop. */
    private fun goingTo(s: RideState): GeoPoint? {
        val prof = app.store.profile.value
        prof.home?.let { h -> if (s.destination == "Home" || s.destination == h.name) return h.point }
        prof.school?.let { h -> if (s.destination == "School" || s.destination == h.name) return h.point }
        return s.trip.rides.lastOrNull()?.to
    }

    private var ownLogged: String? = null

    /**
     * (0.21.30, iOS 0.54.28 `OwnCalls`) The one you're on isn't the planned ride and doesn't call at this leg's stop
     * ("This train doesn't stop at Eindhoven"): the screen goes by its own calls. Logged once per vehicle and stop.
     * Returns whether it's off.
     */
    private fun updateOwnCalls(s: RideState, leg: nl.haltewekker.data.Ride, tripId: String, t: TransitParse.LiveTrip, now: Double): Boolean {
        val legTo = leg.to ?: return false
        // (travel S1b) the vehicle's own calls, with whose they are, for the core's snapshot
        ownCalls = TravelSnapshot.calls(tripId, t, false, Transit.tripAt(tripId, t))
        sendTravel()
        val calls = t.stops.map { nl.haltewekker.match.TrainRules.Call(it.point, it.arrival ?: it.departure, it.name) }
        val off = leg.tripId != tripId && nl.haltewekker.match.OwnCalls.doesntStop(legTo, leg.toStop, calls)
        val stop = nl.haltewekker.ui.Fmt.place(leg.toStop)
        val words = if (off) nl.haltewekker.match.OwnCalls.words(leg.isTrain, stop) else null
        if (s.offWords != words) {
            RideStore.update(this) { it.copy(offWords = words, offLooking = false, offNone = false) }
            if (off) betterAt = 0.0
            notifyRide(force = true)
        }
        val key = "$tripId|${s.index}|$off"
        if (off && ownLogged != key) {
            ownLogged = key
            val n = nl.haltewekker.match.OwnCalls.next(calls, now)
            val next = t.stops.getOrNull(n)?.let { c -> nl.haltewekker.ui.Fmt.place(c.name) + ((c.arrival ?: c.departure)?.let { " " + Notifications.time(it) } ?: "") }
            val v = (s.vehicleLine ?: leg.line) + (t.num.takeIf { it.isNotEmpty() }?.let { "·$it" } ?: "")
            FieldLog.ride(nl.haltewekker.match.OwnCalls.log(v, stop, next, t.stops.lastOrNull()?.name?.let { nl.haltewekker.ui.Fmt.place(it) }))
        }
        return off
    }

    /**
     * The vehicle's stops go on past this leg's stop: plan from a few of them (every 5 min at most), offer a faster one.
     * (0.21.30) Also when it isn't the planned ride (the way on from this leg's stop is looked at too), and when it
     * doesn't call at this leg's stop at all: then the way on is planned from its own calls still to come and offered
     * as the main card ("Get off at 's-Hertogenbosch 17:50 · bus 306 17:58 · home 18:33").
     */
    private suspend fun betterStopLook(tripId: String) {
        val s0 = RideStore.state.value ?: return
        val leg = s0.leg ?: return
        if (!(s0.phase == Phase.SLEEPING || s0.phase == Phase.AWAKE) || s0.vehicleTripId != tripId) return
        val legTo = leg.to ?: return
        val dest = goingTo(s0) ?: return
        val now = Iso.now()
        // the planned ride on the last leg: nothing to look at (no fetch), unless the core says it doesn't call there (S1u)
        if (s0.index + 1 >= s0.trip.rides.size && leg.tripId == tripId && s0.offWords == null && !coreSkips(s0, tripId)) return
        val t = try { Transit.trip(tripId, maxAge = 60.0) } catch (_: Exception) { null } ?: return
        if (RideStore.state.value?.vehicleTripId != tripId) return
        val off = updateOwnCalls(s0, leg, tripId, t, now)
        val s = RideStore.state.value ?: return
        val calls = t.stops.map { nl.haltewekker.match.TrainRules.Call(it.point, it.arrival ?: it.departure, it.name) }
        val stop = nl.haltewekker.match.TrainRules.callAt(legTo, leg.toStop, calls, now) ?: -1
        // (travel S1u, U3) `skips`: it doesn't call at this leg's stop, by the old look (not the planned ride) or by the
        // core's (the vehicle you're on, the planned one too) when this answer has no call there either (`stop < 0`: the
        // two agree, so a way on is never planned past a stop it calls at): its way on is planned off the plan, for rule
        // 13 to adopt on a confirmed vehicle, else a "Do this".
        val skips = off || (coreSkips(s, tripId) && stop < 0)
        val offPlan = skips || (leg.tripId.isNotEmpty() && leg.tripId != tripId)
        val lastLeg = s.index + 1 >= s.trip.rides.size
        if (betterBusy || s.better != null || now - betterAt < nl.haltewekker.match.BetterStop.EVERY) return
        if (lastLeg && !skips && !offPlan) return
        if (!skips && stop < 0) return
        val picks = nl.haltewekker.match.OwnCalls.picks(calls, stop, offPlan, dest, now).filter { t.stops[it].name !in betterKept }
        if (picks.isEmpty()) {
            if (skips) RideStore.update(this) { it.copy(offNone = true, offLooking = false) }
            return
        }
        betterAt = now
        // (travel S7, change-23, SPEC 4.13) against the trip's live end (the core's `frame.trip.end`), not the plan's
        val liveEnd = TravelHost.frame.value.trip?.end?.at?.toDouble() ?: s.trip.rides.last().arrival
        val current = if (skips) Double.MAX_VALUE else liveEnd
        val changes = if (skips) Int.MAX_VALUE else s.trip.rides.size - s.index - 1
        betterBusy = true
        // (S1c review) "looking" and "none found" go with `skips`, the core's "doesn't stop" too: the panel shows for it
        if (skips) RideStore.update(this) { it.copy(offLooking = true) }
        try {
            val options = ArrayList<nl.haltewekker.match.BetterStop.Option>()
            val plans = HashMap<Int, DoorTrip>()
            for (i in picks) {
                val a = calls[i].arrival ?: continue
                val found = try { Transit.plan("${calls[i].p.lat},${calls[i].p.lon}", "${dest.lat},${dest.lon}", a + nl.haltewekker.match.BetterStop.CHANGE_ROOM, count = 3, maxTransfers = 2) } catch (_: Exception) { emptyList() }
                if (RideStore.state.value?.vehicleTripId != tripId) return
                val ok = found.filter { it.rides.isNotEmpty() && it.first.tripId != tripId && it.first.departure >= a + nl.haltewekker.match.BetterStop.CHANGE_ROOM &&
                    it.rides.all { r -> r.from != null && r.to != null } }.sortedBy { it.last.arrival }
                // (travel S7, K16) the soonest way that gets you where you go (`OwnCalls.reaching`), else the soonest
                val best = nl.haltewekker.match.OwnCalls.reaching(ok.map { it.last.to }, dest)?.let { ok[it] } ?: continue
                // (travel S7, change-10) the change off the vehicle you're on counts: getting off for a way of n rides is n changes
                options.add(nl.haltewekker.match.BetterStop.Option(i, best.last.arrival, best.rides.size))
                plans[i] = best
            }
            val o = nl.haltewekker.match.BetterStop.best(current, changes, options)
            if (o == null) {
                if (skips) RideStore.update(this) { it.copy(offNone = true) }
                return
            }
            val plan = plans[o.stop] ?: return
            val st = t.stops[o.stop]
            val name = nl.haltewekker.ui.Fmt.place(st.name)
            val f = plan.first
            val destWord = s.destination
            val destShort = when (destWord) { "Home" -> "home"; "School" -> "school"; else -> destWord }
            val newAt = Notifications.time(plan.last.arrival)
            val reaches = st.arrival ?: st.departure ?: f.departure
            val text = if (offPlan) nl.haltewekker.match.OwnCalls.offerText(name, Notifications.time(reaches),
                    nl.haltewekker.match.OwnCalls.rideWords(f.line, f.isTrain, Notifications.time(f.departure)), destShort, newAt)
                else nl.haltewekker.match.BetterStop.offerText(name, destWord, newAt, Notifications.time(current),
                    (if (f.isTrain) (if (f.line == "IC") "Intercity" else f.line) else "bus ${f.line}") + " at ${Notifications.time(f.departure)}")
            val mins = if (skips) 0 else nl.haltewekker.match.BetterStop.minutesSooner(current, plan.last.arrival)
            val log = nl.haltewekker.match.BetterStop.log(name, destWord, newAt, mins) + (if (offPlan) " · off the plan" else "")
            // (travel S7, SPEC 4.13) the offer is the core's: a better stop through the RebuildGate (INV-32: a vehicle its own
            // GPS confirmed, the leg 2 min old, 1.5 km and 3 min from the stop, 3 min sooner than the live end or a change
            // fewer and no later), the way on of one that doesn't stop there (K16) as it is, one "Do this" for either
            val cur = RideStore.state.value ?: return
            if (cur.vehicleTripId != tripId || cur.index != s.index) return
            val mine = leg.copy(toStop = st.name, toLat = st.point.lat, toLon = st.point.lon, arrival = reaches)
            val kind = if (skips) "ownCallsReroute" else "betterStop"
            val gate = if (skips) null else gateFor(cur, leg, Iso.now(), plan.last.arrival)
            seedItinerary(cur, Iso.now())
            val eff = TravelHost.edit(nl.haltewekker.travelcore.EditIn(Iso.now(), kind, "engine", s.index + 1,
                TravelEdits.legs(listOf(mine) + plan.rides), offer = true, gate = gate))
            if (!TravelEdits.offered(eff)) return
            FieldLog.ride(log)
            RideStore.update(this) { it.copy(better = BetterCard(st.name, st.point.lat, st.point.lon, reaches, plan, text, log, offPlan = offPlan, owner = tripId), offNone = false) }
            // (travel S1u, U3) the core sees the way on first (rule 13): taken by itself, there is no offer to show
            if (offPlan) sendTravel()
            // the offer, quietly; titled with why it is off the plan: the old look's words, else the core's ("This train
            // doesn't stop at Eindhoven", the planned ride too)
            val why = RideStore.state.value?.offWords
                ?: TravelHost.frame.value.ride?.takeIf { skips && TravelSnapshot.coreSkips(it, s.index, tripId) }?.words
            val title = why ?: if (offPlan) "A faster way $destShort" else "Stay on to $name"
            if (wayOnPending == null) Notifications.quiet(this, "betterstop", title, text, RideStore.state.value)
            else heldOffer = title                          // posted only if it isn't taken after all ([adoptWayOn])
            notifyRide(force = true)
        } finally {
            betterBusy = false
            if (skips) RideStore.update(this) { it.copy(offLooking = false) }
        }
    }

    /**
     * "Do this": this leg goes on to that stop (the wake-up there), then the new plan from there. (travel S1u, U3) `auto`:
     * the core adopted the way on of the vehicle you're on (`travelEffects`), the same edit without the tap.
     */
    private fun takeBetterStop(auto: Boolean = false) {
        val s = RideStore.state.value ?: return
        val b = s.better ?: return
        val leg = s.leg ?: return
        Notifications.cancelTag(this, "betterstop", Notifications.NEWS_ID + 5)
        // (0.21.30) off the plan: this leg becomes the one you're on, to the stop you get off at
        val v = s.vehicleTripId
        val ride = if (b.offPlan && v != null) leg.copy(tripId = v, line = s.vehicleLine ?: leg.line, headsign = s.headsign ?: leg.headsign) else leg
        val mine = ride.copy(toStop = b.stop, toLat = b.lat, toLon = b.lon, arrival = b.reachesAt)
        val newRides = s.trip.rides.subList(0, s.index) + mine + b.trip.rides
        // (travel S1u, U7) each new ride's wake distance by your settings, as at the trip's start and in a switched change
        val st = app.store.settings.value
        val kms = WayOn.takenKms(s.wakeKm, s.index, b.trip.rides.map { it.isTrain }, st.busKm, st.trainKm)
        // (travel S7, U9) "Do this" is your edit; the way on taken by itself (U3, rule 13) the engine's
        val kind = if (b.offPlan) "ownCallsReroute" else "betterStop"
        val by = if (auto) "engine" else "user"
        if (!travelEdit(kind, by, s.index + 1, newRides.subList(s.index, newRides.size))) return
        applyStay(newRides, kms, nl.haltewekker.ui.Fmt.place(b.stop), b.trip.end, stay = !b.offPlan)
        FieldLog.ride(b.log + if (auto) " · taken by itself" else " · taken")
        travelEdited(kind, by)
        notifyRide(force = true)
    }

    /**
     * (travel S1u, U3) The core's frame says the vehicle you're on doesn't call at this leg's stop (rule 4, on its own
     * calls): also the planned ride, which [updateOwnCalls] passes over (`TravelSnapshot.coreSkips`, as iOS).
     */
    private fun coreSkips(s: RideState, tripId: String): Boolean = TravelSnapshot.coreSkips(TravelHost.frame.value.ride, s.index, tripId)

    /** "Keep my plan": not offered again for that stop on this trip. */
    private fun keepPlan() {
        val b = RideStore.state.value?.better ?: return
        betterKept.add(b.stop)
        Notifications.cancelTag(this, "betterstop", Notifications.NEWS_ID + 5)
        RideStore.update(this) { it.copy(better = null) }
        FieldLog.ride("better stop · kept the plan (not at ${nl.haltewekker.ui.Fmt.place(b.stop)})")
        notifyRide(force = true)
    }

    /**
     * (iOS 0.34 `lookAtRivals`) the confirmed train isn't with you by its own NS position, another one on your track is:
     * choose between them. Every 2 minutes, not on one you picked yourself.
     */
    private suspend fun rivalsLook(now: Double) {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val v = s.vehicleTripId ?: return
        if (!leg.isTrain || choice.active || s.vehicleSource == VehicleSource.BY_HAND || now - rivalAt < nl.haltewekker.match.TrainRules.RIVAL_EVERY) return
        if (!(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE) || !app.store.settings.value.realPositions) return
        // (Berlin, 0.24.0) a leg in Germany: no train there has an NS position, so no rival can be found by one (only the
        // German veto: Belgian legs keep today's look)
        if (nl.haltewekker.core.Country.onlyGermany(LiveNeed.stops(leg))) return
        rivalAt = now
        val mine = fixes.toList()
        // the trains' numbers, for their NS positions (their trip answers, a few at a time)
        val near = look.lastJudged.filter { it.isTrain && it.id != v && it.id !in look.trainNumbers && it.evidence != null }.sortedBy { it.cost ?: 1e9 }.take(3)
        for (j in near) try { Transit.trip(j.id, maxAge = 300.0)?.let { t -> RealPositions.trainNumber(t.num)?.let { look.trainNumbers[j.id] = it } } } catch (_: Exception) {}
        if (v !in look.trainNumbers) try { Transit.trip(v, maxAge = 300.0)?.let { t -> RealPositions.trainNumber(t.num)?.let { look.trainNumbers[v] = it } } } catch (_: Exception) {}
        val rivalLook = OnBoardLook().also { it.trainNumbers.putAll(look.trainNumbers) }
        try { withContext(Dispatchers.Default) { rivalLook.look(mine, null, now, true, trains = true, trainsGPS = true) } } catch (_: Exception) { return }
        val judged = rivalLook.lastJudged
        noteGPSRuns(judged)
        val ids = nl.haltewekker.match.TrainRules.rivals(judged.firstOrNull { it.id == v }, judged)
        if (ids.isEmpty()) return
        val names = rivalLook.lastLines + (v to (s.vehicleLine ?: leg.line))
        FieldLog.match("rivals · ${FieldFormat.label(v, names)} not with you by its own GPS · " + ids.joinToString(", ") { FieldFormat.label(it, names) } + " by theirs → choose")
        beginChoosing(listOf(RideChoice.Cand(v, s.vehicleLine ?: leg.line, true)) + ids.map { RideChoice.Cand(it, names[it] ?: "", true) })
    }

    /**
     * (iOS 0.39.1 `OtherAtStop`) waiting for a bus at its stop (yours leaving within 10 min), another line's bus there
     * by its own GPS: "That’s the 154 to Schijndel — not yours" and once a bus a notification. The stop's board once a minute.
     */
    private suspend fun checkOtherAtStop(now: Double) {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val f = fixes.lastOrNull()
        val from = leg.from
        val waiting = s.phase == Phase.SLEEPING && s.vehicleTripId == null && !leg.isTrain
        if (!waiting || f == null || from == null || f.accuracy < 0 || f.accuracy >= 100 || now - f.t > 60 || !app.store.settings.value.realPositions) {
            if (s.otherAtStop != null) RideStore.update(this) { it.copy(otherAtStop = null) }
            return
        }
        val y = OtherAtStop.Yours(leg.line, leg.departure, setOf(leg.line))
        val toStop = Geo.metres(f.p, from)
        val wait = y.departure - now
        if (toStop > OtherAtStop.NEAR || wait < -60 || wait > OtherAtStop.WITHIN) {
            if (s.otherAtStop != null) RideStore.update(this) { it.copy(otherAtStop = null) }
            return
        }
        if (now - otherAt < 15) return
        otherAt = now
        val key = leg.fromId
        var list = otherBoard?.takeIf { it.first == key }?.second ?: emptyList()
        if (otherBoard?.first != key || now - otherBoardAt >= 60) {
            val b = try { Transit.board(listOf(key), n = 30, keep = 0.0) } catch (_: Exception) { emptyList() }
            if (b.isNotEmpty()) { list = b; otherBoard = key to b; otherBoardAt = now }
        }
        // (Berlin, 0.24.0) at a stop in Germany with only German buses on its board: in OVapi's feed none is, so no download
        val skipFeed = LiveNeed.skipFeeds(f.p, list.filter { !it.cancelled && !it.train }.map { LiveNeed.Asked(it.tripId, listOf(nl.haltewekker.core.CountryStop(key, from.lat, from.lon))) })
        val buses = if (skipFeed) emptyMap() else try { LiveFeeds.busFixes() } catch (_: Exception) { emptyMap() }
        val seen = list.filter { !it.cancelled && !it.train }.map { d ->
            val g = RealPositions.usable(buses, d.tripId, now, OtherAtStop.FIX_FRESH)
            OtherAtStop.Seen(d.tripId, d.line, nl.haltewekker.ui.Fmt.place(d.headsign), d.time, g?.let { Geo.metres(it.point, f.p) }, g?.let { now - it.at })
        }
        val pick = OtherAtStop.pick(seen, y, toStop, now)
        if (pick == null || pick.tripId in otherClosed) {
            if (RideStore.state.value?.otherAtStop != null) RideStore.update(this) { it.copy(otherAtStop = null) }
            return
        }
        val (title, body) = OtherAtStop.words(pick, y, now)
        val a = RideAlert(title, body, pick.tripId)
        if (RideStore.state.value?.otherAtStop != a) RideStore.update(this) { it.copy(otherAtStop = a) }
        if (!otherTold.add(pick.tripId)) return
        FieldLog.ride("other at stop · ${FieldFormat.label(pick.tripId, mapOf(pick.tripId to pick.line))} to ${pick.to} by its own GPS ${Math.round(pick.metres ?: 0.0)} m from you · not yours · your ${y.line} at ${Notifications.time(y.departure)}")
        Notifications.rideNote(this, OtherAtStop.id(pick.tripId), title, body)
    }

    // MARK: (Improve wave 1, A3) "Start next leg" at an underground German change

    /** The leg (trip start, leg) the next-leg notification was posted for: once per leg. */
    private var nudgeToldFor: Pair<Double, Int>? = null
    /** When the last fix better than 100 m came in (the phone's clock); null: none on this ride. */
    private var nudgeFixAt: Double? = null

    /** A by-time ring of this leg is still to come (the backup armed for a later time; a fired one can leave its time set). */
    private fun ringPending(now: Double): Boolean = backupScheduledFor?.let { it > now } == true

    /**
     * (Improve wave 1, A3 review) The ride's own notification carries "Start next leg": the question was asked on this leg,
     * it is still awake (never while it rings), a next leg is there and no by-time ring of the leg is to come.
     */
    private fun nextLegOffered(s: RideState?): Boolean = s != null && s.phase == Phase.AWAKE && nudgeToldFor == (s.startedAt to s.index) &&
        s.index + 1 < s.trip.rides.size && !ringPending(Iso.now())

    /** "awake": the alarm rang and was stopped, or a quiet leg (never while it rings); else "other". */
    private fun nudgeState(s: RideState): String = if (s.phase == Phase.AWAKE) NextLegNudge.AWAKE else NextLegNudge.OTHER

    /**
     * (Improve wave 1, A3, iOS `nudgeStep`) At a plainly German change stop, awake after the alarm, with no fix better than
     * 100 m for 2 minutes and 2 minutes past the later of the leg's arrival (the one its backup uses) and the next ride's
     * departure, nothing has started the next leg (the U-Bahn to the U-Bahn): one notification with "Start next leg"
     * (`ACTION_NEXT_LEG`), the normal sound on the ride's news channel, never while a by-time ring of the leg is to come.
     * It reads only; the action does what ending the leg does. Dutch and Belgian changes: as before.
     */
    private fun nextLegNudgeLook(now: Double) {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        val next = s.trip.rides.getOrNull(s.index + 1) ?: return
        val german = leg.to?.let { nl.haltewekker.core.Country.german("", it.lat, it.lon) } == true
        if (!german) return
        val state = nudgeState(s)
        val nextDep = RideTick.liveDeparture(TravelHost.frame.value.change?.ride,
            TravelSnapshot.rideKey(next.tripId, next.scheduledDeparture, next.fromId), next.departure)
        val since = NextLegNudge.since(state, s.shownArrival, null, nextDep)
        val told = nudgeToldFor == (s.startedAt to s.index)
        if (!NextLegNudge.due(german, true, state, since, nudgeFixAt, now, told, ringPending(now))) return
        nudgeToldFor = s.startedAt to s.index
        val w = NextLegNudge.words(next.line)
        FieldLog.ride("next leg · no GPS at the change ${Math.round(now - (since ?: now))} s after it should have left: asked to start leg ${s.index + 2} of ${s.trip.rides.size}")
        Notifications.nextLeg(this, w.title, w.body, w.action, s.index, s.startedAt)
        notifyRide(force = true)                            // (review) its "Start next leg" on the ride's own notification too
    }

    /**
     * (Improve wave 1, A3) "Start next leg" on that notification: only for the leg and trip it was posted for, still
     * awake, with a next leg and no by-time ring of the leg to come (`NextLegNudge.acts`); then exactly what ending the
     * leg does (`legDone`, as Stop alarm does with "Ring at my stop" off). A stale tap does nothing.
     */
    private fun nextLegFromNotice(nudgeLeg: Int, nudgeTrip: Double) {
        Notifications.cancelNextLeg(this)
        val s = RideStore.state.value ?: return
        val now = Iso.now()
        val hasNext = s.index + 1 < s.trip.rides.size
        if (!NextLegNudge.acts(nudgeLeg, nudgeTrip, s.index, s.startedAt, nudgeState(s), hasNext, ringPending(now))) {
            FieldLog.ride("next leg · Start next leg from the notification: not now (another leg, not waiting, or a ring still to come)")
            return
        }
        FieldLog.ride("next leg · started from the notification: leg ${s.index + 2} of ${s.trip.rides.size}")
        legDone(NextLegNudge.WHY)
    }

    // MARK: the backup alarm by time

    private fun backupIntent(): PendingIntent = PendingIntent.getBroadcast(this, 20,
        Intent(this, AlarmReceiver::class.java).setAction(ACTION_BACKUP), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private fun scheduleBackup() {
        val s = RideStore.state.value ?: return
        val leg = s.leg ?: return
        // (Berlin, 0.24.0) asleep, as before; or a quiet leg to a stop in Germany (`QuietRing`)
        if (!QuietRing.armed(s.phase, s.quietLeg, leg.to?.let { nl.haltewekker.core.Country.german("", it.lat, it.lon) } == true)) return
        val now = Iso.now()
        val on = app.store.settings.value.backupAlarm
        // (0.10.25, iOS 0.43.4) before the arrival as before; that time gone already (a late start, a leg near its end),
        // 3 minutes after the arrival (`RingRule.backupAt`), so a leg with a wake-up always has one
        // (0.21.23, iOS 0.54.21) by the time reconciled with the distance left (`shownArrival`): never sooner than the
        // prediction (8 December iOS's rang by a stale 10:09 with the bus still 2.9 km out)
        val arr = s.shownArrival
        // (Improve wave 1, A2, iOS `RingRule.beforeStop(armed:)`) a before-arrival time armed on this leg stays in its last
        // 30 s (a live-time refresh there moved it to 3 minutes after the arrival): `QuietRing.backupAt` in two parts, the
        // source kept with the time. A stop that comes sooner rings sooner, never later.
        // (review) Kept only for the ride it was armed for (`QuietRing.rideKey`): a faster ride taken at a change that
        // arrives soon gets its own time, never "now" on the platform from the last ride's arming
        val p = QuietRing.pick(backupBeforeFor, QuietRing.rideKey(s.startedAt, s.index, leg.tripId), arr, leg.isTrain, s.wakeMetres,
            s.legStart, now, on, s.quietLeg)
        val at = p.at
        if (at == null) { cancelBackup(); return }
        // (review) the same time (within 30 s) stays set; the ride it is armed for follows this pick all the same
        if (backupScheduledFor?.let { abs(it - at) < 30 } == true) { backupBeforeFor = p.armedFor; return }
        backupScheduledFor = at
        backupBeforeFor = p.armedFor
        val am = getSystemService(AlarmManager::class.java)
        val ms = (at * 1000).toLong()
        try {
            if (Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, backupIntent())
            else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, backupIntent())
        } catch (_: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, backupIntent())
        }
    }

    private fun cancelBackup() {
        backupScheduledFor = null
        backupBeforeFor = null
        getSystemService(AlarmManager::class.java).cancel(backupIntent())
    }

    // MARK: auto-start: the look after leaving a home stop or School (iOS TripManager.leftRegion)

    /** (0.23.2, power P3 2.3) The look after leaving: on foot long enough for network location (`RegionSlim`). */
    @Volatile private var regionSlim = nl.haltewekker.auto.RegionSlim.State()

    private fun startLook(region: String) {
        if (lookJob?.isActive == true) {
            // (0.23.2, power P3 2.3, review fix) a new region exit while the look runs on its slow tier (you left a home
            // stop's circle, maybe on a bus): the best again at once, and the look's extra looks
            if (regionSlim.slim) {
                regionSlim = nl.haltewekker.auto.RegionSlim.wake(regionSlim)
                FieldLog.ride(nl.haltewekker.auto.RegionSlim.line(false) + " (left another place)")
                if (!watch.watching) requestLocation(3_000)
            }
            return
        }
        lookRegion = region; lookFrom = Iso.now()
        autoLook.reset()
        regionWays = emptyMap(); regionWaysAt = null; lastRegion = null; gateToldAt = null
        // (0.23.0, power P1 M2) the look's cost in the battery and data log, from here until it ends (or a ride starts)
        nl.haltewekker.logs.BatteryLogStore.watchStart(nl.haltewekker.logs.PowerReport.AUTO_LOOK)
        regionSlim = nl.haltewekker.auto.RegionSlim.State()
        QuietNow.looking = true             // (0.23.2, P3 2.7) Battery Saver quiets no extra while it runs
        requestLocation(3_000)
        // (0.23.2, P3 2.3) the step detector for the look too, when on (cheap): walking is on foot at once
        if (app.store.settings.value.motion) nl.haltewekker.motion.StepMotion.start(this)
        lookJob = scope.launch {
            var done = 0
            while (done < nl.haltewekker.auto.RegionSlim.looks(regionSlim)) {
                done++
                delay((AutoRules.LOOK_EVERY * 1000).toLong())
                if (RideStore.state.value != null) return@launch                   // a ride started meanwhile
                val now = Iso.now()
                val mine = fixes.toList()
                val real = app.store.settings.value.realPositions
                // (0.23.1, power P2 miss-L1) no search while your good fixes say you stand or walk slowly (nothing found then)
                val step = if (app.store.settings.value.motion) nl.haltewekker.motion.StepMotion.now(now) else null
                val moving = nl.haltewekker.motion.MotionRules.movingLikeVehicle(OnBoardRules.movingByTrack(mine, now),
                    step, mine.lastOrNull()?.speed?.takeIf { it >= 0 })
                val f = if (!RideThrift.looks(moving, mine.size, mine, now)) null
                    else withContext(Dispatchers.Default) { try { autoLook.look(mine, null, now, real) } catch (_: Exception) { null } }
                if (RideStore.state.value != null) return@launch
                // (0.23.2, power P3 2.3, and-gps-L7) on foot three looks in a row with nothing found: the GPS every 10 s for
                // the rest of the look while each look still says on foot (`RegionSlim`); the best again at once on a fast
                // fix, a bus's speed, moving like one, a find, or a look that can't tell (review fix). A watch before a trip
                // owns the GPS while it runs: never slow then (not known)
                val was = regionSlim.slim
                val afoot = if (watch.watching) null else nl.haltewekker.auto.RegionSlim.afoot(mine, now, step != null)
                regionSlim = nl.haltewekker.auto.RegionSlim.step(regionSlim, afoot, VehicleSpeed.suspect(mine, now), moving, f != null,
                    fast = nl.haltewekker.auto.RegionSlim.fast(mine, now))
                if (regionSlim.slim != was) {
                    FieldLog.ride(nl.haltewekker.auto.RegionSlim.line(regionSlim.slim))
                    if (!watch.watching) requestLocation(if (regionSlim.slim) nl.haltewekker.auto.RegionSlim.GPS_MS else 3_000L)
                }
                // (travel S2a, SPEC 4.6) the region's rule (the same best in two looks in a row, `AutoRules.mayStart`) is
                // the start gate's `ready` for its own pick (`pick`, the find); the trip starts only on its `startRide`
                // (`runRegion`)
                val ready = f != null && AutoRules.mayStart(f.tripId, idle = true, running = null, blocked = AutoStart.blocked(this@RideService).keys)
                var look = regionLook(f, mine, now).copy(ready = ready, pick = f?.tripId)
                // (S2a fix) rows run as a tie: whether each gets you off where the find does, from the plan the start
                // itself asks (`autoStartDoor`), so two that do start by rule 5.2 and only two that don't are asked loudly
                val rows = nl.haltewekker.travelcore.Start.tied(look)
                if (rows.size >= 2 && rows.any { it.callsAtTarget == nl.haltewekker.travelcore.Calls.UNKNOWN }) {
                    val ways = regionWays(region, rows.map { it.key })
                    if (RideStore.state.value != null) return@launch
                    look = look.copy(candidates = StartLook.regionRows(look.candidates, f?.tripId, ways.second, ways.first))
                }
                lastRegion = region to f
                if (runRegion(TravelHost.send(nl.haltewekker.travelcore.Event.Look(look)), region, f)) return@launch
            }
            lastRegion = null
            Notifications.cancelGateAsk(this@RideService)
            if (RideStore.state.value == null) stopRide()                          // nothing found: back to watching cheaply
        }
        lookJob?.invokeOnCompletion { regionSlim = nl.haltewekker.auto.RegionSlim.State(); QuietNow.looking = false; nl.haltewekker.logs.BatteryLogStore.watchEnd(nl.haltewekker.logs.PowerReport.AUTO_LOOK) }
    }

    /**
     * (travel S2b, SPEC 4.6) An in-ride look for the start gate (`place: detect` for this leg's vehicle, `nextLeg` for the
     * next leg's planned ride; iOS `.look(place:)`), and what its start needs (`runRide`): the leg it looked on, the
     * planned ride it is for, its candidates and the host's own pick (null: the host's rule found none, not `ready`),
     * the find and its judgement, why (for the log), your fixes and whether you move like a vehicle.
     */
    private class RideLook(
        val index: Int, val next: Boolean, val planned: nl.haltewekker.data.Ride, val cands: List<nl.haltewekker.travelcore.LookIn.Candidate>,
        val pick: String?, val f: OnBoardLook.Found?, val judged: List<nl.haltewekker.match.Judgement>, val why: String,
        val mine: List<Fix>, val moving: Boolean, val lines: Map<String, String> = emptyMap(),
    )

    /** (travel S2b) A find and the ones it can't tell from it, each on its own evidence from the look's judgement
     *  (S2b review: an NS train's position, `noOwnAge`, has no age of its own: never E3). */
    private fun findCands(f: OnBoardLook.Found, judged: List<nl.haltewekker.match.Judgement>, noOwnAge: Set<String>): List<nl.haltewekker.travelcore.LookIn.Candidate> {
        val cs = ArrayList<nl.haltewekker.travelcore.LookIn.Candidate>()
        for (id in listOf(f.tripId) + f.others.map { it.tripId }) {
            val j = judged.firstOrNull { it.id == id && it.cost != null }
            if (j != null) cs.add(StartLook.judged(j, id in noOwnAge)) else if (id == f.tripId) cs.add(StartLook.found(f))
        }
        return cs
    }

    /**
     * (travel S2b) The gate's look of `c`: the planned ride's candidate `planned`, its timetable window, how you move.
     * (S2b review) Each row with whether its own calls take you to the leg's stop, from the trip answers already kept (the
     * chooser's, the look's: no new ask; iOS `rideLook`/`rideCalls`), so a tie of rows that all call there starts the
     * first at the 3rd look (rule 5.2); in a `nextLeg` look the planned ride's row comes first (`StartLook.nextLegRows`).
     */
    private fun rideLook(c: RideLook, now: Double): nl.haltewekker.travelcore.LookIn {
        val moving = WaitStart.moving(WaitStart.since(c.mine, rideEndedAt), now)
        val here = c.mine.lastOrNull()?.p
        var cs = c.cands.map { it.copy(planned = it.key == c.planned.tripId) }
        cs = StartLook.withCalls(cs, c.pick) { k -> StartLook.callsAt(keptCalls(k), c.planned.to, here, now) }
        if (c.next) cs = StartLook.nextLegRows(cs, c.planned.tripId)
        return nl.haltewekker.travelcore.LookIn(t = now, tz = TravelHost.tz(now), place = if (c.next) "nextLeg" else "detect",
            movingMps = moving.speed, movingS = moving.seconds, roughAcc = StartLook.roughAcc(c.mine.lastOrNull()?.accuracy),
            ready = c.pick != null, pick = c.pick, justEnded = StartLook.ended(WaitStart.ended(endedRides, now)),
            timetableAllowed = TimetableStart.allowed(now, c.planned.departure), target = c.planned.toStop.ifBlank { null },
            candidates = cs)
    }

    /** (travel S2b review) A trip's calls from the answer already kept for it (`Transit.tripKept`): never a new ask. */
    private fun keptCalls(tripId: String): List<nl.haltewekker.match.TrainRules.Call> =
        Transit.tripKept(tripId)?.first?.stops?.map { nl.haltewekker.match.TrainRules.Call(it.point, it.arrival ?: it.departure, it.name) } ?: emptyList()

    /**
     * (travel S2b, SPEC 3.7/4.6) An in-ride look's effects: on the gate's start this leg's vehicle is set (`detect`), or
     * the next leg starts on its planned ride (`nextLeg`, rule 10's start without a vehicle key being that ride); the
     * host's answer goes back (`startResult`). One `startRide` per decision: a start the gate already made for that key
     * (a pick by hand, a start let go since) holds in the frame's start, and counts for a ride that has none yet. An
     * equal fit asked (`ask`) keeps the chooser looking (D1); nothing else starts. True: started.
     */
    private fun runRide(fx: List<nl.haltewekker.travelcore.Effect>, c: RideLook): Boolean {
        val s = RideStore.state.value ?: return false
        if (s.index != c.index || s.finished) return false
        val keys = fx.filterIsInstance<nl.haltewekker.travelcore.Effect.StartRide>().map { it.vehicleKey.ifEmpty { c.planned.tripId } }
        val place = if (c.next) "nextLeg" else "detect"
        val held = TravelHost.frame.value.start?.takeIf { it.place == place && it.decision == nl.haltewekker.travelcore.StartFrame.Decision.START }?.key
        val key = keys.firstOrNull() ?: held?.takeIf { k -> c.cands.any { it.key == k } }
        if (key == null) {
            val f = c.f
            if (!c.next && f != null && !choice.active && fx.any { it is nl.haltewekker.travelcore.Effect.Ask })
                beginChoosing(listOf(RideChoice.Cand(f.tripId, f.line, f.isTrain)) + f.others)
            return false
        }
        val why: String? = if (c.next) {
            if (key != c.planned.tripId) "not the next leg's planned ride"
            else {
                val ownGps = c.judged.any { it.id == key && nl.haltewekker.match.ChooseGPS.passedByGPS(it) } || c.f?.let { it.tripId == key && it.byGPS } == true
                val line = c.lines[key] ?: c.f?.takeIf { it.tripId == key }?.line ?: c.judged.firstOrNull { it.id == key }?.line?.takeIf { it.isNotBlank() } ?: c.planned.line
                boardedPlannedNext(key, line, c.planned.isTrain, c.why, ownGps) // TC: look S2b
                if (RideStore.state.value?.index == c.index + 1) null else "this leg goes on"
            }
        } else if (s.vehicleTripId != null || s.phase != Phase.SLEEPING) "a vehicle already"
        else {
            val on = c.f?.let { StartLook.foundFor(it, key, c.judged) }
            if (on == null) "not in the look" else { detected(on, c); null }
        }
        if (key in keys) TravelHost.send(nl.haltewekker.travelcore.Event.StartResult(nl.haltewekker.travelcore.StartResultIn(Iso.now(), key, why)))
        return why == null
    }

    /** (travel S2b) The gate started `f` on this leg (a detect look): the vehicle, its log, where you got on, the chooser. */
    private fun detected(f: OnBoardLook.Found, c: RideLook) {
        val leg = RideStore.state.value?.leg ?: return
        RideStore.update(this) {
            // (travel S1c) the vehicle through its one write (`setVehicle`), with its own kind
            setVehicle(it, f.tripId, f.line, f.isTrain, if (f.byGPS || c.moving) VehicleSource.BY_GPS else VehicleSource.BY_TIMES)
                .copy(vehicleOwnGps = f.tripId.takeIf { f.byGPS })      // (travel S1u) confirmed only by its own GPS
        }
        FieldLog.match(FieldFormat.detect(c.mine.size, "${f.line}·${f.tripId.takeLast(4)}", f.byGPS, f.tripId == leg.tripId))
        RideStore.state.value?.let { cur -> noteBoarding(cur, f.tripId, c.mine) }
        // (0.10.3, iOS 0.42.4) got on a stop or two before the planned one: the leg starts there
        scope.launch { try { boardedHere(f.tripId, f.line, f.isTrain) } catch (_: Exception) {} }
        // (A7) others that fit about as well: keep choosing between them (iOS `beginChoosing`)
        val all = c.f?.let { listOf(RideChoice.Cand(it.tripId, it.line, it.isTrain)) + it.others } ?: emptyList()
        if (all.size > 1) beginChoosing(listOf(RideChoice.Cand(f.tripId, f.line, f.isTrain)) + all.filter { it.tripId != f.tripId })
        else scope.launch { afterFound(f.tripId, split = false) }
    }

    /**
     * (travel S2a, SPEC 4.6) A region look for the start gate (`place: region`, iOS `regionLook`): the one it found and
     * the ones it can't tell from it, each on its own evidence from this look's judgement; none when it found none (the
     * gate's run of looks ends). The rides just ended, how you move. Not `ready` yet (the region's rule sets it, with
     * its `pick`).
     */
    private fun regionLook(f: OnBoardLook.Found?, mine: List<Fix>, now: Double): nl.haltewekker.travelcore.LookIn {
        val cs = ArrayList<nl.haltewekker.travelcore.LookIn.Candidate>()
        if (f != null) {
            val js = autoLook.lastJudged
            for (id in listOf(f.tripId) + f.others.map { it.tripId }) {
                val j = js.firstOrNull { it.id == id && it.cost != null }
                if (j != null) cs.add(StartLook.judged(j, id in autoLook.lastNoOwnAge))
                else if (id == f.tripId) cs.add(StartLook.found(f))
            }
        }
        val moving = WaitStart.moving(WaitStart.since(mine, rideEndedAt), now)
        return nl.haltewekker.travelcore.LookIn(t = now, tz = TravelHost.tz(now), place = "region", movingMps = moving.speed,
            movingS = moving.seconds, roughAcc = StartLook.roughAcc(mine.lastOrNull()?.accuracy), ready = false,
            justEnded = StartLook.ended(WaitStart.ended(endedRides, now)), candidates = cs)
    }

    /**
     * (travel S2a, SPEC 3.7, A.3) The gate's effects for a region look (iOS `regionStart`): its `startRide` starts the
     * trip to the other place on that one (`autoStartDoor`) and its result goes back to the gate; a loud ask tells you,
     * at most once a minute. True: started. One of the effect runners (`TravelHost.EFFECT_RUNNERS`).
     */
    private suspend fun runRegion(fx: List<nl.haltewekker.travelcore.Effect>, region: String, f: OnBoardLook.Found?): Boolean {
        val lines = HashMap<String, String>()
        val trains = HashMap<String, Boolean>()
        f?.let { lines[it.tripId] = it.line; trains[it.tripId] = it.isTrain; for (o in it.others) { lines[o.tripId] = o.line; trains[o.tripId] = o.isTrain } }
        for (e in fx) {
            if (e is nl.haltewekker.travelcore.Effect.Ask && e.ask.loud) tellGateAsk(e.ask, lines, trains)
            if (e !is nl.haltewekker.travelcore.Effect.StartRide || RideStore.state.value != null) continue
            val on = f?.let { StartLook.foundFor(it, e.vehicleKey, autoLook.lastJudged) }
            val ok = on != null && autoStartDoor(region, on) // TC: look S2a
            TravelHost.send(nl.haltewekker.travelcore.Event.StartResult(nl.haltewekker.travelcore.StartResultIn(Iso.now(), e.vehicleKey,
                if (ok) null else "not on a way of yours from here")))
            if (ok) { Notifications.cancelGateAsk(this); return true }
        }
        return false
    }

    /** (S2a fix) The region look's last look: its region and find, for a pick on the loud ask (`gatePick`). */
    private var lastRegion: Pair<String, OnBoardLook.Found?>? = null
    /** (S2a fix) Where each asked row's way to the other place gets you off (null: no way on it), this region look's. */
    private var regionWays: Map<String, StartLook.Alight?> = emptyMap()
    private var regionWaysAt: Double? = null

    /**
     * (S2a fix, SPEC 4.6 callsAtTarget) The other place's name and where the ways to it on `keys` get you off: the plan
     * `autoStartDoor` asks (the same question, so the planner's 45 s memo answers its start), at most once a minute and
     * only for rows not had yet in this region look; a row the plan has no way on is null. A plan that failed leaves them
     * unknown.
     */
    private suspend fun regionWays(region: String, keys: List<String>): Pair<String, Map<String, StartLook.Alight?>> {
        val prof = app.store.profile.value
        val role = AutoRules.role(region) ?: return "" to regionWays
        val dest = (if (role == AutoRules.Role.HOME) prof.school else prof.home) ?: return "" to regionWays
        val destName = if (role == AutoRules.Role.HOME) dest.name.ifBlank { "School" } else "Home"
        val now = Iso.now()
        val missing = keys.filter { it !in regionWays }
        if (missing.isEmpty() || regionWaysAt?.let { now - it in 0.0..60.0 } == true) return destName to regionWays
        regionWaysAt = now
        val spec = Regions.current(this).firstOrNull { it.id == region }
        val here = fixes.lastOrNull()?.p
        val tries = listOfNotNull(spec?.let { "${it.lat},${it.lon}" to lookFrom - 15 * 60 }, here?.let { "${it.lat},${it.lon}" to now - 5 * 60 })
        val trips = tries.flatMap { (from, at) -> try { Transit.plan(from, dest.planId, at, count = 6, detailed = false) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { emptyList() } }
            .filter { it.end >= now }
        if (trips.isEmpty()) return destName to regionWays
        val m = HashMap(regionWays)
        for (k in missing) m[k] = trips.firstNotNullOfOrNull { t -> t.rides.firstOrNull { it.tripId == k } }?.let { StartLook.Alight(it.toStop, it.toLat, it.toLon) }
        regionWays = m
        return destName to m
    }

    /**
     * (S2a fix) A row of the loud "Which one?" picked on its notification: the gate's `user pick` (only a row of the ask
     * it holds), its `startRide` run where the look came from (the watching's `runGate`, the region's `runRegion`).
     */
    private suspend fun gatePick(key: String) {
        Notifications.cancelGateAsk(this)
        if (RideStore.state.value != null) return
        if (key !in (TravelHost.frame.value.start?.ask?.rows ?: emptyList())) return
        val pick = nl.haltewekker.travelcore.Event.User(nl.haltewekker.travelcore.UserIn(Iso.now(), pick = key))
        val g = lastGate
        val reg = lastRegion
        gatePicked = key                                    // (S7 fix, match-5) a trip it starts on your pick is yours
        try {
            if (watch.watching && g != null) runGate(TravelHost.send(pick), GateLook(g.seen, g.r, fixes.toList(), g.how))
            else if (lookJob?.isActive == true && reg != null) runRegion(TravelHost.send(pick), reg.first, reg.second)
        } finally { gatePicked = null }
    }

    /** Off the corridor (iOS `autoStartDoor`): the trip to the other place that rides this bus or train, started. */
    private suspend fun autoStartDoor(region: String, f: OnBoardLook.Found): Boolean {
        val prof = app.store.profile.value
        val role = AutoRules.role(region) ?: return false
        val dest = (if (role == AutoRules.Role.HOME) prof.school else prof.home) ?: return false
        val destName = if (role == AutoRules.Role.HOME) dest.name.ifBlank { "School" } else "Home"
        val spec = Regions.current(this).firstOrNull { it.id == region }
        val here = fixes.lastOrNull()?.p
        val tries = listOfNotNull(spec?.let { "${it.lat},${it.lon}" to lookFrom - 15 * 60 }, here?.let { "${it.lat},${it.lon}" to Iso.now() - 5 * 60 })
        val now = Iso.now()
        for ((from, at) in tries) {
            for (t in Transit.plan(from, dest.planId, at, count = 6, detailed = false)) {
                val i = t.rides.indexOfFirst { it.tripId == f.tripId }
                if (i < 0 || t.end < now) continue
                val trip = if (i == 0) t else DoorTrip(t.rides.drop(i), t.rides[i].departure, t.end)
                if (RideStore.state.value != null) return true
                RideStore.set(this, setVehicle(newState(this, trip, destName, 0), f.tripId, f.line, f.isTrain, VehicleSource.BY_GPS)
                    .copy(auto = true, vehicleOwnGps = f.tripId.takeIf { f.byGPS }))
                // (S7 fix, match-5) no plan of yours here: your take of its stops only, unless it started on your pick
                if (f.tripId == gatePicked) RideStore.state.value?.let { yoursAt = it.startedAt }
                ResumeStore.set(this, null)
                logStart("auto (station left)")
                lookJob = null
                intervalMs = 0
                begin()
                val leg = trip.first
                Notifications.news(this, "autostart", "Trip started by itself",
                    "${if (leg.isTrain) leg.line else "Bus ${leg.line}"} to ${leg.toStop}, on your way to ${if (destName == "Home") "home" else destName}. " +
                        "It rings ${WakeRules.distanceText(RideStore.state.value?.wakeMetres ?: 2000.0)} before your stop.")
                return true
            }
        }
        return false
    }

    // MARK: (0.10.3, iOS 0.42.4) Fastest trip's watching: getting on wherever you get on (`WaitStart`, `WaitWatch`)

    /** Fastest trip watches `WaitStore.request`: GPS on, a look every 6 s, whatever is on screen and with the phone locked. */
    private fun startWatch() {
        val r = WaitStore.request.value
        if (r == null) {
            if (!watch.watching) { WaitStore.ended(); if (lookJob?.isActive != true) stopRide() }
            return
        }
        // (travel S1a) the same destination: it watches it already. A changed request for it (Take next) needs no new
        // begin: the travel core's anchor comes from the request's ways, read again on every look (`watchCore`)
        if (watch.watching && watchDest == r.destId) return
        lookJob?.cancel(); lookJob = null                                       // the watching looks for it instead
        val (st, line) = WaitWatch.begin(watch, Iso.now(), nl.haltewekker.friends.FriendChats.foreground)
        watch = st; watchDest = r.destId
        watchRough = false; roughHold = GoGPS.Hold(); roughLogged = false; untrustLogged = false
        calmSince = Iso.now()               // (0.23.2, P3 2.2) `WatchEnd`'s calm counts from the watch's start
        waitLook.reset()
        gateToldAt = null; heldLogged = null
        FieldLog.ride(line)
        nl.haltewekker.logs.BatteryLogStore.watchStart(nl.haltewekker.logs.PowerReport.BEFORE_TRIP)    // (0.23.0, power P1 M2) its cost
        watchOff(Iso.now())                                                     // (travel S1a) the core's watch starts again too
        WaitStore._watching.value = true
        requestLocation(3_000)
        if (app.store.settings.value.motion) nl.haltewekker.motion.StepMotion.start(this)
        if (watchJob?.isActive != true) watchJob = scope.launch {
            delay((WaitWatch.EVERY * 1000).toLong())
            while (isActive && watch.watching) {
                val wait = try { watchLook() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { WaitWatch.EVERY }
                if (!watch.watching) break
                delay((wait * 1000).toLong())
            }
        }
    }

    /** (0.23.1, power P2) The watch's GPS is rough now (`GoGPS`): for its field log line and the looks' pace. */
    private var watchRough = false
    /** (0.23.2, power P3 2.2) Since when nothing moved like a bus or train and no vehicle moved with you (`WatchEnd`). */
    private var calmSince = 0.0
    /** (second review) The best GPS held after rough ended untrusted (`GoGPS.Hold`), and its field log note once a watch. */
    private var roughHold = GoGPS.Hold()
    private var untrustLogged = false
    /** (second review) The watch's rough tier hears the network provider (`GoGPS.trusted`), for the look's wait too. */
    private var roughByNetwork = true
    private var roughLoggedAt = 0.0
    private var roughLogged = false
    private var standState = StandingWith.State()
    /** (travel S2a) When the start gate's loud ask last told you (at most once a minute, SPEC 4.6 rule 5.3). */
    private var gateToldAt: Double? = null
    private var standFetched: Double? = null
    private var standBuses: Map<String, nl.haltewekker.live.GPSFix> = emptyMap()
    private var standTrains: Map<Int, nl.haltewekker.live.GPSFix> = emptyMap()

    /**
     * One look while you stand (or just moved off): the ways leaving soon by their own GPS. A way to start now, with the
     * age of the fix it left with you by ((travel S2a) null for an NS train's position, stamped when fetched: live-14),
     * else null.
     */
    private suspend fun standLook(r: WaitWatch.Request, mine: List<Fix>, now: Double, moving: Boolean): Pair<nl.haltewekker.data.DoorTrip, Double?>? {
        if (!app.store.settings.value.realPositions) return null
        val me = mine.lastOrNull() ?: return null
        val soon = r.ways.filter { kotlin.math.abs(it.first.departure - now) <= StandingWith.FETCH_AHEAD && it.first.fromId != "onboard" }
        if (soon.isEmpty()) return null
        // (Berlin, 0.24.0) every way leaving soon in Germany, and you there: in neither feed, so no download
        val skip = LiveNeed.skipFeeds(me.p, soon.map { LiveNeed.Asked(it.first.tripId, LiveNeed.stops(it.first)) })
        if (!skip && StandingWith.fetchDue(soon.map { it.first.departure }, now, standFetched)) {
            standFetched = now
            standBuses = try { nl.haltewekker.live.LiveFeeds.busFixes() } catch (_: Exception) { standBuses }
            if (soon.any { it.first.isTrain }) standTrains = try { nl.haltewekker.live.LiveFeeds.trainFixes() } catch (_: Exception) { standTrains }
        }
        var pick: Pair<nl.haltewekker.data.DoorTrip, nl.haltewekker.live.GPSFix>? = null
        for (t in soon) {
            val f = nl.haltewekker.live.RealPositions.usable(standBuses, t.first.tripId, now, nl.haltewekker.live.RealPositions.MATCH_FRESH)
                ?: nl.haltewekker.live.RealPositions.trainNumber(t.first.num)?.let { n -> standTrains[n]?.let { nl.haltewekker.live.RealPositions.usable(it, t.first.tripId, now, nl.haltewekker.live.RealPositions.MATCH_FRESH, LiveNeed.stops(t.first)) } }
                ?: continue
            if (t.first.tripId == standState.id) { pick = t to f; break }
            val p = pick
            if (p == null || Geo.metres(f.point, me.p) < Geo.metres(p.second.point, me.p)) pick = t to f
        }
        val p = pick ?: run { WaitStore._standing.value = null; return null }
        val t = p.first; val f = t.first
        val stop = if (f.fromLat != null && f.fromLon != null) GeoPoint(f.fromLat, f.fromLon) else null
        val (st, call) = StandingWith.step(standState.copy(declined = WaitStore.declined), StandingWith.Ride(f.tripId, f.line, f.departure, stop),
            StandingWith.Look(now, me.p, p.second.point, p.second.at, moving))
        standState = st
        return when (call) {
            is StandingWith.Call.None -> { if (!moving) WaitStore._standing.value = null; null }
            is StandingWith.Call.Probably -> {
                if (WaitStore._standing.value?.id != t.id) {
                    WaitStore._standing.value = t
                    FieldLog.match("stand · probably on ${f.line} (${Geo.metres(p.second.point, me.p).toInt()} m)")
                }
                null
            }
            is StandingWith.Call.Start -> {
                FieldLog.match("stand · it left with you: start on ${f.line}"); WaitStore._standing.value = null
                val bus = nl.haltewekker.live.RealPositions.usable(standBuses, f.tripId, now, nl.haltewekker.live.RealPositions.MATCH_FRESH) != null
                t to (if (bus) maxOf(0.0, now - p.second.at) else null)
            }
        }
    }

    private fun stopWatch(why: String) {
        standState = StandingWith.State(); standFetched = null
        val (st, line) = WaitWatch.end(watch, why)
        line?.let { FieldLog.ride(it) }
        nl.haltewekker.logs.BatteryLogStore.watchEnd(nl.haltewekker.logs.PowerReport.BEFORE_TRIP)
        val was = watchDest
        watch = st; watchDest = null
        watchRough = false; roughHold = GoGPS.Hold(); roughLogged = false; untrustLogged = false
        watchOff(Iso.now())                 // (travel S1a) the core's watch ends with it
        watchAsked.clear(); fedAsked.clear(); boardAsked.clear(); fedPacedAt = null
        lastGate = null
        Notifications.cancelGateAsk(this)
        watchJob?.cancel(); watchJob = null
        waitLook.reset()
        // closed from Fastest trip: nothing held; stopped by itself or from the notification: not again until it opens again
        WaitStore.ended(stopped = if (why == "closed") null else was)
        nl.haltewekker.ui.TripDockStore.watchEnded(this)        // (travel S6a) an ended watch is not watched again after a restart
        nl.haltewekker.ui.DockFeed.send(this, force = true)     // (travel S6a) the dock's look: no watching now (ended)
        intervalMs = 0                      // a ride that starts asks for its own GPS pace
    }

    // MARK: (travel S1a, SPEC 4.4) the watching's look for the travel core, and the watched way's live departure

    private val watchAsked = HashMap<String, Double>()      // way key → when its own trip was last asked
    private val fedAsked = HashMap<String, Double>()        // way key → when OVapi's trip updates were last asked
    private var fedPacedAt: Double? = null                  // (review fix) when the watch last asked the 2 MB file, any way
    private val boardAsked = HashMap<String, Double>()      // way key → when NS's board was last asked (travel S8b, dock-5)

    /** The look for the core (`WatchedRide.input`); the reason to stop when the core says the trip has gone, else null. */
    private fun watchCore(r: WaitWatch.Request, here: nl.haltewekker.travel.WatchedRide.Fix?, now: Double): String? {
        val w = nl.haltewekker.travel.WatchedRide.input(r.ways, WaitStore.live.value, here, now, TravelHost.tz(now), watching = watch.watching,
            idle = RideStore.state.value == null, movedMax = watch.movedMax)
        val effects = TravelHost.send(nl.haltewekker.travelcore.Event.Watch(w))
        return effects.filterIsInstance<nl.haltewekker.travelcore.Effect.StopWatching>().firstOrNull()?.why
    }

    /**
     * (0.23.2, power P3 2.2, and-gps-L2) The watch's end when you went elsewhere (`WatchEnd.away`): the watched way (all
     * left: the one that left last) left 20 minutes ago by the core's look just made, nothing holds it, you are more than
     * 400 m (beyond your fix's accuracy) from every stop of its ways, and calm 10 minutes. Null: it watches on.
     */
    private fun wentElsewhere(r: WaitWatch.Request, last: Fix?, now: Double): String? {
        val f = last ?: return null
        val w = TravelHost.frame.value.watch ?: return null
        val left = w.watching && w.verdict == nl.haltewekker.travel.DueLeft.Verdict.LEFT && w.hold == nl.haltewekker.travel.DockHold.Why.NONE
        val nearest = WaitWatch.targets(r).minOfOrNull { Geo.metres(f.p, it) }
        val calm = if (calmSince > 0) now - calmSince else null
        if (!WatchEnd.away(left, w.anchor?.let { now - it }, nearest, if (now - f.t <= 120) f.accuracy else -1.0, calm, null)) return null
        return WatchEnd.WHY
    }

    /** The watching ended or begins again: one look with it off, so the core's watch forgets its first and logged anchor. */
    private fun watchOff(now: Double) {
        TravelHost.send(nl.haltewekker.travelcore.Event.Watch(nl.haltewekker.travel.WatchedRide.input(emptyList(), emptyMap(), null, now,
            TravelHost.tz(now), watching = false, idle = false, movedMax = 0.0)))
    }

    /**
     * The docked way and the watched way (the first not left), each asked about while it's close, as the dock asked
     * while it was open (`DockFreshLoop`: its own trip once a minute from 20 minutes before it leaves; OVapi's trip
     * updates for a bus with no live time near its time). The answers go to `WaitStore.live`, which the dock and the
     * next looks read. Through the existing limiters; no new loop: this runs in the watching's own looks.
     */
    private fun freshen(r: WaitWatch.Request, here: nl.haltewekker.travel.WatchedRide.Fix?, now: Double) {
        val live = WaitStore.live.value
        WaitStore.keepLive(r.ways.map(nl.haltewekker.travel.WatchedRide::key).toSet())
        val ways = listOfNotNull(r.ways.firstOrNull(), nl.haltewekker.travel.WatchedRide.watched(r.ways, live, here, now))
            .distinctBy(nl.haltewekker.travel.WatchedRide::key)
        // (0.23.1, power P2 miss-L4, iOS ios-net-L1; review fix) the 2 MB file is one for the whole country, kept a minute:
        // its pace (`TripUpdatesPace`) is the feed's, from when the watch last asked it, by the soonest bus that asks
        // (as iOS `fetchIfDue(pace:)`), so two ways asking it never fetch it more often than one would. (second review,
        // iOS `FedRecheck`, D9) Every minute again whatever the screen while a kept OVapi time is 2 minutes off or past
        // (`TripUpdatesPace.recheck`): a kept OVapi time is the truth ("left" a minute after it), so it is asked again
        // before it can say "left" for a bus that keeps getting later. (Android: any kept OVapi time, as `DockFresh.live`
        // takes it, whatever its age: never less often than iOS.)
        val asking = ways.filter { w ->
            val f = w.first; val l = live[nl.haltewekker.travel.WatchedRide.key(w)]
            f.fromId != "onboard" && nl.haltewekker.travel.DockFreshLoop.fedDue(null, f.isTrain,
                l?.seen?.live ?: f.live, f.cancelled, f.scheduledDeparture, l?.fed, now)
        }
        // each asking way reads the feed about once a minute (`DockFreshLoop.fedDue`); the fetch itself is paced
        val fedWays = asking.filter { w -> fedAsked[nl.haltewekker.travel.WatchedRide.key(w)].let { it == null || now - it >= nl.haltewekker.live.TripUpdates.EVERY } }
        val fedNow = fedWays.isNotEmpty() && nl.haltewekker.live.TripUpdatesPace.dueFor(fedPacedAt, now, screenOn(),
            asking.map { w -> (live[nl.haltewekker.travel.WatchedRide.key(w)]?.fed ?: w.first.departure) - now },
            asking.mapNotNull { w -> live[nl.haltewekker.travel.WatchedRide.key(w)]?.fed?.let { it - now } })
        if (fedNow) fedPacedAt = now
        val fedAsk = ArrayList<Pair<String, nl.haltewekker.data.Ride>>()
        for (w in ways) {
            val f = w.first
            if (f.fromId == "onboard") continue
            val k = nl.haltewekker.travel.WatchedRide.key(w)
            val l = live[k]
            if (nl.haltewekker.travel.DockFreshLoop.due(watchAsked[k], l?.seen?.departure ?: f.departure, f.scheduledDeparture, now)) {
                watchAsked[k] = now
                scope.launch { try { askWay(w, k) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) {} }
            }
            // (0.23.1, power P2 miss-L4, iOS ios-net-L1) the 2 MB file every minute only with the screen on and the bus at
            // most 5 minutes off (OVapi's own time, else the timetable's); else every 3 minutes (`TripUpdatesPace`, paced
            // per feed above). The ride's own arrival ask (`TripUpdatesFeed.arrival`) is not paced by this. (second review,
            // as iOS) In between, the feed kept is read: a way that newly asks shows its "may be late" time at once.
            if (fedWays.any { nl.haltewekker.travel.WatchedRide.key(it) == k }) {
                fedAsked[k] = now
                fedAsk += k to f
            }
            // (travel S8b, dock-5) a train: NS's board from 30 min before it leaves, once a minute (`DockBoard`): its live
            // time with the board's own fetch time and its platform go to `WaitStore.live`, and the dock's look at once
            if (nl.haltewekker.travel.DockBoard.due(boardAsked[k], f.isTrain, l?.seen?.departure ?: f.departure, now)) {
                boardAsked[k] = now
                scope.launch {
                    try {
                        val code = nl.haltewekker.friends.NSCodes.get(this@RideService).railCode(f.fromId, f.fromStop, f.fromLat, f.fromLon)
                        if (code != null) nl.haltewekker.travel.DockBoard.ask(code, f.num, f.scheduledDeparture, Iso.now())?.let { h ->
                            WaitStore.heard(k) { it.copy(ns = h.board, nsPlatform = h.platform) }
                            nl.haltewekker.ui.DockFeed.send(this@RideService, force = true)
                        }
                    } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) {}
                }
            }
        }
        // (power P4 review fix, as iOS `departures`) the asking ways' trips go to the feed together: one fetch (one relay
        // ask for all their lines), each way's time as before
        if (fedAsk.isNotEmpty()) {
            val fetch = fedNow
            scope.launch {
                try {
                    val got = nl.haltewekker.live.TripUpdatesFeed.departures(fedAsk.map { it.second }, fetch)
                    var heard = false
                    fedAsk.forEachIndexed { i, (k, _) ->
                        // (travel S5, live-3) a kept feed's time only while it is live by its own age (`TripUpdatesKeep.live`)
                        got.getOrNull(i)?.takeIf { nl.haltewekker.live.TripUpdatesKeep.live(it.asOf, Iso.now()) }
                            ?.let { d -> WaitStore.heard(k) { it.copy(fed = d.at, fedAt = d.asOf) }; heard = true }
                    }
                    if (heard) nl.haltewekker.ui.DockFeed.send(this@RideService, force = true)
                } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) {}
            }
        }
    }

    /** (0.23.1, power P2) The screen is on (`PowerManager.isInteractive`); not known: on, as before. */
    private fun screenOn(): Boolean = try { getSystemService(android.os.PowerManager::class.java)?.isInteractive ?: true } catch (_: Exception) { true }

    /**
     * One ask about a way's own trip (`Transit.trip`, its limiter and cache): its time at your stop, live or not, cancelled
     * (`DockFeed.askTrip`, the same ask the core's `want` runs); (travel S6a) the dock's look with what it said, at once.
     */
    private suspend fun askWay(w: DoorTrip, k: String) {
        if (nl.haltewekker.ui.DockFeed.askTrip(w, k) != null) nl.haltewekker.ui.DockFeed.send(this, force = true)
    }

    private var lookLogged: Pair<String, Double>? = null

    /** A look's line in the field log (`WaitStart.logDue`). */
    private fun logLook(line: String, key: String, busy: Boolean, now: Double) {
        if (!WaitStart.logDue(key, lookLogged, busy, now)) return
        lookLogged = key to now
        FieldLog.match(line)
    }

    /** One look while it watches: the seconds to the next one. */
    private suspend fun watchLook(): Double {
        val now = Iso.now()
        TravelHost.send(nl.haltewekker.travelcore.Event.Clock(now, TravelHost.tz(now)))   // (travel S1a) the core's clock, from this loop (SPEC 3.5)
        val r = WaitStore.request.value ?: run { stopWatch("closed"); return 0.0 }
        if (r.destId != watchDest) { startWatch(); return WaitWatch.EVERY }   // another destination: watching again
        // (0.19.1) the docked trip's trains: one that NS says ends before your stop is told once (`TrainNoticeStore`)
        r.watched?.let { w -> scope.launch { try { TrainNoticeStore.look(this@RideService, w.rides) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) {} } }
        WaitStart.lookRuns(watch.watching, RideStore.state.value == null, demo = false)?.let { stopWatch(if (it == "a trip runs") "the trip started" else it); return 0.0 }
        val mine = fixes.toList()
        val last = mine.lastOrNull()
        if (last != null) watch = WaitWatch.moved(watch, last.p, last.accuracy)
        // (travel S1a, dock-6) the watched way's live departure, asked here (also with the phone locked), and the look
        // for the travel core, which alone says when the trip you waited for has gone
        val here = last?.takeIf { it.accuracy >= 0 && it.accuracy < 200 }?.let { nl.haltewekker.travel.WatchedRide.Fix(it.p, maxOf(0.0, it.speed)) }
        freshen(r, here, now)
        val gone = watchCore(r, here, now)
        (WaitWatch.autoStop(watch, last?.p, last?.accuracy ?: -1.0, r.dest, now) ?: gone ?: wentElsewhere(r, last, now))?.let { why ->
            stopWatch(why)
            if (why != "you're there") Notifications.news(this, "watch-off", "Stopped watching",
                (if (why.startsWith("after")) "After ${WaitWatch.MAX_HOURS.toInt()} hours" else if (why == WatchEnd.WHY) WatchEnd.NOTICE
                    else "The trip you were waiting for has gone and you stayed here") + " · open Fastest trip again when you need it")
            if (RideStore.state.value == null && lookJob?.isActive != true) stopRide()
            return 0.0
        }
        // (0.21.31, iOS 0.54.29) your moving counted from when the last ride ended, not the ride's before you ended it
        val sinceEnd = WaitStart.since(mine, rideEndedAt)
        val moving = WaitStart.moving(sinceEnd, now)
        // Android: no Play Services, so no "automotive"; the step detector's walking (when on) is "afoot"
        val hint = if (app.store.settings.value.motion) WaitStart.hint(nl.haltewekker.motion.StepMotion.now(now)) else WaitStart.Hint.NONE
        val fast = WaitStart.movingRule(moving, hint) == null
        if (fast) calmSince = now           // (0.23.2, P3 2.2) moving like a bus or train: not calm (`WatchEnd`)
        if (WaitStore.atVehicleSpeed.value != fast) WaitStore._atVehicleSpeed.value = fast
        // (travel S6a, SPEC 3.4) each watching look: the docked trip's look for the core (your fixes, its times, your speed)
        nl.haltewekker.ui.DockFeed.send(this, now, force = true)
        val planned = r.watched?.first
        // (0.10.26, iOS 0.43.5) keep looking with the screen off: 45 minutes with nothing found, it stops (one quiet notice)
        WaitStore.lookingOff.value?.let { since ->
            if (BackgroundLook.outcome(since, now, RideStore.state.value != null, false, watch.watching) == BackgroundLook.Outcome.TIMED_OUT) {
                WaitStore.stopLookingOff()
                stopWatch("nothing found in the background")
                Notifications.news(this, "watch-off", BackgroundLook.TIMEOUT, "Nothing moved with you in 45 minutes · open Haltewekker to look again")
                if (RideStore.state.value == null && lookJob?.isActive != true) stopRide()
                return 0.0
            }
        }
        // (0.10.26, iOS 0.43.5) standing at its stop next to the bus (`StandingWith`): asked Yes / No; once it leaves with
        // you, started at once
        // (travel S2a, SPEC 4.6) the stand rule's "it left with you" is a look at the start gate with that one alone, by
        // its own GPS (`ready`); it starts only on the gate's `startRide` (`runGate`). (S2a fix) While it holds, it is the
        // pass's only gate look: a second look with other rows would end the gate's run each pass, and liveness never come
        var standSent = false
        standLook(r, mine, now, WaitStart.movingRule(moving, hint) == null)?.let { (t, age) ->
            calmSince = now                 // (0.23.2, P3 2.2) a vehicle you stand with: not calm (`WatchEnd`)
            val id = t.first.tripId
            val seen0 = WaitLook.Seen(emptyList(), emptyList(), mapOf(id to t.first.line), mapOf(id to t.first.isTrain))
            val c = nl.haltewekker.travelcore.LookIn.Candidate(key = id, line = t.first.line, kind = if (t.first.isTrain) "train" else "bus",
                evidence = nl.haltewekker.travelcore.LookIn.Evidence.GPS, costS = 0.0, gpsAgeS = age, movesWithYou = true, onYourRoad = true,
                planned = planned?.tripId == id, docked = StartLook.dockedTrip(TravelHost.frame.value.watch) == id,
                callsAtTarget = nl.haltewekker.travelcore.Calls.YES, source = if (age == null) "ns" else "ovapi")
            val look = gateLook(listOf(c), true, id, r, last, moving, now)
            val g = GateLook(seen0, r, mine) { "standing with it, then moving with it" }
            lastGate = g
            if (runGate(TravelHost.send(nl.haltewekker.travelcore.Event.Look(look)), g) != null) return WaitWatch.EVERY
            standSent = true
        }
        if (!watch.watching || RideStore.state.value != null) return 0.0
        // (0.10.17, iOS 0.42.21) maybe on a bus or train (a fix's own speed, or rough fixes far apart): GPS every second,
        // so the next half minute decides; back to every 3 s when not
        val suspect = VehicleSpeed.suspect(mine, now)
        if (suspect && intervalMs != 1_000L) FieldLog.ride("gps · bus or train speed suspected: every second")
        // (0.23.1, power P2 and-gps-L1, iOS 0.20.7 `GoGPS`) standing, with more than 3 minutes (0.23.2, P3 2.1; P2: 12)
        // before you leave (the watched way's start): rough location; the best again the moment you move, walk (the step
        // detector), seem on a bus or train, or it's 3 minutes before you leave. No ride runs during a watch; a ride asks
        // its own GPS.
        // (review fix) when you leave by the watched way alone (`GoGPS.watchLeaveIn`, iOS `GoStore.best`), not the soonest
        // of all the request's ways (a way that left kept it from ever going rough); and (Android) standing only while the
        // network's fixes can show a move (`GoGPS.trusted`), never while moving like a bus or train (`fast`)
        // (second review) trusted only on a fix heard within 40 s on the network's rough tier (asked with no distance
        // filter, so a standing phone hears it every 20 s); rough that ended only because it wasn't trusted holds the best
        // GPS for 5 minutes, doubling each time in a watch (`GoGPS.step`): a few tries a watch where the network can't tell
        roughByNetwork = try { lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) } catch (_: Exception) { true }
        val trusted = GoGPS.trusted(last, heardAt?.let { now - it }, roughByNetwork)
        val step = GoGPS.step(watchRough, roughHold, GoGPS.watchLeaveIn(r.ways, WaitStore.live.value, here, now), GoGPS.standing(mine, now),
            suspect, walking = hint == WaitStart.Hint.AFOOT || hint == WaitStart.Hint.VEHICLE, fast = fast, trusted = trusted, now = now)
        val rough = step.rough
        watchRough = rough; roughHold = step.hold
        // the field log: the GPS as it is now when that changed, at most once a minute; the note that the network can't
        // tell you stand once a watch
        if (rough != roughLogged && now - roughLoggedAt >= 60) {
            roughLogged = rough; roughLoggedAt = now
            val note = !rough && step.untrusted && !untrustLogged
            if (note) untrustLogged = true
            FieldLog.ride(GoGPS.line(rough) + if (note) " (the network's fixes can't tell you stand)" else "")
        }
        requestLocation(if (suspect) 1_000L else if (rough) GoGPS.ROUGH_MS else 3_000L)
        val stretch = VehicleSpeed.stretch(sinceEnd, now, WaitStart.WINDOW)
        val kind = VehicleSpeed.kind(moving.speed, stretch.second)
        val trainLike = moving.speed >= VehicleSpeed.RAIL_SPEED || stretch.second >= VehicleSpeed.RAIL_SPEED
        // nothing moves with you while you stand: no request then (the call is "standing" whatever is around)
        var seen = if (moving.seconds > 0 || moving.speed >= 2)
            withContext(Dispatchers.Default) {
                waitLook.look(mine, planned, WaitWatch.targets(r), now, app.store.settings.value.realPositions, WaitStart.RULES.close,
                    goal = r.dest, kind = kind, trainLike = trainLike, fast = fast)
            }
        else WaitLook.Seen(emptyList(), emptyList(), emptyMap(), emptyMap())
        if (!watch.watching || RideStore.state.value != null) return 0.0
        // (0.21.31, iOS 0.54.29) not again on the one you just ended a ride on (`WaitStart.ended`)
        val ended = WaitStart.ended(endedRides, now)
        if (ended.isNotEmpty()) seen = seen.copy(cands = seen.cands.filter { it.id !in ended }, ranked = seen.ranked.filter { it.id !in ended })
        // (0.10.23, iOS 0.43.2) nothing fits while you move like a bus: the planned bus by its route alone (`BoardStart.onRoute`:
        // a late one without GPS of its own, its times far off, isn't listed near you)
        var route: BoardStart.Route? = null
        if (seen.cands.isEmpty() && fast && planned != null && !planned.isTrain && VehicleSpeed.fits(kind, false) &&
            (seen.plannedGpsAge ?: Double.MAX_VALUE) > WaitStart.GPS_FRESH) {
            route = withContext(Dispatchers.Default) { waitLook.route(planned, mine, now) }
            if (!watch.watching || RideStore.state.value != null) return 0.0
            if (route?.fits == true) {
                val c = WaitStart.Candidate(id = planned.tripId, label = FieldFormat.vehicle(planned.line, planned.tripId, false), line = planned.line,
                    cost = WaitStart.RULES.oneLook + WaitStart.RULES.close, reaches = true, planned = true, plannedLine = true, toward = true, byRoute = true)
                seen = seen.copy(cands = listOf(c), lines = seen.lines + (planned.tripId to planned.line), trains = seen.trains + (planned.tripId to false))
            }
        }
        var out = WaitStart.step(watch.wait, moving, hint, seen.cands, WaitStart.RULES)
        // (0.10.20, iOS 0.42.25) nothing to choose from while you move: why, per source
        val why = waitLook.why
        if (seen.cands.isEmpty() && fast && why != null) out = out.copy(line = out.line.replace("no candidates", why))
        // (0.10.23) and why the planned bus isn't one by its route
        route?.takeIf { seen.cands.isEmpty() && fast && !it.fits }?.let { out = out.copy(line = out.line + " · its route: " + it.why) }
        watch = watch.copy(wait = out.state)
        val busy = moving.seconds > 0 || seen.cands.isNotEmpty()
        // (0.23.2, P3 2.2) a bus or train's speed, moving like one, or a vehicle with you: not calm (`WatchEnd`)
        if (fast || suspect || seen.cands.isNotEmpty()) calmSince = now
        when (val call = out.call) {
            is WaitStart.Call.Start -> logLook(out.line, "start", true, now)
            is WaitStart.Call.WrongBus -> {
                logLook(out.line, "wrong bus", true, now)
                tellWrongBus(call.id, seen, r)
            }
            // (0.21.3) standing: what GPS it had (3 December's 158: "standing" a whole ride long?), once a minute
            is WaitStart.Call.Hold -> logLook(if (!busy) out.line + " · " + WatchTrace.gpsWords(mine, now) else out.line, call.why, busy, now)
        }
        if (!watch.watching || RideStore.state.value != null) return 0.0
        // (travel S2a, SPEC 4.6) the start gate decides: every candidate on its own evidence, `WaitStart`'s call as the
        // place's own rule (`ready`, for its own `pick`: the gate runs it with its best as one tie when they differ, S2a
        // fix); a start only on the gate's `startRide` (`runGate`), never by `WaitStart` alone
        if (!standSent) {
            val docked = StartLook.dockedTrip(TravelHost.frame.value.watch)
            val pick = (out.call as? WaitStart.Call.Start)?.id
            var look = gateLook(seen.cands.map { StartLook.candidate(it, seen, docked) }, pick != null, pick, r, last, moving, now)
            // (travel S2b, carried over from S2a; iOS `holdDocked`) the line 2 against the docked 370: while the dock holds
            // its ride and the gate's best is another line below E3, the docked ride is the look's pick (a row by its
            // timetable when the matcher left it out): asked, then the docked one at the 3rd look, never the other alone
            heldDocked(look, docked, r)?.let { (l, row) ->
                look = l
                if (row != null) seen = seen.copy(lines = seen.lines + (row.key to row.line), trains = seen.trains + (row.key to (row.kind == "train")))
            }
            val byRoute = seen.cands.firstOrNull { it.byRoute }?.id
            val routeHow = BoardStart.how(moving, route?.along ?: 0.0)
            val speedHow = VehicleSpeed.how(moving, kind)
            val g = GateLook(seen, r, mine) { if (it == byRoute) routeHow else speedHow }
            lastGate = g
            // (travel S2b rule 7, dock-11) the dock's BOARDING follows the gate's boarding vehicle, never your speed alone
            if (runGate(TravelHost.send(nl.haltewekker.travelcore.Event.Look(look)).also { publishBoarding(seen) }, g) != null) return 0.0
        } else { WaitStore._boarding.value = null; WaitStore._asked.value = emptyList() }
        if (!watch.watching || RideStore.state.value != null) return 0.0
        val key: String? = when (val call = out.call) {
            // the gate holds it (a tie asked, a look short, refused): a new key each look keeps the looks quick
            is WaitStart.Call.Start -> "${call.id}|${out.progress}"
            is WaitStart.Call.WrongBus -> call.id
            is WaitStart.Call.Hold -> seen.cands.firstOrNull()?.id
        }
        watch = WaitWatch.paced(watch, fast, moving, key, now)
        // (0.23.1, power P2) while the GPS is rough you stand long before you leave: a look every 15 s (`GoGPS.lookWait`)
        return GoGPS.lookWait(WaitWatch.nextLook(watch, fast, out.progress, now), watchRough,
            if (roughByNetwork) heardAt?.let { GoGPS.QUIET_MOST - (Iso.now() - it) } else null)
    }

    /** (travel S2b) The docked ride the last held look logged ("the dock holds"), once per ride. */
    private var heldLogged: String? = null

    /**
     * (travel S2b, carried over from S2a; iOS `GoStore.holdDocked`) A watching look the place's rule said yes to, while
     * the dock holds its ride (the core's watch frame: `DockHold` waiting or boarding) and the gate's best is another
     * line below E3 (`StartLook.held`): the look with the docked ride as its pick, and the row added when the matcher left
     * it out (null: none added). Null: not that case, the look as it was.
     */
    private fun heldDocked(look: nl.haltewekker.travelcore.LookIn, docked: String?, r: WaitWatch.Request): Pair<nl.haltewekker.travelcore.LookIn, nl.haltewekker.travelcore.LookIn.Candidate?>? {
        val w = TravelHost.frame.value.watch ?: return null
        if (!look.ready || docked == null || w.hold == nl.haltewekker.travel.DockHold.Why.NONE) return null
        val way = r.ways.firstOrNull { it.first.tripId == docked } ?: return null
        val added = if (look.candidates.none { it.key == docked })
            StartLook.dockedRow(docked, way.first.line, way.first.isTrain, planned = r.watched?.first?.tripId == docked) else null
        val l = if (added != null) look.copy(candidates = look.candidates + added) else look
        val p = StartLook.held(l, docked, held = true) ?: return null
        if (heldLogged != docked) {
            heldLogged = docked
            FieldLog.match("wait · the dock holds ${FieldFormat.vehicle(way.first.line, docked, way.first.isTrain)} · asks before another line")
        }
        return l.copy(pick = p) to added
    }

    /**
     * (travel S2b rule 7) The gate's boarding vehicle (its last board look), for the dock's BOARDING (`WaitStore.boarding`);
     * and (carried over from S2a) the rows of its open "Which one?" (`WaitStore.asked`), each named from the look.
     */
    private fun publishBoarding(seen: WaitLook.Seen) {
        val st = TravelHost.frame.value.start?.takeIf { it.place == "board" }
        WaitStore._boarding.value = st?.boardingVehicle
        WaitStore._asked.value = st?.ask?.takeIf { st.decision == nl.haltewekker.travelcore.StartFrame.Decision.ASK }?.rows
            ?.map { nl.haltewekker.travel.BoardAsk.Vehicle(it, seen.lines[it] ?: "", seen.trains[it] ?: false) } ?: emptyList()
    }

    /**
     * (travel S2a, SPEC 4.6) A watching look for the start gate (`place: board`, iOS `gateLook`): its candidates, the
     * watched ride docked in the core's frame with its verdict, the rides just ended, how you move and how rough your
     * fixes are, and whether the planned ride may start by its timetable now (`TimetableStart.allowed`).
     */
    private fun gateLook(cs: List<nl.haltewekker.travelcore.LookIn.Candidate>, ready: Boolean, pick: String?, r: WaitWatch.Request, last: Fix?,
                         moving: WaitStart.Moving, now: Double): nl.haltewekker.travelcore.LookIn {
        val planned = r.watched?.first
        // (travel S2b rule 7) a candidate at your stop: by its own GPS next to you, or you near the ride's first stop
        val toStop = planned?.from?.let { s -> last?.p?.let { Geo.metres(it, s) } }
        return nl.haltewekker.travelcore.LookIn(t = now, tz = TravelHost.tz(now), place = "board", movingMps = moving.speed,
            movingS = moving.seconds, roughAcc = StartLook.roughAcc(last?.accuracy), ready = ready, pick = pick,
            watched = StartLook.watched(TravelHost.frame.value.watch, planned?.line ?: ""),
            justEnded = StartLook.ended(WaitStart.ended(endedRides, now)),
            timetableAllowed = planned?.let { TimetableStart.allowed(now, it.departure) } ?: false, target = planned?.toStop,
            candidates = StartLook.withNearStop(cs, toStop))
    }

    /** What a watching look's `startRide` starts with: the look's vehicles, the way it watches, your fixes, how it knew. */
    private class GateLook(val seen: WaitLook.Seen, val r: WaitWatch.Request, val mine: List<Fix>, val how: (String) -> String)

    /** (S2a fix) The watching's last gate look, for a pick on the loud ask (`gatePick`). */
    private var lastGate: GateLook? = null

    /**
     * (travel S2a, SPEC 3.7, A.3) The gate's effects for a watching look, run through the existing path: `startRide`
     * starts on that one through `startOn` (refusing "a long way round" only with the effect's flag) and tells the gate
     * how it went (`startResult`); a loud `ask` tells you, at most once a minute (a plain one is in the field log as
     * `ride gate · ask`). The key started on; null: none. The only caller of `startOn` (`TravelHost.EFFECT_RUNNERS`).
     */
    private suspend fun runGate(fx: List<nl.haltewekker.travelcore.Effect>, g: GateLook): String? {
        var started: String? = null
        for (e in fx) {
            if (e is nl.haltewekker.travelcore.Effect.Ask && e.ask.loud) tellGateAsk(e.ask, g.seen.lines, g.seen.trains)
            if (e !is nl.haltewekker.travelcore.Effect.StartRide || started != null || !watch.watching || RideStore.state.value != null) continue
            val id = e.vehicleKey
            val why = startOn(id, g.seen, g.r, g.mine, g.how(id), e.allowLongWayRefusal) // TC: effect S2a
            TravelHost.send(nl.haltewekker.travelcore.Event.StartResult(nl.haltewekker.travelcore.StartResultIn(Iso.now(), id, why)))
            if (why == null) { started = id; Notifications.cancelGateAsk(this) }
            else FieldLog.match("wait · ${FieldFormat.vehicle(g.seen.lines[id] ?: "", id, g.seen.trains[id] ?: false)} · not started: $why")
        }
        return started
    }

    /** (travel S2a) A loud "Which one?" (SPEC 4.6 rule 5.3): a heads-up through `Notifications.news`, at most once a minute, never the alarm. */
    private fun tellGateAsk(a: nl.haltewekker.travelcore.AskIn, lines: Map<String, String>, trains: Map<String, Boolean>) {
        val now = Iso.now()
        if (gateToldAt?.let { now - it < nl.haltewekker.travelcore.Start.LOUD_EVERY && now >= it } == true) return
        gateToldAt = now
        val names = a.rows.map { StartLook.name(lines[it] ?: "", trains[it] ?: false) }
        // (S2a fix) each row a button that picks it (`ACTION_GATE_PICK`): the words promise a pick, so there is one
        Notifications.gateAsk(this, StartLook.ASK_TITLE, StartLook.askWords(names),
            a.rows.map { StartLook.button(lines[it] ?: "", trains[it] ?: false) }, a.rows)
    }

    /**
     * Start the trip on `id` (iOS `startOn`): the way on screen that rides it, else the ways on from it, planned now from
     * its next stop at its time there (an earlier bus: maybe an earlier train). The leg starts where you got on
     * (`boardedFrom`). Null: started; else why not.
     * (travel S2a) Run only for the start gate's `startRide` (`runGate`): "a long way round" is refused only with its
     * `allowLongWayRefusal` (the watched ride still to come and the start not on E3, SPEC 4.6 rule 6; logs-10).
     */
    private suspend fun startOn(id: String, seen: WaitLook.Seen, r: WaitWatch.Request, mine: List<Fix>, how: String, allowLongWayRefusal: Boolean): String? {
        val line = seen.lines[id] ?: ""
        val train = seen.trains[id] ?: false
        val here = mine.lastOrNull() ?: return "no fix"
        if (id in WaitStart.ended(endedRides, Iso.now())) return "you just ended a ride on it"       // (0.21.31)
        var way = WaitWatch.wayOn(r, id)
        // (0.21.3, iOS 0.54.3 `WayOn`) a planned leg's own line going its way: on it at once, off where its trip comes
        // nearest the planned stop; else the planner from its next stop; else any planned stop, or where you're going
        if (way == null) way = wayOnIt(id, line, train, here.p, r, sameLineOnly = true)
        if (way == null) {
            way = planOn(id, here.p, r)
            if (way != null && allowLongWayRefusal && WaitWatch.longWayRound(r.watched, line, way.end)) return "a long way round"
        }
        if (way == null) way = wayOnIt(id, line, train, here.p, r, sameLineOnly = false) ?: return "no way on from it"
        if (!watch.watching || RideStore.state.value != null) return "stopped watching"
        val boarded = boardedFrom(way, id, line, train, mine)
        // (0.10.23, iOS 0.43.2) moving now on a leg with more after it: not refused (`BoardStart.refuses`): the leg is at its
        // stop at once and the change takes over
        val stopM = boarded.first.to?.let { Geo.metres(here.p, it) }
        if (WaitWatch.atItsStop(stopM, here.accuracy)) {
            val legs = boarded.rides.size
            val movingNow = BoardStart.movingNow(mine, Iso.now())
            val what = FieldFormat.vehicle(line, id, train)
            if (BoardStart.refuses(stopM, here.accuracy, legs, movingNow)) {
                FieldLog.ride("refused · Go board onto $what: its stop ${FieldFormat.metres(stopM)} from you · leg 1/$legs${if (movingNow) ", moving" else ""}")
                return "its stop is where you are"
            }
            FieldLog.ride("near its stop · Go board onto $what: its stop ${FieldFormat.metres(stopM)} from you, moving, leg 1/$legs: started, the change takes over")
        }
        if (!watch.watching || RideStore.state.value != null) return "stopped watching"
        // the others that fit about as well: the ride keeps them in the running until there's real distance between them
        val best = seen.ranked.firstOrNull { it.id == id }?.cost
        val others = if (best == null) emptyList() else seen.ranked.filter { it.id != id && it.cost < best + WaitStart.RULES.close }.take(2)
            .map { RideChoice.Cand(it.id, seen.lines[it.id] ?: "", seen.trains[it.id] ?: false) }
        // (travel S1u) confirmed only when its own GPS fitted you (never the planned bus by its route alone, or by its times)
        val ownGps = seen.cands.any { it.id == id && it.byGPS && !it.byRoute }
        // (S7 fix, match-5) your docked plan, when the watch is the dock's: what you meant, whatever it started on
        val plan = r.watched?.takeIf { w -> nl.haltewekker.travel.TripKeys.same(nl.haltewekker.ui.TripDockStore.docked.value?.trip, w) }
        boardOn(boarded, r.destName, id, line, train, others, how, ownGps, plan) // TC: look S2a
        return null
    }

    /**
     * (0.21.3, iOS 0.54.3) The way on `id` from the planned ways themselves (`WayOn.pick`): its own ride from the stop of
     * its trip nearest you to the stop nearest the planned exit (or where you're going), then the planned legs after
     * it when it gets you to their stop. `sameLineOnly`: only as a planned leg's own line. Null: not that (logged).
     */
    private suspend fun wayOnIt(id: String, line: String, train: Boolean, here: GeoPoint, r: WaitWatch.Request, sameLineOnly: Boolean): DoorTrip? {
        val now = Iso.now()
        val t = waitLook.trip(id, now) ?: return null
        if (t.stops.size < 2) return null
        val calls = t.stops.map { RideStops.Call(it.name, it.point, it.arrival ?: it.departure) }
        val ways = r.ways.map { w -> w.rides.map { WayOn.Leg(it.line, it.isTrain, it.to) } }
        val speed = nl.haltewekker.travel.HabitStore.pedestrianSpeed() ?: nl.haltewekker.data.WalkFirst.PLANNER_SPEED
        val p = WayOn.pick(ways, line, train, calls, here, r.dest, speed)
        val what = FieldFormat.vehicle(line, id, train)
        if (p == null) { if (!sameLineOnly) FieldLog.match("wait · $what · way on: none, it doesn't get you nearer ${r.destName}"); return null }
        if (sameLineOnly && p.kind != WayOn.Kind.SAME_LINE) return null
        val planned = r.ways.getOrNull(p.way)
        val leg = planned?.rides?.getOrNull(p.leg)
        val s0 = t.stops[p.from]
        val s1 = t.stops[p.exit]
        val dep = s0.departure ?: s0.arrival ?: now
        val arr = s1.arrival ?: s1.departure ?: dep
        val ride = nl.haltewekker.data.Ride(tripId = id, line = line, name = leg?.takeIf { WaitStart.sameLine(it.line, line) }?.name ?: line,
            isTrain = train, departure = dep, scheduledDeparture = s0.scheduledDeparture ?: dep, arrival = arr,
            scheduledArrival = s1.scheduledArrival ?: arr, fromStop = s0.name, fromId = "onboard", toStop = s1.name,
            live = t.live, num = t.num, headsign = t.headsign, fromLat = s0.point.lat, fromLon = s0.point.lon,
            toLat = s1.point.lat, toLon = s1.point.lon, mode = t.mode)
        val rest = if (p.keepsRest && planned != null) planned.rides.drop(p.leg + 1) else emptyList()
        val end = if (rest.isNotEmpty()) planned!!.end else arr + RideStops.walkMinutes(s1.point, r.dest, speed) * 60.0
        FieldLog.match("wait · $what · way on: " + WayOn.logWords(p, leg?.line, s1.name) + if (rest.isNotEmpty()) " · then ${rest.size} more" else "")
        return DoorTrip(listOf(ride) + rest, minOf(dep, now), end)
    }

    /** The ways on from the vehicle `id`: planned from its next stop at its time there, else from here; only one that rides it. */
    private suspend fun planOn(id: String, here: GeoPoint, r: WaitWatch.Request): DoorTrip? {
        val now = Iso.now()
        val t = waitLook.trip(id, now)
        val tries = ArrayList<Pair<String, Double>>()
        if (t != null && t.stops.isNotEmpty()) {
            val near = t.stops.indices.minByOrNull { Geo.metres(t.stops[it].point, here) } ?: 0
            val next = (near until t.stops.size).firstOrNull { i -> ((t.stops[i].departure ?: t.stops[i].arrival) ?: 0.0) > now }
            next?.let { i -> val s0 = t.stops[i]; tries.add("${s0.point.lat},${s0.point.lon}" to ((s0.departure ?: s0.arrival ?: now) - 60)) }
        }
        tries.add("${here.lat},${here.lon}" to now - 5 * 60)
        for ((from, at) in tries) {
            val plans = try { Transit.plan(from, r.destId, at, count = 6, detailed = false) } catch (_: Exception) { emptyList() }
            for (p in plans) {
                val i = p.rides.indexOfFirst { it.tripId == id }
                if (i < 0 || p.end < now) continue
                return if (i == 0) p else DoorTrip(p.rides.drop(i), p.rides[i].departure, p.end)
            }
            if (!watch.watching) return null
        }
        return null
    }

    /**
     * The way `t` on `id`, got on where you got on (iOS `boardedFrom`, `WaitStart.repoint`): its first ride from the stop
     * of its trip nearest to where you started moving at bus speed, at its time there, when that's another stop than
     * the way had. Else `t` as it is.
     */
    private suspend fun boardedFrom(t: DoorTrip, id: String, line: String, train: Boolean, mine: List<Fix>): DoorTrip {
        val now = Iso.now()
        val here = mine.lastOrNull()?.p ?: return t
        val start = WaitStart.startedMoving(mine, now) ?: return t
        val trip = waitLook.trip(id, now) ?: return t
        val stops = WaitLook.stopsOf(trip)
        val f = t.first
        val i = WaitStart.repoint(stops, start, here, f.from) ?: return t
        val s0 = trip.stops[i]
        val at = s0.departure ?: s0.arrival ?: f.departure
        val late = f.departure - f.scheduledDeparture
        val ride = f.copy(fromStop = s0.name, fromId = "onboard", fromLat = s0.point.lat, fromLon = s0.point.lon, departure = at,
            scheduledDeparture = s0.scheduledDeparture ?: (at - late), walkBefore = 0, platform = null)
        FieldLog.match("wait · ${FieldFormat.vehicle(line, id, train)} · got on at its stop ${i + 1} of ${stops.size}, ${WaitStart.offMetres(f.from, s0.point)} m from where the way had it")
        return DoorTrip(listOf(ride) + t.rides.drop(1), minOf(t.start, at), t.end)
    }

    /** On board: the trip starts by itself on `id` (the ride screen takes over) and the watching stops. */
    private fun boardOn(t: DoorTrip, destName: String, id: String, line: String, train: Boolean, others: List<RideChoice.Cand>,
                        how: String = "auto (Fastest trip: on board)", ownGps: Boolean = false, plan: DoorTrip? = null) {
        if (RideStore.state.value != null) return
        stopWatch("the trip started")
        RideStore.set(this, setVehicle(newState(this, t, destName, 0), id, line, train, VehicleSource.BY_GPS).copy(auto = true,
            vehicleOwnGps = id.takeIf { ownGps }))
        // (S7 fix, match-5) started on your pick: yours; else your docked plan is what you meant (the core gets it as the trip is seeded)
        RideStore.state.value?.let { st -> if (id == gatePicked) yoursAt = st.startedAt else if (plan != null) autoPlan = st.startedAt to plan }
        ResumeStore.set(this, null)
        logStart(how)
        intervalMs = 0
        goForeground()
        begin()
        val first = t.first
        val what = if (train) line else "bus $line"
        val s = RideStore.state.value
        Notifications.news(this, NoticeExpiry.GO_BOARD, "You’re on the $what",
            "Your trip to ${if (destName == "Home") "home" else destName} started by itself. " +
                if (s?.phase == Phase.AWAKE) "It tells you when you’re at ${first.toStop}." else "It rings before ${first.toStop}.")
        if (others.isNotEmpty()) beginChoosing(listOf(RideChoice.Cand(id, line, train)) + others)
        else scope.launch { afterFound(id, split = false) }
    }

    /** Sure you're on one that doesn't take you on (iOS `tellWrongBus`): the wrong-bus notification, once for that one. */
    private suspend fun tellWrongBus(id: String, seen: WaitLook.Seen, r: WaitWatch.Request) {
        val line = seen.lines[id] ?: ""
        val lt = waitLook.trip(id, Iso.now())
        val to = lt?.let { nl.haltewekker.ui.Fmt.place(it.headsign) } ?: ""
        val mine = r.watched?.first?.line ?: ""
        val title = if (mine.isEmpty()) "You’re on the $line${if (to.isEmpty()) "" else " to $to"}" else WrongBus.title(line, to, mine)
        val body = "It doesn’t go to ${r.destName}. ${WrongBus.NO_FIX}."
        FieldLog.match("wait · " + WrongBus.logLine(FieldFormat.vehicle(line, id, seen.trains[id] ?: false), to, mine, WrongBus.NO_FIX))
        if (!watch.watching || RideStore.state.value != null) return
        Notifications.rideNote(this, WrongBus.ID_PREFIX + "wait-" + id.takeLast(12), title, body)
    }

    /**
     * (0.10.3, iOS 0.42.4 `TripManager.boardedHere`) a vehicle found during a ride ("I'm on it" before you got on): got
     * on at another stop of its trip than the leg was planned from (a stop or two before it), the leg starts where you
     * got on; where you get off and the rest of the trip stay. Never a leg made short by it (one that rings no more).
     */
    private suspend fun boardedHere(tripId: String, line: String, isTrain: Boolean) {
        val s = RideStore.state.value ?: return
        if (s.index != 0 || !(s.phase == Phase.SLEEPING || s.phase == Phase.AWAKE)) return
        val leg = s.leg ?: return
        val now = Iso.now()
        val mine = fixes.toList()
        val here = mine.lastOrNull()?.p ?: return
        val start = WaitStart.startedMoving(mine, now) ?: return
        val trip = try { Transit.trip(tripId, maxAge = 60.0) } catch (_: Exception) { null } ?: return
        val stops = WaitLook.stopsOf(trip)
        val i = WaitStart.repoint(stops, start, here, leg.from) ?: return
        val to = leg.to ?: return
        val st = stops[i]
        // the alarm first: never a leg made short by it, one that rings no more
        val wasShort = ShortLeg.isShort(LegAlarm.span(leg.from, to), s.wakeMetres)
        if (!wasShort && ShortLeg.isShort(LegAlarm.span(st.point, to), s.wakeMetres)) return
        val cur = RideStore.state.value ?: return
        if (cur.index != 0 || cur.vehicleTripId != tripId || cur.startedAt != s.startedAt) return
        val ts = trip.stops[i]
        val at = ts.departure ?: ts.arrival ?: leg.departure
        val mineLeg = leg.copy(fromStop = st.name, fromId = "onboard", fromLat = st.point.lat, fromLon = st.point.lon, departure = at,
            scheduledDeparture = ts.scheduledDeparture ?: (at - (leg.departure - leg.scheduledDeparture)), walkBefore = 0, platform = null)
        // (travel S7, U9) the leg rebuilt onto where you got on: the engine's edit (where you get off and the rest stay)
        if (!travelEdit("replanOnto", "engine", 1, listOf(mineLeg) + cur.trip.rides.drop(1))) return
        RideStore.update(this) { it.copy(trip = it.trip.copy(rides = listOf(mineLeg) + it.trip.rides.drop(1)), legStartMetres = null) }
        routeVersion += 1                                   // (travel S1b) the leg's rides were rewritten
        etaAt = 0.0; wakeRoute = emptyList(); wakeLive = null; etaTripReset()
        FieldLog.ride("board · ${FieldFormat.vehicle(line, tripId, isTrain)} got on at its stop ${i + 1} of ${stops.size}, ${WaitStart.offMetres(leg.from, st.point)} m from where the leg was planned from")
        travelEdited("replanOnto", "engine")
    }

    override fun onDestroy() {
        if (watch.watching) { FieldLog.ride(WaitStart.offLine("the service ended")); WaitStore.ended() }
        nl.haltewekker.logs.BatteryLogStore.watchEnd(nl.haltewekker.logs.PowerReport.BEFORE_TRIP)
        scope.cancel()
        try { lm.removeUpdates(listener) } catch (_: Exception) {}
        netOff()                            // (review fix) the network backup's own listener goes too (`netListener`)
        unwatchScreen()                     // (0.23.2, P3 2.9, review fix) the screen-on receiver too, however the service ends
        logGpsOff()
        nl.haltewekker.logs.BatteryLogStore.flush()
        if (RideStore.state.value == null && nl.haltewekker.school.WakeService.ringing.value == null) AlarmPlayer.shutdown(this)
        super.onDestroy()
    }
}
