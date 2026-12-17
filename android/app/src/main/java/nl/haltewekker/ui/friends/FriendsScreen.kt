package nl.haltewekker.ui.friends

import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.clickable
import nl.haltewekker.ui.ds.Symbol

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import nl.haltewekker.core.FriendsNav
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.friends.ChatKey
import nl.haltewekker.friends.ChatWords
import nl.haltewekker.friends.CoachMap
import nl.haltewekker.friends.FriendBook
import nl.haltewekker.friends.FriendChats
import nl.haltewekker.friends.FriendExtrasStore
import nl.haltewekker.friends.FriendLink
import nl.haltewekker.friends.FriendStore
import nl.haltewekker.friends.FriendTimetables
import nl.haltewekker.friends.FriendTravelSeen
import nl.haltewekker.friends.FriendTravelShare
import nl.haltewekker.friends.FriendWords
import nl.haltewekker.friends.NSCodes
import nl.haltewekker.friends.NSTrains
import nl.haltewekker.friends.OpenedCode
import nl.haltewekker.friends.TravelWords
import nl.haltewekker.friends.TripCard
import nl.haltewekker.map.LiveMap
import nl.haltewekker.map.MapDot
import nl.haltewekker.ui.BigButton
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Header
import nl.haltewekker.ui.Note
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.theme.DS

/**
 * What a link in Friends asks for. (0.17.0, iOS 0.50.0, overhaul 3.4) Where you are is `FriendsNav`'s: a person's page
 * (Chat · Trips · Timetable) at the first level, one detail under it; `Friend`, `Chat` and `Compare` land on the
 * person's page with its part, never a page over a page (`code`).
 */
sealed class FriendsRoute {
    data object Hub : FriendsRoute()
    data class Friend(val id: String) : FriendsRoute()
    data class Chat(val key: String) : FriendsRoute()
    /** A group's info (who's in it, its name and picture): under the group's page. */
    data class Group(val id: String) : FriendsRoute()
    data class Compare(val key: String) : FriendsRoute()
    data object NewGroup : FriendsRoute()
    data object Code : FriendsRoute()
    data object Scan : FriendsRoute()
    data object Account : FriendsRoute()
    data class Take(val card: TripCard, val chat: String) : FriendsRoute()
    /** (A5) A page of More (or "+ Add"): add, trips, timetable, extras, waiting. */
    data class Page(val kind: String) : FriendsRoute()

    /** `FriendsNav`'s code for it. */
    val code: String get() = when (this) {
        Hub -> ""
        is Friend -> "friend:$id"
        is Chat -> "chat:$key"
        is Group -> "info:$id"
        is Compare -> "compare:$key"
        NewGroup -> "newgroup"
        Code -> "code"
        Scan -> "scan"
        Account -> "account"
        is Take -> "take"
        is Page -> when (kind) { "trips" -> "mytrips"; "timetable" -> "mytimetable"; else -> kind }
    }
}

@Composable
fun FriendsTop(title: String, onBack: () -> Unit, backTitle: String = "Friends", end: @Composable () -> Unit = {}) {
    // (0.20.0, iOS's navigation bar) "‹ Friends" in the accent, what the page offers on the right, then its title
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = DS.hit), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.heightIn(min = DS.hit).clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = onBack)
                .semantics(mergeDescendants = true) { contentDescription = "Back to $backTitle" }.padding(end = 10.dp),
                verticalAlignment = Alignment.CenterVertically) {
                DS.Symbol("chevron.left", size = 24.dp, tint = DS.t.accentText)
                Text(backTitle, color = DS.t.accentText, style = nl.haltewekker.ui.theme.DSType.body, maxLines = 1)
            }
            Spacer(Modifier.weight(1f))
            end()
        }
        Text(title, style = nl.haltewekker.ui.theme.DSType.largeTitle, color = DS.t.text, maxLines = 2,
            modifier = Modifier.padding(start = 4.dp).semantics { heading() })
    }
}

/** A Friends page: the page's colour, scrolling. `embedded`: a part of a person's page (its top and insets are the page's). */
@Composable
fun FriendsPage(embedded: Boolean = false, content: @Composable () -> Unit) {
    Column(Modifier.fillMaxSize().background(DS.t.page).then(if (embedded) Modifier else Modifier.safeDrawingPadding())
        .verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (embedded) Spacer(Modifier.height(4.dp))
        androidx.compose.runtime.CompositionLocalProvider(nl.haltewekker.ui.ds.LocalOnPage provides true) { content() }
        Spacer(Modifier.height(24.dp))
    }
}

/**
 * Friends: the whole of it, with its own pages (`FriendsNav`: the list, a person's page and its part, one detail).
 * `onStart` starts a ride (a trip too far off to dock). (0.17.0, iOS 0.50.0) Its own tab: no longer a sheet over the
 * home map; the faces are on the Trips map, and a face tapped there opens their page here.
 */
@Composable
fun FriendsScreen(onBack: () -> Unit, canStart: Boolean, onStart: (DoorTrip, String) -> Unit, full: Boolean = false, toTop: Int = 0) {
    // (0.13.0) the Friends tab tapped again: back to its first page; (0.17.0) it keeps its place while another tab is in
    // front (each tab keeps its own)
    var nav by FriendsPlace.nav
    if (FriendsPlace.top != toTop) { FriendsPlace.top = toTop; FriendsPlace.nav.value = FriendsNav.State() }
    var take by remember { mutableStateOf<FriendsRoute.Take?>(null) }
    val toOpen by FriendChats.toOpen.collectAsState()
    val opened by FriendStore.opened.collectAsState()
    val book by FriendStore.book.collectAsState()
    fun go(a: FriendsNav.Action) { nav = FriendsNav.reduce(nav, a).first }
    fun push(r: FriendsRoute) {
        if (r is FriendsRoute.Take) take = r
        if (r == FriendsRoute.Hub) go(FriendsNav.Action.Top) else go(FriendsNav.Action.Push(r.code))
    }
    /** From the list (or a link): its page with nothing over it. */
    fun open(code: String) { nav = FriendsNav.reduce(FriendsNav.State(), FriendsNav.Action.Push(code)).first }
    fun pop() { if (nav.pages.isNotEmpty()) go(FriendsNav.Action.Back) else onBack() }
    LaunchedEffect(toOpen) { toOpen?.let { open("chat:$it"); FriendChats.toOpen.value = null } }
    BackHandler(enabled = nav.pages.isNotEmpty() || !full) { pop() }
    // a face tapped on the Trips map opens their page
    val tapped by FriendsOverMap.tapped.collectAsState()
    LaunchedEffect(tapped) { tapped?.let { id -> FriendsOverMap.tapped.value = null; open("friend:$id") } }
    // a friend removed: their pages go
    LaunchedEffect(book?.friends?.map { it.id }) {
        val k = FriendsNav.personKey(nav)
        if (k != null && !FriendsNav.isGroup(k) && book?.friend(k) == null) go(FriendsNav.Action.Gone(k))
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    // every 30 s while Friends is open (a chat: every 8 s, its own loop). (0.23.2, power P3 2.7, D1) 60 s with Battery
    // Saver on and no trip docked or riding (`QuietExtras.friendsEvery`)
    val appContext = LocalContext.current.applicationContext
    LaunchedEffect(Unit) { lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { while (true) { FriendStore.sync(FriendStore.Why.SCREEN)
        delay((nl.haltewekker.core.QuietExtras.friendsEvery(nl.haltewekker.ride.QuietNow.quiet(appContext), 30.0) * 1000).toLong()) } } }
    val page = nav.pages.lastOrNull()
    val (kind, rest) = page?.let { FriendsNav.split(it) } ?: ("" to null)
    when {
        page == null -> FriendsHub(::push, ::pop, full)
        kind == "person" && rest != null -> PersonPage(rest, nav.part ?: FriendsNav.firstPart(rest), { go(FriendsNav.Action.Part(it)) }, ::push, ::pop)
        kind == "info" && rest != null -> GroupPage(rest, ::push, ::pop)
        kind == "newgroup" -> NewGroupScreen({ id -> open("chat:" + ChatKey.group(id)) }, ::pop)
        kind == "code" -> MyCodeScreen(::pop)
        kind == "scan" -> ScanScreen(onFound = { FriendStore.opened.value = it; pop() }, onCancel = ::pop)
        kind == "account" -> AccountScreen(::pop)
        kind == "take" -> take?.let { TakeScreen(it.card, it.chat, canStart, onStart, ::pop) } ?: LaunchedEffect(Unit) { pop() }
        else -> MorePage(when (kind) { "mytrips" -> "trips"; "mytimetable" -> "timetable"; else -> kind }, ::push, ::pop)
    }
    opened?.let { code -> OpenedCodeDialog(code) { FriendStore.opened.value = null } }
}

/** (0.17.0) The Friends tab's place while another tab is in front (each tab keeps its own, as on iOS). */
private object FriendsPlace {
    val nav = mutableStateOf(FriendsNav.State())
    var top = 0
}

@Composable
private fun OpenedCodeDialog(code: OpenedCode, onDone: () -> Unit) {
    val scope = rememberCoroutineScope()
    var result by remember { mutableStateOf<String?>(null) }
    val has = FriendStore.hasAccount
    nl.haltewekker.ui.ds.DSAlert(onDismissRequest = onDone, title = { Text(if (code.name.isEmpty()) "Add this friend?" else "Add ${code.name}?") }, text = {
        Text(result ?: if (has) "They get a friend request the next time their app checks in. Nothing else is shared until they say yes."
            else "Make your Friends account first (a name is enough), then open the link again.")
    }, confirmButton = {
        if (has && result == null) nl.haltewekker.ui.ds.DSTextButton(onClick = {
            scope.launch {
                result = when (FriendStore.add(code)) {
                    FriendBook.Added.SENT, FriendBook.Added.ALREADY_ASKED -> "Request sent. It arrives when ${code.name.ifEmpty { "they" }} open Haltewekker."
                    FriendBook.Added.ACCEPTED -> "You’re friends now."
                    FriendBook.Added.ALREADY_FRIENDS -> "You’re friends already."
                    FriendBook.Added.YOURSELF -> "That’s your own code."
                    null -> "Couldn’t add them."
                }
            }
        }) { Text("Send friend request") } else nl.haltewekker.ui.ds.DSTextButton(onClick = onDone) { Text("OK") }
    }, dismissButton = { if (has && result == null) nl.haltewekker.ui.ds.DSTextButton(onClick = onDone) { Text("Cancel") } })
}

/** Friends' first page: with an account (A5) the map and its sheet; without one, making it (or restoring it). */
@Composable
private fun FriendsHub(push: (FriendsRoute) -> Unit, back: () -> Unit, full: Boolean = false) {
    val book by FriendStore.book.collectAsState()
    val moved by FriendStore.movedAway.collectAsState()
    if (book != null) { FriendsListHome(push, back, full); return }
    FriendsPage {
        // (0.13.0) the Friends tab's top: no back arrow (system back goes to Trips)
        if (full) Text("Friends", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = DS.t.text,
            modifier = Modifier.padding(start = 4.dp, top = 12.dp, bottom = 4.dp))
        else FriendsTop("Friends", back)
        if (moved) Card {
            Note("Your friends account was restored on another phone, so this one was signed out. Restore it here again with your backup code to move it back.")
            QuietButton("OK") { FriendStore.dismissMoved() }
        }
        NoAccount()
    }
}

fun shareLink(c: Context) {
    val link = FriendStore.shareLink ?: return
    val i = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_SUBJECT, "My Haltewekker friend code")
        .putExtra(Intent.EXTRA_TEXT, "Add me as a friend in Haltewekker: $link")
    c.startActivity(Intent.createChooser(i, "Send my link").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}

@Composable
private fun NoAccount() {
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf("") }
    var words by remember { mutableStateOf("") }
    var restoring by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var trouble by remember { mutableStateOf<String?>(null) }
    var made by remember { mutableStateOf<List<String>?>(null) }
    made?.let { BackupCode(it); BigButton("I wrote them down") { made = null }; return }
    Card {
        Header("Travel with friends")
        Text("Add friends with a code or a link, see when they’re on their way, chat (in groups too), send each other trips, compare timetables and meet halfway. " +
            "Everything is locked end to end: the relay that carries it can’t read any of it.", color = DS.t.text)
        nl.haltewekker.ui.ds.DSTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Your name (friends see it)") }, singleLine = true)
        if (!restoring) {
            BigButton(if (busy) "Making your account…" else "Make my account", enabled = name.isNotBlank() && !busy) {
                busy = true; trouble = null
                scope.launch {
                    try { FriendStore.create(name); made = FriendStore.backupWords } catch (_: Exception) { trouble = "No connection to the relay. Try again in a moment." }
                    busy = false
                }
            }
            QuietButton("I have a backup code") { restoring = true }
        } else {
            nl.haltewekker.ui.ds.DSTextField(words, { words = it }, Modifier.fillMaxWidth(), label = { Text("Your 12 words, in order") }, minLines = 3)
            Text("The first four letters of each are enough.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
            BigButton(if (busy) "Restoring…" else "Restore", enabled = !busy) {
                busy = true; trouble = null
                scope.launch {
                    trouble = try {
                        if (FriendStore.restore(FriendWords.words(words), name)) null else "Restored. No friend list was kept for this account."
                    } catch (_: FriendStore.BadCode) { "Those aren’t 12 words of a backup code. Check each word." }
                    catch (_: Exception) { "No connection to the relay. Try again in a moment." }
                    busy = false
                }
            }
            Text("Restoring here signs out the phone the account was on.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        }
        trouble?.let { Text(it, color = DS.t.warning) }
    }
}

@Composable
fun BackupCode(words: List<String>) = Card {
    Header("Write these 12 words down")
    Text("They are your backup code. On a new phone (Android or iPhone) they bring back your friends account and your friend list. Without them, a new phone means adding your friends again.",
        color = DS.t.text)
    words.chunked(3).forEachIndexed { i, row ->
        Row(Modifier.fillMaxWidth()) {
            row.forEachIndexed { k, w -> Text("${i * 3 + k + 1}. $w", Modifier.weight(1f), fontFamily = FontFamily.Monospace, color = DS.t.text) }
        }
    }
}

@Composable
private fun MyCodeScreen(back: () -> Unit) {
    val context = LocalContext.current
    FriendsPage {
        FriendsTop("My friend code", back)
        val link = FriendStore.shareLink ?: return@FriendsPage
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { QrCode(link, Modifier.widthIn(max = 320.dp)) }
        Text(FriendStore.myName, style = MaterialTheme.typography.titleLarge, color = DS.t.text, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
        Text("Your friend scans this in Haltewekker (Friends › Scan a code), or with their phone’s camera.", color = DS.t.secondary, textAlign = TextAlign.Center)
        BigButton("Send my link instead") { shareLink(context) }
        QuietButton("Copy the link") {
            (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Friend link", link))
        }
        Text("The link and the code hold your name and your public keys, nothing else.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
private fun AccountScreen(back: () -> Unit) {
    val context = LocalContext.current
    val book by FriendStore.book.collectAsState()
    val pic by FriendStore.myPicture.collectAsState()
    var name by remember { mutableStateOf(book?.myName ?: "") }
    var showWords by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        uri ?: return@rememberLauncherForActivityResult
        FriendStore.launch { Pictures.square(context, uri)?.let { FriendStore.setPicture(it) } }
    }
    FriendsPage {
        FriendsTop("You in Friends", back)
        Card {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Avatar(name, pic, 64.dp)
                Column(Modifier.weight(1f)) {
                    QuietButton("Pick a picture") { pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
                    if (pic != null) nl.haltewekker.ui.ds.DSTextButton(onClick = { FriendStore.launch { FriendStore.setPicture(null) } }) { Text("Take it away") }
                }
            }
            nl.haltewekker.ui.ds.DSTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Your name") }, singleLine = true)
            QuietButton("Save the name") { FriendStore.launch { FriendStore.rename(name) } }
            Text("Your friends get the new name and picture the next time their app checks in.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        }
        if (showWords) FriendStore.backupWords?.let { BackupCode(it) } else Card {
            Header("Backup code")
            Text("12 words that bring your account and friend list back on a new phone.", color = DS.t.secondary)
            QuietButton("Show my backup code") { showWords = true }
        }
        Card {
            Header("Delete my friends account")
            Text("Your friends are told, the relay forgets your account, and your backup code stops working.", color = DS.t.secondary)
            QuietButton("Delete…") { confirmDelete = true }
        }
    }
    if (confirmDelete) nl.haltewekker.ui.ds.DSAlert(onDismissRequest = { confirmDelete = false }, title = { Text("Delete your friends account?") },
        text = { Text("This can’t be undone.") },
        confirmButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { confirmDelete = false; FriendStore.launch { FriendStore.deleteAccount() }; back() }) { Text("Delete") } },
        dismissButton = { nl.haltewekker.ui.ds.DSTextButton(onClick = { confirmDelete = false }) { Text("Cancel") } })
}
