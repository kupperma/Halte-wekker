package nl.haltewekker.school

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import nl.haltewekker.core.Iso
import nl.haltewekker.friends.FriendSecrets
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.util.UUID
import java.util.concurrent.TimeUnit

/** (0.21.5) A calendar link as its row shows it. The link itself isn't here: it's a secret (`CalLinkStore`). */
@Serializable
data class CalLink(
    val id: String,
    val name: String,
    val added: Double,
    val lastTry: Double? = null,
    val lastOK: Double? = null,
    /** The last fetch's error (`CalLinkRules.error`), null when it worked. */
    val error: String? = null,
    val events: Int = 0,
)

/**
 * (0.21.5, iOS 0.54.5 `CalLinkStore`) Calendar links (ICS): any app's "iCal address" (Google Calendar's secret address,
 * Outlook's published calendar, a school roster). Fetched straight from this phone over HTTPS (never through the
 * relay), at most every 30 minutes (in front, and on the school alarm's background work), read with `Ics` and added
 * to the calendars you picked. The link is a secret: locked with the Keystore (`FriendSecrets`, as the friends'
 * account key), never logged and never in a backup; the rows (name, last update) are in `cal_links`, the last text
 * fetched in `noBackupFilesDir/cal-links`.
 */
object CalLinkStore {
    private const val PREFS = "cal_links"
    private const val KEY = "links"
    private val json = Json { ignoreUnknownKeys = true }
    private val _links = MutableStateFlow<List<CalLink>>(emptyList())
    val links: StateFlow<List<CalLink>> = _links
    /** The ids being fetched right now (the rows show "Loading…"). */
    private val _loading = MutableStateFlow<Set<String>>(emptySet())
    val loading: StateFlow<Set<String>> = _loading
    private var loaded = false
    private val lock = Mutex()
    private val parsed = HashMap<String, Pair<Long, Ics.Calendar>>()

    private val client: OkHttpClient by lazy {
        // no redirect from HTTPS down to HTTP; nothing logs the address ((0.23.0) the battery and data log counts only
        // its kind, "calendar links", and its bytes)
        OkHttpClient.Builder().followSslRedirects(false).connectTimeout(15, TimeUnit.SECONDS).callTimeout(30, TimeUnit.SECONDS)
            .eventListenerFactory(nl.haltewekker.logs.BatteryLogStore.listenerFor(nl.haltewekker.logs.CostKind.CALENDAR)).build()
    }

    fun load(c: Context) {
        if (loaded) return
        loaded = true
        val raw = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
        _links.value = raw?.let { try { json.decodeFromString(ListSerializer(CalLink.serializer()), it) } catch (_: Exception) { null } } ?: emptyList()
    }

    fun has(c: Context): Boolean { load(c); return _links.value.isNotEmpty() }

    private fun save(c: Context) {
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY, json.encodeToString(ListSerializer(CalLink.serializer()), _links.value)).apply()
    }

    private fun dir(c: Context) = File(c.noBackupFilesDir, "cal-links").also { it.mkdirs() }
    private fun file(c: Context, id: String) = File(dir(c), "$id.ics")
    private fun secret(id: String) = "callink-$id"
    private fun url(c: Context, id: String): String? = FriendSecrets.get(c, secret(id))?.toString(Charsets.UTF_8)

    private fun update(c: Context, id: String, f: (CalLink) -> CalLink) {
        _links.value = _links.value.map { if (it.id == id) f(it) else it }
        save(c)
    }

    /** The answer to one fetch: the text, or what went wrong. */
    private data class Got(val text: String?, val error: String?)

    private suspend fun fetch(url: String): Got = withContext(Dispatchers.IO) {
        val req = try {
            Request.Builder().url(url).header("Accept", "text/calendar, text/plain;q=0.8, */*;q=0.5").header("User-Agent", "Haltewekker").build()
        } catch (_: Exception) { return@withContext Got(null, "notCalendar") }
        try {
            client.newCall(req).execute().use { r ->
                if (!r.isSuccessful) return@use Got(null, CalLinkRules.error(r.code, false))
                val body = r.body ?: return@use Got(null, CalLinkRules.error(r.code, false))
                val bytes = body.byteStream().use { read(it) } ?: return@use Got(null, "tooBig")
                val text = bytes.toString(Charsets.UTF_8)
                val err = CalLinkRules.error(r.code, text.contains("BEGIN:VCALENDAR", ignoreCase = true))
                if (err != null) Got(null, err) else Got(text, null)
            }
        } catch (_: Exception) { Got(null, "offline") }
    }

    /** All of a stream, or null past `Ics.MAX_BYTES`. */
    private fun read(s: java.io.InputStream): ByteArray? {
        val buf = java.io.ByteArrayOutputStream()
        val chunk = ByteArray(16 * 1024)
        while (true) {
            val n = s.read(chunk)
            if (n < 0) return buf.toByteArray()
            buf.write(chunk, 0, n)
            if (buf.size() > Ics.MAX_BYTES) return null
        }
    }

    sealed class AddResult {
        data class Added(val link: CalLink) : AddResult()
        /** "invalid" (not a link), "duplicate", or a fetch error (`CalLinkRules.message`). */
        data class Failed(val code: String) : AddResult()
    }

    /** Add a pasted link: fetched once right away, kept only when it's a calendar. */
    suspend fun add(c: Context, raw: String): AddResult {
        load(c)
        val url = CalLinkRules.normalize(raw) ?: return AddResult.Failed("invalid")
        lock.withLock {
            if (_links.value.any { url(c, it.id) == url }) return AddResult.Failed("duplicate")
            val got = fetch(url)
            val text = got.text ?: return AddResult.Failed(got.error ?: "server")
            val cal = withContext(Dispatchers.Default) { Ics.parse(text) }
            val now = Iso.now()
            val id = UUID.randomUUID().toString()
            withContext(Dispatchers.IO) {
                FriendSecrets.set(c, secret(id), url.toByteArray(Charsets.UTF_8))
                file(c, id).writeText(text)
            }
            val link = CalLink(id, CalLinkRules.name(cal.name, url), now, now, now, null, cal.events.size)
            synchronized(parsed) { parsed.remove(id) }
            _links.value = _links.value + link
            save(c)
            return AddResult.Added(link)
        }
    }

    fun remove(c: Context, id: String) {
        load(c)
        _links.value = _links.value.filterNot { it.id == id }
        save(c)
        FriendSecrets.set(c, secret(id), null)
        file(c, id).delete()
        synchronized(parsed) { parsed.remove(id) }
    }

    /**
     * Fetch the links that are due (`CalLinkRules.due`: 30 minutes since the last try); `retry`: the user's "Try again"
     * on that one link after a failure. True when a calendar's text changed (plan again then).
     */
    suspend fun refresh(c: Context, retry: String? = null): Boolean {
        load(c)
        var changed = false
        lock.withLock {
            val now = Iso.now()
            for (l in _links.value) {
                val manual = l.id == retry
                if (!CalLinkRules.due(l.lastTry, now, failed = l.error != null, retry = manual)) continue
                val url = url(c, l.id)
                if (url == null) { update(c, l.id) { it.copy(lastTry = now, error = "gone") }; continue }
                _loading.value = _loading.value + l.id
                try {
                    val got = fetch(url)
                    val text = got.text
                    if (text == null) { update(c, l.id) { it.copy(lastTry = now, error = got.error) }; continue }
                    val cal = withContext(Dispatchers.Default) { Ics.parse(text) }
                    val f = file(c, l.id)
                    val old = withContext(Dispatchers.IO) { if (f.exists()) f.readText() else null }
                    if (old != text) {
                        withContext(Dispatchers.IO) { f.writeText(text) }
                        synchronized(parsed) { parsed.remove(l.id) }
                        changed = true
                    }
                    update(c, l.id) { it.copy(lastTry = now, lastOK = now, error = null, events = cal.events.size, name = CalLinkRules.name(cal.name, url)) }
                } finally { _loading.value = _loading.value - l.id }
            }
        }
        return changed
    }

    /** The links' events between `from` and `to` (seconds), each repeat on its own, from the last text fetched. */
    fun events(c: Context, from: Double, to: Double): List<CalEvent> {
        load(c)
        val out = ArrayList<CalEvent>()
        for (l in _links.value) {
            val f = file(c, l.id)
            if (!f.exists()) continue
            val stamp = f.lastModified()
            val cal = synchronized(parsed) {
                parsed[l.id]?.takeIf { it.first == stamp }?.second ?: try { Ics.parse(f.readText()) } catch (_: Exception) { null }?.also { parsed[l.id] = stamp to it }
            } ?: continue
            IcsExpand.occurrences(cal, from, to).mapTo(out) { it.asCalEvent() }
        }
        return out
    }
}
