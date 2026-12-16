package nl.haltewekker.ui.friends

import nl.haltewekker.ui.ds.Symbol

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Face
import androidx.compose.material.icons.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Place
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import nl.haltewekker.App
import nl.haltewekker.core.FriendsList
import nl.haltewekker.core.FriendsNav
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.ui.ds.Divider
import nl.haltewekker.ui.ds.RowGroup
import nl.haltewekker.ui.ds.Segmented
import nl.haltewekker.data.VehicleKind
import nl.haltewekker.friends.CampusWords
import nl.haltewekker.friends.ChatKey
import nl.haltewekker.friends.ChatWords
import nl.haltewekker.friends.Friend
import nl.haltewekker.friends.FriendBook
import nl.haltewekker.friends.FriendChats
import nl.haltewekker.friends.FriendExtrasStore
import nl.haltewekker.friends.FriendLink
import nl.haltewekker.friends.FriendRoutes
import nl.haltewekker.friends.FriendStore
import nl.haltewekker.friends.FriendTimetables
import nl.haltewekker.friends.FriendTravelSeen
import nl.haltewekker.friends.FriendTravelShare
import nl.haltewekker.friends.MapFrame
import nl.haltewekker.friends.NSCodes
import nl.haltewekker.friends.OpenedCode
import nl.haltewekker.friends.TestFriendBot
import nl.haltewekker.friends.TestTripSim
import nl.haltewekker.friends.TimetableDays
import nl.haltewekker.friends.TravelAge
import nl.haltewekker.friends.TravelFreshness
import nl.haltewekker.friends.TravelState
import nl.haltewekker.friends.TravelWords
import nl.haltewekker.friends.TripCard
import nl.haltewekker.friends.TripTake
import nl.haltewekker.map.FriendMapPin
import nl.haltewekker.map.LiveMap
import nl.haltewekker.map.MapStop
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Header
import nl.haltewekker.ui.LinePill
import nl.haltewekker.ui.Note
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.theme.DS

// Friends (A5, iOS 0.31 "Map first"): with an account, Friends is a full-screen map (friends' faces where they are,
// ringed in their vehicle's colour, campus friends at your school in the accent, their routes) and a sheet over it:
// "Friends · + Add", requests, a card per friend, Chats · Groups · Compare, what's going on now, More (your name and
// picture, your trips, your timetable, extras, requests you sent), the leaderboard and when it last checked. A friend's
// page while they travel: the map framed on their trip, "‹ Friends", and a sheet with the seat picker. Nothing of A3/A4
// went: it moved into the sheet, its tiles and More's pages.

private fun nowS() = System.currentTimeMillis() / 1000.0

@Composable
private fun ticking(every: Long = 15_000): Double {
    var t by remember { mutableDoubleStateOf(nowS()) }
    nl.haltewekker.ui.WhileShown(Unit) { while (true) { t = nowS(); delay(every) } }   // (0.23.1) only on screen
    return t
}

@Composable
private fun places(): Pair<GeoPoint?, GeoPoint?> {
    val app = LocalContext.current.applicationContext as App
    val p by app.store.profile.collectAsState()
    return p.home?.point to p.school?.point
}

// MARK: the Friends tab's top

/**
 * The faces for the Trips map (0.17.0, iOS 0.50.0, overhaul 3.4): travelling friends where they are, friends on campus
 * at your school, without routes (that map stays yours: nothing framed). Empty without friends.
 */
@Composable
fun friendFaces(): List<FriendMapPin> {
    val book by FriendStore.book.collectAsState()
    FriendStore.travel.collectAsState().value
    FriendExtrasStore.campus.collectAsState().value
    val (_, school) = places()
    val now = ticking()
    if (book?.friends.isNullOrEmpty()) return emptyList()
    val pins = mutableListOf<FriendMapPin>()
    val seen = HashSet<String>()
    for (t in FriendStore.travelling(now)) {
        val s = t.state
        val p = s.pos?.let { MapFrame.point(it.lat, it.lon) } ?: continue
        val name = FriendStore.name(t.from)
        pins.add(FriendMapPin(t.from, name, p, ringColour(s).toArgb(), "$name, ${TravelWords.summary(s)}",
            TravelAge.freshness(t, now) == TravelFreshness.STALE, emptyList()))
        seen.add(t.from)
    }
    if (school != null && MapFrame.valid(school)) {
        val accent = DS.t.accent.toArgb()
        val mySchool = FriendExtrasStore.schoolShort()
        FriendExtrasStore.onCampus(now).filter { it.id !in seen && (it.state.school == null || it.state.school == mySchool) }.forEachIndexed { i, c ->
            // side by side, a little apart, so each face can be tapped
            val name = FriendStore.name(c.id)
            pins.add(FriendMapPin(c.id, name, GeoPoint(school.lat, school.lon + i * 0.0012), accent, "$name, ${CampusWords.since(c.state)}", false, emptyList()))
        }
    }
    return pins
}

/** (0.17.0, iOS 0.50.0) The Friends tab's top, with an account: a page of its own (no map, no sheet over the home). */
@Composable
fun FriendsListHome(push: (FriendsRoute) -> Unit, back: () -> Unit, full: Boolean = false) {
    val book by FriendStore.book.collectAsState()
    val now = ticking()
    var menu by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val tripIds = FriendStore.travelling(now).mapNotNull { it.state.trip }
    LaunchedEffect(tripIds.joinToString(",")) { FriendRoutes.load(tripIds) }
    FriendsPage {
        Row(Modifier.fillMaxWidth().padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            // (0.13.0) the Friends tab's top: no back arrow (system back goes to Trips)
            if (!full) androidx.compose.material3.IconButton(onClick = back) {
                DS.Symbol("chevron.left", size = 22.dp, tint = DS.t.text, label = "Back")
            }
            Box(Modifier.weight(1f)) {}
            Box {
                androidx.compose.material3.IconButton(onClick = { menu = true }) { DS.Symbol("ellipsis.circle", size = 22.dp, tint = DS.t.text, label = "Your friends account") }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text("Name and picture") }, { menu = false; push(FriendsRoute.Account) })
                    DropdownMenuItem({ Text("Backup code") }, { menu = false; push(FriendsRoute.Account) })
                    DropdownMenuItem({ Text("Delete my friends account", color = DS.t.warning) }, { menu = false; confirmDelete = true })
                }
            }
        }
        HubSheet(book, now, push)
    }
    if (confirmDelete) nl.haltewekker.ui.ds.DSAlert(onDismissRequest = { confirmDelete = false }, title = { Text("Delete your friends account?") },
        text = { Text("Your friends are told, the relay forgets your account, and your backup code stops working.") },
        confirmButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { confirmDelete = false; FriendStore.launch { FriendStore.deleteAccount() } }) { Text("Delete my friends account") } },
        dismissButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { confirmDelete = false }) { Text("Cancel") } })
}

@Composable
private fun HubSheet(b: FriendBook?, now: Double, push: (FriendsRoute) -> Unit) {
    val moved by FriendStore.movedAway.collectAsState()
    val pictures by FriendStore.pictures.collectAsState()
    val answered by FriendStore.travelAnswered.collectAsState()
    val ttAnswered by FriendTimetables.answered.collectAsState()
    val syncing by FriendStore.syncing.collectAsState()
    val unread by FriendStore.unread.collectAsState()
    val friends = b?.sortedFriends ?: emptyList()
    if (moved) Card {
        Note("Your friends account was restored on another phone, so this one was signed out. Restore it here again with your backup code to move it back.")
        QuietButton("OK") { FriendStore.dismissMoved() }
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text("Friends", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, color = DS.t.text,
            modifier = Modifier.weight(1f).semantics { heading() })
        if (syncing) CircularProgressIndicator(Modifier.size(16.dp).padding(end = 4.dp), strokeWidth = 2.dp, color = nl.haltewekker.ui.theme.DS.t.secondary)
        Row(Modifier.heightIn(min = DS.hit).clip(CircleShape).clickable { push(FriendsRoute.Page("add")) }.padding(horizontal = 8.dp)
            .semantics(mergeDescendants = true) { contentDescription = "Add a friend" }, verticalAlignment = Alignment.CenterVertically) {
            DS.Symbol("plus", size = 20.dp, tint = DS.t.accentText)
            Text("Add", color = DS.t.accentText, fontWeight = FontWeight.SemiBold)
        }
    }
    if (b == null) return
    // (A8.1, iOS 0.40.2) "Not now" (or back, closing Friends) leaves them unanswered: off, asked again next time
    var notNow by remember { mutableStateOf(false) }
    if (friends.isNotEmpty() && !answered && !notNow) TripsConsentCard { notNow = true }
    if (friends.isNotEmpty() && answered && !ttAnswered && !notNow) TimetableAskCard { notNow = true }
    if (b.incoming.isNotEmpty()) Card {
        Header("Want to be friends", "${b.incoming.size}")
        b.incoming.forEach { r ->
            PersonRow(r.name, pictures[r.id], "${r.name} isn’t told if you decline.", id = r.id)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                QuietButton("Accept") { FriendStore.launch { FriendStore.accept(r.id) } }
                QuietButton("Decline") { FriendStore.launch { FriendStore.decline(r.id, false) } }
                QuietButton("Block") { FriendStore.launch { FriendStore.decline(r.id, true) } }
            }
        }
    }
    if (friends.isEmpty()) Card {
        Text("No friends yet. Show a friend your code, or send them your link.", color = DS.t.secondary)
        QuietButton("Add a friend", Modifier.fillMaxWidth()) { push(FriendsRoute.Page("add")) }
        // (iOS 0.30.1) a bot to try it all with
        TestFriendAddCard()
    } else {
        // (0.17.0, iOS 0.50.0, overhaul 3.4) one list: who's on the way, then friends and groups, their chats as rows
        FriendsOneList(friends, now, push)
    }
    // (A4) waits for you, your wait, on campus, delays, free together today, the live link while a trip runs
    ExtrasNowCards()
    // (A6, iOS 0.35) a small card with today's best trip (the leaderboard below has both)
    if (friends.isNotEmpty()) TodayTripsCard()
    MoreCard(b, friends, push)
    if (friends.isNotEmpty()) LeaderboardCard()
    LiveLinkIdleNote()
    val offline by FriendStore.offline.collectAsState()
    val checked by FriendStore.lastChecked.collectAsState()
    val whenText = checked?.let { "Checked ${TravelWords.clock(it)}. " } ?: ""
    Text(whenText + "There are no push notifications: requests, messages and friends’ trips come in when Haltewekker is open, on a trip, or at a background check about once an hour." +
        if (offline) " No connection to the relay right now." else "", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
}

/**
 * (0.17.0, iOS 0.50.0 `FriendsOneList`) The Friends tab's one list (`FriendsList`): who's on the way now (travelling,
 * then on campus), then friends and groups together, the latest chat first; each row says where they are or the last
 * line, with what's new. A row opens the person's page (a friend's on Trips, a group's on its chat). It replaces the
 * row of cards and the Chats, Groups and Compare tiles (and their pages): a chat is a part of the person's page.
 */
@Composable
private fun FriendsOneList(friends: List<Friend>, now: Double, push: (FriendsRoute) -> Unit) {
    val pictures by FriendStore.pictures.collectAsState()
    val groupPictures by FriendStore.groupPictures.collectAsState()
    val groups by FriendStore.groups.collectAsState()
    val chatBook by FriendChats.book.collectAsState()
    val bot by TestFriendBot.account.collectAsState()
    val me = FriendStore.myAccount ?: ""
    val moving = FriendStore.travelling(now).associateBy { it.from }
    val campus = FriendExtrasStore.onCampus(now).associateBy { it.id }
    val shown = groups.shown
    val rows = friends.map { f -> FriendsList.Row(f.id, moving[f.id]?.sent, campus[f.id] != null, chatBook.chat(f.id)?.messages?.lastOrNull()?.at) } +
        shown.map { g -> FriendsList.Row(ChatKey.group(g.id), last = chatBook.chat(ChatKey.group(g.id))?.messages?.lastOrNull()?.at) }
    val sections = FriendsList.sections(rows)
    @Composable
    fun row(k: String) {
        val gid = ChatKey.groupId(k)
        val g = gid?.let { id -> shown.firstOrNull { it.id == id } }
        val name = g?.name ?: FriendStore.name(k)
        val t = moving[k]
        val c = campus[k]
        val last = chatBook.chat(k)?.messages?.lastOrNull()
        val detail = when {
            t != null -> TravelWords.cardLine(t.state) + (TravelWords.cardTime(t.state)?.let { " · $it" } ?: "")
            c != null -> CampusWords.since(c.state)
            last != null -> (if (g != null && !g.isIn) "You’re no longer in it · " else "") +
                TravelWords.clock(last.at) + " · " + ChatWords.preview(last, me, FriendStore::name, g != null)
            g != null -> if (!g.isIn) "You’re no longer in it" else "${g.roster.members.size} people"
            else -> friends.firstOrNull { it.id == k }?.let { "Friends since ${TimetableDays.short(TimetableDays.key(it.since))}" } ?: ""
        }
        val ring = t?.let { ringColour(it.state) } ?: if (c != null) DS.t.accent else androidx.compose.ui.graphics.Color.Transparent
        val stale = t?.let { TravelAge.freshness(it, now) == TravelFreshness.STALE } == true
        val unread = chatBook.unread(k, me)
        Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).clickable(onClickLabel = "Shows ${name}’s page") { push(if (g != null) FriendsRoute.Chat(k) else FriendsRoute.Friend(k)) }
            .semantics(mergeDescendants = true) { contentDescription = listOfNotNull(name, detail, if (unread > 0) "$unread new" else null).joinToString(". ") }
            .padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(46.dp).alpha(if (stale) 0.7f else 1f).border(2.5.dp, ring, CircleShape).padding(3.dp)) {
                Avatar(name, if (gid != null) groupPictures[gid] else pictures[k], 40.dp)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(name, color = DS.t.text, fontWeight = FontWeight.SemiBold, maxLines = 2, modifier = Modifier.weight(1f, fill = false))
                    if (bot == k) TestFriendTag()
                }
                if (detail.isNotEmpty()) Text(detail, color = DS.t.secondary, style = nl.haltewekker.ui.theme.DSType.footnote, maxLines = 3)
            }
            if (unread > 0) Badge(unread) else Chevron()
        }
    }
    @Composable
    fun header(t: String) = Text(t.uppercase(), color = DS.t.secondary, style = nl.haltewekker.ui.theme.DSType.caption,
        modifier = Modifier.padding(start = 4.dp, top = 4.dp).semantics { heading() })
    if (sections.now.isNotEmpty()) {
        header("On the way now")
        DS.RowGroup { sections.now.forEachIndexed { i, k -> if (i > 0) DS.Divider(); row(k) } }
    }
    header(if (sections.now.isEmpty()) "Friends and groups" else "Everyone")
    DS.RowGroup {
        sections.rest.forEachIndexed { i, k -> if (i > 0) DS.Divider(); row(k) }
        if (sections.rest.isNotEmpty()) DS.Divider()
        Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clickable { push(FriendsRoute.NewGroup) }.padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(40.dp).clip(CircleShape).background(DS.t.surface3), contentAlignment = Alignment.Center) {
                DS.Symbol("person.crop.circle", size = 20.dp, tint = DS.t.accentText)
            }
            Text("New group", color = DS.t.accentText, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun TripsConsentCard(notNow: () -> Unit) = Card {
    Header("Show your trips to friends?")
    Text("While you’re on a trip and on board, friends see that you’re travelling, on what (bus 305, IC 3512), where you are and when you arrive. " +
        "Nothing is shared when no trip is running. You can turn it off for everyone or per friend.", color = DS.t.text)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        QuietButton("Show my trips") { FriendStore.answerTravel(true) }
        QuietButton("Not now", onClick = notNow)
    }
}

@Composable
private fun TimetableAskCard(notNow: () -> Unit) = Card {
    Header("Share your timetable?")
    Text("Friends see your classes for the next two weeks (times, titles, rooms) and where your trips start: the stops near home, the station and your school, never your address. " +
        "Then Compare shows the days and rides you can share.", color = DS.t.text)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        QuietButton("Share it") { FriendTimetables.answer(true) }
        QuietButton("Not now", onClick = notNow)
    }
}

/** More: your name and picture, your trips, your timetable, extras, requests you sent. */
@Composable
private fun MoreCard(b: FriendBook, friends: List<Friend>, push: (FriendsRoute) -> Unit) {
    val answered by FriendStore.travelAnswered.collectAsState()
    val paused by FriendStore.travelPaused.collectAsState()
    val ttOn by FriendTimetables.on.collectAsState()
    val ttAnswered by FriendTimetables.answered.collectAsState()
    val pic by FriendStore.myPicture.collectAsState()
    Card(padding = 12) {
        Header("More")
        PersonRow(b.myName.ifEmpty { "You" }, pic, "You · your name and picture", { push(FriendsRoute.Account) }) { Chevron() }
        if (friends.isNotEmpty()) {
            MoreRow("Your trips", if (!answered) "Off until you say yes" else if (paused) "Paused for everyone" else "Shown while a trip runs") { push(FriendsRoute.Page("trips")) }
            MoreRow("Your timetable", if (ttAnswered && ttOn) "Shared with friends" else "Not shared") { push(FriendsRoute.Page("timetable")) }
            MoreRow("Extras", "At school, free together and more") { push(FriendsRoute.Page("extras")) }
        }
        if (b.outgoing.isNotEmpty()) MoreRow("Requests you sent", if (b.outgoing.size == 1) "1 waiting for an answer" else "${b.outgoing.size} waiting for an answer") {
            push(FriendsRoute.Page("waiting"))
        }
    }
}

@Composable
private fun Chevron() {
    @Suppress("DEPRECATION")
    DS.Symbol("chevron.right", size = 16.dp, tint = DS.t.legQuiet)
}

@Composable
private fun MoreRow(title: String, detail: String, onClick: () -> Unit) {
    HorizontalDivider(color = DS.t.divider)
    Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clip(RoundedCornerShape(12.dp)).clickable(onClick = onClick)
        .semantics(mergeDescendants = true) {}.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, color = DS.t.text, fontWeight = FontWeight.SemiBold)
            Text(detail, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        }
        Chevron()
    }
}

// MARK: More's pages (and "+ Add")

/** A page of More (or "+ Add"): add, trips, timetable, extras, waiting. */
@Composable
fun MorePage(kind: String, push: (FriendsRoute) -> Unit, back: () -> Unit) {
    val context = LocalContext.current
    val book by FriendStore.book.collectAsState()
    val pictures by FriendStore.pictures.collectAsState()
    val answered by FriendStore.travelAnswered.collectAsState()
    val paused by FriendStore.travelPaused.collectAsState()
    val ttAnswered by FriendTimetables.answered.collectAsState()
    val ttOn by FriendTimetables.on.collectAsState()
    var paste by remember { mutableStateOf("") }
    var wrongLink by remember { mutableStateOf(false) }
    FriendsPage {
        when (kind) {
            "add" -> {
                FriendsTop("Add a friend", back)
                Card {
                    Header("Add a friend")
                    Text("Together, show your code and let them scan it. Apart, send your link through any chat app.", color = DS.t.secondary)
                    QuietButton("Show my code", Modifier.fillMaxWidth()) { push(FriendsRoute.Code) }
                    QuietButton("Scan a code", Modifier.fillMaxWidth()) { push(FriendsRoute.Scan) }
                    QuietButton("Send my link", Modifier.fillMaxWidth()) { shareLink(context) }
                    nl.haltewekker.ui.ds.DSTextField(paste, { paste = it; wrongLink = false }, Modifier.fillMaxWidth(), label = { Text("Or paste a friend’s link") }, singleLine = true)
                    if (paste.isNotBlank()) QuietButton("Open the link") {
                        val c = FriendLink.parse(paste)
                        if (c == null) wrongLink = true else { FriendStore.opened.value = OpenedCode(c.first, c.second); paste = "" }
                    }
                    if (wrongLink) Text("That isn’t a Haltewekker friend link.", color = DS.t.warning, style = MaterialTheme.typography.bodySmall)
                }
                // (iOS 0.30.1) a bot to try it all with
                if (FriendStore.hasAccount) Card { Header("Test friend"); TestFriendAddCard() }
            }
            "trips" -> {
                FriendsTop("Your trips", back)
                Card {
                    Header("Your trips")
                    SwitchRow("Show my trips", "While you’re on a bus or train (confirmed on board), friends with it on see where you are and when you arrive. Never at other times.",
                        answered && !paused) { FriendStore.setTravelPaused(!it); if (!answered) FriendStore.answerTravel(it) }
                    Text("Per friend: on their page, under “What … sees”.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                }
            }
            "timetable" -> {
                FriendsTop("Your timetable", back)
                Card {
                    Header("Your timetable")
                    SwitchRow("Share my timetable", "Your classes for the next two weeks and where your trips start (stops, station, school; never your address), for Compare.",
                        ttAnswered && ttOn) { FriendTimetables.setOn(it) }
                }
            }
            "extras" -> {
                FriendsTop("Extras", back)
                AtSchoolCard()
            }
            else -> {
                FriendsTop("Requests you sent", back)
                Card {
                    Header("Waiting for an answer")
                    val out = book?.outgoing ?: emptyList()
                    if (out.isEmpty()) Text("Nothing waiting.", color = DS.t.secondary)
                    out.forEach { r ->
                        PersonRow(r.name, pictures[r.id], "Asked ${TimetableDays.short(TimetableDays.key(r.at))} · arrives when ${r.name} opens Haltewekker") {
                            nl.haltewekker.ui.ds.DSTextButton(onClick = { FriendStore.launch { FriendStore.cancel(r.id) } }) { Text("Cancel") }
                        }
                    }
                }
            }
        }
    }
}

// MARK: a person's page

/**
 * (0.17.0, iOS 0.50.0 `FriendPersonPage`, overhaul 3.4) A person's page, the first level of the Friends tab: a
 * friend's (Chat · Trips · Timetable) or a group's (Chat · Timetable), its parts on top (`FriendsNav`). Message,
 * Compare, a chat link and a face on the Trips map pick a part here instead of opening a page over it.
 */
@Composable
fun PersonPage(key: String, part: String, onPart: (String) -> Unit, push: (FriendsRoute) -> Unit, back: () -> Unit) {
    val book by FriendStore.book.collectAsState()
    val groups by FriendStore.groups.collectAsState()
    val chatBook by FriendChats.book.collectAsState()
    val gid = ChatKey.groupId(key)
    val title = gid?.let { groups.group(it)?.name } ?: book?.friend(key)?.name ?: "Chat"
    val parts = FriendsNav.parts(key)
    val unread = chatBook.unread(key, FriendStore.myAccount ?: "")
    val words = parts.map { when (it) { "chat" -> if (unread > 0) "Chat · $unread" else "Chat"; "trips" -> "Trips"; else -> "Timetable" } }
    Column(Modifier.fillMaxSize().background(DS.t.page).safeDrawingPadding()) {
        Box(Modifier.padding(horizontal = 4.dp)) {
            FriendsTop(title, back) {
                if (gid != null) nl.haltewekker.ui.ds.DSTextButton(onClick = { push(FriendsRoute.Group(gid)) }) { Text("Group") }
            }
        }
        DS.Segmented(words, parts.indexOf(part).coerceAtLeast(0), Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) { onPart(parts[it]) }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when {
                part == "timetable" -> CompareScreen(key, back, embedded = true)
                part == "trips" && gid == null -> FriendTripsPart(key, push, back)
                else -> ChatScreen(key, push, back, embedded = true)
            }
        }
    }
}

/** A friend's Trips part: their trip on a small map while they travel, then their page (Ride along, Wait for me, …). */
@Composable
private fun FriendTripsPart(id: String, push: (FriendsRoute) -> Unit, back: () -> Unit) {
    val book by FriendStore.book.collectAsState()
    val travel by FriendStore.travel.collectAsState()
    val pictures by FriendStore.pictures.collectAsState()
    val paths by FriendRoutes.paths.collectAsState()
    val now = ticking(30_000)
    val f = book?.friend(id)
    if (f == null) { LaunchedEffect(Unit) { back() }; return }
    val t = travel[id]?.takeIf { TravelAge.freshness(it, now) != TravelFreshness.GONE }
    val s = t?.state
    LaunchedEffect(s?.trip) { s?.trip?.let { FriendRoutes.load(listOf(it)) } }
    FriendsPage(embedded = true) {
        if (t != null && s != null && MapFrame.points(s).isNotEmpty()) {
            val stale = TravelAge.freshness(t, now) == TravelFreshness.STALE
            val pins = listOfNotNull(s.pos?.let { MapFrame.point(it.lat, it.lon) }?.let { p ->
                FriendMapPin(f.id, f.name, p, ringColour(s).toArgb(), "${f.name}, ${TravelWords.summary(s)}", stale, FriendRoutes.route(s, paths))
            })
            val stops = listOfNotNull(MapFrame.point(s.from.lat, s.from.lon)?.let { MapStop("from", s.from.name, it) },
                MapFrame.point(s.to.lat, s.to.lon)?.let { MapStop("to", s.to.name, it) })
            val frame = MapFrame.points(s)
            Box(Modifier.fillMaxWidth().height(220.dp).clip(RoundedCornerShape(nl.haltewekker.ui.theme.DS.groupRadius))) {
                LiveMap(Modifier.fillMaxSize(), centre = frame.first(), me = null, dots = emptyList(), faces = pins, pictures = pictures, stops = stops,
                    frame = frame, dark = isSystemInDarkTheme(), accent = DS.t.accent.toArgb()) { _, _, _ -> }
            }
        }
        FriendPageContent(f, t, now, push, back)
    }
}

@Composable
private fun FriendPageContent(f: Friend, t: FriendTravelSeen?, now: Double, push: (FriendsRoute) -> Unit, back: () -> Unit) {
    val bot by TestFriendBot.account.collectAsState()
    val isBot = bot == f.id
    FriendHeader(f, t?.state, isBot, push)
    // (listening now) their song, while it's fresh
    freshMusic(t?.state?.music, now)?.let { FriendListeningStrip(f.id, f.name, it, push) }
    if (t != null) TripPart(f, t, now)
    FriendActions(f, t?.state, push)
    // (iOS 0.30.1) the test friend's buttons (its own "Remove" among them)
    if (isBot) TestFriendControls(back)
    // (A4) on campus, the wake-up buddy, rides together
    FriendExtrasOnPage(f.id, f.name)
    FriendSeesCard(f)
    if (!isBot) RemoveFriendButton(f, back)
}

@Composable
private fun FriendHeader(f: Friend, s: TravelState?, isBot: Boolean, push: (FriendsRoute) -> Unit) {
    val pictures by FriendStore.pictures.collectAsState()
    val chatBook by FriendChats.book.collectAsState()
    val unread = chatBook.unread(f.id, FriendStore.myAccount ?: "")
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val ring = s?.let { ringColour(it) } ?: androidx.compose.ui.graphics.Color.Transparent
        Box(Modifier.size(62.dp).border(3.dp, ring, CircleShape).padding(3.dp)) { Avatar(f.name, pictures[f.id], 56.dp) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(f.name, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = DS.t.text, maxLines = 2,
                    modifier = Modifier.weight(1f, fill = false).semantics { heading() })
                if (isBot) TestFriendTag()
            }
            if (s != null) Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                s.line?.let { LinePill(it, VehicleKind.of(if (s.isTrain) "" else s.mode, it, s.isTrain)) }
                Text(TravelWords.headline(s), color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
            } else Text("Friends since ${TimetableDays.short(TimetableDays.key(f.since))}", color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
        }
        Box {
            Box(Modifier.size(52.dp, DS.hit).clip(RoundedCornerShape(14.dp)).background(DS.t.accent).clickable { push(FriendsRoute.Chat(f.id)) }
                .semantics { contentDescription = if (unread > 0) "Message ${f.name}, $unread new" else "Message ${f.name}" }, contentAlignment = Alignment.Center) {
                DS.Symbol("bubble.left.fill", size = 22.dp, tint = androidx.compose.ui.graphics.Color.White)
            }
            if (unread > 0) Text("$unread", Modifier.align(Alignment.TopEnd).offset(6.dp, (-6).dp).clip(CircleShape).background(DS.t.warning)
                .padding(horizontal = 6.dp), color = androidx.compose.ui.graphics.Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp)
        }
    }
}

@Composable
private fun TripPart(f: Friend, t: FriendTravelSeen, now: Double) {
    val context = LocalContext.current
    val s = t.state
    val stale = TravelAge.freshness(t, now) == TravelFreshness.STALE
    Column(Modifier.fillMaxWidth().alpha(if (stale) 0.8f else 1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        TravelWords.age(t, now)?.let { Text(it, color = DS.t.warning, style = MaterialTheme.typography.bodySmall) }
        val from = if (s.stage == TravelState.Stage.CHANGE) "Changing at ${s.from.name}" else "From ${s.from.name}"
        val legs = if ((s.legs ?: 1) > 1) " · leg ${s.leg ?: 1} of ${s.legs ?: 1}" else ""
        Column {
            Text(from + legs, color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
            TravelWords.ending(s)?.let { Text(it, color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium) }
        }
        val trip = s.trip
        if (s.isTrain && trip != null && s.stage != TravelState.Stage.CHANGE) {
            // the NS station whose drawing the picker uses: theirs (the coach's), yours when you take this train, else the one where they got on
            val mine = FriendTravelShare.boarding(context, trip)
            val station = s.coach?.at?.takeIf { it.isNotEmpty() } ?: mine ?: MapFrame.point(s.from.lat, s.from.lon)?.let { p ->
                TestTripSim.nearestStation(p, NSCodes.get(context).stations, 600.0)?.code
            }
            TrainSeatPicker(trip, s.num, station, s.line, s.dest?.name ?: s.to.name, s.coach?.let { listOf(SeatMark(f.id, f.name, it)) } ?: emptyList(),
                editable = mine != null, coaches = s.coach?.of ?: 0)
        }
        val c = s.coach
        if (c != null && s.isTrain) FriendCoachNote(c, s, f.name)
    }
}

@Composable
private fun FriendActions(f: Friend, s: TravelState?, push: (FriendsRoute) -> Unit) {
    val myWait by FriendExtrasStore.myWait.collectAsState()
    val card: TripCard? = s?.let { TripTake.rideAlong(it, nowS()) }
    val waitStop: TripCard.Spot? = s?.takeIf { it.stage != TravelState.Stage.RIDING }?.let { st ->
        val lat = st.from.lat ?: return@let null
        val lon = st.from.lon ?: return@let null
        TripCard.Spot(st.from.name, null, lat, lon)
    }
    if (card == null && waitStop == null) return
    // (0.17.0) Compare is the page's Timetable part now
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (card != null) FriendsTile(Icons.AutoMirrored.Filled.ArrowForward, "Ride along", Modifier.weight(1f),
            spoken = "Ride along: plans your way onto ${f.name}’s bus or train") { push(FriendsRoute.Take(card, f.id)) }
        if (waitStop != null) {
            val asked = myWait?.chat == f.id && myWait?.stop?.name == waitStop.name
            FriendsTile(Icons.Filled.Place, if (asked) "Asked to wait" else "Wait for me", Modifier.weight(1f), enabled = !asked,
                spoken = if (asked) "Asked to wait" else "Wait for me: sends how far you are from ${waitStop.name}, updated while you come closer") {
                FriendExtrasStore.startWait(f.id, waitStop, null)
            }
        }
    }
}

@Composable
private fun FriendSeesCard(f: Friend) {
    val off by FriendTimetables.off.collectAsState()
    val ttOn by FriendTimetables.on.collectAsState()
    val ttAnswered by FriendTimetables.answered.collectAsState()
    Card {
        Header("What ${f.name} sees")
        Text("Your name and picture, and what you write to them.", color = DS.t.secondary)
        SwitchRow("Show my trips to ${f.name}", null, f.showsTrips) { FriendStore.setShowTrips(f.id, it) }
        SwitchRow("Share my timetable with ${f.name}", if (!ttAnswered || !ttOn) "Off for everyone (Friends › More › Your timetable)" else null, f.id !in off) {
            FriendTimetables.setShares(f.id, it)
        }
    }
}

@Composable
private fun RemoveFriendButton(f: Friend, back: () -> Unit) {
    var confirm by remember { mutableStateOf(false) }
    QuietButton("Remove ${f.name}", Modifier.fillMaxWidth()) { confirm = true }
    if (confirm) nl.haltewekker.ui.ds.DSAlert(onDismissRequest = { confirm = false }, title = { Text("Remove ${f.name}?") },
        text = { Text("Their keys go from this phone and the boxes between you from the relay. ${f.name}’s app forgets you too.") },
        confirmButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { confirm = false; FriendStore.launch { FriendStore.remove(f.id) }; back() }) { Text("Remove") } },
        dismissButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { confirm = false }) { Text("Cancel") } })
}


/**
 * (A8.1, iOS 0.40.2) Friends over the home map: what the open Friends page wants drawn there (faces, routes, where a
 * friend got on and gets off), the share of the map its sheet covers, and a face tapped on the map.
 */
object FriendsOverMap {
    data class Layer(val pins: List<FriendMapPin>, val stops: List<MapStop>, val frame: List<GeoPoint>, val cover: Double)
    val layer = kotlinx.coroutines.flow.MutableStateFlow<Layer?>(null)
    val tapped = kotlinx.coroutines.flow.MutableStateFlow<String?>(null)

    @Composable
    fun Publish(l: Layer) {
        androidx.compose.runtime.SideEffect { if (layer.value != l) layer.value = l }
        androidx.compose.runtime.DisposableEffect(Unit) { onDispose { layer.value = null } }
    }
}
