package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.weather.WearTrip
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.10.24) iOS `WearTripTests` (0.43.3): What to wear, design D1, against docs/wear-trip-vectors.json. */
class WearTripTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/wear-trip-vectors.json", "../docs/wear-trip-vectors.json", "docs/wear-trip-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun nul(e: JsonElement?) = e == null || e is JsonNull
    private fun num(e: JsonElement?): Double? = if (nul(e)) null else e!!.jsonPrimitive.doubleOrNull
    private fun int(e: JsonElement?): Int = num(e)?.toInt() ?: 0
    private fun intOrNull(e: JsonElement?): Int? = num(e)?.toInt()
    private fun str(e: JsonElement?): String? = if (nul(e)) null else e!!.jsonPrimitive.contentOrNull
    private fun bool(e: JsonElement?): Boolean = if (nul(e)) false else e!!.jsonPrimitive.booleanOrNull ?: false
    private fun list(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    private fun wx(e: JsonElement?): WearTrip.Wx? {
        if (nul(e)) return null
        val o = e!!.jsonObject
        return WearTrip.Wx(num(o["temp"])!!, num(o["feels"])!!, bool(o["wet"]), num(o["rain"]) ?: 0.0, num(o["wind"]) ?: 0.0,
            o["code"]?.let { int(it) } ?: 3, num(o["uv"]) ?: 0.0, o["day"]?.let { bool(it) } ?: true, intOrNull(o["rainUntil"]))
    }
    private fun legs(e: JsonElement?) = e!!.jsonArray.map { it.jsonObject }.map {
        WearTrip.Leg(str(it["line"])!!, bool(it["train"]), str(it["from"])!!, str(it["to"])!!, int(it["dep"]), int(it["arr"]), int(it["walkBefore"]))
    }
    private fun items(e: JsonElement?) = e!!.jsonArray.map { WearTrip.Item.of(str(it)!!)!! }
    private fun hours(e: JsonElement?) = e!!.jsonArray.map { val a = it.jsonArray; WearTrip.Hour(int(a[0]), num(a[1])!!) }
    private fun trip(name: String?): List<WearTrip.Step> {
        val c = list("steps").first { str(it["name"])!!.startsWith(name ?: "") }
        return WearTrip.steps(int(c["start"]), int(c["end"]), legs(c["legs"]), str(c["dest"])!!)
    }

    @Test fun degAndTone() {
        for (c in list("deg")) assertEquals(str(c["expect"]), WearTrip.deg(num(c["v"])!!))
        for (c in list("tone")) assertEquals(str(c["expect"]), WearTrip.tone(wx(c["wx"])!!).key)
    }

    @Test fun stepsVectors() {
        for (c in list("steps")) {
            val got = WearTrip.steps(int(c["start"]), int(c["end"]), legs(c["legs"]), str(c["dest"])!!)
            val exp = c["expect"]!!.jsonArray.map { it.jsonObject }
            assertEquals(str(c["name"]), exp.size, got.size)
            exp.zip(got).forEach { (e, g) ->
                assertEquals(str(e["kind"]), g.kind.key); assertEquals(int(e["at"]), g.at); assertEquals(int(e["minutes"]), g.minutes)
                assertEquals(str(e["title"]), g.title); assertEquals(str(e["detail"]), g.detail); assertEquals(int(e["place"]), g.place)
                assertEquals(bool(e["outdoor"]), g.outdoor)
                str(e["line"])?.let { assertEquals(it, g.line); assertEquals(bool(e["train"]), g.train) }
                str(e["target"])?.let { assertEquals(it, g.target) }
            }
        }
    }

    @Test fun detailVectors() {
        for (c in list("detail")) {
            val s = trip(str(c["trip"]))[int(c["step"])]
            assertEquals(str(c["name"]), str(c["expect"]), WearTrip.detail(s, wx(c["wx"])))
        }
    }

    @Test fun outfitVectors() {
        for (c in list("outfit")) {
            val name = str(c["name"])
            val steps = str(c["trip"])?.let { trip(it) } ?: emptyList()
            val ws = c["wx"]!!.jsonArray.map { wx(it) }
            val outdoor = steps.indices.filter { steps[it].outdoor }.mapNotNull { ws.getOrNull(it) }
            val o = WearTrip.outfit(outdoor, wx(c["start"])!!, hours(c["hours"]), bool(c["backWet"]))
            assertEquals(name, items(c["items"]), o.items)
            assertEquals(name, str(c["sentence"]), WearTrip.sentence(o.items))
            if (nul(c["change"])) assertNull(name, o.change) else {
                val e = c["change"]!!.jsonObject
                val g = o.change!!
                assertEquals(name, int(e["at"]), g.at); assertEquals(bool(e["warmer"]), g.warmer)
                assertEquals(items(e["items"]), g.items); assertEquals(int(e["bound"]), g.bound)
                assertEquals(str(e["title"]), WearTrip.changeTitle(g)); assertEquals(str(e["detail"]), WearTrip.changeDetail(g))
            }
        }
        for (c in list("list")) assertEquals(str(c["expect"]), WearTrip.list(items(c["items"])))
    }

    @Test fun reasonVectors() {
        for (c in list("reason")) {
            val r = WearTrip.reason(trip(str(c["trip"])), c["wx"]!!.jsonArray.map { wx(it) })
            if (nul(c["expect"])) { assertNull(r); continue }
            val e = c["expect"]!!.jsonObject
            assertEquals(str(c["name"]), str(e["text"]), r!!.text); assertEquals(str(e["icon"]), r.icon); assertEquals(str(e["tone"]), r.tone.key)
        }
        for (c in list("wetUntil")) {
            val h = c["hours"]!!.jsonArray.map { val a = it.jsonArray; int(a[0]) to bool(a[1]) }
            assertEquals(intOrNull(c["expect"]), WearTrip.wetUntil(h, int(c["at"])))
        }
    }

    @Test fun hoursVectors() {
        for (c in list("span")) {
            val e = c["expect"]!!.jsonArray
            assertEquals(int(e[0]) to int(e[1]), WearTrip.span(int(c["leave"]), intOrNull(c["home"])))
        }
        for (c in list("labels")) {
            val e = c["expect"]!!.jsonArray.map { val a = it.jsonArray; WearTrip.Label(int(a[0]), str(a[1])!!) }
            assertEquals(e, WearTrip.labels(int(c["start"]), int(c["end"])))
        }
    }

    @Test fun wordsVectors() {
        for (c in list("sky")) assertEquals(str(c["expect"]), WearTrip.sky(wx(c["wx"])!!, bool(c["wetLater"])))
        for (c in list("lead")) assertEquals(str(c["expect"]), WearTrip.lead(int(c["day"]), int(c["leave"]), bool(c["back"]), str(c["place"])!!, bool(c["usual"])))
        for (c in list("soon")) assertEquals(str(c["expect"]), WearTrip.soon(int(c["day"]), int(c["leave"]), int(c["now"])))
        for (c in list("pick")) {
            val e = c["expect"]!!.jsonArray
            assertEquals(str(c["name"]), int(e[0]) to bool(e[1]), WearTrip.pick(int(c["now"]), intOrNull(c["out"]), intOrNull(c["back"])))
        }
        for (c in list("back")) assertEquals(str(c["name"]), str(c["expect"]), WearTrip.backLine(wx(c["wx"])!!, items(c["items"]), num(c["outFeels"])!!, bool(c["outWet"])))
        for (c in list("next")) assertEquals(str(c["expect"]), WearTrip.nextLine(wx(c["wx"])!!, items(c["items"]), items(c["before"])))
        for (c in list("entry")) assertEquals(str(c["expect"]), WearTrip.entryLine(wx(c["wx"])!!, bool(c["wetLater"])))
        assertTrue(list("pick").isNotEmpty())
    }
}
