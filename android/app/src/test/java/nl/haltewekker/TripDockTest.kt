package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.travel.TripDock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** (0.10.26) iOS `TripDockTests` (0.43.5): the dock's states and words; docs/trip-dock-vectors.json. */
class TripDockTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/trip-dock-vectors.json", "../docs/trip-dock-vectors.json", "docs/trip-dock-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun num(e: JsonElement?): Double? = if (e == null || e is JsonNull) null else e.jsonPrimitive.doubleOrNull
    private fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.contentOrNull
    private fun flag(o: JsonObject, k: String): Boolean = o[k]?.jsonPrimitive?.boolean ?: false
    private fun cases(k: String) = v[k]!!.jsonArray.map { it.jsonObject }

    @Test fun vectors_state() {
        val cs = cases("state")
        assertTrue(cs.size >= 8)
        for (c in cs) {
            val i = c["in"]!!.jsonObject
            val got = TripDock.state(TripDock.Input(flag(i, "docked"), num(i["leave"]), num(i["departure"]), num(i["now"])!!,
                flag(i, "seen"), flag(i, "riding"), flag(i, "ended"), flag(i, "atStop"), flag(i, "change"), flag(i, "late")))
            assertEquals(str(c["name"]), str(c["want"]), got.key)
        }
    }

    @Test fun vectors_opensRide() {
        for (c in cases("opensRide")) {
            assertEquals(c["want"]!!.jsonPrimitive.boolean, TripDock.opensRide(TripDock.State.of(str(c["from"])!!), TripDock.State.of(str(c["to"])!!)))
        }
    }

    @Test fun vectors_leaveWords() {
        for (c in cases("leaveWords")) {
            assertEquals(str(c["want"]), TripDock.leaveWords(c["leave"]!!.jsonPrimitive.double, c["now"]!!.jsonPrimitive.double, str(c["time"])!!))
        }
    }

    @Test fun vectors_status() {
        for (c in cases("status")) {
            assertEquals(str(c["want"]), TripDock.status(TripDock.State.of(str(c["state"])!!), str(c["leave"]) ?: "", str(c["line"]) ?: "",
                str(c["departed"]) ?: "", str(c["next"]), str(c["walk"]), str(c["stop"]), str(c["due"]), str(c["there"])))
        }
    }

    @Test fun vectors_canDock() {
        for (c in cases("canDock")) {
            assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean, TripDock.canDock(c["departure"]!!.jsonPrimitive.double, c["now"]!!.jsonPrimitive.double))
        }
    }

    // (0.12.0, iOS 0.45.0) at the stop, when it leaves, the change's words
    @Test fun vectors_atStop() {
        val cs = cases("atStop")
        assertTrue(cs.size >= 4)
        for (c in cs) assertEquals(str(c["name"]), c["want"]!!.jsonPrimitive.boolean,
            TripDock.atStop(c["walkBefore"]!!.jsonPrimitive.double.toInt(), num(c["metres"])))
    }

    @Test fun vectors_dueWords() {
        for (c in cases("dueWords")) assertEquals(str(c["want"]),
            TripDock.dueWords(c["departure"]!!.jsonPrimitive.double, c["now"]!!.jsonPrimitive.double, str(c["time"])!!))
    }

    @Test fun vectors_changeWords() {
        for (c in cases("changeWords")) assertEquals(str(c["want"]),
            TripDock.changeWords(str(c["line"])!!, str(c["time"])!!, str(c["platform"]), c["walk"]!!.jsonPrimitive.double.toInt()))
    }

    @Test fun filled_onlyToLeaveNow() {
        assertTrue(TripDock.filled(TripDock.State.LEAVE_SOON))
        assertTrue(!TripDock.filled(TripDock.State.WATCHING))
    }
}
