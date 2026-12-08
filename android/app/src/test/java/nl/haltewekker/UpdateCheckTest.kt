package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.UpdateCheck
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** (0.21.12, iOS 0.54.10 `UpdateCheckTests`) the update banner's rules against docs/update-check-vectors.json. */
class UpdateCheckTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/update-check-vectors.json", "../docs/update-check-vectors.json", "docs/update-check-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.dn(k: String): Double? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.double
    private fun JsonObject.s(k: String): String? = this[k]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun constants() {
        assertEquals(v.dn("everySeconds")!!, UpdateCheck.EVERY, 0.0)
        assertEquals(v.dn("retrySeconds")!!, UpdateCheck.RETRY, 0.0)
        assertEquals(v.s("androidPage"), UpdateCheck.ANDROID_PAGE)
    }

    /** (0.21.23) the newest known is kept, the ETag only with its version. */
    @Test fun keep() {
        for (c in cases("keep")) assertEquals(c.s("name"), c.s("want"), UpdateCheck.keep(c.s("known"), c.s("got")))
    }

    @Test fun sendETag() {
        for (c in cases("sendETag")) assertEquals(c.s("name"), c.s("want"), UpdateCheck.sendETag(c.s("etag"), c.s("latest")))
    }

    @Test fun compare() {
        for (c in cases("compare")) assertEquals("${c.s("a")} vs ${c.s("b")}", c["want"]!!.jsonPrimitive.int, UpdateCheck.compare(c.s("a")!!, c.s("b")!!))
    }

    @Test fun parse() {
        for (c in cases("parse")) {
            val want = c["want"]?.takeIf { it !is JsonNull }?.jsonArray?.map { it.jsonPrimitive.int }
            assertEquals(c.s("s"), want, UpdateCheck.parse(c.s("s")!!))
        }
    }

    @Test fun android() {
        for (c in cases("android")) {
            val rs = c["releases"]!!.jsonArray.map { val o = it.jsonObject; UpdateCheck.Release(o.s("tag")!!, o.s("title")!!, o["draft"]!!.jsonPrimitive.boolean) }
            assertEquals(c.s("name"), c.s("want"), UpdateCheck.androidLatest(rs))
        }
    }

    @Test fun releasesJson() {
        val rs = UpdateCheck.releases("""[{"tag_name":"android-v0.21.11","name":"Android app 0.21.11","draft":false},{"tag_name":"ios-v0.54.9","name":"iPhone app 0.54.9"}]""")!!
        assertEquals("0.21.11", UpdateCheck.androidLatest(rs))
        assertEquals(null, UpdateCheck.releases("{}"))
        assertEquals(null, UpdateCheck.releases("not json"))
    }

    @Test fun ios() {
        for (c in cases("ios")) assertEquals(c.s("name"), c.s("want"), UpdateCheck.iosLatest(c["source"]!!.jsonObject))
    }

    @Test fun shouldCheck() {
        for (c in cases("shouldCheck")) {
            assertEquals(c.s("name"), c["want"]!!.jsonPrimitive.boolean,
                UpdateCheck.shouldCheck(c.dn("now")!!, c.dn("lastOk"), c.dn("lastTry"), c["busy"]!!.jsonPrimitive.boolean))
        }
    }

    @Test fun banner() {
        for (c in cases("banner")) assertEquals(c.s("name"), c.s("want"), UpdateCheck.banner(c.s("current")!!, c.s("latest"), c.s("dismissed")))
    }

    @Test fun aboutLine() {
        for (c in cases("aboutLine")) assertEquals(c.s("want"), UpdateCheck.aboutLine(c.s("current")!!, c.s("latest")))
    }
}
