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
