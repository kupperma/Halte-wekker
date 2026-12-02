package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.ride.TrainNotice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.19.1) iOS `TrainNoticeTests` (0.52.1): NS's messages on a train, against docs/train-notice-vectors.json. */
class TrainNoticeTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/train-notice-vectors.json", "../docs/train-notice-vectors.json", "docs/train-notice-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun kind(k: String) = TrainNotice.Kind.values().first { it.key == k }
    private fun cut(k: String) = TrainNotice.Cut.values().first { it.key == k }

    @Test fun endsAtVectors() {
        for (c in list("endsAt")) {
            val got = TrainNotice.endsAt(str(c["text"])!!)
            assertEquals(str(c["text"]), str(c["station"]), got?.first)
            if (got != null) assertEquals(str(c["text"]), str(c["reason"]), got.second)
        }
    }

    @Test fun noticeVectors() {
        for (c in list("notices")) {
            val msgs = c["messages"]!!.jsonArray.map { it.jsonObject }.map { TrainNotice.Message(str(it["text"])!!, str(it["style"])!!) }
            val got = TrainNotice.notices(msgs, c["cancelled"]!!.jsonPrimitive.boolean)
            val want = c["expect"]!!.jsonArray.map { it.jsonObject }
            assertEquals(str(c["name"]), want.size, got.size)
            for ((w, g) in want.zip(got)) {
                assertEquals(str(c["name"]), kind(str(w["kind"])!!), g.kind)
                w["station"]?.let { assertEquals(str(c["name"]), str(it), g.station) }
                w["reason"]?.let { assertEquals(str(c["name"]), str(it), g.reason) }
                w["text"]?.let { assertEquals(str(c["name"]), str(it), g.text) }
            }
        }
    }

    @Test fun cutVectors() {
        for (c in list("cuts")) {
            val stops = c["stops"]?.takeIf { it !is JsonNull }?.jsonArray?.map { str(it)!! }
            assertEquals(str(c["name"]), cut(str(c["expect"])!!), TrainNotice.cut(str(c["endsAt"])!!, str(c["exit"])!!, stops, str(c["from"])))
        }
    }

    @Test fun sameVectors() {
        val cases = v["same"]!!.jsonArray
        assertTrue(cases.isNotEmpty())
        for (c in cases) {
            val a = c.jsonArray
            assertEquals("${str(a[0])} / ${str(a[1])}", a[2].jsonPrimitive.boolean, TrainNotice.same(str(a[0])!!, str(a[1])!!))
        }
    }

    @Test fun lineVectors() {
        for (c in list("lines")) {
            val n = TrainNotice.Notice(kind(str(c["kind"])!!), str(c["station"]), str(c["reason"]), str(c["text"]) ?: "")
            val k = cut(str(c["cut"])!!)
            assertEquals(str(c["expect"]), TrainNotice.line(n, str(c["exit"]), k, c["dutch"]!!.jsonPrimitive.boolean))
            assertEquals(str(c["expect"]), c["warns"]!!.jsonPrimitive.boolean, TrainNotice.warns(n, k))
        }
    }

    @Test fun alertVectors() {
        for (c in list("alerts")) {
            val n = TrainNotice.Notice(TrainNotice.Kind.ENDS_EARLY, str(c["station"]), str(c["reason"]))
            val (t, b) = TrainNotice.alert(n, str(c["train"])!!, str(c["exit"])!!, cut(str(c["cut"])!!), c["dutch"]!!.jsonPrimitive.boolean)
            assertEquals(str(c["title"]), t)
            assertEquals(str(c["body"]), b)
        }
    }

    @Test fun dutchVectors() {
        for (c in v["dutch"]!!.jsonArray) {
            val a = c.jsonArray
            assertEquals(a[1].jsonPrimitive.boolean, TrainNotice.dutch(a[0].jsonArray.map { str(it)!! }))
        }
    }
}
