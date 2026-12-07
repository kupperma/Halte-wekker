package nl.haltewekker.data

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import nl.haltewekker.BuildConfig
import nl.haltewekker.core.UpdateCheck

/**
 * (0.21.12, iOS 0.54.10 `UpdateStore`) Is there a newer Haltewekker? Field logs showed every phone on an old version, so
 * people kept reporting bugs that were already fixed. Asked when the app comes to the front, at most every 6 h
 * (`UpdateCheck.shouldCheck`), after the first screen's own requests, never during a ride or an alarm; quiet when
 * offline. It reads the public release list Obtainium reads (GitHub's API, no sign-in) with its ETag, so an unchanged
 * list is a 304 without a body (and doesn't count against GitHub's limit). The iPhone's releases share the list:
 * only android-v… titled "Android app" count (`UpdateCheck.androidLatest`).
 */
object UpdateStore {
    const val RELEASES = "https://api.github.com/repos/kupperma/Halte-wekker/releases?per_page=15"
    const val RELEASE_PAGE = "https://github.com/kupperma/Halte-wekker/releases/tag/android-v"
    /** Obtainium from GitHub and from F-Droid (`<queries>` in the manifest, so they can be found). */
    val OBTAINIUM = listOf("dev.imranr.obtainium", "dev.imranr.obtainium.fdroid")

    private const val PREFS = "update"
    private const val LATEST = "latest"; private const val ETAG = "etag"; private const val OK = "okAt"
    private const val TRIED = "triedAt"; private const val DISMISSED = "dismissed"

    val current: String = BuildConfig.VERSION_NAME

    private val _latest = MutableStateFlow<String?>(null)
    /** The newest version known (null before the first answer). */
    val latest: StateFlow<String?> = _latest
    private val _dismissed = MutableStateFlow<String?>(null)
    /** The version whose banner you closed. */
    val dismissed: StateFlow<String?> = _dismissed
    @Volatile private var loaded = false
    @Volatile private var running = false

    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun load(c: Context) {
        if (loaded) return
        val p = prefs(c)
        _latest.value = p.getString(LATEST, null)
        _dismissed.value = p.getString(DISMISSED, null)
        loaded = true
    }

    fun dismiss(c: Context) {
        val v = _latest.value ?: return
        _dismissed.value = v
        prefs(c).edit().putString(DISMISSED, v).apply()
    }

    /** The app came to the front: ask, if it's time and nothing is riding or ringing. Never throws. */
    suspend fun tick(c: Context, busy: Boolean) {
        load(c)
        val p = prefs(c)
        val now = System.currentTimeMillis() / 1000.0
        val ok = p.getString(OK, null)?.toDoubleOrNull()
        val tried = p.getString(TRIED, null)?.toDoubleOrNull()
        if (running || !UpdateCheck.shouldCheck(now, ok, tried, busy)) return
        running = true
        try {
            p.edit().putString(TRIED, now.toString()).apply()
            delay(4_000)            // after the first screen's own requests
            val a = Net.get(RELEASES, etag = p.getString(ETAG, null))
            when {
                a.status == 304 -> markOk(c)
                a.ok -> {
                    val v = UpdateCheck.releases(a.text)?.let(UpdateCheck::androidLatest) ?: return
                    markOk(c)
                    val e = p.edit().putString(LATEST, v)
                    if (a.etag != null) e.putString(ETAG, a.etag)
                    e.apply()
                    _latest.value = v
                }
            }
        } finally {
            running = false
        }
    }

    private fun markOk(c: Context) {
        prefs(c).edit().putString(OK, (System.currentTimeMillis() / 1000.0).toString()).apply()
    }

    /** Update: Obtainium, where the new version waits with its Update button; without it, the release's page. */
    fun open(c: Context) {
        val pm = c.packageManager
        for (pkg in OBTAINIUM) {
            val i = pm.getLaunchIntentForPackage(pkg) ?: continue
            try { c.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); return } catch (_: ActivityNotFoundException) {}
        }
        val page = RELEASE_PAGE + (_latest.value ?: current)
        try { c.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(page)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: ActivityNotFoundException) {}
    }
}
