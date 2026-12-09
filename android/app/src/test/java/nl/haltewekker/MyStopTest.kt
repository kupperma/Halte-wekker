package nl.haltewekker

import kotlinx.serialization.encodeToString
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
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.HomeAlight
import nl.haltewekker.data.MyStop
import nl.haltewekker.data.Ride
import nl.haltewekker.data.TripStop
import nl.haltewekker.profile.SavedPlace
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.21.29) iOS `MyStopTests` (0.54.27): the stops offered near School, getting off at yours when it's at most 2 min
 *  later, the destination card's words and the field log's line; docs/my-stop-vectors.json. */
class MyStopTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/my-stop-vectors.json", "../docs/my-stop-vectors.json", "docs/my-stop-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun int(e: JsonElement?): Int? = if (e == null || e is JsonNull) null else e.jsonPrimitive.intOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun point(e: JsonElement?): GeoPoint {
        val o = e!!.jsonObject
        return GeoPoint(num(o["lat"]) ?: 0.0, num(o["lon"]) ?: 0.0)
    }
    private fun stop(e: JsonElement?): MyStop.Stop {
        val o = e!!.jsonObject
        return MyStop.Stop(str(o["name"]) ?: "", o["ids"]?.jsonArray?.map { it.jsonPrimitive.content } ?: emptyList(),
            num(o["lat"]) ?: 0.0, num(o["lon"]) ?: 0.0)
    }
    private fun calls(e: JsonElement?): List<HomeAlight.Call> = e!!.jsonArray.map { it.jsonObject }.map { c ->
        HomeAlight.Call(str(c["id"]) ?: "", str(c["name"]) ?: "", point(c), num(c["arrival"]))
    }
    private fun places(e: JsonElement?): List<Pair<String, GeoPoint>> = e!!.jsonArray.map { it.jsonObject }.map { (str(it["name"]) ?: "") to point(it) }

    @Test fun constants() {
        assertEquals(num(v["near"])!!, MyStop.NEAR, 0.0)
        assertEquals(num(v["slack"])!!, MyStop.SLACK, 0.0)
        assertEquals(num(v["keepWithin"])!!, MyStop.KEEP_WITHIN, 0.0)
        assertEquals(num(v["sameStop"])!!, MyStop.SAME_STOP, 0.0)
        assertEquals(num(v["streets"])!!, HomeAlight.STREETS, 0.0)
        assertEquals(int(v["most"]), MyStop.MOST)
    }

    /** Near BUas: St.Ignatiusstraat first (both its platforms), then Nassausingel, within about 600 m. */
    @Test fun vectors_offers() {
        val o = v["offers"]!!.jsonObject
        val stops = o["stops"]!!.jsonArray.map { it.jsonObject }.map {
            MyStop.Near(str(it["id"]) ?: "", str(it["name"]) ?: "", num(it["lat"]) ?: 0.0, num(it["lon"]) ?: 0.0)
        }
        val got = MyStop.offers(stops, point(o["place"]), num(o["speed"]) ?: 1.2)
        val want = o["want"]!!.jsonArray.map { it.jsonObject }.map { MyStop.Offer(stop(it["stop"]), int(it["metres"]) ?: -1, int(it["walk"]) ?: -1) }
        assertEquals(want, got)
        assertEquals("Breda, St.Ignatiusstraat", got.first().stop.name)
    }

    @Test fun vectors_pick() {
        val shared = calls(v["calls"])
        val cs = v["pick"]!!.jsonArray.map { it.jsonObject }
        assertTrue(cs.size >= 10)
        for (c in cs) {
            val name = str(c["name"])
            val cl = if (c["calls"] != null) calls(c["calls"]) else shared
            val got = MyStop.pick(cl, int(c["from"]) ?: -1, int(c["plannerTo"]) ?: -1, stop(c["stop"]), point(c["place"]),
                num(c["speed"]) ?: 1.2, num(c["plannerEnd"])!!, num(c["latest"]))
            val w = c["want"]
            if (w == null || w is JsonNull) assertNull(name, got)
            else {
                assertNotNull(name, got)
                assertEquals(name, int(w.jsonObject["index"]), got!!.first)
                assertEquals(name, num(w.jsonObject["end"])!!, got.second, 0.0)
            }
        }
    }

    @Test fun vectors_isMine() {
        val m = v["isMine"]!!.jsonObject
        val s = stop(m["stop"])
        for (c in m["cases"]!!.jsonArray.map { it.jsonObject }) {
            val call = c["call"]!!.jsonObject
            assertEquals(call.toString(), c["want"]!!.jsonPrimitive.boolean,
                MyStop.isMine(str(call["id"]) ?: "", str(call["name"]) ?: "", point(call), s))
        }
    }

    @Test fun vectors_card() {
        for (c in v["card"]!!.jsonArray.map { it.jsonObject }) {
            val w = MyStop.card(str(c["place"]), str(c["stop"]) ?: "", int(c["walk"]) ?: 0)
            assertEquals(str(c["title"]), w.title)
            assertEquals(str(c["sub"]), w.sub)
            assertEquals(str(c["line"]), w.line)
        }
        assertEquals("BUas · get off at St.Ignatiusstraat · 3 min walk", MyStop.card("BUas", "Breda, St.Ignatiusstraat", 3).line)
    }

    @Test fun vectors_short() {
        for (c in v["short"]!!.jsonArray.map { it.jsonObject }) assertEquals(str(c["out"]), MyStop.short(str(c["in"]) ?: ""))
    }

    @Test fun vectors_placeAtAndLog() {
        val pa = v["placeAt"]!!.jsonObject
        val ps = places(pa["places"])
        for (c in pa["cases"]!!.jsonArray.map { it.jsonObject }) assertEquals(str(c["want"]), MyStop.placeAt(point(c["stop"]), ps)?.first)
        val lg = v["log"]!!.jsonObject
        val lp = places(lg["places"])
        for (c in lg["cases"]!!.jsonArray.map { it.jsonObject }) {
            val line = MyStop.logLine(str(c["stop"]) ?: "", point(c["at"]), lp)
            assertEquals(str(c["want"]), line)
            assertFalse("no coordinates in the log", line.contains("51."))
        }
        for (c in v["switch"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(str(c["want"]), MyStop.switchLine(str(c["stop"]) ?: "", int(c["walk"]) ?: 0, str(c["was"]) ?: ""))
        }
    }

    @Test fun vectors_usable() {
        for (c in v["usable"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(c["want"]!!.jsonPrimitive.boolean, MyStop.usable(stop(c["stop"]), point(c["place"])) != null)
        }
        assertNull(MyStop.usable(null, GeoPoint(51.59, 4.79)))
    }

    /** The field trip's last bus, re-timed: off at St.Ignatiusstraat a minute after Nassausingel, the rest as it was. */
    @Test fun apply_fieldTrip() {
        val c = v["pick"]!!.jsonArray.first().jsonObject
        val cl = calls(v["calls"])
        val from = cl[int(c["from"])!!]
        val to = cl[int(c["plannerTo"])!!]
        val ride = Ride("bus1", "1", "1", false, from.arrival!!, from.arrival!!, to.arrival!!, to.arrival!!, from.name, "",
            to.name, fromLat = from.point.lat, fromLon = from.point.lon, toLat = to.point.lat, toLon = to.point.lon)
        val trip = DoorTrip(listOf(ride), from.arrival!! - 300, num(c["plannerEnd"])!!)
        val stops = cl.map { TripStop(it.name, it.point, it.arrival, it.arrival) }
        val got = MyStop.apply(trip, stops, stop(c["stop"]), point(c["place"]), num(c["speed"]) ?: 1.2, null)
        assertNotNull(got)
        val want = cl[int(c["want"]!!.jsonObject["index"])!!]
        assertEquals(want.name, got!!.last.toStop)
        assertEquals(want.arrival!!, got.last.arrival, 0.0)
        assertEquals(num(c["want"]!!.jsonObject["end"])!!, got.end, 0.0)
        assertEquals(trip.start, got.start, 0.0)
        assertEquals(from.name, got.last.fromStop)
    }

    /** A saved School with its stop reads back; one saved before (no stop) still reads. */
    @Test fun savedPlaceKeepsItsStop() {
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
        val s = SavedPlace("BUas", 51.59019, 4.79427, myStop = MyStop.Stop("Breda, St.Ignatiusstraat", listOf("nl-OpenOV_4268125", "nl-OpenOV_4268175"), 51.591038, 4.795387))
        assertEquals(s, json.decodeFromString<SavedPlace>(json.encodeToString(s)))
        val old = json.decodeFromString<SavedPlace>("""{"name":"BUas","lat":51.5907,"lon":4.7932}""")
        assertNull(old.myStop)
    }
}
