package nl.haltewekker

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import nl.haltewekker.data.DoorTrip
import nl.haltewekker.data.Ride
import nl.haltewekker.travel.ChangeFloor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/** (0.10.25, iOS 0.43.4 `ChangeFloorTests`) From a bus to a train at least 5 minutes, against docs/change-floor-vectors.json. */
class ChangeFloorTest {
    private val v: JsonObject by lazy {
        val f = listOf("../../docs/change-floor-vectors.json", "../docs/change-floor-vectors.json", "docs/change-floor-vectors.json").map(::File).first { it.exists() }
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private fun JsonObject.b(k: String) = this[k]!!.jsonPrimitive.boolean
    private fun JsonObject.i(k: String) = this[k]!!.jsonPrimitive.int

    @Test fun floor() {
        assertEquals(v["busToTrain"]!!.jsonPrimitive.double, ChangeFloor.BUS_TO_TRAIN, 0.0)
        assertEquals(v.i("ownDays"), ChangeFloor.OWN_DAYS)
        for (c in v["floor"]!!.jsonArray.map { it.jsonObject }) assertEquals("$c", c["floor"]!!.jsonPrimitive.double,
            ChangeFloor.floor(c.b("fromTrain"), c.b("toTrain"), c.i("made"), c.i("days")), 0.0)
    }

    @Test fun underFloor() {
        val t0 = 1_800_000_000.0
        for (c in v["underFloor"]!!.jsonArray.map { it.jsonObject }) assertEquals(c["name"]!!.jsonPrimitive.content, c.b("expect"),
            ChangeFloor.underFloor(t0, t0 + c["gap"]!!.jsonPrimitive.double, c.b("fromTrain"), c.b("toTrain"), c.i("made"), c.i("days")))
    }

    private fun ride(id: String, train: Boolean, dep: Double, arr: Double, from: String) =
        Ride(id, if (train) "IC" else "305", if (train) "Intercity" else "305", train, dep, dep, arr, arr, from, from, "x")

    private val t0 = 1_800_000_000.0
    /** The 305 in at 08:12, the IC out at 08:14 (tight); the 305 half an hour earlier making the 08:13 (not). */
    private val tight = DoorTrip(listOf(ride("b1", false, t0, t0 + 38 * 60, "Veghel"), ride("t1", true, t0 + 40 * 60, t0 + 60 * 60, "Eindhoven Centraal")), t0, t0 + 60 * 60)
    private val roomy = DoorTrip(listOf(ride("b0", false, t0 - 30 * 60, t0 + 8 * 60, "Veghel"), ride("t0", true, t0 + 30 * 60 - 60, t0 + 60 * 60 + 20 * 60, "Eindhoven Centraal")), t0 - 30 * 60, t0 + 80 * 60)

    @Test fun tightAtAndWords() {
        assertEquals(1, ChangeFloor.tightAt(tight))
        assertNull(ChangeFloor.tightAt(roomy))
        assertEquals("Tight change at Eindhoven Centraal: 2 min from the bus to the train", ChangeFloor.words(tight))
        // your own days say you make it: not tight
        assertNull(ChangeFloor.tightAt(tight) { 5 to 5 })
    }

    @Test fun droppedWhenABetterOneIsNear() {
        // one without the tight change 20 min later: the tight one goes
        assertEquals(listOf(roomy.id), ChangeFloor.keep(listOf(tight, roomy)) { ChangeFloor.tightAt(it) != null }.map { it.id })
        // only the tight one: it stays (with its warning)
        assertEquals(listOf(tight.id), ChangeFloor.keep(listOf(tight)) { ChangeFloor.tightAt(it) != null }.map { it.id })
        // the other one far later (over 35 min): the tight one stays too
        val late = roomy.copy(end = tight.end + 40 * 60)
        assertEquals(2, ChangeFloor.keep(listOf(tight, late)) { ChangeFloor.tightAt(it) != null }.size)
    }
}
