package nl.haltewekker.ui

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.flow.MutableStateFlow
import nl.haltewekker.App
import nl.haltewekker.auto.ResumeStore
import nl.haltewekker.profile.TestSetup
import nl.haltewekker.ride.Notifications
import nl.haltewekker.ride.Phase
import nl.haltewekker.ride.RideService
import nl.haltewekker.ride.RideStore
import nl.haltewekker.school.SchoolAlarm
import nl.haltewekker.school.WakeService
import nl.haltewekker.ui.screens.CalendarsScreen
import nl.haltewekker.ui.screens.DayScreen
import nl.haltewekker.ui.screens.HomeScreen
import nl.haltewekker.ui.screens.PlanScreen
import nl.haltewekker.ui.screens.Perms
import nl.haltewekker.ui.screens.RideScreen
import nl.haltewekker.ui.screens.SettingsScreen
import nl.haltewekker.ui.screens.SetupScreen
import nl.haltewekker.ui.screens.WeekScreen
import nl.haltewekker.ui.theme.HaltewekkerTheme

class MainActivity : ComponentActivity() {
    companion object {
        const val EXTRA_SCREEN = "screen"
        const val SCREEN_DAY = "day"
        const val SCREEN_FRIENDS = "friends"
        /** (0.10.24) What to wear: the widgets' tap. */
        const val SCREEN_WEAR = "wear"
        const val EXTRA_STOP_WAKE = "stopWake"
        /** A screen asked for from outside (the alarm's Open, a notification). */
        val asked = MutableStateFlow<String?>(null)
        /** (A6) a shortcut (long-press the icon), and the widget's stop. */
        val shortcut = MutableStateFlow<String?>(null)
        val stop = MutableStateFlow<nl.haltewekker.widget.StopBoardCore.Stop?>(null)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handle(intent)
        nl.haltewekker.ui.Shortcuts.install(this)
        setContent { HaltewekkerTheme { Root() } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    private fun handle(i: Intent?) {
        if (i == null) return
        // the alarm's Open stops it (iOS 0.24.6 had an Open that left it ringing)
        if (i.getBooleanExtra(EXTRA_STOP_WAKE, false)) WakeService.stop(this)
        i.getStringExtra(EXTRA_SCREEN)?.let { asked.value = it }
        // (0.10.26, iOS 0.43.5) "Was the 305 full?" tapped: the question over whatever is open
        if (i.getBooleanExtra(nl.haltewekker.travel.BusyStore.EXTRA_ASK, false)) {
            val line = i.getStringExtra("line"); val stop = i.getStringExtra("stop")
            if (line != null && stop != null) nl.haltewekker.travel.BusyStore.show(nl.haltewekker.travel.BusyStore.Prompt(line, stop, i.getIntExtra("weekday", 1), i.getIntExtra("minute", 0)))
        }
        // A3: a friend link (haltewekker://friend?…, the https /add page) or a Friends notification
        val link = i.dataString
        if (link != null && nl.haltewekker.friends.FriendStore.handle(link)) asked.value = SCREEN_FRIENDS
        // (relay 2026-11-27) someone's live link: the page's "Open in Haltewekker", the link itself, or shared as text
        if (link != null) nl.haltewekker.friends.LiveView.open(link)
        if (i.action == Intent.ACTION_SEND) nl.haltewekker.friends.LiveView.find(i.getStringExtra(Intent.EXTRA_TEXT))?.let { nl.haltewekker.friends.LiveView.open(it) }
        // (A6) the widget's tap (haltewekker://stop?…) and the app shortcuts
        if (link != null) (nl.haltewekker.widget.IntentActions.action(link) as? nl.haltewekker.widget.IntentActions.Action.ShowStop)?.let { stop.value = it.stop }
        if (i.action == nl.haltewekker.ui.Shortcuts.ACTION) shortcut.value = i.getStringExtra(nl.haltewekker.ui.Shortcuts.EXTRA)
        if (i.getBooleanExtra(nl.haltewekker.friends.FriendChats.EXTRA_FRIENDS, false)) {
            i.getStringExtra(nl.haltewekker.friends.FriendChats.EXTRA_CHAT)?.let { nl.haltewekker.friends.FriendChats.toOpen.value = it }
            asked.value = SCREEN_FRIENDS
        }
    }

    override fun onStart() {
        super.onStart()
        nl.haltewekker.friends.FriendChats.foreground = true
        nl.haltewekker.logs.BatteryLogStore.scene(true, nl.haltewekker.ride.RideStore.state.value != null)
        nl.haltewekker.logs.LogShareStore.tick()          // (A4) shared ride logs: at most once an hour
    }

    override fun onStop() {
        super.onStop()
        nl.haltewekker.friends.FriendChats.foreground = false
        nl.haltewekker.logs.BatteryLogStore.scene(false, nl.haltewekker.ride.RideStore.state.value != null)
        nl.haltewekker.logs.BatteryLogStore.flush()
    }

    override fun onResume() {
        super.onResume()
        // opening the app: you're up, so a school alarm still ringing stops; old notifications go
        WakeService.stop(this)
        Notifications.sweep(this)
        (application as App).launch { SchoolAlarm.refresh(this) }
        // A3: the app to the front checks the relay (at most every 20 s)
        nl.haltewekker.friends.FriendStore.sync(nl.haltewekker.friends.FriendStore.Why.AUTO)
        // (0.10.15) the Next departures widgets on Near me: where you are is known best with the app in front
        nl.haltewekker.widget.StopWidget.nearMeRefresh(this)
    }
}

private enum class Screen { HOME, PLAN, RIDE, SETTINGS, SETUP, TEST_SETUP, DAY, CALENDARS, WEEK, FRIENDS, YEAR, WEAR }

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun Root() {
    val context = LocalContext.current
    val app = context.applicationContext as App
    val profile by app.store.profile.collectAsState()
    val ride by RideStore.state.collectAsState()
    val asked by MainActivity.asked.collectAsState()
    var screen by rememberSaveable { mutableStateOf(Screen.HOME) }
    var planDir by rememberSaveable { mutableStateOf<Direction?>(null) }
    // (A8.1) a place picked in the home's search, planned in full ("Another time or more options")
    var planPlace by remember { mutableStateOf<nl.haltewekker.profile.SavedPlace?>(null) }
    // (A8.1, iOS 0.40.2) Friends opened from Settings: its sheet full height
    var friendsFull by rememberSaveable { mutableStateOf(false) }
    // PROBE ONLY (never merged): a set-up user, a made-up trip docked or riding, one screen open, for emulator shots
    val probeOpen = remember { (context as? android.app.Activity)?.intent?.getStringExtra("probeOpen") }
    LaunchedEffect(Unit) {
        if (probeOpen != null) {
            if (!profile.setupDone) app.store.updateProfile { it.copy(setupDone = true, home = nl.haltewekker.profile.SavedPlace("Home", 51.6168, 5.5440),
                school = nl.haltewekker.profile.SavedPlace("BUas", 51.5860, 4.7930)) }
            val now = System.currentTimeMillis() / 1000.0
            val soon = probeOpen.contains("Soon")
            val dep = now + if (soon) 180 else 540
            val walk = if (soon) 2 else 5
            val r1 = nl.haltewekker.data.Ride(tripId = "probe-306", line = "306", name = "306", isTrain = false, departure = dep, scheduledDeparture = dep,
                arrival = dep + 1500, scheduledArrival = dep + 1500, fromStop = "Veghel, Bolkenplein", fromId = "probe:bk", toStop = "Eindhoven Centraal",
                walkBefore = walk, fromLat = 51.6150, fromLon = 5.5402, toLat = 51.4433, toLon = 5.4814, mode = "BUS")
            val r2 = nl.haltewekker.data.Ride(tripId = "probe-ic", line = "IC", name = "Intercity", isTrain = true, departure = dep + 1800, scheduledDeparture = dep + 1800,
                arrival = dep + 4200, scheduledArrival = dep + 4200, fromStop = "Eindhoven Centraal", fromId = "probe:ehv", toStop = "Breda",
                platform = "3", walkBefore = 4, fromLat = 51.4433, fromLon = 5.4814, toLat = 51.5953, toLon = 4.7800, mode = "RAIL")
            val t = nl.haltewekker.data.DoorTrip(listOf(r1, r2), dep - walk * 60, dep + 4800)
            val buas = nl.haltewekker.profile.SavedPlace("BUas", 51.5860, 4.7930)
            if (probeOpen.startsWith("dock")) TripDockStore.dock(context, t, "BUas", place = buas)
            if (probeOpen.startsWith("ride")) RideService.start(context, t, "BUas", 0, null)
            screen = when (probeOpen) { "plan" -> Screen.PLAN; "settings", "dockSettings", "rideSettings" -> Screen.SETTINGS; "friends" -> Screen.FRIENDS
                "wear", "dockWear" -> Screen.WEAR; "day" -> Screen.DAY; "week" -> Screen.WEEK; "year" -> Screen.YEAR; else -> Screen.HOME }
        }
    }

    LaunchedEffect(ride == null) { if (ride == null && screen == Screen.RIDE) screen = Screen.HOME }
    // (0.10.26, iOS 0.43.5) the trip you picked, docked at the bottom until you're on board
    val dock by TripDockStore.docked.collectAsState()
    // (0.10.3, iOS 0.42.4) the trip started by itself while Fastest trip watched: the ride screen takes over; (0.10.26)
    // also while it waited in the dock, whatever screen was in front
    LaunchedEffect(ride?.startedAt) {
        val wasDocked = TripDockStore.docked.value != null
        if (ride != null) TripDockStore.clear(null, stopWatching = false)
        if (ride?.auto == true && (screen == Screen.PLAN || wasDocked) && screen != Screen.SETUP && screen != Screen.TEST_SETUP) screen = Screen.RIDE
    }
    // made smaller holds while it doesn't ring: the alarm opens the ride full again (iOS RideBar.keepsSmall)
    LaunchedEffect(ride?.phase) { if (ride?.phase == Phase.ALARM && screen != Screen.SETUP && screen != Screen.TEST_SETUP) screen = Screen.RIDE }
    LaunchedEffect(asked) {
        if (asked == MainActivity.SCREEN_DAY && profile.setupDone) screen = Screen.DAY
        if (asked == MainActivity.SCREEN_FRIENDS && profile.setupDone) screen = Screen.FRIENDS
        if (asked == MainActivity.SCREEN_WEAR && profile.setupDone) screen = Screen.WEAR
        MainActivity.asked.value = null
    }

    fun start(t: nl.haltewekker.data.DoorTrip, to: String, index: Int = 0, resumed: nl.haltewekker.auto.ResumeOffer? = null) {
        if (!Perms.location(context)) { screen = Screen.SETTINGS; return }
        RideService.start(context, t, to, index, resumed)
        screen = Screen.RIDE
    }

    // (relay 2026-11-27) a live link someone sent you, opened here
    val liveView by nl.haltewekker.friends.LiveView.view.collectAsState()
    if (liveView != null) { nl.haltewekker.ui.friends.LiveViewScreen(onClose = { nl.haltewekker.friends.LiveView.close() }); return }

    if (screen == Screen.TEST_SETUP) {
        SetupScreen(test = true, onDone = { screen = Screen.HOME }, onCancel = { TestSetup.cancel(context); screen = Screen.SETTINGS })
        return
    }
    if (!profile.setupDone || screen == Screen.SETUP) {
        SetupScreen(onDone = { screen = Screen.HOME }, onCancel = if (profile.setupDone) ({ screen = Screen.SETTINGS }) else null)
        return
    }
    val r = ride
    // (A8, iOS 0.40.2) system back (and the predictive back gesture) leaves every screen over the home; the screens'
    // own handlers (a friend's page, a sub page) come first, the first-run setup holds back
    androidx.activity.compose.BackHandler(enabled = screen != Screen.HOME && screen != Screen.SETUP && screen != Screen.TEST_SETUP) {
        screen = if (screen == Screen.CALENDARS || screen == Screen.WEEK) Screen.SETTINGS else Screen.HOME
    }
    // (0.10.26) Plan opened from the dock: on the docked trip
    var planDocked by remember { mutableStateOf<nl.haltewekker.data.DoorTrip?>(null) }
    // (0.12.0, iOS 0.45.0) one dock at the bottom of every screen: the trip you picked (not on Plan opened from the dock,
    // which is that trip open), or the ride made smaller (it was the ride bar at the top of the home); never over the ride
    val showDock = r == null && dock != null && !(screen == Screen.PLAN && planDocked != null) && screen != Screen.RIDE
    val showRideDock = r != null && screen != Screen.RIDE
    androidx.compose.foundation.layout.Column(androidx.compose.ui.Modifier.fillMaxSize()) {
    androidx.compose.foundation.layout.Box(androidx.compose.ui.Modifier.weight(1f).fillMaxWidth()
        .then(if (showDock || showRideDock) androidx.compose.ui.Modifier.consumeWindowInsets(androidx.compose.foundation.layout.WindowInsets.navigationBars) else androidx.compose.ui.Modifier)) {
    when (screen) {
        // (A8.1, iOS 0.40.2) Friends is a sheet over the home map, not a screen of its own
        Screen.HOME, Screen.SETUP, Screen.TEST_SETUP, Screen.FRIENDS -> HomeScreen(r, onPlan = { planDir = it; planPlace = null; screen = Screen.PLAN }, onRide = { screen = Screen.RIDE },
            onStart = { t, to -> start(t, to) }, onSettings = { screen = Screen.SETTINGS }, onDay = { screen = Screen.DAY },
            onResume = { o -> ResumeStore.set(context, null); start(o.trip, o.destination, o.leg, o) }, onFriends = { friendsFull = false; screen = Screen.FRIENDS },
            onYear = { screen = Screen.YEAR }, friendsOpen = screen == Screen.FRIENDS, friendsFull = friendsFull,
            onFriendsClose = { screen = Screen.HOME }, onPlanTo = { p -> planDir = null; planPlace = p; screen = Screen.PLAN },
            onWear = { screen = Screen.WEAR })
        Screen.PLAN -> PlanScreen(planDir, canStart = r == null, place = planPlace, onBack = { planDocked = null; screen = Screen.HOME },
            onStart = { t, to -> planDocked = null; start(t, to) }, docked = planDocked, onDocked = { planDocked = null; screen = Screen.HOME })
        Screen.RIDE -> if (r != null) RideScreen(r, onBack = { screen = Screen.HOME }) else screen = Screen.HOME
        Screen.SETTINGS -> SettingsScreen(onBack = { screen = Screen.HOME }, onSetup = { screen = Screen.SETUP },
            onTestSetup = { if (TestSetup.start(context)) screen = Screen.TEST_SETUP }, onDay = { screen = Screen.DAY },
            onCalendars = { screen = Screen.CALENDARS }, onWeek = { screen = Screen.WEEK }, onFriends = { friendsFull = true; screen = Screen.FRIENDS },
            onYear = { screen = Screen.YEAR })
        Screen.YEAR -> nl.haltewekker.ui.screens.YearScreen(onBack = { screen = Screen.HOME })
        Screen.WEAR -> nl.haltewekker.ui.screens.WearScreen(onBack = { screen = Screen.HOME },
            onPlan = { planDir = null; planPlace = null; screen = Screen.PLAN })
        Screen.DAY -> DayScreen(onBack = { screen = Screen.HOME }, onSettings = { screen = Screen.SETTINGS }, canStart = r == null,
            onStart = { t, to -> start(t, to) })
        Screen.CALENDARS -> CalendarsScreen(onBack = { screen = Screen.SETTINGS })
        Screen.WEEK -> WeekScreen(onBack = { screen = Screen.SETTINGS })
    }
    }
    val dk = dock
    if (showDock && dk != null) TripDockBar(dk, riding = r != null,
        onOpen = { planDir = null; planPlace = dk.place; planDocked = dk.trip; screen = Screen.PLAN },
        onStart = { t -> start(t, dk.to) })
    if (showRideDock && r != null) {
        val settings by app.store.settings.collectAsState()
        TripDockRide(r, settings.ringAtStop) { screen = Screen.RIDE }
    }
    }
    // (0.10.0, iOS 0.41) walking with arrows, over whatever screen opened it
    val walk by nl.haltewekker.ui.screens.WalkNav.target.collectAsState()
    walk?.let { w -> nl.haltewekker.ui.screens.WalkScreen(w) { nl.haltewekker.ui.screens.WalkNav.close() } }
    // (A6) the shortcuts and the widget's stop (nothing starts over a running trip: IntentActions)
    val sc by MainActivity.shortcut.collectAsState()
    val widgetStop by MainActivity.stop.collectAsState()
    var busNow by rememberSaveable { mutableStateOf(false) }
    var toast by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(sc, profile.setupDone) {
        val k = sc ?: return@LaunchedEffect
        if (!profile.setupDone) return@LaunchedEffect
        MainActivity.shortcut.value = null
        val idle = RideStore.state.value == null
        when (k) {
            nl.haltewekker.ui.Shortcuts.BUS -> busNow = true
            nl.haltewekker.ui.Shortcuts.SCHOOL, nl.haltewekker.ui.Shortcuts.HOME, nl.haltewekker.ui.Shortcuts.WAKE -> {
                val a = if (k == nl.haltewekker.ui.Shortcuts.WAKE) nl.haltewekker.widget.IntentActions.Action.StartTrip
                    else nl.haltewekker.widget.IntentActions.Action.Fastest(k == nl.haltewekker.ui.Shortcuts.SCHOOL)
                when (val o = nl.haltewekker.widget.IntentActions.outcome(a, idle)) {
                    is nl.haltewekker.widget.IntentActions.Outcome.Refuse -> { toast = o.why; screen = Screen.RIDE }
                    else -> {
                        planDir = when (k) { nl.haltewekker.ui.Shortcuts.HOME -> Direction.HOME; nl.haltewekker.ui.Shortcuts.SCHOOL -> Direction.TO_SCHOOL; else -> null }
                        screen = Screen.PLAN
                    }
                }
            }
            nl.haltewekker.ui.Shortcuts.START -> {
                val dir = if (java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY) < 12) Direction.TO_SCHOOL else Direction.HOME
                val dest = if (dir == Direction.TO_SCHOOL) profile.school else profile.home
                val here = Locator.last(context)
                val next = if (idle && dest != null && here != null) nl.haltewekker.data.Transit.tripsFrom(here, dest.planId, 3).firstOrNull() else null
                val s = nl.haltewekker.widget.IntentActions.start(idle, next?.first?.departure, nl.haltewekker.core.Iso.now())
                nl.haltewekker.widget.IntentActions.startText(s)?.let { toast = it }
                when (s) {
                    nl.haltewekker.widget.IntentActions.Start.ALREADY_RUNNING -> screen = Screen.RIDE
                    nl.haltewekker.widget.IntentActions.Start.START_NOW -> if (next != null && dest != null) start(next, if (dir == Direction.HOME) "Home" else dest.name)
                    else -> { planDir = dir; screen = Screen.PLAN }
                }
            }
        }
    }
    if (busNow) nl.haltewekker.ui.BusNowDialog { busNow = false }
    // (0.10.26, iOS 0.43.5) "Was the 305 full?" from its notification, over whatever is open (the ride too)
    val busyAsk by nl.haltewekker.travel.BusyStore.prompt.collectAsState()
    busyAsk?.let { p ->
        val (title, body) = nl.haltewekker.travel.BusyBus.ask(p.line)
        androidx.compose.material3.AlertDialog(onDismissRequest = { nl.haltewekker.travel.BusyStore.answer(context, null) },
            title = { androidx.compose.material3.Text(title) }, text = { androidx.compose.material3.Text(body) },
            confirmButton = {
                androidx.compose.foundation.layout.Row {
                    for (lv in nl.haltewekker.travel.BusyBus.Level.values().reversed()) {
                        androidx.compose.material3.TextButton(onClick = { nl.haltewekker.travel.BusyStore.answer(context, lv) }) { androidx.compose.material3.Text(lv.word) }
                    }
                }
            },
            dismissButton = { androidx.compose.material3.TextButton(onClick = { nl.haltewekker.travel.BusyStore.answer(context, null) }) { androidx.compose.material3.Text("Not now") } })
    }
    widgetStop?.let { s -> nl.haltewekker.ui.StopSheet(s) { MainActivity.stop.value = null } }
    toast?.let { t -> LaunchedEffect(t) { android.widget.Toast.makeText(context, t, android.widget.Toast.LENGTH_LONG).show(); toast = null } }
    nl.haltewekker.ui.friends.FriendBannerHost { chat -> chat?.let { nl.haltewekker.friends.FriendChats.toOpen.value = it }; screen = Screen.FRIENDS }
}
