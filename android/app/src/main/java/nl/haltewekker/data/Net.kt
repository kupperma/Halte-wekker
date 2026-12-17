package nl.haltewekker.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import nl.haltewekker.BuildConfig
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

/** An answer: its status, body and ETag (null body: no answer at all). (0.23.3) `date`: the server's Date header. */
class NetAnswer(val status: Int, val body: ByteArray?, val etag: String?, val retryAfter: String? = null, val date: String? = null) {
    val ok: Boolean get() = status in 200..299 && body != null
    val text: String get() = body?.toString(Charsets.UTF_8) ?: ""
}

/**
 * One HTTP client for the app (iOS `Net`): a short time limit for what someone waits for on screen, a longer one for
 * the rest; no retries on its own (the callers decide), and the server's cache headers kept (ETag).
 */
object Net {
    val userAgent = "Haltewekker-Android/${BuildConfig.VERSION_NAME} (https://github.com/kupperma/Halte-wekker)"

    val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .callTimeout(30, TimeUnit.SECONDS)
        .retryOnConnectionFailure(true)
        .eventListenerFactory(nl.haltewekker.logs.BatteryLogStore.listener)
        .build()

    /**
     * (0.23.3, power wave P4, PLAN 3.3: and-net-L15, DECISIONS D22) A client with its own time limits, retries, redirects
     * and battery-log counter that shares [client]'s connection pool and dispatcher, so the relay's asks (Friends, the
     * live link, the log share, this client's own) reuse one connection to it instead of a TLS handshake each. Every
     * setting the caller cares about is set here (none comes from [client] by chance): `retry` false for signed requests
     * (they must never go twice), `sslRedirects` false where HTTPS must not be left. Only synchronous calls use these
     * clients, so the shared dispatcher's limits (for queued calls) never hold one back.
     */
    fun shared(connect: Long, read: Long, call: Long, retry: Boolean, sslRedirects: Boolean, listener: okhttp3.EventListener.Factory,
               write: Long = 10): OkHttpClient = client.newBuilder()
        .connectTimeout(connect, TimeUnit.SECONDS)
        .readTimeout(read, TimeUnit.SECONDS)
        .writeTimeout(write, TimeUnit.SECONDS)
        .callTimeout(call, TimeUnit.SECONDS)
        .retryOnConnectionFailure(retry)
        .followRedirects(true)
        .followSslRedirects(sslRedirects)
        .eventListenerFactory(listener)
        .build()

    /** (0.23.3) `limit`: this ask's own time limit in seconds (the whole call), shorter than the client's 30 s. */
    suspend fun get(url: String, params: List<Pair<String, String>> = emptyList(), etag: String? = null, limit: Double? = null): NetAnswer =
        withContext(Dispatchers.IO) {
            try {
                val u = url.toHttpUrl().newBuilder().apply { params.forEach { (k, v) -> addQueryParameter(k, v) } }.build()
                val req = Request.Builder().url(u).header("User-Agent", userAgent)
                    .apply { if (etag != null) header("If-None-Match", etag) }.build()
                val call = client.newCall(req)
                if (limit != null) call.timeout().timeout((limit * 1000).toLong(), TimeUnit.MILLISECONDS)
                call.execute().use { r -> NetAnswer(r.code, r.body?.bytes(), r.header("ETag"), r.header("Retry-After"), r.header("Date")) }
            } catch (e: Exception) {
                NetAnswer(-1, null, null)
            }
        }
}
