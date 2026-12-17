package nl.haltewekker.friends

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import androidx.core.app.NotificationManagerCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import nl.haltewekker.data.Net
import nl.haltewekker.logs.FieldLog

/**
 * Listening now (relay 2026-11-27), the iOS `MusicShareStore.swift`: the song you listen to, for your friends and your
 * live link, only while you travel and only when you turned it on (Settings › Friends). The rules are in `MusicShare`
 * (tested). It looks on the ride's own network tick (`FriendTravelShare.tick`), at most every 30 s: no loop and no
 * wake-up of its own. Any music app through its media session (Android's Notification access lets the app see the
 * sessions; no notification is read), with a public cover and link from the iTunes Search API (the phone's own cover
 * picture is never sent); or Spotify and other apps through your own Last.fm account, read by the relay. Never
 * history: only the song playing now, in memory, gone when the trip ends. The log only says "music · sharing on/off"
 * and how many songs went out.
 *
 * (2026-12-06) A new song showed on the live page up to a minute or more late (a look only every 30 s on the ride's
 * tick, a put that fell inside the relay's 5 s gap waited for the next tick, the page asked every 15 s). Now a music
 * app's media session says when its song changes (callbacks while you travel with sharing on: no timer), Last.fm is
 * asked every 15 s (only then too), and a new song goes to the live link at once and again just past the gap
 * (`LiveRules.key` holds its title).
 */
object MusicShareStore {
    private const val PREFS = "music"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val on = MutableStateFlow(false)
    val from = MutableStateFlow(MusicFrom.PLAYER)
    val who = MutableStateFlow(MusicAudience.ALL)
    val lastfmUser = MutableStateFlow("")
    /** The song now (only while you travel with sharing on, or right after "Check now"). */
    val current = MutableStateFlow<MusicNow?>(null)
    /** What's wrong with the source, in words. */
    val problem = MutableStateFlow<String?>(null)
    /** The relay has no Last.fm key yet. */
    val lastfmMissing = MutableStateFlow(false)
    val checking = MutableStateFlow(false)

    @Volatile private var lastLook: Double? = null
    @Volatile private var looking = false
    private val covers = HashMap<String, Pair<String?, String?>>()
    private val sent = HashSet<String>()
    private var loaded = false
    private lateinit var app: Context
    // (2026-12-06) following the media sessions (a music app on this phone), and the 15 s Last.fm look
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var following = false
    private var sessionsListener: MediaSessionManager.OnActiveSessionsChangedListener? = null
    private val watched = ArrayList<MediaController>()
    private var soon: Job? = null
    private var fmLoop: Job? = null
    private var lastState = -1
    private val callback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) { changedNow() }
        override fun onPlaybackStateChanged(state: PlaybackState?) {
            // only playing / paused / stopped matter (not each position update)
            val k = state?.state ?: return
            if (k != PlaybackState.STATE_PLAYING && k != PlaybackState.STATE_PAUSED && k != PlaybackState.STATE_STOPPED) return
            if (k == lastState) return
            lastState = k
            changedNow()
        }
    }

    private fun now() = System.currentTimeMillis() / 1000.0

    fun load(c: Context) {
        if (loaded) return
        loaded = true
        app = c.applicationContext
        val p = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        on.value = p.getBoolean("share", false)
        from.value = MusicFrom.of(p.getString("from", null))
        who.value = MusicAudience.of(p.getString("who", null))
        lastfmUser.value = p.getString("lastfm", "") ?: ""
    }

    private fun prefs() = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    // MARK: the settings

    fun setOn(c: Context, v: Boolean) {
        load(c)
        if (v == on.value) return
        on.value = v
        prefs().edit().putBoolean("share", v).apply()
        FieldLog.ride(if (v) "music · sharing on" else "music · sharing off")
        if (!v) { current.value = null; synchronized(sent) { sent.clear() }; quiet() }
        FriendTravelShare.settingsChanged(c)
        LiveLinkStore.tick()
    }

    fun setFrom(c: Context, f: MusicFrom) {
        load(c)
        if (f == from.value) return
        from.value = f
        prefs().edit().putString("from", f.raw).apply()
        current.value = null
        problem.value = null
        quiet()
        lastLook = null
        FriendTravelShare.settingsChanged(c)
    }

    fun setWho(c: Context, w: MusicAudience) {
        load(c)
        if (w == who.value) return
        who.value = w
        prefs().edit().putString("who", w.raw).apply()
        FriendTravelShare.settingsChanged(c)
        LiveLinkStore.tick()
    }

    fun setUser(c: Context, u: String) {
        load(c)
        lastfmUser.value = u
        prefs().edit().putString("lastfm", u.trim()).apply()
        if (from.value.viaLastfm) { current.value = null; problem.value = null }
    }

    /** Android lets the app see what's playing once Notification access is on for it. */
    fun hasAccess(c: Context) = NotificationManagerCompat.getEnabledListenerPackages(c).contains(c.packageName)

    fun accessIntent() = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    // MARK: what goes out

    private fun note(m: LiveMusic?) = m?.also { synchronized(sent) { sent.add(it.title + "|" + (it.artist ?: "")) } }

    /** What friends get with your travel state now. */
    fun forFriends(travelling: Boolean): LiveMusic? {
        if (!loaded) return null
        return note(MusicShare.share(current.value, on.value, who.value, MusicShare.Channel.FRIENDS, travelling, now()))
    }

    /** What your live link's page gets now. */
    fun forLink(travelling: Boolean): LiveMusic? {
        if (!loaded) return null
        val m = note(MusicShare.share(current.value, on.value, who.value, MusicShare.Channel.LINK, travelling, now())) ?: return null
        // (0.10.18) from Last.fm: the page asks the relay itself (the song stays new while this phone is quiet)
        val f = from.value
        val u = lastfmUser.value.trim()
        return if (f.viaLastfm && MusicShare.validUser(u)) m.copy(fm = u, fmApp = if (f == MusicFrom.SPOTIFY) "spotify" else "lastfm") else m
    }

    // MARK: when to look

    /** The ride's network tick: a look when one is due, while sharing is on and you travel. */
    fun tick(c: Context, travelling: Boolean) {
        load(c)
        if (!on.value || !travelling) {
            if (!travelling && (current.value != null || following || fmLoop != null)) stop()
            return
        }
        if (from.value == MusicFrom.PLAYER) main.post { follow(c.applicationContext) } else loopLastfm(c.applicationContext)
        if (looking || !MusicShare.lookDue(lastLook, now())) return
        lastLook = now()
        scope.launch { look(c.applicationContext) }
    }

    /** (2026-12-06) A music app on this phone: a look as soon as its session's song (or play/pause) changes. */
    private fun follow(c: Context) {
        if (following || !on.value || from.value != MusicFrom.PLAYER || !hasAccess(c)) return
        val msm = c.getSystemService(MediaSessionManager::class.java) ?: return
        val who = ComponentName(c, MusicListener::class.java)
        val l = MediaSessionManager.OnActiveSessionsChangedListener { list -> watch(list); changedNow() }
        val list = try { msm.addOnActiveSessionsChangedListener(l, who, main); msm.getActiveSessions(who) } catch (_: SecurityException) { return }
        following = true
        sessionsListener = l
        watch(list)
    }

    private fun watch(list: List<MediaController>?) {
        watched.forEach { try { it.unregisterCallback(callback) } catch (_: Exception) {} }
        watched.clear()
        list?.take(5)?.forEach { mc -> try { mc.registerCallback(callback, main); watched.add(mc) } catch (_: Exception) {} }
    }

    /** A session said its song changed: a look in a moment (one for a burst of callbacks). */
    private fun changedNow() {
        if (!on.value || !following) return
        soon?.cancel()
        soon = scope.launch {
            delay(700)
            if (!on.value || !following) return@launch
            if (looking) delay(1500)
            if (looking) return@launch
            lastLook = now()
            look(app)
        }
    }

    /** (2026-12-06) Spotify / Last.fm: one look every 15 s, only while you travel with sharing on. */
    @Synchronized private fun loopLastfm(c: Context) {
        if (fmLoop?.isActive == true) return
        fmLoop = scope.launch {
            while (isActive) {
                // (0.23.2, power P3 2.9, D2) every 15 s with the screen on or near the stop, else 30 s (`RideClock.musicEvery`)
                val every = RideClock.musicEvery(RideClockNow.screenOn(c), RideClockNow.near(c, nl.haltewekker.ride.RideStore.state.value, now()))
                delay((every * 1000).toLong())
                if (!on.value || !from.value.viaLastfm) break
                if (looking || !MusicShare.lookDue(lastLook, now(), every - 1)) continue
                lastLook = now()
                look(c)
            }
        }
    }

    /** No more following or looping (sharing off, another source, the trip ended). */
    private fun quiet() {
        soon?.cancel(); soon = null
        synchronized(this) { fmLoop?.cancel(); fmLoop = null }
        main.post {
            if (!following) return@post
            following = false
            try { sessionsListener?.let { app.getSystemService(MediaSessionManager::class.java)?.removeOnActiveSessionsChangedListener(it) } } catch (_: Exception) {}
            sessionsListener = null
            lastState = -1
            watch(null)
        }
    }

    /** The trip (and the live link) ended: the song is forgotten. */
    fun stop() {
        if (loaded) quiet()
        val n = synchronized(sent) { val k = sent.size; sent.clear(); k }
        if (n > 0) FieldLog.ride("music · $n song${if (n == 1) "" else "s"} shared")
        current.value = null
        lastLook = null
    }

    /** "Check now" in Settings: one look, shown there only (nothing is sent outside a trip). */
    fun checkNow(c: Context) {
        load(c)
        if (looking) return
        checking.value = true
        scope.launch {
            try { look(c.applicationContext) } finally { checking.value = false }
        }
    }

    private suspend fun look(c: Context) {
        if (looking) return
        looking = true
        try {
            val before = songKey(current.value)
            try {
                if (from.value == MusicFrom.PLAYER) lookPlayer(c) else lookLastfm()
            } catch (_: Exception) { /* keep what we had */ }
            if (songKey(current.value) != before) {
                // (2026-12-06) a new song (or none): to the live link at once, and again past the relay's 5 s gap if
                // the last put was just now
                LiveLinkStore.tick()
                scope.launch { delay(((LiveBeat.MIN_GAP + 1) * 1000).toLong()); LiveLinkStore.tick() }
            }
        } finally { looking = false }
    }

    private fun songKey(m: MusicNow?) = if (m == null) "-" else m.title + "|" + m.artist + "|" + (if (m.playing) "1" else "0")

    // MARK: a music app on this phone (its media session)

    private suspend fun lookPlayer(c: Context) {
        if (!hasAccess(c)) {
            problem.value = "Turn on Notification access for Haltewekker, so it can see what’s playing."
            current.value = null
            return
        }
        problem.value = null
        val msm = c.getSystemService(MediaSessionManager::class.java) ?: return
        val sessions = try { msm.getActiveSessions(ComponentName(c, MusicListener::class.java)) } catch (_: SecurityException) { null }
        if (sessions == null) {
            problem.value = "Turn on Notification access for Haltewekker, so it can see what’s playing."
            current.value = null
            return
        }
        val s = sessions.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING } ?: sessions.firstOrNull()
        val meta: MediaMetadata? = s?.metadata
        if (s == null || meta == null) { current.value = null; return }
        val title = meta.getString(MediaMetadata.METADATA_KEY_TITLE) ?: meta.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE)
        if (title.isNullOrBlank()) { current.value = null; return }
        val artist = meta.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: meta.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST) ?: ""
        val name = MusicShare.appName(s.packageName)
        val playing = s.playbackState?.state == PlaybackState.STATE_PLAYING
        val k = "$artist|$title".lowercase()
        val found = synchronized(covers) { covers[k] } ?: itunes(title, artist)?.also { f ->
            synchronized(covers) { if (covers.size > 50) covers.clear(); covers[k] = f }
        }
        val url = if (s.packageName == "com.spotify.music") MusicShare.spotifySearch(title, artist) else found?.second
        current.value = MusicNow(title, artist, name, url, found?.first, playing, now())
    }

    /** A public cover and Apple Music link for the song (the iTunes Search API, no key). A miss is kept too. */
    private suspend fun itunes(title: String, artist: String): Pair<String?, String?>? {
        val a = Net.get(MusicShare.searchUrl(title, artist))
        if (!a.ok) return null
        return MusicShare.itunesPick(a.text, title, artist) ?: (null to null)
    }

    // MARK: Last.fm (through the relay)

    private suspend fun lookLastfm() {
        val user = lastfmUser.value.trim()
        if (!MusicShare.validUser(user)) {
            problem.value = if (user.isEmpty()) "Type your Last.fm username." else "That isn’t a Last.fm username."
            current.value = null
            return
        }
        val a = Net.get(LiveCrypto.RELAY + "/music/v1/now", listOf("user" to user, "app" to if (from.value == MusicFrom.SPOTIFY) "spotify" else "lastfm"))
        when (a.status) {
            200 -> { lastfmMissing.value = false; problem.value = null; current.value = MusicShare.relaySong(a.text, now()) }
            503 -> { lastfmMissing.value = true; problem.value = "Last.fm isn’t set up yet."; current.value = null }
            404 -> { problem.value = "Last.fm doesn’t know “$user”."; current.value = null }
            403 -> { problem.value = "Your Last.fm listening is private. Last.fm › Settings › Privacy: show recent listening."; current.value = null }
            else -> {}   // keep what we had
        }
    }
}

/**
 * Listening now: Android shows a music app's media session only to an app with Notification access, which is what
 * this service is for. It reads no notification (nothing is overridden); the system runs it while access is on.
 */
class MusicListener : NotificationListenerService()
