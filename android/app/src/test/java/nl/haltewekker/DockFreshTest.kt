package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.core.GeoPoint
import nl.haltewekker.travel.DockFresh
import nl.haltewekker.travel.DueLeft
import nl.haltewekker.travel.TripDock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (night fix, dock-4) The docked first ride kept up to date after docking (`DockFresh`); docs/dock-fresh-vectors.json. */
class DockFreshTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/dock-fresh-vectors.json", "../docs/dock-fresh-vectors.json", "docs/dock-fresh-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun flag(o: JsonObject, k: String): Boolean = o[k]?.jsonPrimitive?.boolean ?: false
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }
    private fun point(e: JsonElement?): GeoPoint? = if (e == null || e is JsonNull) null else e.jsonObject.let { GeoPoint(num(it["lat"])!!, num(it["lon"])!!) }
    private fun seen(e: JsonElement?): DockFresh.Seen? =
        if (e == null || e is JsonNull) null else e.jsonObject.let { DockFresh.Seen(num(it["departure"]), flag(it, "live"), flag(it, "cancelled")) }

    @Test fun constants() {
        val c = v["constants"]!!.jsonObject
        assertEquals(num(c["every"])!!, DockFresh.EVERY, 0.0)
        assertEquals(num(c["askBefore"])!!, DockFresh.ASK_BEFORE, 0.0)
        assertEquals(num(c["sameTime"])!!, DockFresh.SAME_TIME, 0.0)
        assertEquals(num(c["samePlace"])!!, DockFresh.SAME_PLACE, 0.0)
    }

    @Test fun vectors_asks() {
        for (c in cases("asks"))
            assertEquals(str(c["name"]), flag(c, "want"), DockFresh.asks(num(c["departure"])!!, num(c["scheduled"])!!, num(c["now"])!!))
    }

    @Test fun vectors_live() {
        for (c in cases("live"))
            assertEquals(str(c["name"]), num(c["want"]), DockFresh.live(seen(c["seen"]), num(c["fed"]), num(c["docked"])))
    }

    @Test fun vectors_departure() {
        for (c in cases("departure"))
            assertEquals(str(c["name"]), num(c["want"])!!, DockFresh.departure(num(c["departure"])!!, flag(c, "cancelled"), num(c["now"])!!), 0.0)
    }

    @Test fun vectors_at() {
        for (c in cases("at")) {
            val stops = c["stops"]!!.jsonArray.map { it.jsonObject }.map {
                DockFresh.Stop(str(it["stopId"]) ?: "", point(it["point"])!!, num(it["departure"]), num(it["scheduled"]), flag(it, "cancelled"))
            }
            val want = c["want"]?.let { if (it is JsonNull) null else it.jsonPrimitive.intOrNull }
            assertEquals(str(c["name"]), want, DockFresh.at(stops, str(c["stopId"]) ?: "", num(c["scheduled"])!!, point(c["from"])))
        }
    }

    @Test fun vectors_scenario() {
        val list = cases("scenario")
        assertTrue(list.size >= 2)
        for (c in list) {
            val name = str(c["name"])
            val now = num(c["now"])!!
            val live = DockFresh.live(seen(c["seen"]), null, num(c["docked"]))
            val i = DueLeft.Input(num(c["scheduled"])!!, live, num(c["metres"]), false, now)
            val dep = DueLeft.departure(i)
            assertEquals(name, num(c["wantDeparture"])!!, dep, 0.0)
            val s = TripDock.state(TripDock.Input(docked = true, leave = dep, departure = dep, now = now,
                atStop = TripDock.atStop(0, num(c["metres"])), late = DueLeft.verdict(i) == DueLeft.Verdict.MAY_BE_LATE))
            assertEquals(name, str(c["wantState"]), s.key)
        }
    }

    @Test fun vectors_words() {
        for (c in cases("words"))
            assertEquals(str(c["want"]), DockFresh.cancelledWords(str(c["departed"])!!, str(c["next"])))
    }
}
