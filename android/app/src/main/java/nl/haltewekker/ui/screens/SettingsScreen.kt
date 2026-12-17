package nl.haltewekker.ui.screens

import nl.haltewekker.ui.ds.Symbol
import nl.haltewekker.ui.ds.NavPage
import nl.haltewekker.ui.ds.ListRow
import nl.haltewekker.ui.ds.RowDivider
import nl.haltewekker.ui.ds.DSGroup

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.automirrored.outlined.List
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.DateRange
import androidx.compose.material.icons.outlined.Face
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.FilterChip
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import nl.haltewekker.App
import nl.haltewekker.BuildConfig
import nl.haltewekker.core.YouNav
import nl.haltewekker.motion.StepMotion
import nl.haltewekker.profile.Settings
import nl.haltewekker.profile.SettingsIndex
import nl.haltewekker.profile.SettingsTopic
import nl.haltewekker.profile.TestSetup
import nl.haltewekker.ui.Card
import nl.haltewekker.ui.Note
import nl.haltewekker.ui.QuietButton
import nl.haltewekker.ui.SettingsIcons
import nl.haltewekker.ui.theme.DS

/**
 * Settings (A6, iOS 0.32.1 `SettingsHub.swift`): a "you" card, the nine topics in two lists, each with a thin grey
 * outline icon (no coloured tiles), and a search over every setting (`SettingsIndex`) that opens the setting's page.
 * (0.18.0, iOS 0.51.0, overhaul 3.5) The You tab's top, in `YouNav`'s order: you, your days, your rides (Your year,
 * Leaderboard, Before you nap: moved here out of the topics), then the topics under "Settings". Every row opens a page
 * of the tab (`onOpen`, a `YouNav` page); a topic's page is `SettingsTopicScreen`, one level, with one more under it at
 * most. No back arrow here (a tab's top).
 */
@Composable
fun SettingsScreen(onOpen: (String) -> Unit, toTop: Int = 0) {
    val testLive by TestSetup.live.collectAsState()
    val app = LocalContext.current.applicationContext as App
    val p by app.store.profile.collectAsState()
    var q by rememberSaveable(toTop) { mutableStateOf("") }

    // (0.20.0, iOS `SettingsHub`) the tab's top as iOS draws it: the large title, the search field, the groups
    DS.NavPage("You") {
        nl.haltewekker.ui.ds.DSTextField(q, { q = it }, Modifier.fillMaxWidth(), singleLine = true, placeholder = { Text("Search settings") },
            leading = "magnifyingglass")
        if (q.isNotBlank()) {
            val hits = SettingsIndex.search(q, SettingsIndex.entries(testLive))
            DSGroup {
                if (hits.isEmpty()) Text("No setting called that.", color = DS.t.secondary, modifier = Modifier.padding(16.dp))
                hits.forEachIndexed { i, e ->
                    if (i > 0) DS.RowDivider()
                    val page = YouNav.hit(e.id, e.topic.name.lowercase())
                    val moved = YouNav.movedToYou(e.id)
                    DS.ListRow(e.title, icon = if (moved) youIcon(page) else topicIcon(e.topic), sub = if (moved) "You" else e.topic.pageTitle, chevron = true) {
                        q = ""; onOpen(page)
                    }
                }
            }
        } else {
            nl.haltewekker.ui.friends.ShareAskCard()
            // the "you" card: school, home, friends; opens Your places
            // the "you" card (iOS `SettingsYouCard`): your school and home, one tap to Your places
            DSGroup {
                Row(Modifier.fillMaxWidth().clickable { onOpen(YouNav.topic(SettingsTopic.PLACES.name.lowercase())) }
                    .semantics(mergeDescendants = true) {}.padding(16.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    DS.Symbol("person.crop.circle.fill", size = 48.dp, tint = DS.t.secondary)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text("Your school and home", style = nl.haltewekker.ui.theme.DSType.headline, color = DS.t.text)
                        Text(listOfNotNull(p.school?.name ?: "No school set", if (p.home != null) "Home set · ${p.homeStops.size} stop${if (p.homeStops.size == 1) "" else "s"}" else "No home set",
                            if (nl.haltewekker.friends.FriendStore.hasAccount) "Friends on" else null, "v${BuildConfig.VERSION_NAME}").joinToString(" · "),
                            color = DS.t.secondary, style = nl.haltewekker.ui.theme.DSType.sub)
                    }
                    DS.Symbol("chevron.right", size = 16.dp, tint = DS.t.legQuiet)
                }
                if (testLive) Box(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp)) { Note("You're using a test setup.", tint = DS.t.accent) }
            }
            YouNav.SECTIONS.forEachIndexed { i, rows ->
                DSGroup(header = YouNav.HEADERS[i]) {
                    rows.forEachIndexed { j, page ->
                        if (j > 0) DS.RowDivider()
                        val t = topicOf(page)
                        if (t != null) DS.ListRow(t.title, icon = topicIcon(t), chevron = true) { onOpen(page) }
                        else YouNav.ROWS[page]?.let { (title, sub) -> DS.ListRow(title, icon = youIcon(page), sub = sub, chevron = true) { onOpen(page) } }
                    }
                }
            }
            Text("Haltewekker for Android ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.padding(start = 16.dp))
        }
    }
}

/** (0.18.0) The settings topic a `YouNav` page is, if it is one. */
fun topicOf(page: String): SettingsTopic? = YouNav.topicName(page)?.let { n -> SettingsTopic.entries.firstOrNull { it.name.lowercase() == n } }

/** (0.20.0) The You rows' icons, iOS's (`YouRow.symbol`). */
private fun youIcon(page: String): String = when (page) {
    "wear" -> "cloud.sun"
    "day" -> "sun.max"
    "week" -> "calendar"
    "year" -> "chart.bar"
    "leaderboard" -> "trophy"
    "tips" -> "moon.zzz"
    else -> "circle"
}

/** (0.20.0) The topics' icons, iOS's (`SettingsTopic.symbol`). */
private fun topicIcon(t: SettingsTopic): String = when (t) {
    SettingsTopic.TRIPS -> "bus"
    SettingsTopic.PLACES -> "house"
    SettingsTopic.SCHOOL -> "graduationcap"
    SettingsTopic.FRIENDS -> "person.2"
    SettingsTopic.MAP -> "map"
    SettingsTopic.NOTIFICATIONS -> "bell"
    SettingsTopic.BATTERY -> "battery.50percent"
    SettingsTopic.SHARE -> "heart"
    SettingsTopic.ADVANCED -> "wrench.and.screwdriver"
}

/** (0.13.0) A row of the You tab that isn't a topic. */
@Composable
private fun YouRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, sub: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 8.dp)
        .semantics(mergeDescendants = true) { contentDescription = "$title. $sub" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Icon(icon, null, tint = DS.t.secondary, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = DS.t.text, fontWeight = FontWeight.SemiBold)
            Text(sub, color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
        }
        DS.Symbol("chevron.right", size = 16.dp, tint = DS.t.legQuiet)
    }
}

/** A search hit: the setting, and where it is (its topic, or You). */
@Composable
private fun ResultRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, where: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 8.dp)
        .semantics(mergeDescendants = true) { contentDescription = "$title, in $where" },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Icon(icon, null, tint = DS.t.secondary, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = DS.t.text)
            Text(where, color = DS.t.secondary, style = MaterialTheme.typography.bodyMedium)
        }
        DS.Symbol("chevron.right", size = 16.dp, tint = DS.t.legQuiet)
    }
}

/** (0.18.0, iOS 0.51.0) A page of the You tab: its title under a back arrow, then what's on it. */
@Composable
fun YouPage(title: String, onBack: () -> Unit, backTitle: String = "You", content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) =
    DS.NavPage(title, onBack = onBack, backTitle = backTitle, content = content)

/** (0.18.0, iOS 0.51.0 `LeaderboardScreenNew`) You › Leaderboard: your trips and your friends' who share theirs. */
@Composable
fun LeaderboardPage(onBack: () -> Unit) {
    YouPage(YouNav.ROWS["leaderboard"]!!.first, onBack) { nl.haltewekker.ui.friends.LeaderboardCard() }
}

/** (0.18.0, iOS 0.51.0 `TipsScreenNew`) You › Before you nap: the few things that make the alarm sure to wake you. */
@Composable
fun TipsPage(onBack: () -> Unit) {
    YouPage(YouNav.ROWS["tips"]!!.first, onBack) {
        Card(padding = 4) {
            TIPS.forEachIndexed { i, t ->
                if (i > 0) HorizontalDivider(color = DS.t.divider)
                Row(Modifier.fillMaxWidth().padding(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    DS.Symbol("checkmark.circle.fill", size = 24.dp, tint = DS.t.accentText)
                    Text(t, color = DS.t.text, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

private val TIPS = listOf(
    "Allow location all the time and notifications, so it can follow you with the screen off (Trips & alarm › What the ride needs).",
    "Turn the volume up or wear earbuds. With Sound only with headphones on, the alarm vibrates without them.",
    "Keep some battery: GPS uses a bit on long rides. Battery saver is fine.",
    "Run the test alarm once, in School & mornings.",
)

@Composable
private fun TopicRow(t: SettingsTopic, title: String, sub: String?, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 8.dp)
        .semantics { contentDescription = if (sub != null) "$title, in $sub" else title },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Icon(SettingsIcons.of(t), null, tint = DS.t.secondary, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = DS.t.text)
            if (sub != null) Text(sub, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
        }
        DS.Symbol("chevron.right", size = 16.dp, tint = DS.t.legQuiet)
    }
}

/**
 * A topic's page: (0.18.0, iOS 0.51.0) a page of the You tab of its own (`YouNav`), so system back from what it opens
 * (Calendars, Your week) comes back here, not to the tab's top.
 */
@Composable
fun SettingsTopicScreen(t: SettingsTopic, onBack: () -> Unit, onSetup: () -> Unit, onTestSetup: () -> Unit, onDay: () -> Unit, onCalendars: () -> Unit,
                        onWeek: () -> Unit, onFriends: () -> Unit) {
    val context = LocalContext.current
    val app = context.applicationContext as App
    val s by app.store.settings.collectAsState()
    val p by app.store.profile.collectAsState()
    val testLive by TestSetup.live.collectAsState()
    val ride by nl.haltewekker.ride.RideStore.state.collectAsState()
    fun set(f: (Settings) -> Settings) = app.store.updateSettings(f)
    val askMotion = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok -> set { it.copy(motion = ok) } }

    YouPage(t.pageTitle, onBack) {
        when (t) {
            SettingsTopic.TRIPS -> {
                WakeCard()
                Card {
                    Text("Alarm", fontWeight = FontWeight.Bold, color = DS.t.text)
                    Toggle("Sound only with headphones", "Without Bluetooth, wired or USB headphones the alarm only vibrates (a strong buzz on repeat until you stop it), so the rest of the train doesn't hear it. It still rings on the lock screen, with Stop alarm.", s.headphonesOnly) { v -> set { it.copy(headphonesOnly = v) } }
                    // (0.10.7, iOS 0.42.9) off for everyone: without headphones it never goes out of the speaker unless you say so
                    if (s.headphonesOnly) Toggle("Out loud if I don't stop it (after 1 min)", "Without headphones: not stopped after a minute, it rings out of the speaker. Off unless you turn it on, so it never wakes the rest of the train.", s.outLoudLater) { v -> set { it.copy(outLoudLater = v) } }
                    Toggle("Station announcement", "\"Attention please. We are now approaching …\" before the alarm.", s.announce) { v -> set { it.copy(announce = v) } }
                    Toggle("Chime at the stop", "After the alarm, a chime and a notification at the stop itself.", s.ringAtStop) { v -> set { it.copy(ringAtStop = v) } }
                    Toggle("Backup alarm", "Also rings shortly before the planned arrival when GPS never got you close (a tunnel, a dead GPS).", s.backupAlarm) { v -> set { it.copy(backupAlarm = v) } }
                    // (A7, iOS 0.37.1) Wear OS mirrors the phone's notifications with their actions
                    Text("On a Wear OS watch: the wake-up taps your wrist; tap Stop alarm there. On the lock screen, Stop alarm works without unlocking.",
                        color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                }
                AutoStartCard()
                Card {
                    val has = StepMotion.available(context)
                    Toggle("Use motion to notice rides faster", if (has) "The phone's step detector: walking or cycling isn't taken for a bus. Only while a trip runs; the alarm never depends on it."
                        else "This phone has no step detector.", s.motion && has) { v ->
                        if (v && Build.VERSION.SDK_INT >= 29 && !StepMotion.permitted(context)) askMotion.launch(Manifest.permission.ACTIVITY_RECOGNITION)
                        else set { it.copy(motion = v && has) }
                    }
                }
                TravelHelpCard()
                HabitsCard()
                PermissionsCard(showExtras = true)
            }
            SettingsTopic.PLACES -> Card {
                Text("Your school and home", fontWeight = FontWeight.Bold, color = DS.t.text)
                Text("School: ${p.school?.name ?: "not set"}", color = DS.t.text)
                Text("Home: ${if (p.home != null) "set (${p.homeStops.size} stops)" else "not set"}", color = DS.t.text)
                p.homeStops.forEach { Text("· ${it.name}", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall) }
                QuietButton("Set up again", onClick = onSetup)
            }
            SettingsTopic.SCHOOL -> {
                MyStopCard()                // (0.21.29) where trips to School get off
                SchoolSettingsCard(onDay, onCalendars, onWeek)
            }
            SettingsTopic.FRIENDS -> {
                Card {
                    Text("Friends", fontWeight = FontWeight.Bold, color = DS.t.text)
                    Text(if (nl.haltewekker.friends.FriendStore.hasAccount) "Your friends, chats, what they see, your backup code, the leaderboard." else "Travel with friends: share trips, chat, compare timetables.",
                        color = DS.t.secondary)
                    QuietButton("Open Friends", onClick = onFriends)
                    nl.haltewekker.ui.friends.TestFriendSettingsRow()
                }
                // (listening now) sharing what you listen to while you travel
                nl.haltewekker.ui.friends.MusicShareCard()
            }
            SettingsTopic.MAP -> {
                Card {
                    Toggle("Real bus and train positions", "From OVapi and NS, while the map is open or a ride looks for your vehicle. Off: by their timetables (less data).", s.realPositions) { v -> set { it.copy(realPositions = v) } }
                    // (A8.1, iOS 0.40.3) the bus or train you wait for: where its own GPS put it, or 0.40.1's estimate
                    Text("Bus position", color = DS.t.text, fontWeight = FontWeight.SemiBold)
                    Text("The bus or train you wait for or ride. Real GPS: where its own GPS put it (a little behind, never guessed ahead), the expected place as a faint dot. Estimated: its GPS and its times together.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        nl.haltewekker.ui.ds.DSChip(s.busPosition != "estimated", { set { it.copy(busPosition = "real") } }, label = { Text("Real GPS") })
                        nl.haltewekker.ui.ds.DSChip(s.busPosition == "estimated", { set { it.copy(busPosition = "estimated") } }, label = { Text("Estimated") })
                    }
                    Toggle("Rain advice for the walk", "From 3 hours before a trip: rain on the walk to the first stop or from the last one (Open-Meteo), with a bus instead of a long walk to the train when there is one.", s.rainAdvice) { v -> set { it.copy(rainAdvice = v) } }
                    Toggle("OV-fiets at the station", "How many NS rental bikes are left where your last train gets in, when a bus or a walk follows it.", s.ovFiets) { v -> set { it.copy(ovFiets = v) } }
                }
                Card {
                    Text("Widget and shortcuts", fontWeight = FontWeight.Bold, color = DS.t.text)
                    Text("Next departures: long-press your home screen › Widgets › Haltewekker, and pick a stop. Tap it for the stop's departures.", color = DS.t.secondary)
                    Text("Shortcuts: long-press the app's icon for When's my bus, Plan to school, Plan home and Start my trip.", color = DS.t.secondary)
                }
            }
            SettingsTopic.NOTIFICATIONS -> Card {
                Toggle("Works and disruptions on my routes", "NS's works and disruptions on your trains between home and school, today and the next 7 days: a card on the home, and a notification at 19:30 the evening before.", s.railWorks) { v -> set { it.copy(railWorks = v) } }
                Toggle("Last way home", "After 20:00 and more than 3 km from home: the latest way home on the home's card, and a notification 30 minutes before it leaves.", s.lastHome) { v -> set { it.copy(lastHome = v) } }
            }
            SettingsTopic.BATTERY -> {
                Card {
                    Toggle("Save battery on long rides", "Far from your stop on a known bus or train, and waiting at a change: rough location instead of GPS. The best GPS is back well before your stop and before the next one leaves.", s.roughGPSOnLongRides) { v -> set { it.copy(roughGPSOnLongRides = v) } }
                }
                PermissionsCard(showExtras = true)
                BatteryDataCards()
            }
            SettingsTopic.SHARE -> nl.haltewekker.ui.friends.LogShareCard()
            SettingsTopic.ADVANCED -> {
                // (0.18.0, iOS 0.51.0) Your year in travel is a row of the You tab now
                Card {
                    if (testLive) {
                        Note("You're using a test setup.", tint = DS.t.accent)
                        QuietButton("Back to my own setup") { TestSetup.backToOwn(app) }
                    } else if (ride == null) {
                        QuietButton("Test the setup as a new user", onClick = onTestSetup)
                        Text("Try the first-run setup as someone new. Your own setup is kept and comes back with one tap.", color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                    }
                }
                Card {
                    Text("About and open data", fontWeight = FontWeight.Bold, color = DS.t.text)
                    Text("Haltewekker for Android ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE}), made by ${nl.haltewekker.logs.Maker.NAME}.", color = DS.t.text)
                    // (0.21.12) "You're on 0.21.11 · newest 0.21.12", and Update when there's a newer one
                    nl.haltewekker.ui.UpdateAboutLine()
                    Text("Trips and times: Transitous (MOTIS). Live positions: OVapi and NS. Trains in Belgium: iRail (NMBS/SNCB open data). Germany: trips and live times from Transitous. Map: OpenFreeMap and MapLibre, © OpenStreetMap contributors. Weather: Open-Meteo. Icons: Material Symbols (Apache 2.0).",
                        color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                    // (0.23.3, power P4, DECISIONS D4 / D21) what the app's own relay learns from the bus times it asks for you
                    Text(TRIP_LINES_NOTE, color = DS.t.secondary, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
}

/** (0.23.3, power P4) The privacy note on the relay's bus times (iOS says the same). */
internal const val TRIP_LINES_NOTE = "Bus times for a bus with no live time come through the app's own relay, asked for only the lines you watch: " +
    "it learns which lines, never your trip, your stop or where you are. When the relay doesn't answer, the app asks OVapi for the whole country's times itself."

@Composable
internal fun Toggle(title: String, sub: String, on: Boolean, set: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).toggleable(on, role = androidx.compose.ui.semantics.Role.Switch, onValueChange = set), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) {
            Text(title, color = DS.t.text, style = nl.haltewekker.ui.theme.DSType.body)
            Text(sub, color = DS.t.secondary, style = nl.haltewekker.ui.theme.DSType.footnote, modifier = Modifier.padding(top = 2.dp))
        }
        nl.haltewekker.ui.ds.DSSwitch(on, null)
    }
}
