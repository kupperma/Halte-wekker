package nl.haltewekker.ui.screens

import androidx.compose.foundation.layout.heightIn
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.foundation.horizontalScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import nl.haltewekker.ui.ds.Symbol
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.LocationOn
import androidx.compose.material.icons.outlined.LocationOn as LocationOnOutlined
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.graphics.toArgb
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.material.icons.filled.Close
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import nl.haltewekker.App
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.core.Iso
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.map.LiveMap
import nl.haltewekker.ride.RideState
import nl.haltewekker.ui.BigButton
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Direction
import nl.haltewekker.ui.Fmt
import nl.haltewekker.ui.Header
import nl.haltewekker.ui.HomeModel
import nl.haltewekker.ui.LinePill
import nl.haltewekker.ui.Locator
import nl.haltewekker.ui.Note
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.TripRow
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.core.HomeFollow
import nl.haltewekker.core.HomeSearchCore
import nl.haltewekker.ui.ds.Button
import nl.haltewekker.auto.AutoStart
import nl.haltewekker.auto.ResumeOffer
import nl.haltewekker.auto.ResumeStore
import nl.haltewekker.auto.TripResume
import nl.haltewekker.profile.TestSetup
import nl.haltewekker.ride.RideBar
import nl.haltewekker.ride.Phase
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.compose.foundation.shape.RoundedCornerShape

/** The home: the live map, the next trip to school or home, Fastest trip, and the departures around you. */
@Composable
fun HomeScreen(ride: RideState?, onPlan: (Direction?) -> Unit, onRide: () -> Unit, onStart: (DoorTrip, String) -> Unit, onSettings: () -> Unit,
               onDay: () -> Unit, onResume: (ResumeOffer) -> Unit, onFriends: () -> Unit = {}, onYear: () -> Unit = {},
               friendsOpen: Boolean = false, friendsFull: Boolean = false, onFriendsClose: () -> Unit = {},
               onPlanTo: (nl.haltewekker.profile.SavedPlace?) -> Unit = { onPlan(null) }, onWear: () -> Unit = {},
               onStops: () -> Unit = {},
               tabs: Boolean = false, toTop: Int = 0) {
    val context = LocalContext.current
    val app = context.applicationContext as App
    val model: HomeModel = viewModel()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val settings by app.store.settings.collectAsState()
    val profile by app.store.profile.collectAsState()
    val here by model.here.collectAsState()
    var vehicleCard by remember { mutableStateOf<String?>(null) }
    val dots by model.dots.collectAsState()
    val deps by model.departures.collectAsState()
    val next by model.next.collectAsState()
    val unsure by model.unsure.collectAsState()
    val loading by model.nextLoading.collectAsState()
    val dir by model.direction.collectAsState()
    val scope = rememberCoroutineScope()
    var now by remember { mutableDoubleStateOf(Iso.now()) }
    val resume by ResumeStore.offer.collectAsState()
    val testLive by TestSetup.live.collectAsState()
    LaunchedEffect(Unit) { ResumeStore.load(context) }
    // (A8.1, iOS 0.40.0 / 0.40.2) search and Friends are sheets over this map, one at a time
    var searchOpen by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf(false) }
    var searchUp by remember { androidx.compose.runtime.mutableStateOf(false) }
    val search = remember { SearchState() }
    val sheet = searchOpen || friendsOpen
    val focus by model.focus.collectAsState()
    val friendsLayer by nl.haltewekker.ui.friends.FriendsOverMap.layer.collectAsState()
    val friendPictures by nl.haltewekker.friends.FriendStore.pictures.collectAsState()
    androidx.activity.compose.BackHandler(enabled = searchOpen && !friendsOpen) {
        if (search.place != null) { search.place = null; search.trips = emptyList() } else { searchOpen = false; search.q = "" }
    }
    // (0.20.1) the next trip’s arrival is that place's chip ETA as soon as it's in (not at the loop's next turn)
    LaunchedEffect(next.firstOrNull()?.id, dir) {
        next.firstOrNull()?.let { ChipEtas.note(if (dir == Direction.TO_SCHOOL) "school" else "home", it.end) }
    }
    // (0.19.5) the ETA on every place chip: the next trip's for where it goes, the planner's for the other place
    LaunchedEffect(Unit) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                val p = app.store.profile.value
                val d = model.direction.value
                val going = if (d == Direction.TO_SCHOOL) "school" else "home"
                if (model.next.value.isNotEmpty()) ChipEtas.note(going, model.next.value.first().end)
                val other = listOfNotNull(p.home?.let { "home" to it }, p.school?.let { "school" to it }).filter { it.first != going }
                ChipEtas.refresh(other, model.here.value)
                delay(if (model.here.value == null) 10_000 else 60_000)
            }
        }
    }
    // (0.19.2, iOS 0.52.2 `HomeFollow`) the map follows you: at a launch, back after a long gap, and while a ride or a
    // docked trip is under way; a pan stops it, the locate button brings it back. Without location: as it was.
    var following by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf(
        HomeFollow.atStart(Locator.granted(context), cold = true, awayFor = null, wasFollowing = false, riding = false)) }
    val dockedNow by nl.haltewekker.ui.TripDockStore.docked.collectAsState()
    val ridingNow = ride != null || dockedNow != null
    val ridingLatest by rememberUpdatedState(ridingNow)
    LaunchedEffect(ridingNow) {
        if (ridingNow) following = HomeFollow.atStart(Locator.granted(context), cold = false, awayFor = null, wasFollowing = following, riding = true)
    }
    var awaySince by remember { androidx.compose.runtime.mutableStateOf<Double?>(null) }
    LifecycleResumeEffect(Unit) {
        awaySince?.let { a ->
            following = HomeFollow.atStart(Locator.granted(context), cold = false, awayFor = Iso.now() - a, wasFollowing = following, riding = ridingLatest)
        }
        awaySince = null
        onPauseOrDispose { awaySince = Iso.now() }
    }
    LifecycleResumeEffect(Unit) {
        // auto-home reached school: the next trip goes home
        if (AutoStart.takeDirection(context) != null) { model.pick(Direction.HOME); scope.launch { model.refreshNext(true) } }
        onPauseOrDispose {}
    }

    // Everything below runs only while the home is in front.
    LaunchedEffect(Unit) {
        if (model.here.value == null) model.here.value = Locator.last(context)
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            launch { Locator.updates(context, 5000, 25f, netBackup = true).collect {     // (0.23.2, P3) the network as the GPS's backup
                model.here.value = GeoPoint(it.latitude, it.longitude); model.noteFix(it)
                model.meFix = nl.haltewekker.live.WaitVehicle.Me(GeoPoint(it.latitude, it.longitude), it.time / 1000.0,
                    if (it.hasAccuracy()) it.accuracy.toDouble() else -1.0, if (it.hasSpeed()) it.speed.toDouble() else null)
            } }
            // (A8.1, iOS 0.40.3) the vehicle you wait for or ride: its whole trip every 30 s, placed (gliding) every second
            launch { while (true) { model.refreshFocus(settings.realPositions); delay(10_000) } }
            launch { while (true) { model.stepFocus(settings.realPositions, settings.busPosition == "estimated"); delay(1_000) } }
            launch { while (true) { now = Iso.now(); model.refreshBoard(); model.refreshNext(); delay(20_000) } }
            // (0.23.2, power P3 2.8, and-ui-L9) the dots move on every 5 s (P2: 3 s), asked every 30 s as before (`CalmMotion`)
            launch {
                var k = 0
                while (true) {
                    if (nl.haltewekker.core.CalmMotion.asks(k)) model.refreshVehicles(settings.realPositions) else model.moveOn()
                    k++; delay((nl.haltewekker.core.CalmMotion.MOVE_ON_EVERY * 1000).toLong())
                }
            }
        }
    }

    val dark = androidx.compose.foundation.isSystemInDarkTheme()
    val f = focus
    val focusDots = if (sheet || f == null) emptyList() else listOfNotNull(
        f.placed.ghost?.let { nl.haltewekker.map.MapDot("ghost", it, f.color, kind = "ghost") },
        f.placed.point?.let { nl.haltewekker.map.MapDot("focus:${f.ride.tripId}", it, f.color, f.label, "focus", f.placed.tag, if (f.placed.dim) 0.6 else 1.0) })
    val pins = when {
        searchOpen -> search.pins()
        sheet || f == null || f.stop == null -> emptyList()
        else -> listOf(nl.haltewekker.map.MapPin("mystop", f.stop, "${f.label} · ${Fmt.time(f.ride.departure)}", f.color,
            sub = f.reason ?: ""))
    }
    val fl = friendsLayer.takeIf { friendsOpen }
    // (0.17.0, iOS 0.50.0, overhaul 3.4) Friends is a tab of its own: with friends, their faces stay on this map
    // (travelling ones where they are, the ones on campus at school), without routes and without moving the map; a
    // face tapped opens their page on the Friends tab. Not while searching (that map is the way you pick).
    val homeFaces = nl.haltewekker.ui.friends.friendFaces()
    // (0.20.0, iOS's home) the map fills the screen, behind the status bar; the card is a sheet over it with three
    // detents like iOS's: peek (Plan and Stops around you), half (golden ratio: the card 38.2 %, the map 61.8 %) and
    // large. Drag its top to move it, tap the grabber to fold it down (or back up); it scrolls inside at large.
    val sheetState = remember { HomeSheet() }
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxSize().background(DS.t.page)) {
    val full = maxHeight
    val sheetH = sheetState.height(full)
    // (0.21.18, iOS 0.54.16 `MapCenter`) where the map and what covers it are (px in the window): follow-me, recenter
    // and framing centre in the part the search and chips at the top and the card or a vehicle's card at the bottom
    // leave free (the map's padding)
    var mapEdges by remember { androidx.compose.runtime.mutableStateOf<Pair<Float, Float>?>(null) }
    var topCover by remember { androidx.compose.runtime.mutableStateOf<Float?>(null) }
    var sheetTop by remember { androidx.compose.runtime.mutableStateOf<Float?>(null) }
    var cardTop by remember { androidx.compose.runtime.mutableStateOf<Float?>(null) }
    val pxPerDp = androidx.compose.ui.platform.LocalDensity.current.density
    val free = run {
        val e = mapEdges
        if (e == null || searchOpen || fl != null || sheet) nl.haltewekker.core.MapCenter.Insets.ZERO
        else nl.haltewekker.core.MapCenter.insets(e.first.toDouble(), e.second.toDouble(), topCover?.toDouble(),
            listOfNotNull(sheetTop, if (vehicleCard != null) cardTop else null).minOrNull()?.toDouble(), gap = nl.haltewekker.core.MapCenter.GAP * pxPerDp)
    }
    Column(Modifier.fillMaxSize()) {
        // (0.21.25, iOS 0.54.23 `MapCameraPolicy`) while the search or Friends frame the map, follow-me waits (it pulled
        // the map back to you at the route's zoom) and a hand on that map leaves the home's following as it was: back
        // on the home it follows you again at street zoom, or the map is where you had it
        val frameNow = when { fl != null -> fl.frame; searchOpen -> search.frame(); else -> emptyList() }
        val frameId = if (fl == null && searchOpen) search.shown()?.id else null
        Box(Modifier.fillMaxWidth().weight(1f).onGloballyPositioned { c ->
            val y = c.positionInWindow().y
            mapEdges = y to (y + c.size.height)
        }) {
            LiveMap(Modifier.fillMaxSize(), padTop = free.top, padBottom = free.bottom, centre = here ?: profile.home?.point, me = here, dots = if (friendsOpen) emptyList() else dots,
                focus = focusDots, pins = pins, lines = if (searchOpen) search.lines() else emptyList(),
                faces = fl?.pins ?: if (searchOpen) emptyList() else homeFaces, pictures = friendPictures, stops = fl?.stops ?: emptyList(),
                frame = frameNow, frameId = frameId,
                frameMode = if (searchOpen) nl.haltewekker.map.FrameMode.IF_OUTSIDE else nl.haltewekker.map.FrameMode.FIT,
                cover = fl?.cover ?: if (searchOpen) (if (searchUp) 0.92 else 0.5) else if (sheet) 0.0 else (sheetH / full).toDouble(), dark = dark, accent = DS.t.accent.toArgb(),
                onTap = { id ->
                    when {
                        id.startsWith("face:") -> nl.haltewekker.ui.friends.FriendsOverMap.tapped.value = id.removePrefix("face:")
                        id.startsWith("hit:") -> search.hits.firstOrNull { "hit:${it.id}" == id }?.let { h -> search.pick(nl.haltewekker.profile.SavedPlace(h.name, h.lat, h.lon)) }
                        // (0.19.9, iOS 0.52.5) a bus or train: its small card, "I'm on this one"
                        !id.startsWith("stop:") && id != "ghost" && !searchOpen -> vehicleCard = id.removePrefix("focus:")
                    }
                }, follow = following && !sheet && frameNow.isEmpty(), onHandMove = { if (frameNow.isEmpty()) following = false }) { sw, ne, z -> model.setBounds(sw, ne, z) }
            // (0.19.9, iOS 0.52.5) the tapped bus or train's card, over the map's foot (the follow button waits)
            vehicleCard?.let { id ->
                VehicleCardOver(id, model, ride == null, Modifier.align(Alignment.BottomCenter).padding(bottom = sheetH).padding(12.dp)
                    .onGloballyPositioned { cardTop = it.positionInWindow().y }, onStart = onStart) { vehicleCard = null }
            }
            if (!sheet) {
            // (0.13.0, iOS 0.46.0) with the tabs, Settings is the You tab and Friends its own tab: their buttons went
            if (!tabs) {
            IconButton(onClick = onSettings, modifier = Modifier.statusBarsPadding().padding(8.dp).align(Alignment.TopEnd)
                .clip(CircleShape).background(DS.t.surface)) {
                DS.Symbol("gearshape", size = 22.dp, tint = DS.t.text, label = "Settings")
            }
            // A3: Friends, with requests and new lines as a badge
            nl.haltewekker.ui.friends.FriendsHomeButton(Modifier.statusBarsPadding().padding(top = 8.dp, end = 60.dp).align(Alignment.TopEnd), onFriends)
            }
            // (A8.1, iOS 0.40.0) search over this map; (0.19.5) a neutral search bar and your places, each with its ETA
            HomeTop(Modifier.statusBarsPadding().padding(top = 8.dp, start = DS.edge, end = if (tabs) DS.edge else 112.dp).align(Alignment.TopStart)
                .onGloballyPositioned { topCover = it.positionInWindow().y + it.size.height },
                here = here, onSearch = { search.q = ""; search.place = null; searchOpen = true; searchUp = false }, onPlace = { onPlanTo(it) })
            // (0.20.0, iOS's home) the round map buttons on the right, under the search bar and chips: what to wear, follow me
            Column(Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(top = 128.dp, end = DS.edge), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                RoundMapButton("cloud.sun", "What to wear", false, onWear)
                // (0.19.2) follow me: filled while the map follows you; tapped, it follows you again (or stops)
                if (Locator.granted(context) && vehicleCard == null) RoundMapButton("location.fill", if (following) "Following your location. Tap to stop following" else "Follow my location",
                    following) { following = !following }
            }
            // (0.12.0, iOS 0.45.0) the ride made smaller is the dock at the bottom now (`TripDockRide`), not a bar up here
            }
            // (0.19.5, iOS 0.53.0) search: the map dimmed, the From/To card, the next trip, your places
            if (searchOpen) {
                val target = model.target(dir)
                val docked0 by nl.haltewekker.ui.TripDockStore.docked.collectAsState()
                val predicted = next.firstOrNull()?.takeIf { ride == null && docked0 == null && target != null && it.start > Iso.now() - 60 }
                SearchStart(search, predicted, target, target?.name ?: "", onTake = { t ->
                    val tg = target ?: return@SearchStart
                    searchOpen = false; search.q = ""
                    if (!nl.haltewekker.ui.TripDockStore.plan(context, t, tg.name, tg, next, verb = "take")) onStart(t, tg.name)
                }, onMore = { p -> searchOpen = false; search.q = ""; onPlanTo(p) },
                    onPicked = { p -> searchOpen = false; search.q = ""; onPlanTo(p) }, onClose = { searchOpen = false; search.q = "" })
            }
        }
    }
        if (!sheet) Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(sheetH)
            .onGloballyPositioned { sheetTop = it.positionInWindow().y }
            .shadow(12.dp, RoundedCornerShape(topStart = DS.sheetRadius, topEnd = DS.sheetRadius))
            .clip(RoundedCornerShape(topStart = DS.sheetRadius, topEnd = DS.sheetRadius)).background(DS.t.page)) {
            // the grabber: drag the card up or down; a tap folds it (iOS 0.52.2)
            Box(Modifier.fillMaxWidth().height(22.dp)
                .pointerInput(full) {
                    detectVerticalDragGestures(onDragEnd = { sheetState.settle(full) }) { _, dy ->
                        sheetState.drag(-dy / density, full)
                    }
                }
                .clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = if (sheetState.detent == HomeSheet.Detent.PEEK) "Show more" else "Show less") { sheetState.tap() }
                .semantics { contentDescription = "Card handle" }, contentAlignment = Alignment.Center) {
                Box(Modifier.size(width = 36.dp, height = 5.dp).clip(CircleShape).background(DS.t.secondary.copy(alpha = 0.45f)))
            }
        Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            // (0.18.0) Plan and the stops around you first, side by side, in sight without scrolling (they were under
            // the trip card, the school card, the travel cards and the share ask: below the fold). (0.15.0) Plan was
            // "Fastest trip" (that is the dock, open); (0.16.0, iOS 0.49.0) the stops: every stop you could walk to,
            // with when you'd be there (not on a bus or train)
            // (0.20.0, iOS) around you first: what leaves near you now (Plan and the stops are the chips over the map)
            Card {
                Header("Around you", if (deps.isEmpty()) null else "live where shown")
                if (deps.isEmpty()) Text(if (here == null) "Finding where you are…" else "Nothing yet.", color = DS.t.secondary)
                DepartureRows(deps, unsure, model, now)
            }
            if (testLive) Card {
                Text("Test setup", fontWeight = FontWeight.Bold, color = DS.t.text)
                Text("You're trying the setup as a new user.", color = DS.t.secondary)
                QuietButton("Back to my own") { TestSetup.backToOwn(context) }
            }
            // "Continue your trip" after ending one by hand before its last leg (iOS 0.26.2)
            val r = resume
            if (r != null && ride == null) {
                val leg = r.trip.rides.getOrNull(r.leg)
                val from = leg?.from
                val offered = leg != null && TripResume.offer(r.endedAt, now, idle = true, moving = model.moving(now),
                    metresToItsStop = from?.let { f -> here?.let { nl.haltewekker.core.Geo.metres(it, f) } })
                if (offered && leg != null) Card {
                    Header("Continue your trip?", "to ${r.destination}")
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        LinePill(leg.line, leg.kind); Spacer(Modifier.width(8.dp))
                        Text("${Fmt.time(leg.departure)} from ${leg.fromStop}", color = DS.t.text, modifier = Modifier.weight(1f))
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        QuietButton("Continue") { onResume(r) }
                        QuietButton("No") { ResumeStore.set(context, null) }
                    }
                }
            }
            // (0.13.0, iOS 0.46.0) with a trip in the dock (or a ride made smaller) the dock is that trip: the card with
            // the same buses goes until it's cleared
            val docked by nl.haltewekker.ui.TripDockStore.docked.collectAsState()
            if (!tabs || (docked == null && ride == null)) Card {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    // (0.19.5) only the one you picked is filled (the accent, white text): the time's own guess is not
                    val picked = model.picked()
                    nl.haltewekker.ui.ds.DSChip(picked && dir == Direction.TO_SCHOOL, { model.pick(Direction.TO_SCHOOL); scope.launch { model.refreshNext(true) } },
                        label = { Text("To school") }, enabled = profile.school != null)
                    nl.haltewekker.ui.ds.DSChip(picked && dir == Direction.HOME, { model.pick(Direction.HOME); scope.launch { model.refreshNext(true) } },
                        label = { Text("Home") }, enabled = profile.home != null)
                    Spacer(Modifier.weight(1f))
                    if (loading) CircularProgressIndicator(Modifier.size(18.dp), color = DS.t.secondary, strokeWidth = 2.dp)
                }
                val first = next.firstOrNull()
                val target = model.target(dir)
                when {
                    target == null -> Text(if (dir == Direction.TO_SCHOOL) "Set your school in Settings." else "Set your home in Settings.", color = DS.t.secondary)
                    // (Berlin, 0.24.0, B12) far away in Germany it plans nothing by itself (`HomeModel.refreshNext`): not "no
                    // trip found", but what to do instead
                    first == null && nl.haltewekker.core.Country.farInGermany(here, target.point) -> {
                        Text("Too far away to look up this trip by itself.", color = DS.t.secondary)
                        QuietButton("Plan a trip") { onPlan(dir) }
                    }
                    first == null && !loading -> Text("No trip found right now.", color = DS.t.secondary)
                    first != null -> {
                        val habits by nl.haltewekker.travel.HabitStore.book.collectAsState()
                        // (travel S6b, INV-27, plan-14) the docked trip shown here: the core's one leave clock, as the dock
                        // says it (`frame.dock.leaveAt` and its words); another trip: the planner's walk, as before
                        val travel by nl.haltewekker.ride.TravelHost.frame.collectAsState()
                        // (S6b fix) both counted at this card's `now`: the title by TripDock.leaveWords of the core's leaveAt,
                        // the walk line with the core's walk minutes and spare (DockLooks.walkLine)
                        val dockLeave = nl.haltewekker.travel.DockLooks.leave(first, travel.dock)
                        Text(dockLeave?.let { nl.haltewekker.travel.DockLooks.leaveWords(it.first, now) }
                            ?: "Leave ${Fmt.inMinutes(nl.haltewekker.travel.WalkWords.leave(first, habits), now)}",
                            style = nl.haltewekker.ui.theme.DSType.largeTitle, color = DS.t.text)
                        WalkLine(first, now, nl.haltewekker.travel.DockLooks.walkLine(first, travel.dock, habits, now))
                        FocusLine(focus, first)
                        TripRow(first, now) { onPlan(dir) }
                        // (0.10.24, design Wear2Entry) what to wear for this same ride; the row opens What to wear
                        WearEntryRow(first, dir == Direction.HOME, target.name, onWear)
                        // (A8, iOS 0.40) "Buses from <stop> ▾": the next departures from where you get on
                        FromStopFold(first, next.drop(1), target.planId) { t -> model.putFirst(t) }
                        // (A6, iOS 0.36–0.37) student OV, a change's record, rain on the walk, OV-fiets
                        TripNotes(first, next, now)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            QuietButton("More trips") { onPlan(dir) }
                            // (0.12.0, iOS 0.45.0) it docks the trip (watched till you're on board); it started the ride at once
                            if (ride == null) QuietButton(nl.haltewekker.travel.PlanPick.goTitle(Fmt.time(first.first.departure), first.last.toStop)) {
                                if (!nl.haltewekker.ui.TripDockStore.plan(context, first, target.name, target, next, verb = "take")) onStart(first, target.name)
                            }
                        }
                    }
                }
            }
            SchoolHomeCard(onDay = onDay, onSettings = onSettings)
            // (A6) works on your route, the last way home, your year in travel; "Help improve Haltewekker?" once
            HomeTravelCards(here, onYear)
            // (0.21.12) a newer version: calm, closed with ×, among the cards (never a pop-up); not during a ride
            if (ride == null) nl.haltewekker.ui.UpdateBanner()
            nl.haltewekker.ui.friends.ShareAskCard()
            if (!Locator.granted(context)) Note("Allow location (Settings) for the map around you, the stops near you and trips from where you are.")
            Text("Trips and times: Transitous (MOTIS). Live positions: OVapi and NS. Trains in Belgium: iRail (NMBS/SNCB open data). Germany: trips and live times from Transitous. Map: OpenFreeMap, © OpenStreetMap contributors.",
                color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(24.dp))
        }
    }
    if (friendsOpen) nl.haltewekker.ui.friends.FriendsScreen(onBack = onFriendsClose, canStart = ride == null, onStart = onStart, full = friendsFull, toTop = toTop)
    }
}

/** (A8.1, iOS 0.40.3) where the bus or train you wait for is: "Bus 306 · GPS 40 s · Arriving", "No GPS from this bus". */
@Composable
private fun FocusLine(f: HomeModel.Focus?, trip: DoorTrip) {
    if (f == null || f.onBoard || f.ride.tripId != trip.first.tripId) return
    val s = f.placed.shown
    val what = if (f.ride.isTrain) f.label else "Bus ${f.label}"
    val where = when (val h = s.here) {
        nl.haltewekker.live.RealFirst.Here.Arriving -> "Arriving"
        is nl.haltewekker.live.RealFirst.Here.Waiting -> nl.haltewekker.live.BusFusion.waitingText(h.leaves) { Fmt.time(it) }
        nl.haltewekker.live.RealFirst.Here.AtStop -> "It’s at your stop"
        null -> null
    }
    // (0.21.18) why there's no live position, not just that there's none (`LiveReason`)
    val tag = if (s.source == nl.haltewekker.live.RealFirst.Source.NONE) (f.reason ?: "No live position") else f.placed.tag.replaceFirstChar { it.uppercase() }
    Text(listOfNotNull(what, tag, where).joinToString(" · "), color = if (where != null) DS.t.accentText else DS.t.secondary,
        style = MaterialTheme.typography.bodySmall)
}



/**
 * (0.20.0) The home card's height, in three detents like iOS's sheet: peek (its first row), half (38.2 % of the
 * screen: the golden ratio, the map keeping 61.8 %) and large (88 %). Dragged, it follows the finger and settles on the
 * nearest detent; a tap on the grabber folds it to peek, or opens it to half from peek.
 */
@androidx.compose.runtime.Stable
class HomeSheet {
    enum class Detent { PEEK, HALF, LARGE }
    var detent by androidx.compose.runtime.mutableStateOf(Detent.HALF)
    private var dragged by androidx.compose.runtime.mutableStateOf<Float?>(null)
    private fun of(d: Detent, full: androidx.compose.ui.unit.Dp): Float = when (d) {
        Detent.PEEK -> 150f
        Detent.HALF -> full.value * 0.382f + 40f
        Detent.LARGE -> full.value * 0.88f
    }
    fun height(full: androidx.compose.ui.unit.Dp): androidx.compose.ui.unit.Dp =
        androidx.compose.ui.unit.Dp((dragged ?: of(detent, full)).coerceIn(of(Detent.PEEK, full), of(Detent.LARGE, full)))
    fun drag(dy: Float, full: androidx.compose.ui.unit.Dp) { dragged = (dragged ?: of(detent, full)) + dy }
    fun settle(full: androidx.compose.ui.unit.Dp) {
        val h = dragged ?: return
        detent = Detent.values().minBy { kotlin.math.abs(of(it, full) - h) }
        dragged = null
    }
    fun tap() { detent = if (detent == Detent.PEEK) Detent.HALF else Detent.PEEK }
}


/** (0.20.0) The departures near you as rows (iOS's "Around you"): the line, where it goes and from where, its time. */
@Composable
private fun DepartureRows(deps: List<nl.haltewekker.data.BoardDeparture>, unsure: Set<String>, model: nl.haltewekker.ui.HomeModel, now: Double) {
    deps.forEach { d ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        LinePill(d.line, d.kind); Spacer(Modifier.width(8.dp))
                        Column(Modifier.weight(1f)) {
                            Text(d.headsign.ifEmpty { d.line }, color = DS.t.text, maxLines = 1)
                            Text(d.stopName + (d.platform?.let { " · platform $it" } ?: ""), color = DS.t.secondary, style = MaterialTheme.typography.bodySmall, maxLines = 1)
                            nl.haltewekker.ui.TrainBoardNotice(d)          // (0.19.1) NS: it ends early, it's shorter, …
                        }
                        Column(horizontalAlignment = Alignment.End) {
                            // (0.19.5) green only for what leaves within 10 minutes (`HomeSearchCore.minutesTone`)
                            val mins = Math.floor((d.time - now) / 60.0).toInt()
                            val live = nl.haltewekker.core.HomeSearchCore.minutesTone(mins) == nl.haltewekker.core.HomeSearchCore.Tone.LIVE
                            Text(if (d.cancelled) "cancelled" else if (live) "${maxOf(0, mins)} min" else Fmt.time(d.time),
                                color = if (d.cancelled || d.delay > 2) DS.t.warning else if (live) DS.t.accentText else DS.t.text, fontWeight = FontWeight.SemiBold)
                            if (model.ghostId(d) in unsure) Text(nl.haltewekker.travel.GhostDepartures.UNSURE_SHORT, color = DS.t.warning, style = MaterialTheme.typography.bodySmall)
                            if (d.delay != 0 && !d.cancelled) Text("${if (d.delay > 0) "+" else ""}${d.delay} min", color = DS.t.warning, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
}

/** (0.20.0, iOS's home) A place chip over the map: its SF icon and words, filled in the accent when it's the way now. */
@Composable
private fun PlaceChip(icon: String, title: String, on: Boolean, onClick: () -> Unit) {
    val fg = if (on) androidx.compose.ui.graphics.Color.White else DS.t.text
    Row(Modifier.heightIn(min = 40.dp).shadow(3.dp, CircleShape).clip(CircleShape).background(if (on) DS.t.accent else DS.t.surface)
        .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onClick).padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        DS.Symbol(icon, size = 18.dp, tint = if (on) fg else DS.t.accentText)
        Text(title, color = fg, style = nl.haltewekker.ui.theme.DSType.subStrong, maxLines = 1)
    }
}

/** (0.20.0, iOS's home) A round button over the map (44 dp, the surface, a float shadow); `on` tints it. */
@Composable
private fun RoundMapButton(icon: String, label: String, on: Boolean, onClick: () -> Unit) {
    Box(Modifier.size(DS.hit).shadow(4.dp, CircleShape).clip(CircleShape).background(DS.t.surface)
        .clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onClick).semantics { contentDescription = label },
        contentAlignment = Alignment.Center) {
        DS.Symbol(icon, size = 20.dp, tint = if (on) DS.t.accentText else DS.t.secondary, fill = on)
    }
}

/**
 * (0.19.9, iOS 0.52.5 `VehicleCard`) A bus or train tapped on the home map: a small card, its line, how far it is and its
 * next stop, and "I'm on this one" when it could be yours (`BoardAsk.cardStart`: the docked trip's own, the first ride
 * of a next trip, or another of its kind picked for the docked trip), green as the card's one primary action; × 48 dp.
 */
@Composable
private fun VehicleCardOver(id: String, model: HomeModel, idle: Boolean, modifier: Modifier, onStart: (DoorTrip, String) -> Unit, close: () -> Unit) {
    val context = LocalContext.current
    val dots by model.dots.collectAsState()
    val focus by model.focus.collectAsState()
    val near by nl.haltewekker.ui.NearVehicles.seen.collectAsState()
    val next by model.next.collectAsState()
    val docked by nl.haltewekker.ui.TripDockStore.docked.collectAsState()
    val dot = dots.firstOrNull { it.id == id }
    val f = focus?.takeIf { it.ride.tripId == id }
    val isTrain = f?.ride?.isTrain ?: (id.startsWith("ns") || near?.vehicles?.firstOrNull { it.tripId == id }?.isTrain == true)
    val line = f?.label ?: dot?.label ?: near?.vehicles?.firstOrNull { it.tripId == id }?.line ?: ""
    val metres = near?.vehicles?.firstOrNull { it.tripId == id }?.metres
    val d = docked?.takeIf { !it.planned }
    val dFirst = d?.trip?.first
    val dockedId = dFirst?.let { r -> if (r.isTrain) nl.haltewekker.live.RealPositions.trainNumber(r.num)?.let { n -> if ("ns$n" == id) id else r.tripId } ?: r.tripId else r.tripId }
    val start = nl.haltewekker.travel.BoardAsk.cardStart(id, isTrain, idle, metres, dockedId, dFirst?.isTrain ?: false,
        next.map { it.first.tripId }, canPlanOnBoard = false)
    // (0.21.3 `FarStart`) a bus or train near you, tapped: it knows the vehicle, so no "Start anyway"
    val onIt: (() -> Unit)? = when (start) {
        nl.haltewekker.travel.BoardAsk.CardStart.Docked -> d?.let { x -> { nl.haltewekker.ui.FarStartGate.known(); onStart(x.trip, x.to) } }
        is nl.haltewekker.travel.BoardAsk.CardStart.Next -> next.getOrNull(start.index)?.let { t -> model.target(model.direction.value)?.let { p -> { nl.haltewekker.ui.FarStartGate.known(); onStart(t, p.name) } } }
        nl.haltewekker.travel.BoardAsk.CardStart.DockedPick -> if (id.startsWith("ns")) null else d?.let { x -> {
            nl.haltewekker.ui.FarStartGate.known(); onStart(x.trip, x.to); nl.haltewekker.ride.RideService.pick(context, id, line, isTrain) } }
        else -> null
    }
    val detail = nl.haltewekker.travel.BoardAsk.cardDetail(metres, near?.nextStops?.get(id) ?: "")
    Column(modifier.fillMaxWidth().shadow(6.dp, RoundedCornerShape(DS.cardRadius)).clip(RoundedCornerShape(DS.cardRadius)).background(DS.t.surface)
        .padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            LinePill(line.ifEmpty { if (isTrain) "NS" else "?" }, nl.haltewekker.data.VehicleKind.of(if (isTrain) "RAIL" else "BUS", line, isTrain))
            Column(Modifier.weight(1f)) {
                Text(nl.haltewekker.travel.BoardAsk.rowTitle(line, isTrain, ""), color = DS.t.text, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleMedium)
                if (detail.isNotEmpty()) Text(detail, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
            }
            IconButton(onClick = close, modifier = Modifier.size(48.dp)) { DS.Symbol("xmark", size = 18.dp, tint = DS.t.secondary, label = "Close") }
        }
        if (onIt != null) DS.Button(nl.haltewekker.travel.BoardAsk.ON_THIS_ONE) { close(); onIt() }
    }
}
