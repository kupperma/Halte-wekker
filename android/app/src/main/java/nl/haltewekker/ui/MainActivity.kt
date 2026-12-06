package nl.haltewekker.ui

import androidx.compose.foundation.background
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.statusBars
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.activity.findViewTreeOnBackPressedDispatcherOwner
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
import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.unit.dp
import nl.haltewekker.ui.ds.Toast
import nl.haltewekker.App
import nl.haltewekker.auto.ResumeStore
import nl.haltewekker.core.NavCore
import nl.haltewekker.core.YouNav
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
        // (0.20.0) edge to edge with both system bars clear: the map shows behind the status bar, and the tab bar's own
        // surface runs under the gesture pill or the three buttons (no grey scrim over it), as iOS's runs under the home
        // indicator; the icons follow light and dark
        val clear = android.graphics.Color.TRANSPARENT
        enableEdgeToEdge(statusBarStyle = androidx.activity.SystemBarStyle.auto(clear, clear),
            navigationBarStyle = androidx.activity.SystemBarStyle.auto(clear, clear))
        if (android.os.Build.VERSION.SDK_INT >= 29) { window.isNavigationBarContrastEnforced = false; window.isStatusBarContrastEnforced = false }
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
        (application as App).launch {
            // (0.21.5) the calendar links (at most every 30 minutes), then the plan (again for every day when one changed)
            val links = nl.haltewekker.school.CalLinkStore.refresh(this)
            SchoolAlarm.refresh(this, force = links)
        }
        // A3: the app to the front checks the relay (at most every 20 s)
        nl.haltewekker.friends.FriendStore.sync(nl.haltewekker.friends.FriendStore.Why.AUTO)
        // (0.10.15) the Next departures widgets on Near me: where you are is known best with the app in front
        nl.haltewekker.widget.StopWidget.nearMeRefresh(this)
    }
}

/** (0.13.0) What takes the whole screen over the tabs: the ride (and its alarm) and the setup. */
private enum class Full { RIDE, SETUP, TEST_SETUP }

/** (0.13.0, iOS 0.46.0) The pages a tab can open (at most two deep, `NavCore`). */
private object Page {
    const val PLAN = "plan"
    const val DAY = "day"
    const val WEEK = "week"
    const val CALENDARS = "calendars"
    const val YEAR = "year"
    const val WEAR = "wear"
    // (0.18.0, iOS 0.51.0, overhaul 3.5) the You tab's own: Leaderboard and Before you nap (out of the topics), and a
    // topic's page ("topic:school", `YouNav`)
    const val LEADERBOARD = "leaderboard"
    const val TIPS = "tips"
}

/** The tabs and their pages kept across a rotation (as one list of strings). */
private val NavSaver = androidx.compose.runtime.saveable.listSaver<NavCore.State, String>(
    save = { s -> listOf(s.tab.key) + NavCore.Tab.values().map { s.stack(it).joinToString(",") } + listOf(s.sheet ?: "") },
    restore = { l ->
        val tabs = NavCore.Tab.values()
        NavCore.State(NavCore.Tab.of(l[0]), tabs.mapIndexed { i, t -> t to l[i + 1].split(",").filter { it.isNotEmpty() } }.toMap(),
            l.getOrNull(tabs.size + 1)?.ifEmpty { null })
    })

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun Root() {
    val context = LocalContext.current
    val app = context.applicationContext as App
    val profile by app.store.profile.collectAsState()
    val ride by RideStore.state.collectAsState()
    val asked by MainActivity.asked.collectAsState()
    // (0.13.0, iOS 0.46.0) three tabs, Trips, Friends and You, each keeping its own pages (`NavCore`); the ride and the
    // setup take the whole screen over them
    var nav by rememberSaveable(stateSaver = NavSaver) { mutableStateOf(NavCore.State()) }
    var full by rememberSaveable { mutableStateOf<Full?>(null) }
    fun act(a: NavCore.Action) { nav = NavCore.reduce(nav, a).state }
    // bumped when the tab in front is tapped again: its own inner pages (a settings topic, a friend) go back to the top
    var toTop by remember { androidx.compose.runtime.mutableIntStateOf(0) }
    fun back() { act(NavCore.Action.Back) }
    /** A page in the tab in front (Plan always opens on Trips). */
    fun page(p: String) {
        when {
            p == Page.PLAN && nav.tab != NavCore.Tab.TRIPS -> act(NavCore.Action.Open(NavCore.Tab.TRIPS, p))
            // (0.18.0) the You tab's pages by its own rule: open already, back to it (`YouNav`)
            nav.tab == NavCore.Tab.YOU -> nav = nav.copy(sheet = null, stacks = nav.stacks + (NavCore.Tab.YOU to YouNav.push(nav.stack(NavCore.Tab.YOU), p)))
            else -> act(NavCore.Action.Push(p))
        }
    }
    /** (0.18.0) A row of the You tab's top, or a search hit: that page alone over its top. */
    fun youOpen(p: String) { nav = nav.copy(sheet = null, tab = NavCore.Tab.YOU, stacks = nav.stacks + (NavCore.Tab.YOU to YouNav.open(p))) }
    fun tab(t: NavCore.Tab) { act(NavCore.Action.Open(t, null)) }
    var planDir by rememberSaveable { mutableStateOf<Direction?>(null) }
    // (0.16.0, iOS 0.49.0) Plan opened on the stops around you (the home's "Stops around you")
    var planNearby by rememberSaveable { mutableStateOf(false) }
    // (A8.1) a place picked in the home's search, planned in full ("Another time or more options")
    var planPlace by remember { mutableStateOf<nl.haltewekker.profile.SavedPlace?>(null) }

    // PROBE ONLY (never merged): a set-up user, one screen open, for emulator shots (-e probeOpen <name>)
    val probeOpen = remember { (context as? android.app.Activity)?.intent?.getStringExtra("probeOpen") }
    LaunchedEffect(Unit) {
        val k = probeOpen ?: return@LaunchedEffect
        if (k == "setup") return@LaunchedEffect
        if (!profile.setupDone) app.store.updateProfile { it.copy(setupDone = true, home = nl.haltewekker.profile.SavedPlace("Home", 51.6168, 5.5440),
            school = nl.haltewekker.profile.SavedPlace("BUas", 51.5860, 4.7930)) }
        val now = System.currentTimeMillis() / 1000.0
        val dep = now + 540
        val r1 = nl.haltewekker.data.Ride(tripId = "probe-306", line = "306", name = "306", isTrain = false, departure = dep, scheduledDeparture = dep,
            arrival = dep + 1500, scheduledArrival = dep + 1500, fromStop = "Veghel, Bolkenplein", fromId = "probe:bk", toStop = "Eindhoven Centraal",
            walkBefore = 5, fromLat = 51.6150, fromLon = 5.5402, toLat = 51.4433, toLon = 5.4814, mode = "BUS")
        val r2 = nl.haltewekker.data.Ride(tripId = "probe-ic", line = "IC", name = "Intercity", isTrain = true, departure = dep + 1800, scheduledDeparture = dep + 1800,
            arrival = dep + 4200, scheduledArrival = dep + 4200, fromStop = "Eindhoven Centraal", fromId = "probe:ehv", toStop = "Breda",
            platform = "3", walkBefore = 4, fromLat = 51.4433, fromLon = 5.4814, toLat = 51.5953, toLon = 4.7800, mode = "RAIL")
        val t = nl.haltewekker.data.DoorTrip(listOf(r1, r2), dep - 300, dep + 4800)
        val buas = nl.haltewekker.profile.SavedPlace("BUas", 51.5860, 4.7930)
        kotlinx.coroutines.delay(2500)
        when {
            k == "dock" -> {
                fun shift(x: nl.haltewekker.data.DoorTrip, s: Double) = nl.haltewekker.data.DoorTrip(x.rides.map { it.copy(tripId = it.tripId + "-" + s.toInt(),
                    departure = it.departure + s, scheduledDeparture = it.scheduledDeparture + s, arrival = it.arrival + s, scheduledArrival = it.scheduledArrival + s) }, x.start + s, x.end + s)
                TripDockStore.dock(context, t, "BUas", listOf(shift(t, -420.0), shift(t, 1800.0), shift(t, 3600.0)), place = buas)
            }
            k == "ride" -> { RideService.start(context, t, "BUas", 0, null); kotlinx.coroutines.delay(1500); full = Full.RIDE }
            k == "change" -> { RideService.start(context, t, "BUas", 0, null); kotlinx.coroutines.delay(2500)
                RideStore.update(context) { it.copy(index = 1, vehicleTripId = null) }; full = Full.RIDE }
            k == "plan" -> { planDir = null; planPlace = null; planNearby = false; page(Page.PLAN) }
            k == "stops" -> { planDir = null; planPlace = null; planNearby = true; page(Page.PLAN) }
            k == "you" -> tab(NavCore.Tab.YOU)
            k.startsWith("you:") -> youOpen(k.removePrefix("you:"))
            k == "friends" -> {
                tab(NavCore.Tab.FRIENDS)
                val st = nl.haltewekker.friends.FriendStore
                if (!st.hasAccount) try { st.create("Sam") } catch (_: Exception) {}
                if (nl.haltewekker.friends.TestFriendBot.account.value == null) nl.haltewekker.friends.TestFriendBot.add()
                for (i in 0 until 12) {
                    kotlinx.coroutines.delay(1500)
                    try { st.syncAndWait(nl.haltewekker.friends.FriendStore.Why.SCREEN) } catch (_: Exception) {}
                    st.book.value?.incoming?.firstOrNull()?.let { st.accept(it.id) }
                    if (st.hasFriends) break
                }
                st.answerTravel(true)
                nl.haltewekker.friends.FriendTimetables.answer(true)
                if (nl.haltewekker.friends.TestFriendBot.trip.value == null) nl.haltewekker.friends.TestFriendBot.pretendTravel()
            }
        }
    }
    LaunchedEffect(ride == null) { if (ride == null && full == Full.RIDE) full = null }
    // (0.17.0, iOS 0.50.0) a friend's face tapped on the Trips map: their page, on the Friends tab
    val faceTapped by nl.haltewekker.ui.friends.FriendsOverMap.tapped.collectAsState()
    LaunchedEffect(faceTapped) { if (faceTapped != null && nav.tab != NavCore.Tab.FRIENDS) tab(NavCore.Tab.FRIENDS) }
    // (0.10.26, iOS 0.43.5) the trip you picked, docked at the bottom until you're on board
    val dock by TripDockStore.docked.collectAsState()
    // (0.14.0, iOS 0.47.0) a trip planned for later (Plan › When › By train) is still in the dock in the morning, and is
    // watched from 20 minutes before you leave
    LaunchedEffect(Unit) { TripDockStore.restore(context) }
    // (0.19.x) What to wear's widget shows Now while there's a ride or a docked trip: told when one comes or goes
    LaunchedEffect(ride?.trip?.id, ride?.finished, dock?.trip?.id, dock?.planned) { nl.haltewekker.widget.WearWidget.updateAll(context) }
    LaunchedEffect(dock?.planned) {
        while (TripDockStore.docked.value?.planned == true) {
            TripDockStore.due(context)
            kotlinx.coroutines.delay(30_000)
        }
    }
    // (0.10.3, iOS 0.42.4) the trip started by itself while Fastest trip watched: the ride screen takes over; (0.10.26)
    // also while it waited in the dock, whatever tab was in front
    LaunchedEffect(ride?.startedAt) {
        val wasDocked = TripDockStore.docked.value != null
        if (ride != null && TripDockStore.docked.value?.planned != true) TripDockStore.clear(context, stopWatching = false)
        if (ride?.auto == true && (nav.page == Page.PLAN || wasDocked) && full != Full.SETUP && full != Full.TEST_SETUP) full = Full.RIDE
    }
    // made smaller holds while it doesn't ring: the alarm opens the ride full again (iOS RideBar.keepsSmall)
    LaunchedEffect(ride?.phase) { if (ride?.phase == Phase.ALARM && full != Full.SETUP && full != Full.TEST_SETUP) full = Full.RIDE }
    LaunchedEffect(asked) {
        if (asked == MainActivity.SCREEN_DAY && profile.setupDone) act(NavCore.Action.Open(NavCore.Tab.YOU, Page.DAY))
        if (asked == MainActivity.SCREEN_FRIENDS && profile.setupDone) tab(NavCore.Tab.FRIENDS)
        if (asked == MainActivity.SCREEN_WEAR && profile.setupDone) act(NavCore.Action.Open(NavCore.Tab.TRIPS, Page.WEAR))
        MainActivity.asked.value = null
    }

    // (0.21.3, iOS 0.54.3 `FarStart`) "I'm on it" far from the stop with no bus or train it knows you're on: asked first
    var farAsk by remember { mutableStateOf<Pair<nl.haltewekker.data.DoorTrip, String>?>(null) }
    fun start(t: nl.haltewekker.data.DoorTrip, to: String, index: Int = 0, resumed: nl.haltewekker.auto.ResumeOffer? = null, sure: Boolean = false) {
        if (!Perms.location(context)) { tab(NavCore.Tab.YOU); return }
        val stop = t.rides.getOrNull(index)?.from
        val here = Locator.last(context)
        val m = if (stop != null && here != null) nl.haltewekker.core.Geo.metres(here, stop) else null
        val known = FarStartGate.take()
        if (index == 0 && resumed == null && nl.haltewekker.travel.FarStart.asks(m, vehicleKnown = known, sure = sure)) {
            nl.haltewekker.logs.FieldLog.ride("start · asked first · no vehicle · its stop ${nl.haltewekker.logs.FieldFormat.metres(m)} from you")
            farAsk = t to to
            return
        }
        RideService.start(context, t, to, index, resumed)
        full = Full.RIDE
    }
    farAsk?.let { (t, to) ->
        val f = t.first
        val m = Locator.last(context)?.let { h -> f.from?.let { nl.haltewekker.core.Geo.metres(h, it) } } ?: nl.haltewekker.travel.FarStart.FAR
        nl.haltewekker.ui.ds.DSAlert(onDismissRequest = { farAsk = null },
            title = { androidx.compose.material3.Text(nl.haltewekker.travel.FarStart.title(m)) },
            text = { androidx.compose.material3.Text(nl.haltewekker.travel.FarStart.body(if (f.isTrain) "the train" else "the ${f.line}", f.fromStop)) },
            confirmButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { farAsk = null; start(t, to, sure = true) }) { androidx.compose.material3.Text(nl.haltewekker.travel.FarStart.YES) } },
            dismissButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { farAsk = null }) { androidx.compose.material3.Text(nl.haltewekker.travel.FarStart.NO) } })
    }

    // (relay 2026-11-27) a live link someone sent you, opened here
    val liveView by nl.haltewekker.friends.LiveView.view.collectAsState()
    if (liveView != null) { nl.haltewekker.ui.friends.LiveViewScreen(onClose = { nl.haltewekker.friends.LiveView.close() }); return }

    if (full == Full.TEST_SETUP) {
        SetupScreen(test = true, onDone = { full = null; tab(NavCore.Tab.TRIPS) }, onCancel = { TestSetup.cancel(context); full = null; tab(NavCore.Tab.YOU) })
        return
    }
    if (!profile.setupDone || full == Full.SETUP) {
        SetupScreen(onDone = { full = null; tab(NavCore.Tab.TRIPS) }, onCancel = if (profile.setupDone) ({ full = null; tab(NavCore.Tab.YOU) }) else null)
        return
    }
    val r = ride
    // (0.13.0, iOS 0.46.0) system back (and the predictive back gesture): the page you're on, then the tab's top, then
    // Trips; at the top of Trips it leaves the app. The screens' own handlers (a friend's page, a sub page) come first.
    // It never clears the dock or stops the watching (× does).
    androidx.activity.compose.BackHandler(enabled = full == null && NavCore.reduce(nav, NavCore.Action.Back).handled) { back() }
    // (0.15.0, iOS 0.48.0, overhaul 3.2) the dock, open: the docked trip in a sheet over the tabs (no longer Plan, which
    // was titled "Fastest trip"); swiped down or back, it's in the dock again, still watched
    var openDock by rememberSaveable { mutableStateOf(false) }
    // (0.14.0) Plan opened from a trip planned for later: on its trains (When › By train)
    var planByTrain by remember { mutableStateOf(false) }
    val onRide = full == Full.RIDE && r != null
    // (0.12.0, iOS 0.45.0) one dock at the bottom of every tab: the trip you picked (not on Plan opened from the dock,
    // which is that trip open), or the ride made smaller; (0.13.0) above the tab bar, never over the ride
    val showDock = r == null && dock != null && !onRide
    val showRideDock = r != null && !onRide
    if (onRide && r != null) {
        RideScreen(r, onBack = { full = null })
    } else {
    androidx.compose.foundation.layout.Column(androidx.compose.ui.Modifier.fillMaxSize()) {
    androidx.compose.foundation.layout.Box(androidx.compose.ui.Modifier.weight(1f).fillMaxWidth()
        .consumeWindowInsets(androidx.compose.foundation.layout.WindowInsets.navigationBars)) {
    when (nav.page) {
        Page.PLAN -> PlanScreen(planDir, canStart = r == null, place = planPlace, onBack = { planByTrain = false; planNearby = false; back() },
            onStart = { t, to -> start(t, to) }, onDocked = { planByTrain = false; planNearby = false; back() },
            byTrain = planByTrain, nearby = planNearby)
        Page.YEAR -> nl.haltewekker.ui.screens.YearScreen(onBack = { back() })
        Page.WEAR -> nl.haltewekker.ui.screens.WearScreen(onBack = { back() },
            onPlan = { planDir = null; planPlace = null; planNearby = false; page(Page.PLAN) })
        Page.DAY -> DayScreen(onBack = { back() }, onSettings = { tab(NavCore.Tab.YOU) }, canStart = r == null,
            onStart = { t, to -> start(t, to) })
        Page.CALENDARS -> CalendarsScreen(onBack = { back() })
        Page.WEEK -> WeekScreen(onBack = { back() })
        Page.LEADERBOARD -> nl.haltewekker.ui.screens.LeaderboardPage(onBack = { back() })
        Page.TIPS -> nl.haltewekker.ui.screens.TipsPage(onBack = { back() })
        else -> when (val topic = nav.page?.let { nl.haltewekker.ui.screens.topicOf(it) }) {
            null -> when (nav.tab) {
            // (0.17.0, iOS 0.50.0, overhaul 3.4) Friends is a page of its own (no longer the home map with a Friends
            // sheet over it); its faces stay on the Trips map, a face tapped there opens their page here
            NavCore.Tab.FRIENDS -> nl.haltewekker.ui.friends.FriendsScreen(onBack = { back() }, canStart = r == null,
                onStart = { t, to -> start(t, to) }, full = true, toTop = toTop)
            NavCore.Tab.TRIPS -> HomeScreen(r, onPlan = { planDir = it; planPlace = null; planNearby = false; page(Page.PLAN) },
                onStops = { planDir = null; planPlace = null; planNearby = true; page(Page.PLAN) },
                onRide = { full = Full.RIDE }, onStart = { t, to -> start(t, to) }, onSettings = { tab(NavCore.Tab.YOU) },
                onDay = { page(Page.DAY) }, onResume = { o -> ResumeStore.set(context, null); start(o.trip, o.destination, o.leg, o) },
                onFriends = { tab(NavCore.Tab.FRIENDS) }, onYear = { youOpen(Page.YEAR) }, onPlanTo = { p -> planDir = null; planPlace = p; planNearby = false; page(Page.PLAN) },
                onWear = { page(Page.WEAR) }, tabs = true, toTop = toTop)
            // (0.18.0, iOS 0.51.0, overhaul 3.5) the You tab's top: each row a page of the tab (`YouNav`)
            NavCore.Tab.YOU -> SettingsScreen(onOpen = { youOpen(it) }, toTop = toTop)
            }
            // a settings topic, a page of the You tab: what it opens (Calendars, Your week) is the second level
            else -> nl.haltewekker.ui.screens.SettingsTopicScreen(topic, onBack = { back() }, onSetup = { full = Full.SETUP },
                onTestSetup = { if (TestSetup.start(context)) full = Full.TEST_SETUP }, onDay = { page(Page.DAY) },
                onCalendars = { page(Page.CALENDARS) }, onWeek = { page(Page.WEEK) }, onFriends = { tab(NavCore.Tab.FRIENDS) })
        }
    }
    }
    // the dock sits above the tab bar: the bar keeps the navigation bar's inset, not the dock
    androidx.compose.foundation.layout.Box(androidx.compose.ui.Modifier.fillMaxWidth()
        .consumeWindowInsets(androidx.compose.foundation.layout.WindowInsets.navigationBars)) {
        androidx.compose.foundation.layout.Column {
            val dk = dock
            if (showDock && dk != null) TripDockBar(dk, riding = r != null,
                onOpen = {
                    // a trip for later opens Plan on its trains; one to catch now, the dock open (a sheet)
                    if (dk.planned) { planDir = null; planPlace = dk.place; planByTrain = true; planNearby = false; page(Page.PLAN) } else openDock = true
                },
                onStart = { t -> start(t, dk.to) },
                // (0.19.1) its train ends before your stop: Plan from here, now, to the same place (the planner as always)
                onAnother = { _ -> planDir = null; planPlace = dk.place; planByTrain = false; planNearby = false; page(Page.PLAN) })
            // (0.15.0, iOS 0.48.0) after ×: "07:12 trip cleared · Undo"
            val undo by TripDockStore.undo.collectAsState()
            undo?.let { u ->
                if (dock == null && r == null) androidx.compose.runtime.key(u.at) {
                    nl.haltewekker.ui.theme.DS.Toast(u.text, androidx.compose.ui.Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                        onUndo = { TripDockStore.undo(context) }, seconds = nl.haltewekker.travel.OpenTrip.UNDO_SECONDS,
                        onDone = { TripDockStore.dropUndo(u) })
                }
            }
            if (showRideDock && r != null) {
                val settings by app.store.settings.collectAsState()
                TripDockRide(r, settings.ringAtStop) { full = Full.RIDE }
            }
        }
    }
    MainTabBar(nav.tab) { t -> if (t == nav.tab) toTop++; act(NavCore.Action.Select(t)) }
    }
    // (0.15.0, iOS 0.48.0) the dock, open: over the tabs, the dock and the tab bar under it
    val dkOpen = dock
    if (openDock && dkOpen != null && !dkOpen.planned && r == null) OpenDockSheet(dkOpen, onClose = { openDock = false; TripDockStore.rewatch(context) },
        onStart = { t, to -> openDock = false; start(t, to) })
    }
    // the open dock closes once there's nothing in the dock, a ride runs, or the walk opens over everything
    LaunchedEffect(dock == null, r == null) { if (dock == null || r != null) openDock = false }
    // (0.10.0, iOS 0.41) walking with arrows, over whatever screen opened it
    val walk by nl.haltewekker.ui.screens.WalkNav.target.collectAsState()
    walk?.let { w -> nl.haltewekker.ui.screens.WalkScreen(w) { nl.haltewekker.ui.screens.WalkNav.close() } }
    LaunchedEffect(walk) { if (walk != null) openDock = false }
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
                    is nl.haltewekker.widget.IntentActions.Outcome.Refuse -> { toast = o.why; if (RideStore.state.value != null) full = Full.RIDE }
                    else -> {
                        planDir = when (k) { nl.haltewekker.ui.Shortcuts.HOME -> Direction.HOME; nl.haltewekker.ui.Shortcuts.SCHOOL -> Direction.TO_SCHOOL; else -> null }
                        planNearby = false; page(Page.PLAN)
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
                    nl.haltewekker.widget.IntentActions.Start.ALREADY_RUNNING -> if (RideStore.state.value != null) full = Full.RIDE
                    nl.haltewekker.widget.IntentActions.Start.START_NOW -> if (next != null && dest != null) start(next, if (dir == Direction.HOME) "Home" else dest.name)
                    else -> { planDir = dir; planNearby = false; page(Page.PLAN) }
                }
            }
        }
    }
    if (busNow) nl.haltewekker.ui.BusNowDialog { busNow = false }
    // (0.10.26, iOS 0.43.5) "Was the 305 full?" from its notification, over whatever is open (the ride too)
    val busyAsk by nl.haltewekker.travel.BusyStore.prompt.collectAsState()
    busyAsk?.let { p ->
        val (title, body) = nl.haltewekker.travel.BusyBus.ask(p.line)
        nl.haltewekker.ui.ds.DSAlert(onDismissRequest = { nl.haltewekker.travel.BusyStore.answer(context, null) },
            title = { androidx.compose.material3.Text(title) }, text = { androidx.compose.material3.Text(body) },
            confirmButton = {
                androidx.compose.foundation.layout.Row {
                    for (lv in nl.haltewekker.travel.BusyBus.Level.values().reversed()) {
                        nl.haltewekker.ui.ds.DSTextButton(onClick = { nl.haltewekker.travel.BusyStore.answer(context, lv) }) { androidx.compose.material3.Text(lv.word) }
                    }
                }
            },
            dismissButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { nl.haltewekker.travel.BusyStore.answer(context, null) }) { androidx.compose.material3.Text("Not now") } })
    }
    widgetStop?.let { s -> nl.haltewekker.ui.StopSheet(s) { MainActivity.stop.value = null } }
    toast?.let { t -> LaunchedEffect(t) { android.widget.Toast.makeText(context, t, android.widget.Toast.LENGTH_LONG).show(); toast = null } }
    nl.haltewekker.ui.friends.FriendBannerHost { chat -> chat?.let { nl.haltewekker.friends.FriendChats.toOpen.value = it }; full = null; tab(NavCore.Tab.FRIENDS) }
}

/**
 * (0.15.0, iOS 0.48.0 `GoViewNew` as a sheet, overhaul 3.2) The dock, open: the docked trip over the tabs (it was Plan,
 * titled "Fastest trip"). Its other times and ways, Walk there, "I'm on it"; a tap on another one and Take docks that one
 * instead. Swipe it down, its chevron or back: the trip is in the dock again, still watched (`OpenTrip.onClose`).
 */
@Composable
private fun OpenDockSheet(d: TripDockStore.Docked, onClose: () -> Unit, onStart: (nl.haltewekker.data.DoorTrip, String) -> Unit) {
    // (0.19.8, iOS 0.52.3 `DockSheet`) opened in place over the same home: half up first (the stop and its wait, the home
    // map above it), then all the way; swiped down, the dock again. No map of its own.
    val state = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = false)
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val close: () -> Unit = { scope.launch { state.hide() }.invokeOnCompletion { onClose() } }
    // (0.16.0) back is ours, not the sheet's own: the pages inside it (a stop, the stops around you) close first
    // (`SheetPages`), then the sheet (its own back handling sits before ours in the window, so it is off)
    // (0.20.0) iOS's large sheet: below the status bar with the map's edge showing above it, its own grabber
    androidx.compose.material3.ModalBottomSheet(onDismissRequest = onClose, sheetState = state,
        modifier = androidx.compose.ui.Modifier.windowInsetsPadding(androidx.compose.foundation.layout.WindowInsets.statusBars).padding(top = 10.dp),
        containerColor = nl.haltewekker.ui.theme.DS.t.surface,     // (0.22.0, T2) the chosen trip page's own colour
        scrimColor = androidx.compose.ui.graphics.Color.Transparent,      // (0.19.8) the home map stays in plain sight
        dragHandle = {
            androidx.compose.foundation.layout.Box(androidx.compose.ui.Modifier.padding(top = 6.dp, bottom = 4.dp)
                .size(width = 36.dp, height = 5.dp).clip(androidx.compose.foundation.shape.CircleShape)
                .background(nl.haltewekker.ui.theme.DS.t.secondary.copy(alpha = 0.45f)))
        },
        properties = androidx.compose.material3.ModalBottomSheetProperties(shouldDismissOnBackPress = false)) {
        // the sheet's window has its own back dispatcher (a ComponentDialog): the handlers inside go to it
        val view = androidx.compose.ui.platform.LocalView.current
        val owner = remember(view) { view.findViewTreeOnBackPressedDispatcherOwner() }
        val plan: @Composable () -> Unit = {
            // at the trip itself: back closes the sheet (the trip goes back to the dock); PlanScreen's pages come after
            // this one, so they go first while open
            androidx.activity.compose.BackHandler { close() }
            nl.haltewekker.ui.screens.PlanScreen(null, canStart = true, place = d.place, onBack = close, onStart = onStart,
                docked = d.trip, onDocked = close, inSheet = true)
        }
        if (owner != null) androidx.compose.runtime.CompositionLocalProvider(
            androidx.activity.compose.LocalOnBackPressedDispatcherOwner provides owner) { plan() }
        else plan()
    }
}
