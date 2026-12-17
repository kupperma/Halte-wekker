package nl.haltewekker

import nl.haltewekker.data.Net
import nl.haltewekker.friends.FriendRelay
import nl.haltewekker.friends.LiveRelay
import nl.haltewekker.logs.BatteryLogStore
import nl.haltewekker.logs.LogShareStore
import nl.haltewekker.school.CalLinkStore
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Test

/**
 * (0.23.3, power wave P4, PLAN 3.3: and-net-L15, DECISIONS D22) The relay's clients (Friends, the live link, the log
 * share) and the calendar links share the app's one connection pool and dispatcher (`Net.shared`), each with its own
 * time limits, retries, redirects and battery-log counter exactly as before.
 */
class NetSharedTest {
    private val clients: Map<String, OkHttpClient> by lazy {
        mapOf("friends" to FriendRelay.client, "live link" to LiveRelay.client, "log share" to LogShareStore.client, "calendar" to CalLinkStore.client)
    }

    @Test fun onePoolAndDispatcher() {
        for ((k, c) in clients) {
            assertSame(k, Net.client.connectionPool, c.connectionPool)
            assertSame(k, Net.client.dispatcher, c.dispatcher)
        }
    }

    private fun same(name: String, c: OkHttpClient, connect: Int, read: Int, call: Int, retry: Boolean, sslRedirects: Boolean) {
        assertEquals("$name connect", connect * 1000, c.connectTimeoutMillis)
        assertEquals("$name read", read * 1000, c.readTimeoutMillis)
        assertEquals("$name write", 10_000, c.writeTimeoutMillis)
        assertEquals("$name call", call * 1000, c.callTimeoutMillis)
        assertEquals("$name retry", retry, c.retryOnConnectionFailure)
        assertEquals("$name redirects", true, c.followRedirects)
        assertEquals("$name https redirects", sslRedirects, c.followSslRedirects)
        assertEquals("$name interceptors", 0, c.interceptors.size + c.networkInterceptors.size)
    }

    /** The time limits each had before; signed requests never go twice (no retry) and (review fix, PLAN 3.3's words)
     *  never follow a redirect from HTTPS down to HTTP (the relay never redirects, so nothing else changes). */
    @Test fun ownSettingsAsBefore() {
        same("friends", FriendRelay.client, connect = 10, read = 15, call = 20, retry = false, sslRedirects = false)
        same("live link", LiveRelay.client, connect = 10, read = 15, call = 20, retry = false, sslRedirects = false)
        same("log share", LogShareStore.client, connect = 10, read = 20, call = 40, retry = false, sslRedirects = false)
        // OkHttp's defaults it had before: 10 s to read, its own retry; never from HTTPS down to HTTP
        same("calendar", CalLinkStore.client, connect = 15, read = 10, call = 30, retry = true, sslRedirects = false)
        // and the app's own client as it was
        same("net", Net.client, connect = 10, read = 25, call = 30, retry = true, sslRedirects = true)
    }

    /** (power P1) The battery and data log still counts each request by its kind: by path for the relay's, as
     *  "calendar links" for any calendar address. */
    @Test fun countersPerKind() {
        for (k in listOf("friends", "live link", "log share")) assertSame(k, BatteryLogStore.listener, clients[k]!!.eventListenerFactory)
        assertSame(BatteryLogStore.listener, Net.client.eventListenerFactory)
        assertNotSame(BatteryLogStore.listener, CalLinkStore.client.eventListenerFactory)
    }
}
